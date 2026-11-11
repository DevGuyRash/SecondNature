import java.nio.file.Files;
import java.nio.file.Path;
import java.lang.management.ManagementFactory;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import se.krka.kahlua.converter.KahluaConverterManager;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import zombie.Lua.LuaManager;
import zombie.iso.IsoMetaCell;
import zombie.iso.IsoMetaGrid;
import zombie.iso.IsoWorld;
import zombie.iso.zones.Zone;
import zombie.worldMap.streets.WorldMapStreet;
import zombie.worldMap.streets.WorldMapStreets;

public final class NativeRoadVerifierProbe {
    private static long heap() {
        for(int i=0;i<3;i++) { System.gc(); try { Thread.sleep(10); } catch(InterruptedException failure) { Thread.currentThread().interrupt();throw new IllegalStateException(failure); } }
        return ManagementFactory.getMemoryMXBean().getHeapMemoryUsage().getUsed();
    }
    private static void digest(java.security.MessageDigest hash, Object value, java.util.IdentityHashMap<Object,Boolean> path) {
        if(value instanceof KahluaTable table) {
            if(path.put(table,Boolean.TRUE)!=null) throw new IllegalArgumentException("Cyclic digest input");
            hash.update((byte)'{');
            var keys=new ArrayList<Object>();
            var iterator=table.iterator();
            while(iterator.advance()) keys.add(iterator.getKey());
            keys.sort(java.util.Comparator.comparing(key->key.getClass().getName()+":"+key.toString()));
            for(var key:keys) { digest(hash,key,path); digest(hash,table.rawget(key),path); }
            hash.update((byte)'}'); path.remove(table);
        } else {
            String text=value==null?"nil":value instanceof Double number?"number:"+Double.toHexString(number):value.getClass().getName()+":"+value;
            byte[] bytes=text.getBytes(java.nio.charset.StandardCharsets.UTF_8);
            hash.update(java.nio.ByteBuffer.allocate(4).putInt(bytes.length).array()); hash.update(bytes);
        }
    }
    private static void field(IsoMetaGrid grid, String name, Object value) throws Exception {
        var member=IsoMetaGrid.class.getDeclaredField(name);
        member.setAccessible(true);
        member.set(grid,value);
    }
    public static void main(String[] args) throws Exception {
        Path root=Path.of(args[0]).toAbsolutePath().normalize();
        Path runtime=Path.of(args[2]).toAbsolutePath();
        System.load(runtime.resolve("natives/libPZClipper64.so").toString());
        zombie.vehicles.Clipper.n_init();
        IsoWorld.instance=new IsoWorld();
        var grid=IsoWorld.instance.getMetaGrid();
        grid.minX=grid.minY=-250;
        grid.maxX=grid.maxY=250;
        field(grid,"width",501);
        field(grid,"height",501);
        field(grid,"grid",new IsoMetaCell[501][501]);
        var data=new WorldMapStreets("media/maps/Muldraugh, KY/streets.xml",runtime.resolve("media/maps/Muldraugh, KY/streets.xml").toString());
        if(!data.read(data.getAbsoluteFileName())) throw new IllegalStateException("Native street read failed");
        data.registerNavZones();
        long rect=grid.zones.stream().filter(Zone::isRectangle).count();
        long lines=grid.zones.stream().filter(Zone::isPolyline).count();
        System.out.println("NATIVE_METADATA "+data.getStreetCount()+" "+grid.zones.size()+" "+rect+" "+lines);
        if(grid.zones.size()!=2703 || rect!=2039 || lines!=664) throw new IllegalStateException("Native registry differs from actual active-world facts");
        var platform=J2SEPlatform.getInstance();
        KahluaTable env=platform.newEnvironment();
        var manager=new KahluaConverterManager();
        zombie.Lua.KahluaNumberConverter.install(manager);
        var exposer=new LuaManager.Exposer(manager,platform,env);
        for(Class<?> type:new Class<?>[]{Zone.class,IsoMetaGrid.class,ArrayList.class,WorldMapStreets.class,WorldMapStreet.class,zombie.worldMap.streets.StreetPoints.class}) {
            exposer.setExposed(type);
            exposer.exposeLikeJava(type,env);
        }
        var thread=new KahluaThread(System.out,platform,env);
        thread.debugOwnerThread=Thread.currentThread();
        var cpu=ManagementFactory.getThreadMXBean();
        env.rawset("probeNanos",(JavaFunction)(frame,count)->frame.push((double)System.nanoTime()));
        env.rawset("probeCpuNanos",(JavaFunction)(frame,count)->frame.push((double)cpu.getCurrentThreadCpuTime()));
        env.rawset("probeDigest",(JavaFunction)(frame,count)->{
            try {
                var hash=java.security.MessageDigest.getInstance("SHA-256");
                digest(hash,frame.get(0),new java.util.IdentityHashMap<>());
                return frame.push(java.util.HexFormat.of().formatHex(hash.digest()));
            } catch(java.security.NoSuchAlgorithmException failure) { throw new IllegalStateException(failure); }
        });
        env.rawset("probeReferenceSource",(JavaFunction)(frame,count)->{
            try { return frame.push(thread.call(LuaCompiler.loadstring(Files.readString(Path.of(args[3])),"frozen-v4-source",env),new Object[0])); }
            catch(java.io.IOException failure) { throw new IllegalStateException(failure); }
        });
        env.rawset("probeReferenceCodec",(JavaFunction)(frame,count)->{
            if(args.length<6)throw new IllegalArgumentException("Frozen codec path required");
            try { return frame.push(thread.call(LuaCompiler.loadstring(Files.readString(Path.of(args[5])),"frozen-codec",env),new Object[0])); }
            catch(java.io.IOException failure) { throw new IllegalStateException(failure); }
        });
        env.rawset("probeReferenceRouting",(JavaFunction)(frame,count)->{
            Path path=Path.of(args[4]);
            try { return frame.push(thread.call(LuaCompiler.loadstring(Files.readString(path),"frozen-v4-routing",env),new Object[0])); }
            catch(java.io.IOException failure) { throw new IllegalStateException(failure); }
        });
        env.rawset("probeHeapCurrent",(JavaFunction)(frame,count)->frame.push((double)ManagementFactory.getMemoryMXBean().getHeapMemoryUsage().getUsed()));
        env.rawset("probeHeapBytes",(JavaFunction)(frame,count)->frame.push((double)heap()));
        env.rawset("probeNativeBaselineHeap",(double)heap());
        env.rawset("nativeGrid",grid);
        env.rawset("nativeStreetData",data);
        Map<String,Object> modules=new HashMap<>();
        env.rawset("require",(JavaFunction)(frame,count)->{
            String module=(String)frame.get(0);
            if(!modules.containsKey(module)) {
                Path file=root.resolve(module+".lua").normalize();
                if(!file.startsWith(root)) throw new IllegalArgumentException("Outside module root");
                try {
                    Object value=thread.call(LuaCompiler.loadstring(Files.readString(file),module,env),new Object[0]);
                    modules.put(module,value==null?Boolean.TRUE:value);
                } catch(java.io.IOException e) { throw new IllegalArgumentException(module,e); }
            }
            return frame.push(modules.get(module));
        });
        var result=thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])),"native-road-replay",env),new Object[0]);
        System.out.println("RESULT "+Arrays.deepToString(result));
        if(result.length==0 || !Boolean.TRUE.equals(result[0]))System.exit(1);
    }
}
