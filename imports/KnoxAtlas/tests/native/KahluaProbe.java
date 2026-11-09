import java.lang.ref.WeakReference;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import se.krka.kahlua.vm.LuaClosure;

public final class KahluaProbe {
    public static void main(String[] args) throws Exception {
        Path moduleRoot = Path.of(args[0]).toAbsolutePath().normalize();
        boolean succeeded = true;
        for (int i = 1; i < args.length; i++) {
            String name = args[i];
            System.out.println("PROBE " + name);
            J2SEPlatform platform = J2SEPlatform.getInstance();
            KahluaTable environment = platform.newEnvironment();
            KahluaThread thread = new KahluaThread(System.out, platform, environment);
            thread.debugOwnerThread = Thread.currentThread();
            environment.rawset("probeNanos", (JavaFunction) (frame, count) ->
                    frame.push((double) System.nanoTime()));
            Map<String, Object> modules = new HashMap<>();
            List<WeakReference<Object>> watched = new ArrayList<>();
            environment.rawset("probeWatch", (JavaFunction) (frame, count) -> {
                if (count != 1 || !(frame.get(0) instanceof KahluaTable)) {
                    throw new IllegalArgumentException("probeWatch requires one Lua table");
                }
                watched.add(new WeakReference<>(frame.get(0)));
                return frame.push((double) watched.size());
            });
            environment.rawset("probeLive", (JavaFunction) (frame, count) -> {
                if (count != 0) {
                    throw new IllegalArgumentException("probeLive takes no arguments");
                }
                for (int attempt = 0; attempt < 12; attempt++) {
                    System.gc();
                    try {
                        Thread.sleep(10);
                    } catch (InterruptedException failure) {
                        Thread.currentThread().interrupt();
                        throw new IllegalStateException("Interrupted while waiting for probe GC", failure);
                    }
                }
                int live = 0;
                for (WeakReference<Object> reference : watched) {
                    if (reference.get() != null) live++;
                }
                return frame.push((double) live);
            });
            environment.rawset("readFixture", (JavaFunction) (frame, count) -> {
                if (count != 1 || !(frame.get(0) instanceof String filename)
                    || !filename.matches("[A-Za-z0-9][A-Za-z0-9_.-]*") || filename.contains("..")) {
                    throw new IllegalArgumentException("readFixture requires one simple fixture filename");
                }
                try {
                    Path fixtureRoot = moduleRoot.getParent().getParent().resolve("knoxatlas").toRealPath();
                    Path fixture = fixtureRoot.resolve(filename).toRealPath();
                    if (!fixture.startsWith(fixtureRoot) || !Files.isRegularFile(fixture)) {
                        throw new IllegalArgumentException("Fixture is outside the approved data folder");
                    }
                    return frame.push(Files.readString(fixture));
                } catch (java.io.IOException failure) {
                    throw new IllegalArgumentException("Cannot load fixture " + filename, failure);
                }
            });
            environment.rawset("require", (JavaFunction) (frame, count) -> {
                String module = (String) frame.get(0);
                if (!modules.containsKey(module)) {
                    Path path = moduleRoot.resolve(module + ".lua").normalize();
                    if (!path.startsWith(moduleRoot)) {
                        throw new IllegalArgumentException("Module is outside the supplied module root");
                    }
                    try {
                        LuaClosure loaded = LuaCompiler.loadstring(Files.readString(path), module, environment);
                        Object value = thread.call(loaded, new Object[0]);
                        modules.put(module, value == null ? Boolean.TRUE : value);
                    } catch (java.io.IOException failure) {
                        throw new IllegalArgumentException("Cannot load module " + module, failure);
                    }
                }
                return frame.push(modules.get(module));
            });
            LuaClosure chunk = LuaCompiler.loadstring(Files.readString(Path.of(name)), name, environment);
            Object[] values = thread.pcall(chunk, new Object[0]);
            System.out.println("RESULT " + Arrays.deepToString(values));
            succeeded &= values.length > 0 && Boolean.TRUE.equals(values[0]);
        }
        if (!succeeded) System.exit(1);
    }
}
