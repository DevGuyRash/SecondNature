import java.io.BufferedReader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import java.util.HashMap;
import java.util.Map;
import se.krka.kahlua.converter.KahluaConverterManager;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import se.krka.kahlua.vm.LuaClosure;
import zombie.Lua.KahluaNumberConverter;
import zombie.Lua.LuaManager;
import zombie.ZomboidFileSystem;

/** Runs tests/core/data/store_native.lua (or the suite named by the second argument) against the game's own getFileWriter and getFileReader in an isolated cache folder, with the production Store, Work and Log. */
public final class NativeStoreCheck {
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]).toRealPath();
        Path temporary = Files.createTempDirectory("secondnature-native-store-");
        try {
            Path home = Files.createDirectory(temporary.resolve("home"));
            System.setProperty("user.home", home.toString());
            Path cache = temporary.resolve("cache");
            ZomboidFileSystem.instance.setCacheDir(cache.toString());
            J2SEPlatform platform = J2SEPlatform.getInstance();
            KahluaTable environment = platform.newEnvironment();
            KahluaThread thread = new KahluaThread(System.out, platform, environment);
            thread.debugOwnerThread = Thread.currentThread();
            KahluaConverterManager converters = new KahluaConverterManager();
            KahluaNumberConverter.install(converters);
            LuaManager.Exposer exposer = new LuaManager.Exposer(converters, platform, environment);
            exposer.setExposed(BufferedReader.class);
            exposer.setExposed(LuaManager.GlobalObject.LuaFileWriter.class);
            exposer.exposeLikeJava(BufferedReader.class, environment);
            exposer.exposeLikeJava(LuaManager.GlobalObject.LuaFileWriter.class, environment);
            exposer.exposeGlobalClassFunction(environment, LuaManager.GlobalObject.class,
                LuaManager.GlobalObject.class.getMethod("getFileReader", String.class, boolean.class), "getFileReader");
            exposer.exposeGlobalClassFunction(environment, LuaManager.GlobalObject.class,
                LuaManager.GlobalObject.class.getMethod("getFileWriter", String.class, boolean.class, boolean.class), "getFileWriter");
            environment.rawset("getTimestampMs", (JavaFunction) (frame, count) -> frame.push((double) System.currentTimeMillis()));
            environment.rawset("nativeCache", cache.toString());
            Path modules = root.resolve("mods/SecondNature/common/media/lua/client");
            Map<String, Object> loaded = new HashMap<>();
            environment.rawset("require", (JavaFunction) (frame, count) -> {
                String name = (String) frame.get(0);
                if (!loaded.containsKey(name)) {
                    Path file = modules.resolve(name + ".lua").normalize();
                    if (!file.startsWith(modules)) throw new IllegalArgumentException("Module outside runtime");
                    try {
                        LuaClosure closure = LuaCompiler.loadstring(Files.readString(file), name, environment);
                        Object value = thread.call(closure, new Object[0]);
                        loaded.put(name, value == null ? Boolean.TRUE : value);
                    } catch (java.io.IOException failure) {
                        throw new IllegalArgumentException("Cannot read " + name, failure);
                    }
                }
                return frame.push(loaded.get(name));
            });
            // The suite reloads the module for a "restart": clearing package.loaded must clear this cache too.
            KahluaTable packageTable = platform.newTable();
            KahluaTable loadedTable = platform.newTable();
            packageTable.rawset("loaded", loadedTable);
            environment.rawset("package", packageTable);
            environment.rawset("nativeForget", (JavaFunction) (frame, count) -> {
                loaded.remove((String) frame.get(0));
                return 0;
            });
            environment.rawset("nativeBytes", (JavaFunction) (frame, count) -> {
                Path file = cache.resolve("Lua").resolve((String) frame.get(0)).normalize();
                if (!file.startsWith(cache)) throw new IllegalArgumentException("Path outside the cache");
                try {
                    return frame.push(Files.isRegularFile(file) ? (double) Files.size(file) : -1.0);
                } catch (java.io.IOException failure) {
                    throw new IllegalArgumentException(failure);
                }
            });
            // A helper file under tests/, for suites that share one (the former mods' writers).
            environment.rawset("loadTest", (JavaFunction) (frame, count) -> {
                Path file = root.resolve("tests").resolve((String) frame.get(0)).normalize();
                if (!file.startsWith(root.resolve("tests"))) throw new IllegalArgumentException("Path outside tests");
                try {
                    return frame.push(thread.call(LuaCompiler.loadstring(Files.readString(file), file.toString(), environment), new Object[0]));
                } catch (java.io.IOException failure) {
                    throw new IllegalArgumentException("Cannot read " + file, failure);
                }
            });
            String script = args.length > 1 ? args[1] : "core/data/store_native.lua";
            LuaClosure suite = LuaCompiler.loadstring(Files.readString(root.resolve("tests").resolve(script)), script, environment);
            thread.call(suite, new Object[0]);
            System.out.println("NATIVE STORE PASS " + script + ": actual game file API, isolated cache, production Store");
        } finally {
            try (var paths = Files.walk(temporary)) {
                for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.delete(path);
            }
        }
    }
}
