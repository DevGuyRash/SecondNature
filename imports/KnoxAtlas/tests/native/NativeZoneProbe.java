import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import gnu.trove.list.array.TIntArrayList;
import se.krka.kahlua.converter.KahluaConverterManager;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import zombie.Lua.LuaManager;
import zombie.core.utils.BooleanGrid;
import zombie.iso.IsoLot;
import zombie.iso.IsoMetaCell;
import zombie.iso.IsoMetaGrid;
import zombie.iso.BuildingDef;
import zombie.iso.RoomDef;
import zombie.iso.MapFiles;
import zombie.iso.zones.Zone;
import zombie.iso.zones.ZoneGeometryType;

public final class NativeZoneProbe {
    private static void field(IsoMetaGrid grid, String name, Object value) throws Exception {
        var member = IsoMetaGrid.class.getDeclaredField(name);
        member.setAccessible(true);
        member.set(grid, value);
    }

    public static void main(String[] args) throws Exception {
        Path moduleRoot = Path.of(args[0]).toAbsolutePath().normalize();
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.core.random.RandLua.INSTANCE.init();
        System.load(Path.of(args[2]).toAbsolutePath().toString());
        zombie.vehicles.Clipper.n_init();
        var grid = new IsoMetaGrid();
        grid.minX = grid.minY = 0;
        grid.maxX = grid.maxY = 3;
        field(grid, "width", 4);
        field(grid, "height", 4);
        field(grid, "grid", new IsoMetaCell[4][4]);
        grid.registerZone("native rectangle", "Nav", 10, 10, 0, 10, 100);
        grid.registerZone("native upper crossing", "Nav", 0, 50, 2, 50, 10);
        grid.registerZone("native bent line", "Nav", 96, 6, 0, 40, 50, ZoneGeometryType.Polyline,
                new TIntArrayList(new int[] {100, 10, 130, 10, 130, 50}), 6);
        grid.registerZone("native concave polygon", "Nav", 200, 10, 0, 40, 40, ZoneGeometryType.Polygon,
                new TIntArrayList(new int[] {200, 10, 240, 10, 240, 20, 210, 20, 210, 50, 200, 50}), 0);
        grid.registerZone("cross-cell original", "Nav", 250, 200, 0, 100, 10);
        grid.registerZone("not a road", "TownZone", 0, 0, 0, 100, 100);
        var map = new MapFiles("test replacement", "", "", 0);
        map.minCell300X = map.maxCell300X = map.minCell300Y = map.maxCell300Y = 0;
        map.bgHasCell300 = new BooleanGrid(1, 1);
        map.bgHasCell300.fill();
        IsoLot.MapFiles.add(map);
        try {
            var platform = J2SEPlatform.getInstance();
            KahluaTable environment = platform.newEnvironment();
            var manager = new KahluaConverterManager();
            zombie.Lua.KahluaNumberConverter.install(manager);
            var exposer = new LuaManager.Exposer(manager, platform, environment);
            for (Class<?> type : new Class<?>[] {Zone.class, IsoMetaGrid.class, BuildingDef.class, RoomDef.class, ArrayList.class}) {
                exposer.setExposed(type);
                exposer.exposeLikeJava(type, environment);
            }
            var thread = new KahluaThread(System.out, platform, environment);
            thread.debugOwnerThread = Thread.currentThread();
            environment.rawset("nativeGrid", grid);
            environment.rawset("nativeAddAssociationFixtures", (JavaFunction) (frame, count) -> {
                grid.registerZone("association corridor", "Nav", 400, 10, 0, 10, 400);
                grid.registerZone("association upper floor", "Nav", 400, 10, 2, 10, 400);
                var building = new BuildingDef();
                building.id = 901;
                building.x = 430; building.y = 30; building.x2 = 440; building.y2 = 42;
                for (int level : new int[] {0, 2}) {
                    var room = new RoomDef(910 + level, "association room");
                    room.level = level; room.building = building;
                    room.rects.add(new RoomDef.RoomRect(430, 30, 10, 12));
                    room.CalculateBounds();
                    building.rooms.add(room);
                }
                grid.buildings.add(building);
                return 0;
            });
            environment.rawset("nativeAddParallelFixture", (JavaFunction) (frame, count) -> {
                grid.registerZone("overlapping parallel corridor", "Nav", 408, 10, 0, 10, 400);
                return 0;
            });
            environment.rawset("nativeReplaceMap", (JavaFunction) (frame, count) -> {
                grid.removeZonesForLotDirectory("test replacement");
                grid.registerZone("replacement corridor", "Nav", 285, 200, 0, 10, 50);
                return 0;
            });
            Map<String, Object> modules = new HashMap<>();
            environment.rawset("require", (JavaFunction) (frame, count) -> {
                String module = (String) frame.get(0);
                if (!modules.containsKey(module)) {
                    Path source = moduleRoot.resolve(module + ".lua").normalize();
                    if (!source.startsWith(moduleRoot)) throw new IllegalArgumentException("Module outside root");
                    try {
                        Object value = thread.call(LuaCompiler.loadstring(Files.readString(source), module, environment), new Object[0]);
                        modules.put(module, value == null ? Boolean.TRUE : value);
                    } catch (java.io.IOException failure) {
                        throw new IllegalArgumentException("Cannot load module " + module, failure);
                    }
                }
                return frame.push(modules.get(module));
            });
            Object[] result = thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "native-zone-consumer", environment), new Object[0]);
            System.out.println("RESULT " + Arrays.deepToString(result));
            if (result.length == 0 || !Boolean.TRUE.equals(result[0])) System.exit(1);
        } finally {
            IsoLot.MapFiles.remove(map);
            grid.Dispose();
        }
    }
}
