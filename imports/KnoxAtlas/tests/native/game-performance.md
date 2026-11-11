# Measure the native game loop

Use this QA observer only in an owned disposable Linux 42.22.2 client. It is outside the Workshop package and adds no player dependency. The launcher remains `tools/probe.py` or the already reviewed owned GPU helper. The observer does not launch a client, attach to a running JVM, edit game files, register a mod, or read world contents.

Build and calibrate with a fresh evidence directory. Supply the reviewed runtime containing the pinned game JAR and its stock Java 25 runtime. Compilation requires JDK 25 or later.

```sh
python3 tests/native/game-performance.py build --runtime /path/to/runtime --output ~/.local/state/app-verification/KnoxAtlas/performance-build
```

The command verifies a transformed in-memory copy of the exact `GameWindow` class. Five synthetic runs exercise empty clock windows, sleeping, busy CPU work, exceptions, cancellation through interrupted sleep, allocation, GC, capacity, deadline, and bounded output. These runs calibrate the observer. They do not qualify game performance. `build.json` retains input hashes, raw calibration outputs, CPU count, and load average.

After the previous owner has normally quit its client, create independent baseline and Atlas caches from the same inactive disposable save. Use no active mods in the baseline and only KnoxAtlas in the Atlas client. Keep normal game options, native world, camera, cap, workload actions, and runtime identical. Confirm actual active mod selection in the live client because `mods/default.txt` alone does not prove the save's selected mods. Never copy or modify a live save.

Prepare one fresh run directory. A workload JSON file records the independent world hash, action sequence, display mode, workload cap, expected work counts, and source or package identity. Use the same workload descriptor for each matched run and retain actual action logs separately.

```sh
python3 tests/native/game-performance.py prepare --runtime /path/to/runtime --cache ~/.local/state/app-verification/KnoxAtlas/atlas-run/client --build ~/.local/state/app-verification/KnoxAtlas/performance-build/build.json --output ~/.local/state/app-verification/KnoxAtlas/performance-atlas-01 --subject atlas --workload /path/to/workload.json
```

Insert the returned `javaArgument` before the existing native client's main class in its reviewed launch argument list. Use the same observer JAR and bounds in the baseline. Do not add any other Java agent or observer mod. The startup guard requires the exact runtime executable, working directory, reviewed game JAR, main class, agent hash, agent argument, and disposable cache. It refuses reused capture files. Leave the user's game untouched.

After the existing launch doctor confirms the owned client PID, collect process resources through that PID. The monitor reads `/proc` once per second and writes its bounded result only when it ends. Record the same observer and monitor setup on each side.

```sh
python3 tests/native/game-performance.py monitor --runtime /path/to/runtime --cache ~/.local/state/app-verification/KnoxAtlas/atlas-run/client --pid 12345 --seconds 600 --output ~/.local/state/app-verification/KnoxAtlas/performance-atlas-01/resources.json
```

Drive the declared ordinary native workload. Record UTC timestamps and completed or failed work in the action log. Quit normally before the owned GPU helper's deadline. Wait for its exact client, display, authority, and socket cleanup. The JVM shutdown hook writes `capture/frames.csv`, then the completion marker `capture/summary.json`. A killed or incomplete capture is unavailable evidence. The observer retains at most 120,000 frames by default and checks its 1,800-second deadline at each frame boundary. Bounds can be lowered or increased to at most 180,000 frames and 3,600 seconds. Reaching a bound stops capture and does not stop the game.

Choose the active workload window from its recorded actions. `--after` and `--before` are seconds since the observer origin in `summary.json`. Its `originEpochMillis` maps the origin approximately to the action log's UTC clock. Keep menus, loading, and unrelated actions outside a steady-state window. Retain cold startup separately when that is the claim.

```sh
python3 tests/native/game-performance.py summarize --run ~/.local/state/app-verification/KnoxAtlas/performance-atlas-01/run.json --after 240 --before 360 --output ~/.local/state/app-verification/KnoxAtlas/performance-atlas-01/idle.json
```

Interleave at least five independent runs per side. In a JSON array, pair each baseline summary path with its Atlas summary path using the keys `baseline` and `atlas`. Compare only equivalent completed work. Preserve the action logs, errors, source stability, hardware details, and background-load evidence with the results.

```sh
python3 tests/native/game-performance.py compare --pairs /path/to/pairs.json --output ~/.local/state/app-verification/KnoxAtlas/performance-comparison.json
```

The completion marker binds each capture to its prepared run ID, subject, agent, exact configuration, declared workload, cache, and frame-data hash. Summarization rejects mismatched captures and finite windows not covered by the captured frames. The report retains actual captured bounds and excludes frames crossing the selected window's end. Comparison requires distinct captures, chronological pairs, matching workload descriptors, and equal window durations. Retain action logs to establish actual interleaving and completed work.

The report gives the median and range of each pair's CPU quantile difference. A difference of quantiles does not identify the CPU time of each Atlas hook. A causal performance claim also needs equivalent workload evidence, a separate profile identifying the limiter, and a difference larger than observed variation. PRD section 15 keeps its original targets. This tool does not lower them or automatically declare that they pass.

`GameWindow.frameStep` includes game-loop work and native render submission. `wall_ns` measures its wall duration. `interval_ns` measures start-to-start game-loop intervals and includes time outside the method. `cpu_ns` measures platform-thread CPU with already enabled `ThreadMXBean` accounting. CPU clock precision does not establish nanosecond accuracy. `allocated_bytes` is the JVM's approximate allocation count for that platform thread. Other native and Java threads remain outside those two per-loop measurements. The first interval is unavailable. The raw CSV preserves nanoseconds and bytes. The summary reports p50, p95, p99, and p99.9 with its exact sample count.

The observer uses synchronized primitive buffers and performs no per-frame file I/O or IPC. The empty-window calibration records bracket CPU cost and an upper bound for the whole reflective synthetic call separately. Actual-game calibration and matched overhead remain required. `escaped_exception` counts exceptions escaping `frameStep`; the native method catches other exceptions internally. Keep the game logs and independent failed-work counts. Metadata records cumulative GC counts and time plus heap use at shutdown. The process monitor reports the kernel's process-lifetime RSS high-water mark. These values do not establish Atlas-only retained memory, queue depth, cancellation latency, worst indivisible Atlas job, GPU presentation timing, GPU memory, cache disk footprint, long-session growth, or full PRD acceptance. Keep those missing metrics explicit and measure them through separate bounded experiments.

The CPU and allocation APIs are documented by [Java 25 ThreadMXBean](https://docs.oracle.com/en/java/javase/25/docs/api/java.management/java/lang/management/ThreadMXBean.html) and [the JDK management extension](https://docs.oracle.com/en/java/javase/25/docs/api/jdk.management/com/sun/management/ThreadMXBean.html). The transformation uses the standard [Java 25 Class-File API](https://docs.oracle.com/en/java/javase/25/docs/api/java.base/java/lang/classfile/package-summary.html).
