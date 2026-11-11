import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.Arrays;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaThread;
import se.krka.kahlua.vm.LuaClosure;
import zombie.iso.IsoWorld;
import zombie.worldMap.WorldMapVisited;

public final class NativeExplorationVisibility {
    public static void main(String[] args) throws Exception {
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.core.random.RandLua.INSTANCE.init();
        zombie.ZomboidFileSystem.instance.init();
        zombie.Lua.LuaManager.init();
        zombie.Lua.LuaManager.thread.debugOwnerThread = Thread.currentThread();
        var grid = IsoWorld.instance.getMetaGrid();
        grid.minX = grid.minY = 0;
        grid.maxX = 1500;
        grid.maxY = 7;
        var visited = new WorldMapVisited();
        var buffer = WorldMapVisited.class.getDeclaredField("visited");
        buffer.setAccessible(true);
        buffer.set(visited, new byte[WorldMapVisited.getVisitedLength()]);
        var spanMethod = WorldMapVisited.class.getDeclaredMethod("getSpan");
        spanMethod.setAccessible(true);
        var span = WorldMapVisited.class.getDeclaredField("span");
        span.setAccessible(true);
        span.setInt(visited, (int) spanMethod.invoke(null));
        visited.setKnownInSquares(32, 32, 64, 64);
        visited.setKnownInSquares(128, 32, 160, 64);
        if (!visited.isKnown(48, 48) || visited.isKnown(98, 48) || !visited.isKnown(148, 48)) {
            throw new AssertionError("Native known regions did not establish the independent fixture");
        }
        System.out.println("NATIVE_RECTANGLE_ANY=" + visited.isKnown(48, 48, 148, 48));
        Path modules = Path.of(args[0]).toRealPath();
        var platform = J2SEPlatform.getInstance();
        var environment = platform.newEnvironment();
        var thread = new KahluaThread(System.out, platform, environment);
        thread.debugOwnerThread = Thread.currentThread();
        var loaded = new HashMap<String, Object>();
        environment.rawset("require", (JavaFunction) (frame, count) -> {
            String name = (String) frame.get(0);
            if (!loaded.containsKey(name)) {
                Path file = modules.resolve(name + ".lua").normalize();
                if (!file.startsWith(modules)) throw new IllegalArgumentException("Module path escaped root");
                try {
                    Object value = thread.call(LuaCompiler.loadstring(Files.readString(file), name, environment), new Object[0]);
                    loaded.put(name, value == null ? Boolean.TRUE : value);
                } catch (java.io.IOException failure) {
                    throw new IllegalStateException("Cannot read native probe module", failure);
                }
            }
            return frame.push(loaded.get(name));
        });
        environment.rawset("nativeKnown", (JavaFunction) (frame, count) -> {
            if (count != 2 || !(frame.get(0) instanceof Double x) || !(frame.get(1) instanceof Double y)) {
                throw new IllegalArgumentException("Two coordinates are required");
            }
            return frame.push(visited.isKnown((int) Math.floor(x), (int) Math.floor(y)));
        });
        environment.rawset("nativeFillKnown", (JavaFunction) (frame, count) -> {
            try {
                Arrays.fill((byte[]) buffer.get(visited), (byte) 0);
                if (Boolean.TRUE.equals(frame.get(0))) visited.setKnownInSquares(0, 0, 384256, 2048);
                else {
                    visited.setKnownInSquares(32, 32, 64, 64);
                    visited.setKnownInSquares(128, 32, 160, 64);
                }
            } catch (IllegalAccessException failure) {
                throw new IllegalStateException(failure);
            }
            return 0;
        });
        environment.rawset("nativeHideKnownCell", (JavaFunction) (frame, count) -> {
            int x = ((Double) frame.get(0)).intValue() * 32;
            int y = ((Double) frame.get(1)).intValue() * 32;
            visited.clearKnownInSquares(x, y, x + 31, y + 31);
            if (visited.isKnown(x + 16, y + 16)) throw new AssertionError("Native target cell stayed known");
            if (!visited.isKnown(x - 16, y + 16) || !visited.isKnown(x + 48, y + 16)
                || !visited.isKnown(x + 16, y - 16) || !visited.isKnown(x + 16, y + 48)) {
                throw new AssertionError("Native neighboring cells must stay known");
            }
            return 0;
        });
        LuaClosure chunk = LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "independent-exploration-probe", environment);
        Object[] result = thread.pcall(chunk, new Object[0]);
        if (result.length == 0 || !Boolean.TRUE.equals(result[0])) throw new AssertionError(Arrays.deepToString(result));
    }
}
