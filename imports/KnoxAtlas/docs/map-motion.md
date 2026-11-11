# Map motion preference

Reduce animation is enabled by default. It makes Atlas cluster clicks complete their zoom immediately. Disabling it retains the native animated cluster zoom. Both paths recenter on the cluster, use the native half-step zoom amount, and preserve the clicked world point as the zoom anchor. The immediate path uses only public map projection, center, and zoom methods and lets the native map clamp the zoom.

Atlas automatic junction zoom and panel changes already complete immediately. The preference does not change heading filtering, which keeps guidance stable. It does not take ownership of ordinary native wheel input. The reviewed game's north/isometric perspective change uses a 175 millisecond quaternion transition. Its public map API has no duration or skip control for that transition, so it remains game-controlled. Atlas does not reset the viewport or access private renderer fields to suppress it.

Run the native consumer proof with the reviewed 42.22.2 installation. It executes the production cluster zoom through the installed Kahlua engine against the actual native map renderer. It checks north and isometric projection, immediate display/target zoom, the normal animated path, world-anchor preservation within native float precision, and the native zoom clamp. The Java adapter is test-only and follows the public `UIWorldMapV1` method semantics. The proof does not launch or render a game client.

```sh
python3 tests/native/native-map-motion.py --game /path/to/ProjectZomboid/projectzomboid --evidence /path/outside/repository/native-map-motion
```

The settings acceptance suite separately exercises the actual attached map's cluster-click handler with both preference values. Rendered input, saved preferences across restart and reconnect, and native map coexistence remain live-game checks.
