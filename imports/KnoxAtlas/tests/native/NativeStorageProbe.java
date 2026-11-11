import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import se.krka.kahlua.converter.KahluaConverterManager;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import zombie.Lua.KahluaNumberConverter;
import zombie.Lua.LuaManager;

public final class NativeStorageProbe {
    public static void main(String[] args) throws Exception {
        Path modules = Path.of(args[0]).toAbsolutePath().normalize();
        Path home = Path.of(System.getProperty("user.home")).toRealPath();
        zombie.ZomboidFileSystem.instance.setCacheDir(home.resolve("Zomboid").toString());
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.ZomboidFileSystem.instance.init();
        J2SEPlatform platform = J2SEPlatform.getInstance();
        KahluaTable env = platform.newEnvironment();
        KahluaConverterManager converters = new KahluaConverterManager();
        KahluaNumberConverter.install(converters);
        LuaManager.env = env;
        LuaManager.platform = platform;
        LuaManager.converterManager = converters;
        LuaManager.Exposer exposer = new LuaManager.Exposer(converters, platform, env);
        LuaManager.exposer = exposer;
        KahluaThread thread = new KahluaThread(System.out, platform, env);
        thread.debugOwnerThread = Thread.currentThread();
        LuaManager.thread = thread;
        exposer.exposeAll();
        Path atlas = Path.of(LuaManager.getLuaCacheDir()).resolve("KnoxAtlas").normalize();
        if (!atlas.startsWith(home)) throw new IllegalStateException("Native cache escaped the disposable home");
        Map<String, Object> loaded = new HashMap<>();
        env.rawset("require", (JavaFunction) (frame, count) -> {
            String name = (String) frame.get(0);
            if (!loaded.containsKey(name)) {
                Path path = modules.resolve(name + ".lua").normalize();
                if (!path.startsWith(modules)) throw new IllegalArgumentException("Module outside source root");
                try {
                    Object result = thread.call(LuaCompiler.loadstring(Files.readString(path), name, env), new Object[0]);
                    loaded.put(name, result == null ? Boolean.TRUE : result);
                } catch (java.io.IOException failure) { throw new IllegalStateException(failure); }
            }
            return frame.push(loaded.get(name));
        });
        env.rawset("probeNanos", (JavaFunction) (frame, count) -> frame.push((double) System.nanoTime()));
        env.rawset("probePhysical", (JavaFunction) (frame, count) -> {
            KahluaTable result = platform.newTable();
            long bytes = 0;
            int files = 0;
            try (var paths = Files.walk(atlas)) {
                for (Path path : paths.filter(Files::isRegularFile).toList()) {
                    bytes += Files.size(path);
                    files++;
                }
            } catch (java.io.IOException failure) { throw new IllegalStateException(failure); }
            result.rawset("bytes", (double) bytes);
            result.rawset("files", (double) files);
            return frame.push(result);
        });
        env.rawset("probeWriteLimit", (JavaFunction) (frame, count) -> {
            long limit = ((Double) frame.get(0)).longValue();
            String value = limit < 0 ? "unlimited:unlimited" : limit + ":unlimited";
            try {
                Process process = new ProcessBuilder("prlimit", "--pid", Long.toString(ProcessHandle.current().pid()),
                    "--fsize=" + value).inheritIO().start();
                if (!process.waitFor(5, TimeUnit.SECONDS)) {
                    process.destroyForcibly().waitFor();
                    throw new IllegalStateException("Quota setup timed out");
                }
                if (process.exitValue() != 0) throw new IllegalStateException("Quota setup failed");
            } catch (java.io.IOException failure) { throw new IllegalStateException(failure); }
            catch (InterruptedException failure) {
                Thread.currentThread().interrupt();
                throw new IllegalStateException(failure);
            }
            return 0;
        });
        Object[] values = thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])), args[1], env), new Object[0]);
        System.out.println("RESULT " + Arrays.deepToString(values));
        if (values.length == 0 || !Boolean.TRUE.equals(values[0])) System.exit(1);
    }
}
