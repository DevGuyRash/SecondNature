local Bridge=require "KnoxAtlas/Bridge"
local FuelObserver=require "KnoxAtlas/FuelObserver"
local current=nativeVehicle
local present=true
local stock=Vehicles.Update.GasTank
local bridge=Bridge.new()
function bridge:player()
    if not present then return nil end
    return {getVehicle=function() return current end,getX=function() return 0 end,getY=function() return 0 end,getZ=function() return 0 end}
end
assert(bridge.build=="42.22.2", "unexpected native build "..tostring(bridge.build))
local first=bridge:telemetry()
assert(first.vehicle.id=="71" and first.vehicle.definition=="Base.NativeFuelProbe")
assert(first.vehicle.fuel==50.125 and first.vehicle.fuelCapacity==60)
assert(first.vehicle.enginePower==4000 and first.vehicle.maxSpeed==90 and first.vehicle.scriptMass==1000)
assert(first.vehicle.engineRunning==true)
assert(first.vehicle.dimensions.width==2 and first.vehicle.dimensions.height==1 and first.vehicle.dimensions.length==4)
assert(first.fuelObservation.fuelQuantum>0 and first.fuelObservation.fuelActionsKnown==false)
local original=Vehicles.Update.GasTank
local methods=nativePartMetatable.__index
local reads,saved={},{}
for _,name in ipairs({"getInventoryItem","getContainerContentAmount","getCondition","getLuaFunction"}) do
    local getter=methods[name];assert(type(getter)=="function")
    saved[name]=getter
    methods[name]=function(self,...)
        reads[name]=(reads[name] or 0)+1
        return getter(self,...)
    end
end
local itemMethods=nativeItemMetatable.__index
local itemGetter,itemReads=itemMethods.getID,0
itemMethods.getID=function(self,...) itemReads=itemReads+1;return itemGetter(self,...) end
stock(nativeUnrelatedVehicle,nativeUnrelatedTank,1)
local baseline,baselineItems=reads,itemReads;reads={};itemReads=0
Vehicles.Update.GasTank(nativeUnrelatedVehicle,nativeUnrelatedTank,1)
local beforeReads,afterReads=0,0
for name in pairs(saved) do
    assert((reads[name] or 0)==(baseline[name] or 0),"unrelated getter overhead "..name)
    beforeReads=beforeReads+(baseline[name] or 0);afterReads=afterReads+(reads[name] or 0)
end
assert(itemReads==baselineItems and itemReads==0)
nativeReadCountReport="part getters "..beforeReads.." baseline, "..afterReads.." wrapped; item IDs "..baselineItems.." baseline, "..itemReads.." wrapped"
for name,getter in pairs(saved) do methods[name]=getter end
itemMethods.getID=itemGetter
Vehicles.Update.GasTank(nativeVehicle,nativeTank,1)
local second=bridge:telemetry()
assert(second.vehicle.fuel<first.vehicle.fuel)
assert(second.fuelObservation.fuelActionsKnown==true)
assert(second.fuelObservation.evidence=="observed_native_sp_healthy_tank_updates")
assert(second.fuelObservation.fuelQuantum>=0.000003814697265625)
local repeated=bridge:telemetry()
assert(repeated.fuelObservation.fuelActionsKnown==true)
nativeTank:setContainerContentAmount(nativeTank:getContainerContentAmount()-1,false,true)
assert(bridge:telemetry().fuelObservation.fuelActionsKnown==false)
Vehicles.Update.GasTank(nativeVehicle,nativeTank,1)
assert(bridge:telemetry().fuelObservation.fuelActionsKnown==true)
nativeTank:setCondition(69)
Vehicles.Update.GasTank(nativeVehicle,nativeTank,1)
local leaky=bridge:telemetry()
assert(leaky.vehicle.leaking==true and leaky.fuelObservation.fuelActionsKnown==false)
nativeTank:setCondition(100)
local oldTank=bridge:telemetry().vehicle.tankId
nativeSwapTankItem()
local swapped=bridge:telemetry()
assert(swapped.vehicle.tankId~=oldTank and swapped.fuelObservation.fuelActionsKnown==false)
local mp=FuelObserver.new({nativeBuild="42.22.2",mods={"KnoxAtlas"},client=true})
assert(mp:read(nativeVehicle,nativeTank).fuelActionsKnown==false)
local modded=FuelObserver.new({nativeBuild="42.22.2",mods={"KnoxAtlas","UnknownFuelMod"},client=false})
assert(modded:read(nativeVehicle,nativeTank).fuelActionsKnown==false)
nativeTank:setCondition(100)
local beforeExit=bridge:telemetry().vehicle.tankId
current=nil; assert(bridge:telemetry().vehicle==nil)
assert(bridge.fuelObserver.state==nil)
Vehicles.Update.GasTank(nativeVehicle,nativeTank,1)
current=nativeVehicle
local reentered=bridge:telemetry()
assert(reentered.vehicle.tankId~=beforeExit and reentered.fuelObservation.fuelActionsKnown==false)
Vehicles.Update.GasTank(nativeVehicle,nativeTank,1)
assert(bridge:telemetry().fuelObservation.fuelActionsKnown==true)
assert(type(ISRefuelFromGasPump)=="table")
assert(ISRefuelFromGasPump.complete({vehicle=nativeVehicle,part=nativeTank,tankTarget=nativeTank:getContainerContentAmount()+2})==true)
assert(bridge:telemetry().fuelObservation.fuelActionsKnown==false)
Vehicles.Update.GasTank(nativeVehicle,nativeTank,1)
assert(bridge:telemetry().fuelObservation.fuelActionsKnown==true)
local quantityBeforeFailure=nativeTank:getContainerContentAmount()
bridge.fuelObserver.state.burn={}
assert(pcall(Vehicles.Update.GasTank,nativeVehicle,nativeTank,1))
assert(nativeTank:getContainerContentAmount()<quantityBeforeFailure)
assert(bridge.fuelObserver.failures>=1 and bridge.fuelObserver.state.contaminated==true)
assert(bridge:telemetry().fuelObservation.fuelActionsKnown==false)
present=false;assert(bridge:telemetry()==nil);assert(bridge.fuelObserver.state==nil)
present=true;assert(bridge:telemetry().fuelObservation.fuelActionsKnown==false)
bridge:shutdown(); mp:shutdown(); modded:shutdown()
assert(Vehicles.Update.GasTank==stock)
local args,shouldFail
Vehicles.Update.GasTank=function(...)
    args={n=select("#",...),...}
    if shouldFail then error("native exception marker",0) end
    return nil,"second",nil,"fourth"
end
local forwarding=FuelObserver.new({nativeBuild="42.22.2",mods={},client=false})
forwarding:read(nativeVehicle,nativeTank)
local function pack(...) return {n=select("#",...),...} end
local returned=pack(Vehicles.Update.GasTank(nativeVehicle,nativeTank,1,nil,"extra",nil))
assert(args.n==6 and args[4]==nil and args[5]=="extra" and args[6]==nil)
assert(returned.n==4 and returned[1]==nil and returned[2]=="second" and returned[3]==nil and returned[4]=="fourth")
Vehicles.Update.GasTank();assert(args.n==0)
shouldFail=true
local ok,failure=pcall(Vehicles.Update.GasTank,nativeVehicle,nativeTank,1)
assert(ok==false and tostring(failure):find("native exception marker",1,true))
forwarding:shutdown();Vehicles.Update.GasTank=stock
print("NATIVE_VEHICLE_OK actual vehicle, script, parts, litre amounts, float32 quantum, native burn, external removal, leak, swap, MP abstention and restoration")
