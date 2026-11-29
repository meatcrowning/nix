"""Fetch Instagram saves from distinct Surfer and Vivaldi sessions."""
import http.cookiejar
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def sessions(load_cookies):
    seen = set()
    browsers = (
        ("Surfer", ["chromium", str(Path.home() / ".local/share/surfer/surfer/QtWebEngine/surfer")]),
        ("Vivaldi", ["vivaldi"]),
    )
    for name, spec in browsers:
        try:
            cookies = [c for c in load_cookies(spec)
                       if c.domain.lstrip(".") == "instagram.com"
                       and (not c.expires or c.expires > time.time())]
            values = {c.name: c.value for c in cookies}
            session = values.get("sessionid", "")
            if not session:
                print(f"instagram: {name} has no signed-in session", flush=True)
                continue
            # Instagram session IDs start with the numeric account ID, including
            # when the separators are URL encoded. Never print either value.
            account = values.get("ds_user_id") or session.split("%", 1)[0].split(":", 1)[0]
            if not account.isdecimal():
                raise ValueError("Cannot identify Instagram account")
            if account in seen:
                print(f"instagram: {name} uses an account already checked", flush=True)
                continue
            seen.add(account)
            yield name, cookies
        except Exception as exc:
            # Cookie exceptions can contain personal paths; report only the type.
            print(f"instagram: cannot read {name} session ({type(exc).__name__})", file=sys.stderr)


def fetch(config, urls, load_cookies, run=subprocess.run):
    found = False
    failed = False
    for name, cookies in sessions(load_cookies):
        found = True
        print(f"instagram: fetching {name} bookmarks", flush=True)
        # A private directory contains even cookiejar's temporary files. Only
        # Instagram cookies leave the browser reader; cleanup also covers errors.
        with tempfile.TemporaryDirectory(prefix="saves-instagram-") as directory:
            path = Path(directory) / "cookies.txt"
            path.touch(mode=0o600)
            jar = http.cookiejar.MozillaCookieJar(str(path))
            for cookie in cookies:
                jar.set_cookie(cookie)
            jar.save(ignore_discard=True, ignore_expires=True)
            result = run(["gallery-dl", "-c", config, "--cookies", str(path),
                          "-o", "cookies-update=false", *urls])
            if result.returncode:
                failed = True
                print(f"instagram: {name} fetch failed ({result.returncode})", file=sys.stderr)
    if not found:
        print("instagram: sign into Instagram in Surfer or Vivaldi", file=sys.stderr)
    return 1 if failed or not found else 0


if __name__ == "__main__":
    # The wrapper supplies gallery-dl's Python dependencies and module directory.
    sys.path.insert(0, os.environ["SAVES_GALLERY_MODULE"])
    from gallery_dl.cookies import load_cookies
    sys.exit(fetch(sys.argv[1], sys.argv[2:], load_cookies))
