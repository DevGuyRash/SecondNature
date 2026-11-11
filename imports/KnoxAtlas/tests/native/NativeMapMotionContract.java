import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashMap;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaThread;
import zombie.worldMap.WorldMap;
import zombie.worldMap.WorldMapRenderer;

public final class NativeMapMotionContract {
    private static WorldMapRenderer renderer;

    private static float value(Object number) {
        return ((Double) number).floatValue();
    }

    public static void main(String[] args) throws Exception {
        var platform = J2SEPlatform.getInstance();
        var environment = platform.newEnvironment();
        var thread = new KahluaThread(System.out, platform, environment);
        thread.debugOwnerThread = Thread.currentThread();
        Path modules = Path.of(args[0]).toRealPath();
        var loaded = new HashMap<String, Object>();
        environment.rawset("require", (JavaFunction) (frame, count) -> {
            String name = (String) frame.get(0);
            if (!loaded.containsKey(name)) {
                Path path = modules.resolve(name + ".lua").normalize();
                if (!path.startsWith(modules)) throw new IllegalArgumentException("Module escaped root");
                try {
                    loaded.put(name, thread.call(LuaCompiler.loadstring(Files.readString(path), name, environment), new Object[0]));
                } catch (java.io.IOException failure) {
                    throw new IllegalStateException(failure);
                }
            }
            return frame.push(loaded.get(name));
        });
        environment.rawset("resetNativeMap", (JavaFunction) (frame, count) -> {
            renderer = new WorldMapRenderer();
            var world = new WorldMap();
            world.setBoundsInSquares(0, 0, 100000, 100000);
            renderer.setMap(world, 0, 0, 800, 600);
            renderer.setMaxZoom(24);
            renderer.setBoolean("Isometric", Boolean.TRUE.equals(frame.get(0)));
            renderer.setZoom(value(frame.get(1)));
            renderer.centerOn(1000, 1000);
            renderer.updateView();
            var api = platform.newTable();
            api.rawset("centerOn", (JavaFunction) (call, size) -> {renderer.centerOn(value(call.get(1)), value(call.get(2)));return 0;});
            api.rawset("getCenterWorldX", (JavaFunction) (call, size) -> call.push((double) renderer.getCenterWorldX()));
            api.rawset("getCenterWorldY", (JavaFunction) (call, size) -> call.push((double) renderer.getCenterWorldY()));
            api.rawset("getZoomF", (JavaFunction) (call, size) -> call.push((double) renderer.getDisplayZoomF()));
            api.rawset("setZoom", (JavaFunction) (call, size) -> {renderer.setZoom(value(call.get(1)));return 0;});
            api.rawset("uiToWorldX", (JavaFunction) (call, size) -> call.push((double) renderer.uiToWorldX(value(call.get(1)), value(call.get(2)), renderer.getDisplayZoomF(), renderer.getCenterWorldX(), renderer.getCenterWorldY())));
            api.rawset("uiToWorldY", (JavaFunction) (call, size) -> call.push((double) renderer.uiToWorldY(value(call.get(1)), value(call.get(2)), renderer.getDisplayZoomF(), renderer.getCenterWorldX(), renderer.getCenterWorldY())));
            api.rawset("zoomAt", (JavaFunction) (call, size) -> {renderer.zoomAt((int) value(call.get(1)), (int) value(call.get(2)), -(int) value(call.get(3)));return 0;});
            return frame.push(api);
        });
        environment.rawset("nativeTargetZoom", (JavaFunction) (frame, count) -> frame.push((double) renderer.getZoomF()));
        var chunk = LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "native-map-motion-consumer", environment);
        Object[] result = thread.pcall(chunk, new Object[0]);
        if (result.length == 0 || !Boolean.TRUE.equals(result[0])) throw new AssertionError(Arrays.deepToString(result));
    }
}
