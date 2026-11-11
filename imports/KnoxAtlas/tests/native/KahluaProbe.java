import java.lang.ref.WeakReference;
import java.lang.reflect.Proxy;
import zombie.ui.UIManager;
import zombie.ui.UIElementInterface;
import zombie.ui.UIElement;
import zombie.input.Mouse;
import zombie.Lua.LuaManager;
import zombie.worldMap.WorldMap;
import zombie.worldMap.WorldMapRenderer;
import se.krka.kahlua.converter.KahluaConverterManager;
import se.krka.kahlua.integration.LuaCaller;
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
    private static UIElement wheelTree(KahluaTable table, List<Runnable> restore) {
        UIElement element = new UIElement(table);
        element.setX(number(table, "x", 0));
        element.setY(number(table, "y", 0));
        element.setWidth(number(table, "width", 0));
        element.setHeight(number(table, "height", 0));
        element.setVisible(!Boolean.FALSE.equals(table.rawget("visible")));
        element.setConsumeMouseEvents(!Boolean.FALSE.equals(table.rawget("wantMouseEvents")));
        for (String method : List.of("isMouseOver", "isReallyVisible")) {
            Object original = table.rawget(method);
            restore.add(() -> table.rawset(method, original));
            table.rawset(method, (JavaFunction) (frame, count) -> frame.push(
                    method.equals("isMouseOver") ? element.isMouseOver() : element.isReallyVisible()));
        }
        Object children = table.rawget("children");
        if (children instanceof KahluaTable list) {
            for (int i = 1; list.rawget(i) instanceof KahluaTable child; i++) {
                element.AddChild(wheelTree(child, restore));
            }
        }
        return element;
    }

    private static double number(KahluaTable table, String key, double fallback) {
        Object value = table.rawget(key);
        return value instanceof Double number ? number : fallback;
    }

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
            environment.rawset("probeSameReference", (JavaFunction) (frame, count) -> {
                if (count != 2) {
                    throw new IllegalArgumentException("probeSameReference requires two values");
                }
                return frame.push(frame.get(0) == frame.get(1));
            });
            environment.rawset("probeFreshString", (JavaFunction) (frame, count) -> {
                if (count != 1 || !(frame.get(0) instanceof String value)) {
                    throw new IllegalArgumentException("probeFreshString requires one String");
                }
                return frame.push(new String(value.toCharArray()));
            });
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
            environment.rawset("dofile", (JavaFunction) (frame, count) -> {
                if (count != 1 || !(frame.get(0) instanceof String filename)) {
                    throw new IllegalArgumentException("dofile requires one test support filename");
                }
                try {
                    Path fixtureRoot = moduleRoot.resolve("../../../../../../../tests/support").toRealPath();
                    Path fixture = fixtureRoot.getParent().getParent().resolve(filename).toRealPath();
                    if (!fixture.startsWith(fixtureRoot) || !Files.isRegularFile(fixture)
                            || !fixture.getFileName().toString().endsWith(".lua")) {
                        throw new IllegalArgumentException("Lua fixture is outside the test support folder");
                    }
                    LuaClosure loaded = LuaCompiler.loadstring(Files.readString(fixture), fixture.toString(), environment);
                    Object[] values = thread.pcall(loaded, new Object[0]);
                    if (values.length == 0 || !Boolean.TRUE.equals(values[0])) {
                        throw new IllegalStateException("Cannot execute test support file " + filename
                                + ": " + Arrays.deepToString(values));
                    }
                    for (int result = 1; result < values.length; result++) frame.push(values[result]);
                    return values.length - 1;
                } catch (java.io.IOException failure) {
                    throw new IllegalArgumentException("Cannot load test support file " + filename, failure);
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
            environment.rawset("nativeKeyDispatch", (JavaFunction) (frame, count) -> {
                KahluaTable root = (KahluaTable) frame.get(0);
                int key = ((Double) frame.get(1)).intValue();
                String phase = count > 2 ? (String) frame.get(2) : "release";
                var saved = new ArrayList<>(UIManager.getUI());
                UIElementInterface element = (UIElementInterface) Proxy.newProxyInstance(
                        UIElementInterface.class.getClassLoader(), new Class<?>[]{UIElementInterface.class},
                        (proxy, method, arguments) -> switch (method.getName()) {
                            case "isVisible" -> !Boolean.FALSE.equals(root.rawget("visible"));
                            case "isWantKeyEvents" -> Boolean.TRUE.equals(root.rawget("wantKeyEvents"));
                            case "onConsumeKeyPress", "onConsumeKeyRepeat", "onConsumeKeyRelease" -> {
                                String callbackName = method.getName().replace("onConsume", "on");
                                Object callback = root.rawget(callbackName);
                                if (callback != null) thread.call(callback, root, (double) key, null);
                                Object consumed = root.rawget("isKeyConsumed");
                                yield consumed != null && Boolean.TRUE.equals(thread.call(consumed, root, (double) key, null));
                            }
                            default -> throw new AssertionError("Unexpected native dispatch call " + method.getName());
                        });
                try {
                    UIManager.getUI().clear();
                    UIManager.getUI().add(element);
                    return frame.push(switch (phase) {
                        case "press" -> UIManager.onKeyPress(key);
                        case "repeat" -> UIManager.onKeyRepeat(key);
                        case "release" -> UIManager.onKeyRelease(key);
                        default -> throw new IllegalArgumentException("Unknown key phase " + phase);
                    });
                } finally {
                    UIManager.getUI().clear();
                    UIManager.getUI().addAll(saved);
                }
            });
            environment.rawset("nativeWheelDispatch", (JavaFunction) (frame, count) -> {
                KahluaTable root = (KahluaTable) frame.get(0);
                int x = ((Double) frame.get(1)).intValue();
                int y = ((Double) frame.get(2)).intValue();
                double delta = (Double) frame.get(3);
                try {
                    var mouseX = Mouse.class.getDeclaredField("x");
                    var mouseY = Mouse.class.getDeclaredField("y");
                    mouseX.setAccessible(true);
                    mouseY.setAccessible(true);
                    int oldX = mouseX.getInt(null), oldY = mouseY.getInt(null);
                    var oldThread = UIManager.defaultthread;
                    var oldCaller = LuaManager.caller;
                    var saved = new ArrayList<>(UIManager.getUI());
                    List<Runnable> restore = new ArrayList<>();
                    try {
                        mouseX.setInt(null, x);
                        mouseY.setInt(null, y);
                        UIManager.defaultthread = thread;
                        LuaManager.caller = new LuaCaller(new KahluaConverterManager());
                        UIElement element = wheelTree(root, restore);
                        UIManager.getUI().clear();
                        UIManager.getUI().add(element);
                        return frame.push((element.isPointOver(x, y) || element.isCapture())
                                && element.onConsumeMouseWheel(delta, x - element.getX(), y - element.getY()));
                    } finally {
                        for (Runnable callback : restore) callback.run();
                        UIManager.getUI().clear();
                        UIManager.getUI().addAll(saved);
                        mouseX.setInt(null, oldX);
                        mouseY.setInt(null, oldY);
                        UIManager.defaultthread = oldThread;
                        LuaManager.caller = oldCaller;
                    }
                } catch (ReflectiveOperationException failure) {
                    throw new IllegalStateException("Cannot set the isolated native wheel pointer", failure);
                }
            });
            environment.rawset("nativeWheelMap", (JavaFunction) (frame, count) -> {
                var renderer = new WorldMapRenderer();
                var world = new WorldMap();
                world.setBoundsInSquares(0, 0, 100000, 100000);
                renderer.setMap(world, 0, 0, 1920, 1080);
                renderer.setMaxZoom(24);
                renderer.setZoom(18);
                renderer.centerOn(1000, 2000);
                renderer.updateView();
                var api = platform.newTable();
                api.rawset("zoomAt", (JavaFunction) (call, size) -> {
                    renderer.zoomAt(((Double) call.get(1)).intValue(), ((Double) call.get(2)).intValue(), -((Double) call.get(3)).intValue());
                    return 0;
                });
                api.rawset("getZoomF", (JavaFunction) (call, size) -> call.push((double) renderer.getZoomF()));
                api.rawset("getCenterWorldX", (JavaFunction) (call, size) -> call.push((double) renderer.getCenterWorldX()));
                api.rawset("getCenterWorldY", (JavaFunction) (call, size) -> call.push((double) renderer.getCenterWorldY()));
                return frame.push(api);
            });
            LuaClosure chunk = LuaCompiler.loadstring(Files.readString(Path.of(name)), name, environment);
            Object[] values = thread.pcall(chunk, new Object[0]);
            System.out.println("RESULT " + Arrays.deepToString(values));
            succeeded &= values.length > 0 && Boolean.TRUE.equals(values[0]);
        }
        if (!succeeded) System.exit(1);
    }
}
