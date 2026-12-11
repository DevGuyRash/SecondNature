-- Run with the installed game media directory and Auto All client Lua directory.
-- Stock queue admission, Auto All scheduling, reload counters and options are real.
local game, aa = assert(arg[1],"game media directory"), assert(arg[2],"Auto All client Lua directory")
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
local Coexist = require "SecondNature/Autopilot/Coexist"
package.path = aa .. "/?.lua;" .. game .. "/lua/client/?.lua;" .. package.path
local function zero() return 0 end
local function yes() return true end
local function no() return false end
local function noop() end
local time, multi = 100000,false
function getTimestampMs() return time end
function getText(key) return key end
function isClient() return multi end
isServer=no
function instanceof(object,kind) return object.class==kind end
table.wipe=function(t) for k in pairs(t) do t[k]=nil end end
Events=setmetatable({},{__index=function(t,k)
    local ev={}
    ev.Add=function(f) ev[#ev+1]=f end
    t[k]=ev
    return ev
end})
Keyboard={KEY_ESCAPE=1}
for _,k in ipairs({"ClimbThroughWindowState","ClimbOverFenceState","ClimbOverWallState","ClimbState","ClimbDownState","CloseWindowState","OpenWindowState","ForceOpenState"}) do _G[k]={instance=function() return {} end} end
package.preload.ISBaseObject=function() ISBaseObject={derive=function(_,s) local c={Type=s}; c.__index=c; return c end} end
require "TimedActions/ISTimedActionQueue"
require "AutoAll/AutoAll_Reload"
local AA=AutoAll
AA.defaults.notify=3
AA.defaults.fastForward=1
local mag={class="InventoryItem",getMaxAmmo=function() return 5 end,getAmmoType=function() return {getItemKey=function() return "Base.TestAmmo" end} end,
    getDisplayName=function() return "Test magazine" end,getFullType=function() return "Base.TestMagazine" end,getCurrentAmmoCount=function(self) return self.rounds or 0 end,getID=function() return 42 end}
local function player()
    local p={class="IsoPlayer",getPlayerNum=zero,isLocalPlayer=yes,isDead=no,isAsleep=no,isDraggingCorpse=no,
        pressedMovement=no,isPlayerMoving=no,isAiming=no,pressedAim=no,pressedCancelAction=no,
        getBodyDamage=function() return {getOverallBodyHealth=function() return 100 end} end,
        getStats=function() return {getNumVisibleZombies=zero,getNumChasingZombies=zero,getNumVeryCloseZombies=zero} end,
        getVehicle=noop,getInventory=function(self) return {getItemById=function(_,id) if id==42 then return self.target end end,
            containsWithModule=function() return self.loose>0 end,containsRecursive=function(_,it) return it==self.target end,
            getItemCountRecurse=function() return self.loose end} end,
        target=mag,loose=5,getPrimaryHandItem=function(self) return self.held end}
    function p:StopAllActionQueue() local t=ISTimedActionQueue.getTimedActionQueue(self); if t.current then t.current.stopped=true end end
    return p
end
local function action(p,kind)
    return {Type=kind,character=p,begin=function(self) self.started=true end,isStarted=function(self) return self.started or false end,
        isValidStart=yes,forceCancel=function(self) self.cancelled=true end}
end
for kind,field in pairs({ISLoadBulletsInMagazine="magazine",ISUnloadBulletsFromMagazine="magazine",
        ISReloadWeaponAction="gun",ISUnloadBulletsFromFirearm="gun"}) do
    _G[kind]={new=function(_,p,item)
        local a=action(p,kind)
        a[field]=item
        return a
    end}
end
ISInventoryPaneContextMenu={transferIfNeeded=noop,transferBullets=noop,equipWeapon=noop,onUnloadBulletsFromMagazine=function(p,item)
    ISTimedActionQueue.add(ISUnloadBulletsFromMagazine:new(p,item))
end}
local function tick(p,dt)
    time=time+dt
    for _,f in ipairs(Events.OnPlayerUpdate) do f(p) end
end
local function setup(mp,cap,target)
    time=time+10000; multi=mp
    AA.tasks={}
    mag.rounds=0
    AA.defaults.reloadMaxCycles=cap
    local p=player()
    p.target=target or mag
    p.held=p.target
    AA.Reload.start(p,p.target)
    tick(p,250)
    return p,AA.getTask(p),ISTimedActionQueue.getTimedActionQueue(p).queue
end
local function care(p)
    local c=action(p,"ISEatFoodAction")
    ISTimedActionQueue.add(c)
    return c
end

local function finish(p)
    local timed=ISTimedActionQueue.getTimedActionQueue(p)
    timed:onCompleted(timed.queue[1])
end
local function admitted(p,t,q)
    local state = {}
    assert(Coexist.reloading(p,q)==t, "stock trainer has the reload head for its magazine")
    assert(Coexist.pauseReload(p,state,q), "park training for the admitted care")
    local food=care(p)
    tick(p,32000)
    assert(AA.isRunning(p,"reload"), "Stop Training remains available")
    assert(#q==1 and q[1]==food and not food.stopped, "Auto All left ongoing intake alone beyond both watchdogs")
    return state
end

for _,mp in ipairs({false,true}) do
    local p,t,q=setup(mp,5)
    assert(#q==(mp and 2 or 10))
    finish(p); finish(p)
    tick(p,250)
    local state=admitted(p,t,q)
    finish(p)
    p.target=setmetatable({}, {__index=mag}) -- replicated replacement carrying the original ID
    assert(Coexist.finishReload(p,state,true))
    tick(p,250)
    assert(#q==(mp and 2 or 8) and q[1].magazine==p.target)
    for remaining=4,1,-1 do
        assert(q[1].Type=="ISLoadBulletsInMagazine"); finish(p)
        assert(q[1].Type=="ISUnloadBulletsFromMagazine"); finish(p)
        tick(p,250)
    end
    assert(#q==0 and not AA.isRunning(p),"exactly four pairs remained")
    print("PASS " .. (mp and "MP" or "SP") .. " handback uses the live item and finishes the original cycle cap")
end
for _,manual in ipairs({"stop","escape","replace","lost-item","death"}) do
    local p,t,q=setup(true,0)
    local state=admitted(p,t,q)
    if manual=="stop" then AA.Reload.onStop(p)
    elseif manual=="escape" then for _,f in ipairs(Events.OnKeyPressed) do f(Keyboard.KEY_ESCAPE) end
    elseif manual=="replace" then AA.startTask({kind="exercise",player=p,think=noop})
    elseif manual=="lost-item" then p.target=nil
    else for _,f in ipairs(Events.OnPlayerDeath) do f(p) end end
    assert(#q==1 and q[1].Type=="ISEatFoodAction")
    finish(p)
    assert(not Coexist.finishReload(p,state,true) and #q==0,"cancelled intent or missing target has no handback")
    assert(manual~="replace" or AA.isRunning(p,"exercise"),"replacement survives")
    print("PASS "..manual)
end
do
    local p,t,q=setup(true,2)
    finish(p)
    mag.rounds,p.loose=5,0
    local state=admitted(p,t,q)
    finish(p)
    assert(Coexist.finishReload(p,state,true))
    assert(#q==1 and q[1].Type=="ISUnloadBulletsFromMagazine")
    mag.rounds=0
    finish(p)
    assert(Coexist.finishReload(p,state,true) and #q==0, "wait for loose rounds still in transit")
    tick(p,250)
    p.loose=5
    assert(Coexist.finishReload(p,state,true))
    tick(p,250)
    assert(#q==2, "the interrupted unload completed the first of two pairs")
    print("PASS finishes a partly completed pair holding all available rounds")
end
-- The finishing unload is Second Nature's; what the player queues behind it is theirs. Auto All's Stop
-- Training clears the whole queue when its task says clearQueueOnStop (AutoAll_Core stop): it must not then.
do
    local p,t,q=setup(true,2)
    finish(p)
    mag.rounds,p.loose=5,0
    local state=admitted(p,t,q)
    finish(p)
    assert(Coexist.finishReload(p,state,true))
    assert(#q==1 and q[1].Type=="ISUnloadBulletsFromMagazine")
    local read=action(p,"ISReadABook")
    ISTimedActionQueue.add(read)
    AA.Reload.onStop(p)
    local kept=false
    for _,a in ipairs(q) do if a==read then kept=true end end
    assert(kept and not read.cancelled and not read.stopped,"Stop Training left the player's read alone")
    print("PASS Stop Training during the finishing unload keeps the player's own queued work")
end
do
    local gun=setmetatable({class="HandWeapon",getMagazineType=noop}, {__index=mag})
    local p,t,q=setup(true,2,gun)
    local state=admitted(p,t,q)
    finish(p)
    p.held={getID=function() return 84 end}
    assert(not Coexist.finishReload(p,state,true))
    assert(not AA.isRunning(p) and #q==0 and p.held:getID()==84, "keep the newly equipped primary item")
    print("PASS a deliberate weapon switch retires the interrupted firearm trainer")
end
do
    local p,t,q=setup(false,5)
    local other=player()
    function other:getPlayerNum() return 1 end
    assert(not Coexist.reloading(other,q), "split-screen slot")
    t.job="fill"
    assert(not Coexist.reloading(p,q), "the finite Fill Every Magazine job is distinct")
    t.job=nil
    local manual=care(p)
    assert(not Coexist.reloading(p,{manual}), "another owner's head")
    local getTask=AA.getTask
    AA.getTask=error
    assert(not Coexist.reloading(p,q), "broken optional getter")
    AA.getTask=getTask
    AA.opt=nil
    assert(not Coexist.reloading(p,q), "incomplete optional API")
    print("PASS ownership and compatibility")
end
