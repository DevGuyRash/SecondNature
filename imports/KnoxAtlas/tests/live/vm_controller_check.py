#!/usr/bin/env python3
"""Prove host refusal and owned guest controller behavior without a game."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time
from unittest.mock import patch

import controller
import vm_controller as vm


def host_denial(state):
    if Path("/run/atlas-controller-vm.json").exists():
        raise ValueError("host refusal proof requires the host, not the private guest")
    with patch.object(os, "open", side_effect=AssertionError("host device open attempted")):
        try:
            controller.Pad(state / "must-not-exist", state / "must-not-exist")
        except ValueError as error:
            if "outside the owned private VM kernel" not in str(error):
                raise
        else:
            raise AssertionError("host controller creation was accepted")
    if (state / "must-not-exist").exists():
        raise AssertionError("host refusal created controller state")
    for argv in ([sys.executable, str(Path(controller.__file__).with_name("controller_check.py")),
                  "--state", str(state / "must-not-exist")],
                 [sys.executable, str(Path(controller.__file__)), "serve", "--state", str(state / "must-not-exist")]):
        completed = subprocess.run(argv, capture_output=True, text=True, timeout=10)
        if completed.returncode != 1 or "outside the owned private VM kernel" not in completed.stderr:
            raise AssertionError("controller CLI failed to refuse host use")
        if (state / "must-not-exist").exists():
            raise AssertionError("controller CLI created host state before refusal")
    result = {"host_denied_before_os_open": True, "controller_state_created": False,
              "dummy_and_server_cli_denied": True,
              "host_atlas_input_nodes": vm.host_inputs()}
    vm.save(state / "host-denial.json", result)
    return result


def check(state):
    refusal = host_denial(state)
    before = vm.doctor(state)
    manifest = vm.owned_vm(state)
    if manifest["network"] != "restricted":
        raise ValueError("dummy input requires the restricted guest")
    output_path = state / "dummy-command.json"
    with output_path.open("w") as output:
        process = subprocess.Popen([sys.executable, str(Path(vm.__file__)), "dummy"], stdout=output,
                                   stderr=subprocess.STDOUT, start_new_session=True)
        deadline = time.monotonic() + 180
        samples = 0
        try:
            while process.poll() is None:
                if vm.host_inputs():
                    raise AssertionError("a host Atlas input node appeared during guest input")
                vm.owned_vm(state)
                samples += 1
                if time.monotonic() > deadline:
                    raise TimeoutError("guest dummy proof exceeded 180 seconds")
                time.sleep(0.1)
            if process.returncode:
                raise AssertionError("guest dummy proof failed; inspect dummy-command.json")
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=10)
    command = json.loads(output_path.read_text())
    guest = json.loads(command["stdout"])
    evidence = str(Path(guest["device"]["state"]).parent)
    cleanup = json.loads(vm.guest_run(state, manifest, ["python3", "-c",
        "import pathlib,json,sys; root=pathlib.Path(sys.argv[1]); live=[]\n"
        "for p in pathlib.Path('/proc').iterdir():\n"
        " if not p.name.isdigit(): continue\n"
        " try: args=(p/'cmdline').read_bytes().split(b'\\0')\n"
        " except (FileNotFoundError,ProcessLookupError): continue\n"
        " if str(root/'bin/receiver').encode() in args or b'/mnt/shared/repo/tests/live/controller_check.py' in args: live.append(p.name)\n"
        "print(json.dumps({'atlas_nodes':[p.read_text().strip() for p in pathlib.Path('/sys/class/input').glob('input*/name') if p.read_text().startswith('Atlas isolated pad ')], 'sockets':[str(p) for p in root.rglob('input.sock')], 'helper_pids':live}))",
        evidence]).stdout)
    if cleanup != {"atlas_nodes": [], "sockets": [], "helper_pids": []}:
        raise AssertionError("guest helper cleanup is incomplete")
    after = vm.doctor(state)
    result = {"host_refusal": refusal, "uuid": manifest["uuid"], "guest_cases": len(guest["cases"]),
              "guest_kernel_boot_id": before["guest"]["guest"]["boot_id"],
              "host_kernel_boot_id": before["guest"]["guest"]["host_boot_id"],
              "host_inventory_samples_during_guest_input": samples, "host_atlas_input_nodes": vm.host_inputs(),
              "guest_evidence": evidence,
              "guest_cleanup": cleanup, "guest_kernel_still_owned": after["uuid"] == before["uuid"]}
    vm.save(state / "qualification.json", result)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host-denial", action="store_true")
    args = parser.parse_args()
    try:
        result = host_denial(vm.DEFAULT_STATE) if args.host_denial else check(vm.DEFAULT_STATE)
        print(json.dumps(result, indent=2))
    except (OSError, ValueError, AssertionError, subprocess.SubprocessError) as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
