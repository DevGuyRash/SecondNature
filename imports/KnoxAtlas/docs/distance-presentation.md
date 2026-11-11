# Horizontal distance presentation

The navigation units preference changes guidance, remaining distance, route-leg rows and details, alternatives, return-leg rows and details, and route-preview comparisons. Tiles remain the default. Metric distances use meters below 1000 and kilometers at or above 1000. Imperial distances use feet below one mile and miles at or above one mile. Small units round to the nearest whole unit. Large units round to one decimal place. Missing, negative, and nonfinite distances remain unavailable.

The conversion is limited to the reviewed native 42.22.2 horizontal world-coordinate contract. The native radio computes Euclidean distance directly from player world X and Y, passes that distance unchanged into device reception, and the stock signal panel displays it with the English label `meters`. The native world-map renderer independently computes its scale as the reciprocal of the projection's meters per pixel. These sources establish one horizontal world tile as the native displayed meter. They do not establish vehicle physics dimensions, fuel units, vertical floor height, or geographic accuracy against real Kentucky.

Atlas accepts provider geometry only after the snapshot contract validates `pz-world-tiles`, active map space, and build/map applicability. The preference does not convert arbitrary external coordinates. It does not change raw coordinates, route costs, stored route distances, query literal units, or controls explicitly labeled in tiles. Other game builds keep tile presentation and explain the unavailable conversion in the setting editor.

Run the native independent proof against a legally installed game with the reviewed JAR. It checks SHA-256 `3c4a7c5f149d784758c6fb5f8fa85f3a21d572e38bc081400e89035f8120d287`, records the stock source hashes and bytecode trace outside the package, and executes native distance and receiver examples.

```sh
python3 tests/native/native-distance.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/native-distance
```

The production distance formatter and UI consumers also run in the portable domain suite and native Kahlua suite. These checks establish values and consumer behavior. Rendered controls, native persistence across client restart, and reconnect remain separate live-game checks.
