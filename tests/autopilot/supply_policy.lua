package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. (package.path or "")
for _, name in ipairs({"ISUI/ISInventoryPaneContextMenu", "TimedActions/ISDrinkFluidAction",
        "TimedActions/ISInventoryTransferUtil", "TimedActions/ISDropWorldItemAction", "Fluids/ISFluidContainer",
        "Fluids/ISFluidUtil", "Fluids/ISFluidTransferAction"}) do package.loaded[name] = true end

local Fixtures = loadTest and loadTest("autopilot/fluid_fixtures.lua") or assert(loadfile("tests/autopilot/fluid_fixtures.lua"))()
FluidCategory = Fixtures.categories
FluidContainer = {CanTransfer=function(source, target)
    return source ~= target and source:getAmount() > 0 and target:getFreeCapacity() > 0
        and not target:isInputLocked() and not target.blockTransfer
end}

CharacterStat = {HUNGER="hunger", THIRST="thirst"}
MoodleType = {HUNGRY="hunger", THIRST="thirst"}
SandboxVars = {Yoga={}}
local now, sources, containers, survivor, nextID = 0, {}, {}, nil, 0
function getTimestampMs() return now end
function instanceof(value, kind) return value.kind == kind end
function getPlayerInventory() return {} end
function getPlayerLoot() return {refreshBackpacks=function() end} end
local Fluids
local function refreshSource(source)
    if source.unavailable then return nil end
    if source.fluid then
        source.description = Fluids.inspect(source.fluid)
        if not source.description then return nil end
        source.description.needsVessel = true
        source.remainingLiters = source.description.remainingLiters
    else
        source.description = {hungerEffect=0, thirstEffect=source.remainingLiters / 2, hungerRelief=0,
            thirstRelief=source.remainingLiters / 2, remainingLiters=source.remainingLiters, food=false, water=true, calories=0}
    end
    return source
end
package.loaded["SecondNature/Autopilot/WaterSources"] = {
    scan=function()
        local result = {reason=sources.reason}
        for _, source in ipairs(sources) do if refreshSource(source) then result[#result + 1] = source end end
        return result
    end,
    inspect=function(_, object)
        for _, source in ipairs(sources) do if source.object == object then return refreshSource(source) end end
        return nil, "The bulk source is no longer available."
    end,
}

local function list(values)
    return {size=function() return #values end, get=function(_, index) return values[index + 1] end}
end
local function square(x)
    return {getX=function() return x end, getY=function() return 0 end, getZ=function() return 0 end,
        canReachTo=function() return true end}
end
local function container(x)
    local result = {items={}, square=square(x)}
    function result:getItems() return list(self.items) end
    function result:contains(item) for _,i in ipairs(self.items) do if i==item then return true end end return false end
    function result:getOutermostContainer() return self end
    function result:getType() return self.floor and "floor" or "container" end
    function result:getSourceGrid() return self.square end
    function result:hasRoomFor() return not self.full end
    return result
end
local function setup(hunger, thirst)
    local inventory, nearby = container(0), container(1)
    survivor = {inventory=inventory, values={hunger=hunger, thirst=thirst}, critical={}}
    function survivor:getStats() return {get=function(_, stat) return self.values[stat] end} end
    function survivor:getMoodles() return {getMoodleLevel=function(_, stat) return self.critical[stat] or 0 end} end
    function survivor:getInventory() return self.inventory end
    function survivor:getPlayerNum() return 0 end
    function survivor:getSquare() return self.inventory.square end
    function survivor:isSitOnGround() return false end
    function survivor:tooDarkToRead() return false end
    containers, sources = {inventory, nearby}, {}
    return survivor, inventory, nearby
end
local function item(target, settings)
    nextID = nextID + 1
    local result = settings or {}
    result.id, result.container = nextID, target
    function result:getID() return self.id end
    function result:getContainer() return self.container end
    function result:getWorldItem() return self.world end
    function result:getFluidContainer() return self.fluid end
    function result:getOpeningRecipe() return nil end
    function result:isSealed() return false end
    function result:isWorn() return self.worn == true end
    function result:getScriptItem() return {isCantEat=function() return false end} end
    function result:getRequireInHandOrInventory() return nil end
    function result:getHungerChange() return self.hunger or 0 end
    function result:getThirstChange() return self.thirst or 0 end
    function result:getBaseHunger() return self.hunger or 0 end
    function result:getHungChange() return self.hunger or 0 end
    function result:getCalories() return self.calories or 0 end
    function result:getPoisonPower() return 0 end
    function result:getFoodSicknessChange() return 0 end
    function result:getAge() return 0 end
    function result:getOffAgeMax() return 1000000000 end
    function result:getOnEat() return nil end
    for _, method in ipairs({"isRotten", "isBurnt", "isFrozen", "isTainted", "isPoison", "isAlcoholic", "isbDangerousUncooked"}) do
        result[method] = function() return false end
    end
    target.items[#target.items + 1] = result
    if result.fluid then result.fluid.owner = result end
    return result
end
local function food(target, hunger, thirst, calories)
    return item(target, {kind="Food", hunger=-hunger, thirst=-(thirst or 0), calories=calories})
end
local function drink(target, amount, hunger, thirst, capacity)
    local fluid = {amount=amount, capacity=capacity or amount}
    function fluid:getAmount() return self.amount end
    function fluid:getCapacity() return self.capacity end
    function fluid:isEmpty() return self.amount <= 0 end
    function fluid:isPoisonous() return false end
    function fluid:isTainted() return false end
    function fluid:canPlayerEmpty() return true end
    function fluid:getProperties()
        return {getHungerChange=function() return -hunger * self.amount end,
            getThirstChange=function() return -thirst * self.amount end, getCalories=function() return 0 end,
            getPoison=function() return 0 end, getFoodSicknessChange=function() return 0 end, getAlcohol=function() return 0 end}
    end
    local component = Fixtures.component()
    Fixtures.attach(fluid, nil, function(self)
        return self.amount > 0 and {{fluid=component, percentage=1}} or {}
    end)
    return item(target, {kind="InventoryItem", fluid=fluid})
end
local function waterSource(amount)
    local source = {object={}, remainingLiters=amount, directDrink=true}
    sources[#sources + 1] = source
    return source
end
local function worldMilk(target, amount)
    local milk = drink(target, amount, 0.5, 0.5, amount)
    local fluid = milk.fluid
    local world = {kind="IsoWorldInventoryObject", getFluidContainer=function() return fluid end,
        getSquare=function() return target.square end, getItem=function() return milk end}
    milk.world, milk.fluid, fluid.owner = world, nil, world
    local source = {object=world, part=world, item=milk, square=target.square, fluid=fluid, directDrink=false}
    sources[#sources + 1] = source
    return milk, source
end
local function move(item,to)
    for n,held in ipairs(item.container.items) do if held==item then table.remove(item.container.items,n); break end end
    item.container=to; to.items[#to.items+1]=item
end
ISInventoryPaneContextMenu = {getContainers=function() return list(containers) end, getEatingMask=function() end,
    transferIfNeeded=function(p,i) move(i,p:getInventory()) end}
ISCraftingUI = {ReturnItemToContainer=function(_,i,source) move(i,source) end}
ISDrinkFluidAction={new=function(_,p,item,portion)
    return {item=item,fluidContainer=item.fluid,character=p,complete=function()
        local props=item.fluid:getProperties()
        p.values.hunger=math.max(0,p.values.hunger+props:getHungerChange()*portion)
        p.values.thirst=math.max(0,p.values.thirst+props:getThirstChange()*portion)
        item.fluid.amount=item.fluid.amount*(1-portion)
    end}
end}
ISEatFoodAction={new=function(_,p,item,portion)
    return {item=item,character=p,complete=function()
        p.values.hunger=math.max(0,p.values.hunger+item.hunger*portion)
        p.values.thirst=math.max(0,p.values.thirst+item.thirst*portion)
    end}
end}
ISTimedActionQueue={add=function(a) a:complete() end}
function isClient() return false end
local Supplies = require "SecondNature/Autopilot/Supplies"
local Consumables = require "SecondNature/Autopilot/Consumables"
Fluids = require "SecondNature/Autopilot/Fluids"
local function near(actual, expected) assert(math.abs(actual - expected) < 0.000001, tostring(actual) .. " differs from " .. tostring(expected)) end
local passed = 0
local function test(name, check) check(); passed=passed+1; print("PASS supply policy " .. name) end

test("largest permitted current water stock wins across inventory and world", function()
    local player, inventory = setup(0, 0.2)
    local bottle = drink(inventory, 0.5, 0, 0.5)
    local source = waterSource(5)
    assert(Supplies.choose(player, "water", true, {}).source == source)
    assert(Supplies.choose(player, "water", false, {}).item == bottle)
    assert(Supplies.choose(player, "water", true, {[source.object]=now + 1000}).item == bottle)
    now = now + 1001
    assert(Supplies.choose(player, "water", true, {}).source == source)
end)
test("milk restores both actual needs before an abundant plain-water source", function()
    local player, inventory = setup(0.2, 0.2)
    local milk = drink(inventory, 1, 0.5, 0.5)
    waterSource(10000)
    assert(Supplies.choose(player, "water", true, {}).item == milk)
    near(Consumables.consume(player, milk, "water"), 0.4)
    near(player.values.hunger, 0); near(player.values.thirst, 0); near(milk.fluid.amount, 0.6)
end)
test("plain water preserves nourishing milk when hunger is already restored", function()
    local player, inventory = setup(0, 0.2)
    drink(inventory, 1, 0.5, 0.5)
    local source = waterSource(5)
    assert(Supplies.choose(player, "water", true, {}).source == source)
end)
test("mixed care stops at the first restored need then selects plain water", function()
    local player, inventory = setup(0.15, 0.2)
    local milk = drink(inventory, 1, 0.5, 0.5)
    local source = waterSource(5)
    assert(Supplies.choose(player, "water", true, {}).item == milk)
    near(Consumables.consume(player, milk, "water"), 0.3)
    near(player.values.hunger, 0); near(player.values.thirst, 0.05); near(milk.fluid.amount, 0.7)
    assert(Supplies.choose(player, "water", true, {}).source == source)
end)
test("tiny dual-purpose relief does not displace adequate hydration", function()
    local player, inventory = setup(0.2, 0.2)
    food(inventory, 0.005, 0.005)
    local source = waterSource(5)
    assert(Supplies.choose(player, "water", true, {}).source == source)
end)
test("a sufficient meal beats a tiny snack while an adequate owned portion beats a giant", function()
    local player, inventory, nearby = setup(0.15, 0)
    food(inventory, 0.05)
    local meal = food(nearby, 0.6)
    assert(Supplies.choose(player, "food", true, {}).item == meal)
    near(Consumables.consume(player, meal, "food"), 0.25)
    near(player.values.hunger, 0)
    player, inventory, nearby = setup(0.15, 0)
    local owned = food(inventory, 0.2)
    food(nearby, 0.6)
    assert(Supplies.choose(player, "food", true, {}).item == owned)
end)
test("calories do not outweigh useful relief and dehydrating food has a cost", function()
    local player, inventory, nearby = setup(0.2, 0.2)
    food(inventory, 0.24, 0, 3200)
    local juicy = food(nearby, 0.24, 0.24, 20)
    assert(Supplies.choose(player, "food", true, {}).item == juicy)
    player, inventory = setup(0.12, 0.2)
    food(inventory, 0.24, -0.2)
    local plain = food(inventory, 0.2)
    assert(Supplies.choose(player, "food", false, {}).item == plain)
end)
test("critical primary need outranks a partially useful dual-purpose item", function()
    local player, inventory = setup(0.2, 0.2)
    local dual = food(inventory, 0.2, 0.15)
    local source = waterSource(5)
    assert(Supplies.choose(player, "water", true, {}).item == dual)
    player.critical.thirst = 4
    assert(Supplies.choose(player, "water", true, {}).source == source)
end)
test("milk-only hydration remains usable and trace thirst cannot force food microsips", function()
    local player, inventory = setup(0, 0.2)
    local milk = drink(inventory, 1, 0.5, 0.5)
    assert(Supplies.choose(player, "water", false, {}).item == milk)
    near(Consumables.consume(player, milk, "water"), 0.4)
    near(player.values.thirst, 0)
    player, inventory = setup(0.3, 0.001)
    milk = drink(inventory, 1, 0.5, 0.5)
    near(Consumables.consume(player, milk, "food"), 0.6)
    near(player.values.hunger, 0)
end)
test("world-only restrictions and remaining volume are retained", function()
    local player, inventory = setup(0.2, 0.2)
    drink(inventory, 1, 0.5, 0.5)
    local source = waterSource(5)
    assert(Supplies.choose(player, "water", true, {}, true).source == source)
    assert(not Supplies.choose(player, "water", false, {}, true))
    player, inventory = setup(0, 0.2)
    drink(inventory, 0.1, 0, 0.5, 3)
    local fuller = drink(inventory, 0.5, 0, 0.5, 0.5)
    assert(Supplies.choose(player, "water", false, {}).item == fuller)
end)
test("owned bulk milk uses an empty vessel and keeps the whole source reserve", function()
    local player, inventory = setup(0.2, 0.2)
    local bulk = drink(inventory, 5, 0.5, 0.5, 5)
    local empty = drink(inventory, 0, 0, 0, 1)
    waterSource(20)
    local choice = Supplies.choose(player, "water", true, {})
    assert(choice.transfer.source.item==bulk and choice.transfer.vessel.item==empty)
    near(choice.transfer.amount,0.4);near(choice.description.remainingLiters,1);near(choice.reserve,5)
    near(bulk.fluid.amount,5);near(empty.fluid.amount,0)
end)
test("missing vessels preserve nonempty drinks and explain the useful missing prerequisite", function()
    local player, inventory = setup(0.2,0)
    local bulk = drink(inventory,5,0.5,0.5,5)
    local personal = drink(inventory,0.5,0,0.5,1)
    local locked = drink(inventory,0,0,0,1);locked.fluid.inputLocked=true
    sources.reason="An unrelated mixture is unsafe."
    local scan=Supplies.scan(player,true)
    assert(#scan.food==0 and scan.fluidReason:find("clean empty",1,true))
    assert(not Supplies.choose(player,"food",true,{}))
    near(personal.fluid.amount,0.5);near(bulk.fluid.amount,5)
    local report=Supplies.report(player,true)
    assert(report.food==0 and report.fluidReason:find("clean empty",1,true))
end)
test("nearby empty-vessel permission is distinct from nearby preview and counts each source once", function()
    local player, inventory, nearby = setup(0.2,0.2)
    local bulk=drink(inventory,5,0.5,0.5,5)
    local first=drink(nearby,0,0,0,1)
    drink(nearby,0,0,0,0.5)
    assert(#Supplies.scan(player,true,false).food==0)
    assert(not Supplies.chooseTransfer(player,{item=bulk,owned=true},"food",false,{}))
    local unavailable=Supplies.report(player,true,false)
    local missingVesselWarnings=0
    for _,warning in ipairs(unavailable.warnings) do
        if warning==unavailable.fluidReason then missingVesselWarnings=missingVesselWarnings+1 end
    end
    assert(missingVesselWarnings==1,"One missing vessel shared by food and hydration needs should produce one warning")
    local report=Supplies.report(player,true,true)
    assert(report.food==1 and report.water==1 and report.nearbyFood==0 and report.nearbyWater==0)
    local choice=Supplies.choose(player,"water",true,{})
    assert(choice.transfer.source.item==bulk and choice.transfer.vessel.item==first)
end)
test("bulk and empty-vessel entries preserve separate nearby origins", function()
    local player, inventory, pantry=setup(0.2,0.2)
    local crockery=container(1);containers[#containers+1]=crockery
    local bulk=drink(pantry,5,0.5,0.5,5)
    local bottle=drink(crockery,0,0,0,1)
    local choice=Supplies.choose(player,"food",true,{})
    assert(choice.transfer.source.item:getContainer()==pantry and choice.transfer.vessel.item:getContainer()==crockery)
    assert(choice.transfer.source.item==bulk and choice.transfer.vessel.item==bottle)
    assert(not Supplies.chooseTransfer(player,choice.transfer.source,"food",false,{}))
end)
test("vessel capacity affects useful restoration before preparation convenience", function()
    local player, inventory, nearby=setup(0.2,0.2)
    local bulk=drink(inventory,5,0.5,0.5,5)
    drink(inventory,0,0,0,0.1)
    local bottle=drink(nearby,0,0,0,1)
    local choice=Supplies.choose(player,"food",true,{})
    assert(choice.transfer.source.item==bulk and choice.transfer.vessel.item==bottle)
    near(choice.transfer.amount,0.4)
    local report=Supplies.report(player,true,true)
    assert(report.food==1 and report.water==1)
    assert(not report.fluidReason,"A compatible empty vessel must clear the bulk source's missing-vessel warning")
end)
test("ground bulk mixtures use the world source once without requiring pickup", function()
    local player, inventory, floor=setup(0.2,0.2);floor.floor=true
    local bucket,source=worldMilk(floor,5)
    local bottle=drink(inventory,0,0,0,1)
    local report=Supplies.report(player,true,true)
    assert(report.nearbyFood==1 and report.nearbyWater==1 and report.nearbyWaterSourceCount==1)
    local choice=Supplies.choose(player,"water",true,{})
    assert(choice.source==nil and choice.transfer.source.worldSource==source and choice.transfer.vessel.item==bottle)
    assert(choice.transfer.source.item==bucket)
    assert(not Supplies.chooseTransfer(player,choice.transfer.source,"water",false,{}))
    local direct=waterSource(10)
    assert(Supplies.choose(player,"water",true,{},true).source==direct,"Fullness requires a direct world drink, not a transfer to an inventory vessel")
end)
test("transfer selection respects vessel rejection and rechecks live contents", function()
    local player, inventory=setup(0.2,0.2)
    local bulk=drink(inventory,5,0.5,0.5,5)
    local first=drink(inventory,0,0,0,1)
    local second=drink(inventory,0,0,0,1)
    local source={item=bulk,owned=true}
    assert(Supplies.chooseTransfer(player,source,"food",false,{[first:getID()]=true}).transfer.vessel.item==second)
    first.fluid.amount=0.2
    assert(not Supplies.transferPlan(player,source,{item=first,owned=true},"food"))
    second.fluid.blockTransfer=true
    assert(not Supplies.chooseTransfer(player,source,"food",false,{}))
    second.fluid.blockTransfer=false
    bulk.fluid.amount=0.1
    local choice=Supplies.chooseTransfer(player,source,"food",false,{})
    near(choice.transfer.amount,0.1);near(choice.reserve,0.1)
    assert(not Supplies.chooseTransfer(player,source,"food",false,{[bulk:getID()]=true}))
end)
test("water reserve preference uses the pool rather than the vessel capacity", function()
    local player, inventory=setup(0,0.2)
    drink(inventory,5,0,0.5,5)
    local larger=drink(inventory,10,0,0.5,10)
    drink(inventory,0,0,0,1)
    local choice=Supplies.choose(player,"water",false,{})
    assert(choice.transfer.source.item==larger)
    near(choice.reserve,10);near(choice.description.remainingLiters,1);near(choice.transfer.amount,0.4)
end)
-- Use the real carried-only selector here; stock_interject covers queue ownership.
MoodleType.FOOD_EATEN="full"
package.loaded["TimedActions/ISQueueActionsAction"]=true
package.loaded["SecondNature/Core/Safety/Danger"]={}
package.loaded["SecondNature/Autopilot/MaskRestore"]={}
local Interject=require "SecondNature/Autopilot/Interject"
test("a ready bite or sip is not hidden by higher-scoring bulk supplies", function()
    for _,kind in ipairs({"food","water"}) do
        local player,inventory,nearby=setup(0.2,0.2)
        for i=1,6 do drink(inventory,0.55,0.5,0.5,5) end
        drink(inventory,0,0,0,1)
        local ready=kind=="food" and food(inventory,0.12) or drink(inventory,0.15,0,0.5,0.4)
        assert(Supplies.choose(player,kind,false,{}).transfer,"ordinary use still permits pouring")
        function nearby:getItems() error("must not scan the loot pane") end
        assert(Interject.supply(player,kind,{})==ready,"missed the ready "..kind)
        assert(not Interject.supply(player,kind,{[ready:getID()]=true}))
        move(ready,nearby)
        assert(not Interject.supply(player,kind,{}),"must recheck carried stock")
    end
end)
test("the first unmet need does not cause another inventory walk", function()
    local player,inventory=setup(0.2,0.2)
    local bite=food(inventory,0.15)
    local walks,get=0,inventory.getItems
    function inventory:getItems() walks=walks+1; return get(self) end
    local pick,kind=Supplies.ready(player,{"water","food"},{})
    assert(pick.item==bite and kind=="food" and walks==1)
    player.critical.full=3
    assert(not Interject.supply(player,"food",{}) and walks==1)
end)
print("SUPPLY POLICY " .. passed .. " PASS; real selectors and portions with explicit game boundaries")
