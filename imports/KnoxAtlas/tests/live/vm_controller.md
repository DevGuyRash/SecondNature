# Run controller checks in a private Linux kernel

`vm_controller.py` creates a disposable QEMU guest for the native controller verification described in [controller.md](controller.md). The guest owns a separate kernel, including its evdev device state. Host processes cannot open the guest's controller through the host's `/dev/input`. A container, private X display, and `EVIOCGRAB` do not establish that boundary. The independent audit reproduced nonneutral axis and button state through an outside descriptor despite the grab.

The fixture requires writable `/dev/kvm`, QEMU, `qemu-img`, `genisoimage`, OpenSSH, GnuPG, and 16 GiB of disposable disk capacity. It requests no host elevation and changes no host configuration. It downloads Ubuntu Minimal 24.04 from Canonical, checks its signed SHA-256 file against Canonical's documented image signer, and verifies the pinned image digest. The [Canonical verification procedure](https://ubuntu.com/docs/public-images/public-images-how-to/verify-image-checksum/) identifies that signing fingerprint.

The fixture lives at `~/.local/state/app-verification/KnoxAtlas/prd-completion/controller-vm`. It shares only the approved 42.22.2 runtime as read-only and its own `shared` directory as writable. The latter contains a clone of the stopped disposable `native-game/facts/client` cache and copied verification scripts. It reads no personal SSH keys and creates an ephemeral SSH principal for this guest. It installs Xvfb, Mesa, native X11 dependencies, and a compiler inside the guest. Its disposable OS overlay uses QEMU's `cache=unsafe`, so a host crash can invalidate that overlay. The separate writable evidence share does not use this disk cache. The normal Workshop package remains pure Lua.

## Prepare and start the fixture

Run these commands from the repository root. The first command requires an empty fixture directory. The provisioning start permits outbound connections for Ubuntu package downloads and stops its VM when provisioning finishes. The ordinary start restricts guest networking, with SSH exposed only through a random host loopback port.

```sh
python3 tests/live/vm_controller.py prepare
python3 tests/live/vm_controller.py start --provision
python3 tests/live/vm_controller.py start
python3 tests/live/vm_controller.py doctor
```

`doctor.json` records the exact QEMU PID, start ticks, executable, argument vector, UUID, localhost SSH, VNC, and QMP ports. It verifies the root-owned guest marker against the guest's current boot ID, the host boot ID, the DMI QEMU UUID, and the purpose string. It checks both 9p mounts and the absence of Atlas controller nodes on the host. Host input discovery reads sysfs names only. It never opens a host input device. The marker adds an accidental-use guard. QEMU's separate kernel provides the isolation.

## Check the native dummy receiver

Complete `doctor` before controller emission. This command builds both C helpers inside the guest, then exercises the real guest uinput and evdev interfaces through the owned dummy receiver. It includes held-button receiver, guardian, and owner signal-loss cleanup. It starts no game.

```sh
python3 tests/live/vm_controller.py dummy
python3 tests/live/vm_controller.py doctor
```

Each run creates a fresh `shared/dummy/<nonce>/result.json` proof. The command returns only after its helper processes and virtual devices have exited. The independent monitor proves event delivery within the guest. It does not claim to hide state from other guest processes. Every process in this disposable guest belongs to the fixture. `python3 tests/live/vm_controller_check.py` also checks host refusal, samples host Atlas device names during the dummy run, and verifies guest process, socket, and device cleanup. It records `qualification.json` outside the repository.

## Hand the guest to the game owner

The native game QA owner must authorize and own the actual game launch. First synchronize scripts after any verification-helper change.

```sh
python3 tests/live/vm_controller.py sync
python3 tests/live/vm_controller.py exec -- /mnt/runtime/jre64/bin/java -version
python3 tests/live/vm_controller.py exec -- python3 /mnt/shared/repo/tests/live/controller.py build --state /mnt/shared/controller-build
```

The disposable native game state is `/mnt/shared/game`, and its native runtime is `/mnt/runtime`. The QA owner starts Xvfb, then starts the controller server before its exact native Java client. The controller server's nonce-specific `environment` must be passed only to that client. Its `probe.json` must record the client's PID and start ticks before native controller registration. [controller.md](controller.md) describes the exact receiver checks and mapping.

`exec` runs an argument vector over the fixture's generated SSH identity. Use it for bounded guest commands. It first runs `doctor`. It accepts commands only after the provisioning guest has stopped and the restricted guest has started. It does not launch the game automatically.

The `input` command forwards the documented controller CLI to the guest after the same ownership checks. For example, after the game owner has validated capture and selected the intended native UI, these commands tap A and release all controls.

```sh
python3 tests/live/vm_controller.py input -- status --state /mnt/shared/controller
python3 tests/live/vm_controller.py input -- tap --state /mnt/shared/controller --name a --hold-ms 100
python3 tests/live/vm_controller.py input -- neutral --state /mnt/shared/controller
```

Use screenshots and native observations from the guest to qualify controller behavior. Do not interpret VM frame rates as game performance measurements. QEMU's VNC endpoint displays its virtual graphics console. A game running on Xvfb needs a guest-local X11 capture or a separately owned x11vnc endpoint forwarded through the generated SSH connection.

## Stop and inspect cleanup

Ask the game owner to quit the native client and stop its controller and display first. Then stop the exact QEMU process through its UUID-checked QMP connection.

```sh
python3 tests/live/vm_controller.py stop
```

`stopped.json` records that QEMU exited and no host Atlas input node exists. The command removes its PID file and live VM record. The image, disk overlay, generated SSH key, copied cache, and evidence remain in the named fixture directory so that the qualification owner can review or resume its unfinished work. Remove that directory only after `stop` succeeds and its evidence has been retained where needed.
