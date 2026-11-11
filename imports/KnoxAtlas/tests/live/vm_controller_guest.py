#!/usr/bin/env python3

import json
import os
from pathlib import Path
import stat
import subprocess
import uuid

PURPOSE = "KnoxAtlas private controller verification"
MARKER = Path("/run/atlas-controller-vm.json")


def private_guest():
    try:
        metadata = MARKER.lstat()
        if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != 0 or metadata.st_mode & 0o022:
            raise ValueError("private guest marker is not a protected root-owned file")
        marker = json.loads(MARKER.read_text())
        boot = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
        machine = Path("/sys/class/dmi/id/product_uuid").read_text().strip().lower()
        if marker["purpose"] != PURPOSE or str(uuid.UUID(marker["uuid"])) != machine:
            raise ValueError("private guest purpose or QEMU UUID differs")
        if marker["boot_id"] != boot or marker["host_boot_id"] == boot:
            raise ValueError("controller requires a separate, current guest kernel")
        if subprocess.run(["systemd-detect-virt", "--vm"], capture_output=True, text=True,
                          timeout=5, check=True).stdout.strip() not in ("kvm", "qemu"):
            raise ValueError("controller requires its purpose-built QEMU guest")
        return marker
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        raise ValueError("controller input is refused outside the owned private VM kernel") from error


def describe():
    marker = private_guest()
    mounts = subprocess.run(["findmnt", "--json", "-o", "TARGET,SOURCE,FSTYPE,OPTIONS"],
                            capture_output=True, text=True, timeout=10, check=True)
    return {"guest": marker, "kernel": os.uname().release, "mounts": json.loads(mounts.stdout),
            "uinput_available": os.access("/dev/uinput", os.R_OK | os.W_OK)}


if __name__ == "__main__":
    print(json.dumps(describe(), indent=2))
