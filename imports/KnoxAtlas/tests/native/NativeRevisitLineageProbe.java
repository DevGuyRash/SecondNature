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
import zombie.iso.IsoCell;
import zombie.iso.IsoChunk;
import zombie.iso.IsoChunkMap;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.sprite.IsoSprite;

public final class NativeRevisitLineageProbe {
    private static IsoGridSquare loadedSquare(IsoCell cell, int x, int y) {
        int chunkSize = IsoChunkMap.CHUNK_SIZE_IN_SQUARES;
        int chunkX = Math.floorDiv(x, chunkSize);
        int chunkY = Math.floorDiv(y, chunkSize);
        var chunk = cell.getChunk(chunkX, chunkY);
        if (chunk == null) {
            chunk = new IsoChunk(cell);
            chunk.wx = chunkX;
            chunk.wy = chunkY;
            var chunkMap = cell.getChunkMap(0);
            chunk.refs.add(chunkMap);
            if (!chunkMap.setChunkDirect(chunk, false)) throw new IllegalStateException("Cannot register native fixture chunk");
        }
        var square = new IsoGridSquare(cell, null, x, y, 0);
        chunk.setSquare(Math.floorMod(x, chunkSize), Math.floorMod(y, chunkSize), 0, square);
        return square;
    }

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

    public static void main(String[] args) throws Exception {
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.core.random.RandLua.INSTANCE.init();
        zombie.ZomboidFileSystem.instance.init();
        LuaManager.init();
        LuaManager.thread.debugOwnerThread = Thread.currentThread();
        zombie.SoundManager.instance = new zombie.DummySoundManager();
        var cell = new IsoCell(300, 300);
        var chunkMap = cell.getChunkMap(0);
        chunkMap.worldX = 100 / IsoChunkMap.CHUNK_SIZE_IN_SQUARES;
        chunkMap.worldY = 200 / IsoChunkMap.CHUNK_SIZE_IN_SQUARES;
        var square = loadedSquare(cell, 100, 200);
        zombie.core.skinnedmodel.population.HairStyles.init();
        zombie.core.skinnedmodel.population.BeardStyles.init();
        var descriptor = new zombie.characters.SurvivorDesc();
        descriptor.getHumanVisual().setHairColor(zombie.core.ImmutableColor.black);
        descriptor.getHumanVisual().setBeardColor(zombie.core.ImmutableColor.black);
        descriptor.getHumanVisual().setSkinColor(zombie.core.ImmutableColor.white);
        descriptor.getHumanVisual().setSkinTextureName("F_White_01");
        var player = new zombie.characters.IsoPlayer(cell, descriptor, 100, 200, 0, false);
        player.playerIndex = 0;
        zombie.characters.IsoPlayer.players[0] = player;
        zombie.characters.IsoPlayer.setInstance(player);
        var building = new zombie.iso.areas.IsoBuilding();
        building.def = new zombie.iso.BuildingDef();
        building.def.id = 1;
        building.def.x = 98; building.def.y = 198; building.def.x2 = 150; building.def.y2 = 205;
        var room = new zombie.iso.areas.IsoRoom();
        room.building = building;
        var roomId = IsoGridSquare.class.getDeclaredField("roomId");
        roomId.setAccessible(true);
        roomId.setLong(square, 1);
        square.setRoom(room);
        var current = new IsoObject[] {fixture(square)};
        LuaManager.env.rawset("nativeItemMetatable", se.krka.kahlua.vm.KahluaUtil.getClassMetatables(LuaManager.platform, LuaManager.env).rawget(zombie.inventory.InventoryItem.class));
        LuaManager.env.rawset("nativeContainerMetatable", se.krka.kahlua.vm.KahluaUtil.getClassMetatables(LuaManager.platform, LuaManager.env).rawget(ItemContainer.class));
        LuaManager.env.rawset("nativeAddItem", (JavaFunction) (frame, count) -> {
            var id = (String) frame.get(0);
            var split = id.indexOf('.');
            var item = new zombie.inventory.InventoryItem(id.substring(0, split), id.substring(split + 1), id.substring(split + 1), "");
            current[0].getContainer().getItems().add(item);
            return 0;
        });
        LuaManager.env.rawset("nativeClearItems", (JavaFunction) (frame, count) -> {
            current[0].getContainer().getItems().clear();
            return 0;
        });
        LuaManager.env.rawset("nativeContainer", current[0].getContainer());
        LuaManager.env.rawset("nativeFixture", current[0]);
        LuaManager.env.rawset("nativeSquare", square);
        LuaManager.env.rawset("nativeUnrelatedObjectEvents", (JavaFunction) (frame, count) -> {
            var decoration = new IsoObject();
            decoration.setSquare(square);
            square.getObjects().add(decoration);
            LuaEventManager.triggerEvent("OnObjectAdded", decoration);
            LuaEventManager.triggerEvent("OnObjectAboutToBeRemoved", decoration);
            square.getObjects().remove(decoration);
            return 0;
        });
        LuaManager.env.rawset("nativeReplaceFixture", (JavaFunction) (frame, count) -> {
            LuaEventManager.triggerEvent("OnObjectAboutToBeRemoved", current[0]);
            square.getObjects().remove(current[0]);
            current[0] = fixture(square);
            LuaManager.env.rawset("nativeContainer", current[0].getContainer());
            LuaManager.env.rawset("nativeFixture", current[0]);
            LuaEventManager.triggerEvent("OnObjectAdded", current[0]);
            return 0;
        });
        var fixtures = new HashMap<Integer, IsoObject>();
        fixtures.put(0, current[0]);
        LuaManager.env.rawset("nativeSelectFixture", (JavaFunction) (frame, count) -> {
            int offset = ((Number) frame.get(0)).intValue();
            current[0] = fixtures.computeIfAbsent(offset, key -> {
                var otherSquare = loadedSquare(cell, 100 + key, 200);
                try { roomId.setLong(otherSquare, 1); }
                catch (IllegalAccessException failure) { throw new IllegalStateException(failure); }
                otherSquare.setRoom(room);
                return fixture(otherSquare);
            });
            LuaManager.env.rawset("nativeContainer", current[0].getContainer());
            LuaManager.env.rawset("nativeFixture", current[0]);
            LuaManager.env.rawset("nativeSquare", current[0].getSquare());
            return 0;
        });
        LuaManager.env.rawset("nativeSetBuildingBounds", (JavaFunction) (frame, count) -> {
            building.def.x = ((Number) frame.get(0)).intValue();
            building.def.y = ((Number) frame.get(1)).intValue();
            building.def.x2 = ((Number) frame.get(2)).intValue();
            building.def.y2 = ((Number) frame.get(3)).intValue();
            return 0;
        });
        LuaManager.env.rawset("nativeSetBuildingId", (JavaFunction) (frame, count) -> {
            building.def.id = ((Number) frame.get(0)).longValue();
            return 0;
        });
        LuaManager.env.rawset("nativeReloadTile", (JavaFunction) (frame, count) -> {
            LuaEventManager.triggerEvent("LoadGridsquare", square);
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
        Object[] result = LuaManager.thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "native-container-consumer", LuaManager.env), new Object[0]);
        System.out.println("RESULT " + Arrays.deepToString(result));
        if (result.length == 0 || !Boolean.TRUE.equals(result[0])) System.exit(1);
    }
}
