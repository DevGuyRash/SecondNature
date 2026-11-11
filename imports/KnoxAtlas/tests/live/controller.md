# Isolated native controller checks

These test helpers drive the stock Linux x86_64 GLFW controller backend inside the [private QEMU fixture](vm_controller.md). They refuse controller creation outside that guest. The guard validates its protected root-owned marker, current kernel boot ID, host boot ID, QEMU UUID, and purpose. QEMU supplies the separate input kernel. They do not change the game JAR, classpath, mod logic, or Joypad state. They install no host rules and request no host elevation. Virtual controller verification does not establish physical controller compatibility.

`EVIOCGRAB` controls event delivery but leaves current axis and button state visible through other evdev descriptors. The capture and zero-event monitor below establish event admission within the owned guest. They do not establish isolation from other processes in the same kernel. The fixture therefore owns every guest process and creates no host controller.

`controller_capture.c` intercepts native `open` calls only to capture the exact device identified by its device number, random name, and random physical identifier. It calls `EVIOCGRAB` before returning the descriptor to the game. The successful call precedes a nonce-authenticated Unix socket handoff of that descriptor. Kernel peer credentials and the owned process record establish which process sent the descriptor. The helper also verifies the process start time, executable, working directory, cache argument, native main class, loaded capture library, and pinned game JAR. The exact device's explicit ungrab and revoke ioctls return `EPERM`. Other ioctls preserve their native arguments.

The owner and a separate guardian retain duplicate references to the same grabbed open-file description. The guardian never reads controller events. It retains the grab until the kernel reports device removal, even when the owner dies during asynchronous uinput teardown. The owner retains its reference if the guardian dies. Before each write the owner checks receiver identity, guardian liveness, and the independent monitor. These checks cover each process loss separately. Simultaneous forced termination of every holder is outside the demonstrated boundary.

The device declares ten controller buttons and eight absolute axes. It has no keyboard, mouse, Guide, or Meta capabilities. Every axis starts neutral. Its native mapping omits the Guide button and lives only in the disposable client's `joypads/gamecontrollerdb.txt`. The helper refuses to replace an existing mapping and removes its exact mapping during normal shutdown. The independent monitor opens only this helper's virtual device and records every event it can read. A safe run records readiness and removal with zero input events.

The game JAR's SHA-256 is `3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287`. Its embedded GLFW native commit is [`9352d8fe93cd443be18157abe81f16500549aec0`](https://github.com/glfw/glfw/blob/9352d8fe93cd443be18157abe81f16500549aec0/src/linux_joystick.c). That backend opens `/dev/input/event*`, reads evdev events, and uses ordinary controller mappings. The [kernel uinput documentation](https://docs.kernel.org/input/uinput.html) describes device creation and emission. The [kernel evdev implementation](https://github.com/torvalds/linux/blob/master/drivers/input/evdev.c) describes grab ownership and event delivery.

## Run the dummy receiver proof

Use a fresh evidence directory inside the private guest. This command builds the complete helper before its checks. It starts no game, display, Steam client, or server. Run it through `vm_controller.py dummy`, or run the following command inside the validated guest.

```sh
python3 /mnt/shared/repo/tests/live/controller_check.py --state /mnt/shared/manual-dummy
```

`result.json` records exact kernel button, stick, and directional-pad packets observed by the owned dummy receiver. It records rejection before capture, rejection of a wrong receiver identity, prohibited keyboard events, axis bounds, explicit ungrab and revoke attempts, receiver descriptor closure, receiver loss, guardian loss, owner `SIGTERM`, and owner `SIGKILL`. The owner-loss cases hold a button after the native receiver has closed its descriptor. An additional reader must see only device removal. All processes and devices created by a passing check exit before the command returns.

## Prepare the owned game client

Run the dummy proof and review its result before preparing game input. Use the game owner's stopped disposable client state and the pinned native runtime. Keep the binaries outside the fresh controller state.

```sh
python3 /mnt/shared/repo/tests/live/controller.py build --state /mnt/shared/controller-build
python3 /mnt/shared/repo/tests/live/controller.py serve \
    --state /mnt/shared/controller \
    --binaries /mnt/shared/controller-build/bin \
    --game-state /mnt/shared/game \
    --runtime /mnt/runtime
```

The server prints its initial manifest and saves `pad.json`. The game owner passes exactly that manifest's `environment` to the owned native Java process at launch. `tools/probe.py` strips `LD_PRELOAD`, so an ordinary driver launch does not activate capture. The game owner's launcher must explicitly validate and pass this test library, while preserving its existing process, cache, and display ownership checks. Do not export the preload into the desktop, Steam, an unowned process, or a general shell session.

Wait for `status` to show the exact receiver PID and start time. A missing receiver means that no controller command can emit. The live game owner retains control of which native UI receives input and when.

```sh
python3 /mnt/shared/repo/tests/live/controller.py status --state /mnt/shared/controller
python3 /mnt/shared/repo/tests/live/controller.py tap --state /mnt/shared/controller --name a --hold-ms 100
python3 /mnt/shared/repo/tests/live/controller.py axis --state /mnt/shared/controller --name dy --value -1
python3 /mnt/shared/repo/tests/live/controller.py neutral --state /mnt/shared/controller
python3 /mnt/shared/repo/tests/live/controller.py stop --state /mnt/shared/controller
```

Axis names are `lx`, `ly`, `rx`, `ry`, `lt`, `rt`, `dx`, and `dy`. The stick range is -32768 through 32767, the trigger range is 0 through 255, and the directional-pad range is -1 through 1. Button names are `a`, `b`, `x`, `y`, `lb`, `rb`, `back`, `start`, `ls`, and `rs`. `tap` bounds its requested hold to 20 through 1000 milliseconds. Ownership checks run before each event. `actions.jsonl` records emitted controller events, and `monitor.jsonl` records the outside-reader result.

After stopping, verify `closed.json`, the removed device node, the absent socket, and the exit of the owner, guardian, and monitor. A forced owner kill can leave its stale socket and exact disposable-cache mapping. Remove those artifacts only after proving the recorded owner is dead and its nonce-identified virtual device is gone. Helpers, libraries, local logs, and controller mappings remain outside the Workshop package.
