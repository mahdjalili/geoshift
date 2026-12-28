#!/usr/bin/env python3
"""The app's single privileged boundary for macOS system location preferences."""
import fcntl
import json
import math
import os
from pathlib import Path
import platform
import plistlib
import signal
import stat
import subprocess
import sys
import time

DOMAINS = ("com.apple.locationd", "com.apple.locationd.notbackedup")
KEYS = ("SimulatedLocationLatitude", "SimulatedLocationLongitude", "SimulatedLocationAccuracy")
STATE = Path("/var/db/mac-location-control")
BACKUP = STATE / "original.plist"
BACKUP_RECORD = {"version": 1, "originallyAbsent": {domain: list(KEYS) for domain in DOMAINS}}


class LocationOperationError(RuntimeError):
    pass


def run(command, missing_message=None, timeout=20):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            text=True, timeout=timeout)
    if result.returncode:
        if result.returncode == 1 and missing_message is not None and result.stderr.strip() == missing_message:
            return None
        raise LocationOperationError(f"{Path(command[0]).name}: {result.stderr.strip()}")
    return result.stdout.strip()


def preference(domain, operation, key, value=None):
    uid = run(["/usr/bin/id", "-u", "_locationd"])
    command = ["/bin/launchctl", "asuser", uid, "/usr/bin/sudo", "-n", "-H", "-u", "_locationd",
               "/usr/bin/defaults", "-currentHost", operation, domain, key]
    if value is not None:
        command += ["-float", str(value)]
    missing = f"Error: Could not find key '{key}' in domain '{domain}'." if operation == "read" else None
    return run(command, missing_message=missing)


def snapshot():
    result = {}
    for domain in DOMAINS:
        result[domain] = {}
        for key in KEYS:
            raw = preference(domain, "read", key)
            value = None if raw is None else float(raw)
            if value is not None and not math.isfinite(value):
                raise LocationOperationError("The existing simulated location configuration is invalid. No settings were changed.")
            result[domain][key] = value
    return result


def restore_snapshot(values):
    for domain in DOMAINS:
        for key in KEYS:
            value = values[domain][key]
            if value is not None:
                preference(domain, "write", key, value)
            elif preference(domain, "read", key) is not None:
                preference(domain, "delete", key)


def refresh_location():
    previous = run(["/usr/bin/pgrep", "-x", "locationd"]).split()
    expected_uid = run(["/usr/bin/id", "-u", "_locationd"])
    for pid in previous:
        if run(["/bin/ps", "-p", pid, "-o", "uid="]) != expected_uid or run(["/bin/ps", "-p", pid, "-o", "comm="]) != "/usr/libexec/locationd":
            raise LocationOperationError("The system location process has an unexpected identity. No restart signal was sent.")
    run(["/usr/bin/killall", "-u", "root", "cfprefsd"])
    time.sleep(2)
    for pid in previous:
        os.kill(int(pid), signal.SIGTERM)
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        current = subprocess.run(["/usr/bin/pgrep", "-x", "locationd"], stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, text=True, timeout=2)
        if current.returncode not in (0, 1):
            raise LocationOperationError("Could not confirm that the system location service restarted.")
        pids = current.stdout.split()
        if pids and not set(previous).intersection(pids):
            run(["/usr/bin/notifyutil", "-p", "com.apple.locationd/Prefs"])
            return
        time.sleep(0.2)
    raise LocationOperationError("The system location service did not come back within ten seconds.")


def read_backup():
    descriptor = os.open(BACKUP, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(descriptor, "rb") as source:
        info = os.fstat(source.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or stat.S_IMODE(info.st_mode) != 0o600 or info.st_size > 8192:
            raise LocationOperationError("The restore file has unexpected permissions or format. The file was kept.")
        record = plistlib.load(source)
    if record != BACKUP_RECORD:
        raise LocationOperationError("The restore file has unexpected contents. The file was kept.")


def save_backup():
    descriptor = os.open(BACKUP, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as output:
        plistlib.dump(BACKUP_RECORD, output)
        output.flush()
        os.fsync(output.fileno())


def main(request):
    if not isinstance(request, dict):
        raise LocationOperationError("Invalid location request format.")
    action = request.get("action")
    if action == "set":
        if set(request) != {"action", "latitude", "longitude"}:
            raise LocationOperationError("Invalid fields for setting the location.")
        for key, bound in (("latitude", 90), ("longitude", 180)):
            value = request[key]
            if type(value) not in (int, float) or not math.isfinite(value) or abs(value) > bound:
                raise LocationOperationError("Latitude or longitude is out of range.")
    elif action != "restore" or set(request) != {"action"}:
        raise LocationOperationError("Invalid location operation.")
    if platform.system() != "Darwin" or os.geteuid() != 0:
        raise LocationOperationError("This operation requires macOS administrator privileges.")
    os.setuid(0)
    STATE.mkdir(mode=0o700, exist_ok=True)
    info = STATE.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != 0 or stat.S_IMODE(info.st_mode) != 0o700:
        raise LocationOperationError("The restore directory has unexpected permissions. No settings were changed.")
    descriptor = os.open(STATE / "lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if action == "restore":
            if not BACKUP.exists():
                return {"success": True, "changed": False, "message": "There is no location session from this app to restore."}
            read_backup()
            original = {domain: {key: None for key in KEYS} for domain in DOMAINS}
            restore_snapshot(original)
            if snapshot() != original:
                raise LocationOperationError("The original configuration was not fully restored. The restore file was kept.")
            refresh_location()
            BACKUP.unlink()
            return {"success": True, "changed": True, "message": "The original system location configuration was restored."}
        before = snapshot()
        if BACKUP.exists():
            read_backup()
        else:
            # A new session supports an unconfigured system. Refuse another
            # simulator's settings instead of taking ownership of its values.
            if any(value is not None for values in before.values() for value in values.values()):
                raise LocationOperationError("Another simulated location configuration already exists. Restore it with the original tool first.")
            save_backup()
        try:
            for domain in DOMAINS:
                for key, value in zip(KEYS, (request["latitude"], request["longitude"], 10.0)):
                    preference(domain, "write", key, value)
            refresh_location()
        except (LocationOperationError, OSError, subprocess.SubprocessError) as error:
            try:
                restore_snapshot(before)
                refresh_location()
            except (LocationOperationError, OSError, subprocess.SubprocessError) as recovery_error:
                raise LocationOperationError(f"Setting the location failed and the rollback did not finish. Click Restore Real Location. {error}; {recovery_error}") from recovery_error
            raise LocationOperationError(f"Setting the location failed. The previous configuration is back in place. {error}") from error
        return {"success": True, "changed": True, "message": "Configuration applied. Waiting for a system location reading to verify it."}


if __name__ == "__main__":
    try:
        if len(sys.argv) != 2:
            raise LocationOperationError("Exactly one location request is required.")
        result = main(json.loads(sys.argv[1]))
    except (LocationOperationError, OSError, subprocess.SubprocessError, ValueError, plistlib.InvalidFileException) as error:
        result = {"success": False, "message": str(error)}
    print(json.dumps(result, ensure_ascii=False), flush=True)
    sys.exit(0 if result["success"] else 1)
