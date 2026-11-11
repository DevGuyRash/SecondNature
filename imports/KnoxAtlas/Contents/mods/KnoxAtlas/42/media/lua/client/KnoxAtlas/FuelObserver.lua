local FuelObserver={}
FuelObserver.__index=FuelObserver
local listeners={}
local installed,original,owner

local function call(object,method,...)
    local member=object and object[method]
    if type(member)~="function" then return nil end
    local ok,value=pcall(member,object,...)
    if ok then return value end
end
local function finite(value)
    return type(value)=="number" and value==value and value>-math.huge and value<math.huge
end
local function quantum(capacity)
    if not finite(capacity) or capacity<=0 then return nil end
    return 2^(math.ceil(math.log(math.max(1,capacity))/math.log(2))-23)
end
local function identity(part)
    local item=call(part,"getInventoryItem")
    return item,call(item,"getID")
end
local function currentUpdate()
    return type(Vehicles)=="table" and type(Vehicles.Update)=="table" and Vehicles.Update.GasTank
end
local function notify(vehicle,part,before,after,item,itemId,healthy,elapsed)
    for observer in pairs(listeners) do
        local state=observer.state
        if state and state.vehicle==vehicle and state.part==part then
            local nowItem,nowId=identity(part)
            if not healthy or item~=nowItem or itemId~=nowId or item~=state.item
                or not finite(before) or not finite(after) or not finite(state.expected) or after>before
                or math.abs(before-state.expected)>state.quantum then
                state.contaminated=true
            elseif elapsed>0 then
                state.burn=state.burn+before-after
                state.updates=state.updates+1
            end
            state.expected=after
        end
    end
end
local function pack(...) return {n=select("#",...),...} end
local function tracked(vehicle,part)
    for observer in pairs(listeners) do
        local state=observer.state
        if state and state.vehicle==vehicle and state.part==part then return true end
    end
    return false
end
local function capture(part)
    local item,itemId=identity(part)
    local condition=call(part,"getCondition")
    return {amount=call(part,"getContainerContentAmount"),item=item,itemId=itemId,
        healthy=finite(condition) and condition>=70 and item~=nil
            and call(part,"getLuaFunction","update")=="Vehicles.Update.GasTank"}
end
local function failed(vehicle,part)
    for observer in pairs(listeners) do
        local state=observer.state
        if state and state.vehicle==vehicle and state.part==part then
            observer.failures=(observer.failures or 0)+1
            state.contaminated=true;state.verified=false
        end
    end
end
local function observed(vehicle,part,before,elapsed)
    notify(vehicle,part,before.amount,call(part,"getContainerContentAmount"),before.item,before.itemId,before.healthy,elapsed)
end
local function install()
    if installed then return currentUpdate()==installed end
    local update=currentUpdate()
    if type(update)~="function" then return false end
    original,owner=update,Vehicles.Update
    local base=update
    installed=function(...)
        local vehicle,part,elapsed=...
        if not tracked(vehicle,part) then return base(...) end
        local captured,before=pcall(capture,part)
        local result=pack(base(...))
        local ok=captured and pcall(observed,vehicle,part,before,elapsed)
        if not ok then pcall(failed,vehicle,part) end
        return unpack(result,1,result.n)
    end
    owner.GasTank=installed
    return true
end
function FuelObserver.new(options)
    options=options or {}
    local known=type(options.nativeBuild)=="string" and options.nativeBuild:match("^42%.22%.2$")~=nil
    for _,mod in ipairs(options.mods or {}) do if mod~="KnoxAtlas" then known=false end end
    local self=setmetatable({definitionKnown=known,supported=known and options.client==false,
        reason=options.client~=false and "fuel_synchronization_unverified" or not known and "fuel_update_definition_unverified" or nil},FuelObserver)
    if self.supported then listeners[self]=true end
    return self
end
function FuelObserver:read(vehicle,part)
    local amount=call(part,"getContainerContentAmount")
    local capacity=call(part,"getContainerCapacity")
    local item,itemId=identity(part)
    local step=quantum(capacity)
    local condition=call(part,"getCondition")
    local state=self.state
    local swapped=state and (state.vehicle~=vehicle or state.part~=part or state.item~=item or state.itemId~=itemId)
    if not state or swapped then
        self.generation=(self.generation or 0)+1
        state=nil
    end
    local qualified=self.supported and install() and currentUpdate()==installed and item~=nil and itemId~=nil
        and finite(amount) and step~=nil and finite(condition) and condition>=70
        and call(part,"getLuaFunction","update")=="Vehicles.Update.GasTank"
    local stable=qualified and state and not state.contaminated and (state.updates>0 or state.verified==true)
        and math.abs(amount-state.expected)<=step and math.abs(state.start-state.burn-amount)<=step*2
    local reason=self.reason or not qualified and "fuel_update_or_healthy_tank_unverified"
        or not state and "fuel_observation_started" or not stable and "fuel_interval_not_fully_observed" or nil
    local tankId=tostring(call(vehicle,"getId") or "unknown").."|"..tostring(itemId or "unknown").."|"..tostring(self.generation)
    self.state={vehicle=vehicle,part=part,item=item,itemId=itemId,expected=amount,start=amount,
        quantum=step or 0,burn=0,updates=0,contaminated=not qualified,verified=stable==true}
    return {fuelUnits="l",fuelUnitsVerified=self.definitionKnown and finite(amount)
            and call(part,"getLuaFunction","update")=="Vehicles.Update.GasTank",fuelQuantum=step,
        fuelActionsKnown=stable==true,refueled=stable and 0 or nil,removed=stable and 0 or nil,
        tankId=tankId,leaking=finite(condition) and condition<70 or nil,
        unknownExternalChange=state and state.contaminated or false,
        fuelSynchronization=qualified and "local" or "unverified",reason=reason,
        evidence=stable and "observed_native_sp_healthy_tank_updates" or nil}
end
function FuelObserver:clear()
    if self.state then self.generation=(self.generation or 0)+1 end
    self.state=nil
end
function FuelObserver:shutdown()
    listeners[self]=nil
    self:clear()
    local remaining=false; for _ in pairs(listeners) do remaining=true; break end
    if not remaining and installed then
        if owner and owner.GasTank==installed then owner.GasTank=original end
        installed,original,owner=nil,nil,nil
    end
end
return FuelObserver
