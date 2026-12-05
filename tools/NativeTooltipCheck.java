import java.nio.file.Files;
import java.nio.file.Path;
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
import zombie.ui.ObjectTooltip;

/** Runs tests/core/ui/tooltip_lines_native.lua against the game's own ObjectTooltip.Layout and LayoutItem, as Kahlua exposes them. */
public final class NativeTooltipCheck {
    public static void main(String[] args) throws Exception {
        Path root = Path.of(args[0]).toRealPath();
        J2SEPlatform platform = J2SEPlatform.getInstance();
        KahluaTable environment = platform.newEnvironment();
        KahluaThread thread = new KahluaThread(System.out, platform, environment);
        thread.debugOwnerThread = Thread.currentThread();
        KahluaConverterManager converters = new KahluaConverterManager();
        KahluaNumberConverter.install(converters);
        LuaManager.Exposer exposer = new LuaManager.Exposer(converters, platform, environment);
        exposer.setExposed(ObjectTooltip.Layout.class);
        exposer.setExposed(ObjectTooltip.LayoutItem.class);
        exposer.exposeLikeJava(ObjectTooltip.Layout.class, environment);
        exposer.exposeLikeJava(ObjectTooltip.LayoutItem.class, environment);
        environment.rawset("newLayout", (JavaFunction) (frame, count) -> frame.push(new ObjectTooltip.Layout()));
        environment.rawset("getTimestampMs", (JavaFunction) (frame, count) -> frame.push((double) System.currentTimeMillis()));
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
        LuaClosure suite = LuaCompiler.loadstring(Files.readString(root.resolve("tests/core/ui/tooltip_lines_native.lua")), "tooltip_lines_native", environment);
        thread.call(suite, new Object[0]);
        System.out.println("NATIVE TOOLTIP PASS the game's own layout rows through the card's wrapped setters");
    }
}
