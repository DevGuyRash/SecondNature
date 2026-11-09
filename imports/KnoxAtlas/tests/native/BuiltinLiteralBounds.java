import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.LuaClosure;

public final class BuiltinLiteralBounds {
    public static void main(String[] args) throws Exception {
        KahluaTable environment = J2SEPlatform.getInstance().newEnvironment();
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".lua")).sorted(Comparator.naturalOrder()).toList()) {
                LuaClosure chunk = LuaCompiler.loadstring(Files.readString(path), path.toString(), environment);
                if (chunk.prototype.constants.length > 100000 || chunk.prototype.maxStacksize > 200
                    || chunk.prototype.prototypes.length != 0) {
                    throw new IllegalStateException("Generated literal exceeds native compiler safety bounds: " + path.getFileName());
                }
                System.out.println("BOUNDS file=" + path.getFileName() + " constants=" + chunk.prototype.constants.length
                    + " stack=" + chunk.prototype.maxStacksize + " instructions=" + chunk.prototype.code.length);
            }
        }
    }
}
