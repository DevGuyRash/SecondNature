import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.KahluaTable;

/**
 * Compiles every Lua file under a folder with the game's own compiler, in the mode the game runs a -debug session in. The
 * game loads every client and shared file whether or not a module is on, so one file the compiler refuses (in debug mode
 * the compiler keeps a line for each active local variable and refuses a function over 200 locals) breaks the whole mod
 * for a player who starts the game with -debug. Prints each failing file with the compiler's message and exits 1 when any
 * fails. Arguments: the folder (the packaged mod, or mods/SecondNature), then any number of `--known=<path under it>`: a file
 * already known to be over the limit, with a reason in verify.py (it is reported, not failed; and when it compiles after all the
 * entry is stale, which fails, so the list cannot outlive the fault).
 */
public final class NativeCompileCheck {
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]).toRealPath();
        List<String> known = new ArrayList<>();
        for (int i = 1; i < args.length; i++) if (args[i].startsWith("--known=")) known.add(args[i].substring("--known=".length()));
        zombie.core.Core.debug = true;
        J2SEPlatform platform = J2SEPlatform.getInstance();
        KahluaTable environment = platform.newEnvironment();
        List<Path> files = new ArrayList<>();
        try (Stream<Path> walk = Files.walk(root)) {
            walk.filter(path -> path.toString().endsWith(".lua")).sorted().forEach(files::add);
        }
        int failed = 0, excused = 0;
        for (Path file : files) {
            String name = root.relativize(file).toString();
            try {
                LuaCompiler.loadstring(Files.readString(file), file.toString(), environment);
                if (known.contains(name)) {
                    failed++;
                    System.out.println("STALE " + name + ": it compiles now, remove it from the known list in tools/verify.py");
                }
            } catch (IOException | RuntimeException failure) {
                if (known.contains(name)) {
                    excused++;
                    System.out.println("KNOWN " + name + ": " + failure);
                } else {
                    failed++;
                    System.out.println("FAIL " + name + ": " + failure);
                }
            }
        }
        System.out.println((failed == 0 ? "COMPILED " : "FAILED ") + (files.size() - failed - excused) + " of " + files.size()
                + " Lua files in debug mode" + (excused > 0 ? " (" + excused + " known over the limit)" : ""));
        if (failed > 0) System.exit(1);
    }
}
