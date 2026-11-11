import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import zombie.Lua.LuaManager;
import zombie.scripting.objects.VehicleScript;
import zombie.vehicles.BaseVehicle;
import zombie.vehicles.VehiclePart;

public final class NativeVehicleProbe {
    private static void field(Object object, String name, Object value) throws Exception {
        var member = object.getClass().getDeclaredField(name);
        member.setAccessible(true);
        member.set(object, value);
    }
    public static void main(String[] args) throws Exception {
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.core.random.RandLua.INSTANCE.init();
        zombie.ZomboidFileSystem.instance.init();
        LuaManager.init();
        LuaManager.thread.debugOwnerThread = Thread.currentThread();
        System.out.println("NATIVE_VERSION "+zombie.core.Core.getInstance().getVersion()+" | "+zombie.core.Core.getInstance().getVersionNumber()+" | "+zombie.core.Core.getInstance().getGameAndBuildVersion());
        var vehicle = new BaseVehicle(null);
        var sandbox=LuaManager.platform.newTable();
        sandbox.rawset("CarGasConsumption",zombie.SandboxOptions.instance.carGasConsumption.getValue());
        LuaManager.env.rawset("SandboxVars",sandbox);
        var script = new VehicleScript();
        var module = new zombie.scripting.objects.ScriptModule();
        module.name = "Base";
        script.setModule(module);
        field(script, "name", "NativeFuelProbe");
        field(script, "mass", 1000f);
        script.getExtents().set(2f,1f,4f);
        field(vehicle, "script", script);
        vehicle.setScriptName("Base.NativeFuelProbe");
        vehicle.vehicleId = 71;
        vehicle.setMaxSpeed(90);
        var scriptPart = new VehicleScript.Part();
        scriptPart.id = "GasTank";
        scriptPart.container = new VehicleScript.Container();
        scriptPart.container.capacity = 60;
        scriptPart.container.contentType = "Gasoline";
        scriptPart.luaFunctions = new gnu.trove.map.hash.THashMap<>();
        scriptPart.luaFunctions.put("update", "Vehicles.Update.GasTank");
        var tank = new VehiclePart(vehicle);
        tank.setScriptPart(scriptPart);
        var item = new zombie.inventory.InventoryItem("Base", "Tank", "Tank", "");
        item.setMaxCapacity(60);
        item.setID(27);
        tank.setInventoryItem(item);
        tank.setCondition(100);
        tank.setContainerContentAmount(50.125f, false, true);
        vehicle.getParts().add(tank);
        var enginePart = new VehiclePart(vehicle);
        var engineScript = new VehicleScript.Part();
        engineScript.id = "Engine";
        enginePart.setScriptPart(engineScript);
        var engine = new zombie.vehicles.VehicleEngine(enginePart);
        field(enginePart, "engine", engine);
        engine.setFeatures(100, 100, 4000);
        engine.setSpeed(2500);
        engine.doRunning();
        enginePart.setCondition(100);
        vehicle.getParts().add(enginePart);
        LuaManager.env.rawset("nativeVehicle", vehicle);
        LuaManager.env.rawset("nativeTank", tank);
        var nativePartMeta=(se.krka.kahlua.vm.KahluaTable)se.krka.kahlua.vm.KahluaUtil.getClassMetatables(LuaManager.platform,LuaManager.env).rawget(VehiclePart.class);
        LuaManager.env.rawset("nativePartMetatable",nativePartMeta);
        LuaManager.env.rawset("nativeItemMetatable",se.krka.kahlua.vm.KahluaUtil.getClassMetatables(LuaManager.platform,LuaManager.env).rawget(zombie.inventory.InventoryItem.class));
        var unrelatedVehicle=new BaseVehicle(null);
        field(unrelatedVehicle,"script",script);
        var unrelatedTank=new VehiclePart(unrelatedVehicle);
        unrelatedTank.setScriptPart(scriptPart);
        var unrelatedItem=new zombie.inventory.InventoryItem("Base","Tank","Tank","");
        unrelatedItem.setMaxCapacity(60);unrelatedItem.setID(81);
        unrelatedTank.setInventoryItem(unrelatedItem);unrelatedTank.setCondition(100);
        unrelatedTank.setContainerContentAmount(40,false,true);
        unrelatedVehicle.getParts().add(unrelatedTank);
        LuaManager.env.rawset("nativeUnrelatedVehicle",unrelatedVehicle);
        LuaManager.env.rawset("nativeUnrelatedTank",unrelatedTank);
        LuaManager.env.rawset("nativeSwapTankItem", (JavaFunction) (frame, count) -> {
            var replacement = new zombie.inventory.InventoryItem("Base", "Tank", "Tank", "");
            replacement.setMaxCapacity(60);
            replacement.setID(28);
            tank.setInventoryItem(replacement);
            return 0;
        });
        LuaManager.RunLua(Path.of("media/lua/shared/env.lua").toAbsolutePath().toString());
        LuaManager.RunLua(Path.of("media/lua/server/Vehicles/Vehicles.lua").toAbsolutePath().toString());
        LuaManager.RunLua(Path.of("media/lua/shared/ISBaseObject.lua").toAbsolutePath().toString());
        LuaManager.RunLua(Path.of("media/lua/shared/TimedActions/ISBaseTimedAction.lua").toAbsolutePath().toString());
        LuaManager.RunLua(Path.of("media/lua/shared/Vehicles/TimedActions/ISRefuelFromGasPump.lua").toAbsolutePath().toString());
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
                    throw new IllegalArgumentException(failure);
                }
            }
            return frame.push(modules.get(name));
        });
        Object[] result = LuaManager.thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "native-vehicle-consumer", LuaManager.env), new Object[0]);
        System.out.println("RESULT " + Arrays.deepToString(result));
        System.out.println("NATIVE_UNTRACKED_READS "+LuaManager.env.rawget("nativeReadCountReport"));
        if (result.length == 0 || !Boolean.TRUE.equals(result[0])) System.exit(1);
    }
}
