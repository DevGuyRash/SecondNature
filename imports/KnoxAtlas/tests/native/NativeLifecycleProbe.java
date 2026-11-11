import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import zombie.Lua.LuaEventManager;
import zombie.Lua.LuaManager;
import zombie.inventory.ItemContainer;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.sprite.IsoSprite;

public final class NativeLifecycleProbe {
    private static IsoObject fixture(IsoGridSquare square) {
        var object = new IsoObject();
        object.setSquare(square);
        var sprite = new IsoSprite();
        sprite.name = "fixtures_same_crate";
        object.setSprite(sprite);
        object.setContainer(new ItemContainer("crate", square, object));
        square.getObjects().add(object);
        return object;
    }

    private static Object ownershipPath(Object root, Object target) {
        var seen = new java.util.IdentityHashMap<Object, Boolean>();
        var queue = new java.util.ArrayDeque<Object[]>();
        queue.add(new Object[] {root, "root"});
        while (!queue.isEmpty()) {
            var next = queue.removeFirst();
            Object value = next[0];
            String path = (String) next[1];
            if (value == target) return path;
            if (value == null || seen.put(value, Boolean.TRUE) != null) continue;
            if (seen.size() > 2000000) throw new IllegalStateException("Ownership diagnostic bound exceeded");
            if (value instanceof se.krka.kahlua.vm.KahluaTable table) {
                var entries = table.iterator();
                while (entries.advance()) {
                    var key = entries.getKey();
                    var item = entries.getValue();
                    String part = key instanceof String text && text.length() < 48 ? text : "entry";
                    if (item instanceof se.krka.kahlua.vm.KahluaTable || item instanceof se.krka.kahlua.vm.LuaClosure || item instanceof se.krka.kahlua.vm.Coroutine)
                        queue.add(new Object[] {item, path + "." + part});
                    if (key instanceof se.krka.kahlua.vm.KahluaTable || key instanceof se.krka.kahlua.vm.LuaClosure || key instanceof se.krka.kahlua.vm.Coroutine)
                        queue.add(new Object[] {key, path + ".key"});
                }
                if (table.getMetatable() != null) queue.add(new Object[] {table.getMetatable(), path + ".metatable"});
            } else if (value instanceof se.krka.kahlua.vm.LuaClosure closure) {
                for (int i = 0; i < closure.upvalues.length; i++)
                    if (closure.upvalues[i] != null) queue.add(new Object[] {closure.upvalues[i].getValue(), path + ".up" + i});
            } else if (value instanceof se.krka.kahlua.vm.Coroutine coroutine) {
                for (int i = 0; i < coroutine.objectStack.length; i++)
                    if (coroutine.objectStack[i] != null) queue.add(new Object[] {coroutine.objectStack[i], path + ".stack" + i});
            }
        }
        return Boolean.FALSE;
    }

    public static void main(String[] args) throws Exception {
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.core.random.RandLua.INSTANCE.init();
        zombie.ZomboidFileSystem.instance.init();
        LuaManager.init();
        LuaManager.thread.debugOwnerThread = Thread.currentThread();
        zombie.SoundManager.instance = new zombie.DummySoundManager();
        zombie.iso.IsoWorld.instance.currentCell = new zombie.iso.IsoCell(300, 300);
        zombie.core.skinnedmodel.population.HairStyles.init();
        zombie.core.skinnedmodel.population.BeardStyles.init();
        LuaManager.env.rawset("nativeOwnershipPath", (JavaFunction) (frame, count) ->
            frame.push(ownershipPath(frame.get(0), frame.get(1))));
        LuaManager.env.rawset("nativeRoadSetup", (JavaFunction) (frame, count) -> {
            try {
                var grid = zombie.iso.IsoWorld.instance.getMetaGrid();
                grid.minX = grid.minY = 0;
                grid.maxX = grid.maxY = 1;
                for (var name : new String[] {"width", "height", "grid"}) {
                    var member = zombie.iso.IsoMetaGrid.class.getDeclaredField(name);
                    member.setAccessible(true);
                    member.set(grid, name.equals("grid") ? new zombie.iso.IsoMetaCell[2][2] : 2);
                }
                grid.registerZone("native lifecycle corridor", "Nav", 100, 200, 0, 100, 10);
                return frame.push(grid);
            } catch (ReflectiveOperationException failure) {
                throw new IllegalArgumentException("Cannot initialize native road fixture", failure);
            }
        });
        LuaManager.env.rawset("nativeRoadMutate", (JavaFunction) (frame, count) -> {
            zombie.iso.IsoWorld.instance.getMetaGrid().getZones().get(0).setName("changed native lifecycle corridor");
            return 0;
        });
        LuaManager.env.rawset("nativeRoadChange", (JavaFunction) (frame, count) -> {
            zombie.iso.IsoWorld.instance.getMetaGrid().registerZone("new lifecycle corridor", "Nav", 100, 210, 0, 100, 10);
            return 0;
        });
        LuaManager.env.rawset("nativeReplacePlayer", (JavaFunction) (frame, count) -> {
            int slot = ((Double) frame.get(0)).intValue();
            int id = ((Double) frame.get(1)).intValue();
            var descriptor = new zombie.characters.SurvivorDesc();
            descriptor.setID(id);
            descriptor.getHumanVisual().setHairColor(zombie.core.ImmutableColor.black);
            descriptor.getHumanVisual().setBeardColor(zombie.core.ImmutableColor.black);
            descriptor.getHumanVisual().setSkinColor(zombie.core.ImmutableColor.white);
            descriptor.getHumanVisual().setSkinTextureName("F_White_01");
            zombie.characters.IsoPlayer player;
            try { player = new zombie.characters.IsoPlayer(zombie.iso.IsoWorld.instance.currentCell, descriptor, 100, 200, 0, false); }
            catch (RuntimeException failure) { failure.printStackTrace(); throw failure; }
            player.playerIndex = slot;
            player.setUsername("native-lifecycle-account-" + slot);
            zombie.characters.IsoPlayer.players[slot] = player;
            if (slot == 0) zombie.characters.IsoPlayer.setInstance(player);
            return frame.push(player);
        });
        LuaManager.env.rawset("nativePlayerAbsent", (JavaFunction) (frame, count) -> {
            int slot = ((Double) frame.get(0)).intValue();
            zombie.characters.IsoPlayer.players[slot] = null;
            if (slot == 0) zombie.characters.IsoPlayer.setInstance(null);
            return 0;
        });
        LuaManager.env.rawset("nativeEvent", (JavaFunction) (frame, count) -> {
            LuaEventManager.triggerEvent((String) frame.get(0), frame.get(1));
            return 0;
        });
        LuaManager.env.rawset("nativeWorldHours", (JavaFunction) (frame, count) -> {
            zombie.GameTime.getInstance().setTimeOfDay(((Double) frame.get(0)).floatValue());
            return 0;
        });
        Path moduleRoot = Path.of(args[0]).toAbsolutePath().normalize();
        Map<String, Object> modules = new HashMap<>();
        LuaManager.env.rawset("require", (JavaFunction) (frame, count) -> {
            String name = (String) frame.get(0);
            if (!modules.containsKey(name)) {
                Path source = moduleRoot.resolve(name + ".lua").normalize();
                if (!source.startsWith(moduleRoot)) throw new IllegalArgumentException("Module outside root");
                try {
                    Object value = LuaManager.thread.call(LuaCompiler.loadstring(Files.readString(source), name, LuaManager.env), new Object[0]);
                    modules.put(name, value == null ? Boolean.TRUE : value);
                } catch (java.io.IOException failure) {
                    throw new IllegalArgumentException("Cannot load module " + name, failure);
                }
            }
            return frame.push(modules.get(name));
        });
        Object[] result = LuaManager.thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "native-lifecycle-consumer", LuaManager.env), new Object[0]);
        System.out.println("RESULT " + Arrays.deepToString(result));
        if (result.length == 0 || !Boolean.TRUE.equals(result[0])) System.exit(1);
    }
}
