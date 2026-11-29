"""Fetch Instagram and bookmarks with one pinned browser account per site.

data/fetch-accounts.json maps each site to browser, username and numeric id.
It syncs with the library; session cookies remain local to each browser.
"""
import http.cookiejar
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote


def sessions(load_cookies, site, target):
    browser = target["browser"]
    spec = (["chromium", str(Path.home() / ".local/share/surfer/surfer/QtWebEngine/surfer")]
            if browser == "surfer" else [browser])
    domains = {"instagram.com"} if site == "instagram" else {"x.com", "twitter.com"}
    cookies = [c for c in load_cookies(spec)
               if c.domain.lstrip(".") in domains
               and (not c.expires or c.expires > time.time())]
    values = {c.name: c.value for c in cookies}
    if site == "instagram":
        session = values.get("sessionid", "")
        account = values.get("ds_user_id") or unquote(session).split(":", 1)[0]
    else:
        session = values.get("auth_token", "")
        account = unquote(values.get("twid", "")).strip('"').removeprefix("u=")
    if not session or account != str(target["id"]):
        raise ValueError(f"{site}: sign into the configured account in {browser}")
    yield browser, cookies


def fetch(config, urls, load_cookies, run=subprocess.run, targets=None):
    site = "instagram" if any("instagram.com/" in u for u in urls) else "twitter"
    try:
        if targets is None:
            targets = json.loads(Path("data/fetch-accounts.json").read_text())
        for name, cookies in sessions(load_cookies, site, targets[site]):
            print(f"{site}: fetching with configured account from {name}", flush=True)
            # The cookie jar and all temporary files stay inside a private directory.
            with tempfile.TemporaryDirectory(prefix="saves-bookmarks-") as directory:
                path = Path(directory) / "cookies.txt"
                path.touch(mode=0o600)
                jar = http.cookiejar.MozillaCookieJar(str(path))
                for cookie in cookies:
                    jar.set_cookie(cookie)
                jar.save(ignore_discard=True, ignore_expires=True)
                records = Path("data") / site / "_posts"
                previous = {p: p.stat().st_mtime_ns for p in records.glob("*.json")}
                imported = time.time_ns()
                try:
                    return run(["gallery-dl", "-c", config, "--cookies", str(path),
                                "-o", "cookies-update=false", *urls]).returncode
                finally:
                    # Metadata is rewritten even for archived posts. Preserve their
                    # original import times and give this batch one timestamp, so
                    # the site's save-order rank breaks ties within the batch.
                    for record in records.glob("*.json"):
                        timestamp = previous.get(record, imported)
                        os.utime(record, ns=(record.stat().st_atime_ns, timestamp))
    except Exception as exc:
        # Reader errors can include private paths or cookie values.
        print(f"{site}: configured account unavailable ({type(exc).__name__}); "
              "check data/fetch-accounts.json and its browser login", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.path.insert(0, os.environ["SAVES_GALLERY_MODULE"])
    from gallery_dl.cookies import load_cookies
    sys.exit(fetch(sys.argv[1], sys.argv[2:], load_cookies))
