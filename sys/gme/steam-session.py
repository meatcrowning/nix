"""Host one Steam client and apply controller presence changes between games."""
import fcntl
import os
from pathlib import Path
import subprocess
import sys

import pyudev


def has_controller(context):
    return any(
        dev.properties.get("ID_INPUT_JOYSTICK") == "1"
        and not dev.sys_path.startswith("/sys/devices/virtual/input/")
        for dev in context.list_devices(subsystem="input", sys_name="event*")
    )


def main():
    steam, gamescope, pgrep, *args = sys.argv[1:]
    lock = (Path(os.environ["XDG_RUNTIME_DIR"]) / "steam-gamescope.lock").open("a")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.execv(steam, [steam, *args])

    def running(pattern, flag):
        return subprocess.run([pgrep, "-u", str(os.getuid()), flag, pattern],
                              stdout=subprocess.DEVNULL).returncode == 0

    if running("steam", "-x") or not os.environ.get("DISPLAY"):
        os.execv(steam, [steam, *args])

    context = pyudev.Context()
    present = has_controller(context)
    applied = present
    mode = ["-bigpicture"] if present and "steam://close/bigpicture" not in args else []
    big_picture = bool(mode) or any(arg in ("-bigpicture", "-gamepadui", "-tenfoot",
                                            "steam://open/bigpicture") for arg in args)
    window_flags = ["--fullscreen"] if big_picture else []
    client = subprocess.Popen([gamescope, "-e", *window_flags, "--", steam, *mode, *args])
    while True:
        try:
            return client.wait(timeout=2)
        except subprocess.TimeoutExpired:
            pass
        present = has_controller(context)
        # Act only on a physical presence transition. A manual switch stays
        # in effect until the next transition, including across game exits.
        if present == applied or not running("steam", "-x"):
            continue
        if running(r"/reaper SteamLaunch AppId=", "-f"):
            continue
        uri = "steam://open/bigpicture" if present else "steam://close/bigpicture"
        if subprocess.run([steam, uri]).returncode == 0:
            applied = present


if __name__ == "__main__":
    sys.exit(main())
