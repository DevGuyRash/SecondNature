import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import se.krka.kahlua.vm.LuaClosure;

public final class KahluaCheck {
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]).toRealPath();
        Path modules = root.resolve("mods/SecondNature/common/media/lua/client");
        Path references = args.length > 1 && !args[1].equals("-") ? Path.of(args[1]).toRealPath() : null;
        String script = args.length > 2 ? args[2] : "autopilot/contracts.lua";
        J2SEPlatform platform = J2SEPlatform.getInstance();
        KahluaTable environment = platform.newEnvironment();
        KahluaThread thread = new KahluaThread(System.out, platform, environment);
        thread.debugOwnerThread = Thread.currentThread();
        KahluaTable packageTable = platform.newTable();
        KahluaTable loaded = platform.newTable();
        KahluaTable preload = platform.newTable();
        packageTable.rawset("path", "");
        packageTable.rawset("loaded", loaded);
        packageTable.rawset("preload", preload);
        environment.rawset("package", packageTable);
        environment.rawset("require", (JavaFunction) (frame, count) -> {
            String name = (String) frame.get(0);
            if (loaded.rawget(name) == null || Boolean.FALSE.equals(loaded.rawget(name))) {
                Object value;
                if (preload.rawget(name) != null) {
                    value = thread.call(preload.rawget(name), new Object[0]);
                } else {
                    value = evaluate(thread, environment, within(modules, name + ".lua"));
                }
                loaded.rawset(name, value == null ? Boolean.TRUE : value);
            }
            return frame.push(loaded.rawget(name));
        });
        environment.rawset("loadSharedLua", (JavaFunction) (frame, count) -> frame.push(
                evaluate(thread, environment, within(root.resolve("mods/SecondNature/common/media/lua/shared"), (String) frame.get(0)))));
        environment.rawset("loadTest", (JavaFunction) (frame, count) -> frame.push(
                evaluate(thread, environment, within(root.resolve("tests"), (String) frame.get(0)))));
        if (references != null) {
            environment.rawset("readReference", (JavaFunction) (frame, count) -> {
                try {
                    return frame.push(Files.readString(within(references, (String) frame.get(0))));
                } catch (IOException failure) {
                    throw new IllegalArgumentException("Cannot read installed reference", failure);
                }
            });
            environment.rawset("loadUpstream", (JavaFunction) (frame, count) -> frame.push(
                    evaluate(thread, environment, within(references.resolve("lua"), (String) frame.get(0)))));
        }
        // Some integration tests need both the third-party Lifestyle scripts and the stock game action.
        if (args.length > 3) {
            Path stock = Path.of(args[3]).toRealPath().resolve("lua");
            environment.rawset("loadStockLua", (JavaFunction) (frame, count) -> frame.push(
                    evaluate(thread, environment, within(stock, (String) frame.get(0)))));
        }
        // Timing for the suites that measure (the Defense weapon and arena suites): a monotonic clock in seconds, and the
        // interpreter thread's CPU seconds where the JVM offers them.
        environment.rawset("clock", (JavaFunction) (frame, count) -> frame.push(System.nanoTime() / 1e9));
        java.lang.management.ThreadMXBean cpu = java.lang.management.ManagementFactory.getThreadMXBean();
        if (cpu.isCurrentThreadCpuTimeSupported() && cpu.isThreadCpuTimeEnabled()) {
            environment.rawset("cpuClock", (JavaFunction) (frame, count) -> frame.push(cpu.getCurrentThreadCpuTime() / 1e9));
        }
        if (script.equals("autopilot/ui.lua")) {
            environment.rawset("nativeKeyRecord", (JavaFunction) (frame, count) -> frame.push(
                    new zombie.core.Core.KeyBinding((String) frame.get(0), ((Number) frame.get(1)).intValue(),
                            0, false, false, false)));
        }
        evaluate(thread, environment, within(root.resolve("tests"), script));
        System.out.println("KAHLUA PASS " + script + "; installed interpreter with explicit game-boundary doubles");
    }

    private static Path within(Path base, String name) {
        Path path = base.resolve(name).normalize();
        if (!path.startsWith(base)) throw new IllegalArgumentException("Path outside allowed source tree");
        return path;
    }

    private static Object evaluate(KahluaThread thread, KahluaTable environment, Path file) {
        try {
            LuaClosure closure = LuaCompiler.loadstring(Files.readString(file), file.toString(), environment);
            return thread.call(closure, new Object[0]);
        } catch (IOException failure) {
            throw new IllegalArgumentException("Cannot load " + file, failure);
        }
    }
}
