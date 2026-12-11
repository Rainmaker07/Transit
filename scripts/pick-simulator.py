"""Prints the UDID of an available iPhone simulator on the newest installed iOS runtime."""
import json
import subprocess
import sys

data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
candidates = []
for runtime, devices in data["devices"].items():
    if "iOS" not in runtime:
        continue
    version = tuple(int(p) for p in runtime.rsplit("iOS-", 1)[-1].split("-") if p.isdigit())
    for device in devices:
        name = device["name"]
        if name.startswith("iPhone") and "SE" not in name:
            # Prefer the plain "iPhone NN Pro" size for screenshots.
            preference = 2 if name.endswith("Pro") else (1 if "Max" not in name and "Plus" not in name else 0)
            candidates.append((version, preference, name, device["udid"]))
if not candidates:
    sys.exit("no iPhone simulator available")
candidates.sort()
version, _, name, udid = candidates[-1]
print(f"{name} iOS {'.'.join(map(str, version))}", file=sys.stderr)
print(udid)
