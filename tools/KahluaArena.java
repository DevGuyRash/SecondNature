import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import se.krka.kahlua.vm.LuaClosure;

/**
 * Plays Defense's arena (tests/defense/arena/run.lua) in the game's own interpreter, as many workers at once as asked
 * (-Dsn.workers=N, default 4), each an interpreter of its own on a thread of its own. The workers share only
 * {@code claim(name)}: true for the first to ask for a name, so each scenario is played once, by whichever worker is free.
 * Every round is seeded, so which worker plays it changes nothing. Each worker prints its own totals as "ARENA part ..."
 * lines; this adds them up and fails when any part failed its ratchet. Arguments: the repository root, the script.
 */
public final class KahluaArena {
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]).toRealPath();
        String script = args.length > 1 ? args[1] : "defense/arena/run.lua";
        int workers = Math.max(1, Integer.getInteger("sn.workers", 4));
        ConcurrentHashMap<String, Boolean> claimed = new ConcurrentHashMap<>();
        List<ByteArrayOutputStream> outputs = new ArrayList<>();
        List<Throwable> failures = new ArrayList<>();
        List<Thread> threads = new ArrayList<>();
        for (int i = 0; i < workers; i++) {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            outputs.add(bytes);
            Thread worker = new Thread(() -> {
                try {
                    run(root, script, claimed, new PrintStream(bytes, true, StandardCharsets.UTF_8));
                } catch (Throwable failure) {
                    synchronized (failures) { failures.add(failure); }
                }
            }, "kahlua-arena-" + i);
            threads.add(worker);
            worker.start();
        }
        for (Thread worker : threads) worker.join();
        long survived = 0, total = 0, bites = 0, bitten = 0, kills = 0, spawned = 0;
        int failedParts = 0;
        for (ByteArrayOutputStream bytes : outputs) {
            for (String line : bytes.toString(StandardCharsets.UTF_8).split("\n")) {
                if (line.startsWith("ARENA part-failed")) failedParts++;
                if (line.startsWith("ARENA part ")) {
                    survived += field(line, "survived");
                    total += field(line, "total");
                    bites += field(line, "bites");
                    bitten += field(line, "bitten");
                    kills += field(line, "kills");
                    spawned += field(line, "spawned");
                } else if (!line.isBlank()) {
                    System.out.println(line);
                }
            }
        }
        System.out.printf("ARENA score: %d bites in %d of %d rounds, %d of %d zombies killed%n", bites, bitten, total, kills, spawned);
        System.out.printf("ARENA %d/%d survived (%d workers)%n", survived, total, workers);
        if (!failures.isEmpty()) {
            for (Throwable failure : failures) failure.printStackTrace();
            System.exit(1);
        }
        if (failedParts > 0 || total == 0) {
            System.out.println("KAHLUA FAIL " + script + ": " + (total == 0 ? "no scenario was played" : "below the recorded baseline"));
            System.exit(1);
        }
        System.out.println("KAHLUA PASS " + script + "; every scenario at or above its recorded baseline");
    }

    private static long field(String line, String name) {
        int at = line.indexOf(name + "=");
        if (at < 0) return 0;
        int start = at + name.length() + 1, end = start;
        while (end < line.length() && Character.isDigit(line.charAt(end))) end++;
        return Long.parseLong(line.substring(start, end));
    }

    private static void run(Path root, String script, ConcurrentHashMap<String, Boolean> claimed, PrintStream out) {
        Path modules = root.resolve("mods/SecondNature/common/media/lua/client");
        J2SEPlatform platform = J2SEPlatform.getInstance();
        KahluaTable environment = platform.newEnvironment();
        KahluaThread thread = new KahluaThread(out, platform, environment);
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
        environment.rawset("loadTest", (JavaFunction) (frame, count) -> frame.push(
                evaluate(thread, environment, within(root.resolve("tests"), (String) frame.get(0)))));
        environment.rawset("claim", (JavaFunction) (frame, count) ->
                frame.push(claimed.putIfAbsent((String) frame.get(0), Boolean.TRUE) == null));
        environment.rawset("clock", (JavaFunction) (frame, count) -> frame.push(System.nanoTime() / 1e9));
        evaluate(thread, environment, within(root.resolve("tests"), script));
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
