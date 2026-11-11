# Native guidance cues

Guidance sound is off by default. When enabled, an active, unpaused trip requests the game's `UISelectListItem` cue once for each left turn, right turn, U-turn, or arrival within 80 tiles. The stock scrolling list uses this same cue. Its native sound declaration selects `UI/Click`. It is a short UI cue, not spoken directions, and follows the game's UI sound controls.

The native API returns a nonzero sound-instance handle when an instance starts. It returns zero when UI sound is muted or no playable clip exists. Atlas consumes a maneuver cue only after a nonzero handle. A zero result remains eligible for another attempt after the two-second throttle. The throttle also prevents repeated native calls on every frame while muted. A native exception stops further attempts for that installed Atlas UI. Text guidance remains available.

Run the native return-value proof against the reviewed 42.22.2 JAR. It checks the stock cue and widget sources and executes the native muted and clipless paths. It does not initialize an emitter, capture host audio, or claim audible output.

```sh
python3 tests/native/native-ui-sound.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/native-ui-sound
```

The portable and native Kahlua UI scenarios exercise opt-in, pause, mute, per-maneuver deduplication, throttled retries after zero, and native exceptions. An audio-disabled game run does not prove that the API is absent. Audible output requires a separate isolated audio capture or listening check.
