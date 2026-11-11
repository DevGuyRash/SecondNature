if package and package.path then package.path="./Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end

local realRequire=require
local Bridge=realRequire("KnoxAtlas/Bridge")
local callbacks,players,pages,focus={},{},{},{}
local wall,frameSeconds,reads,requests,cases,polls,nativeRequests=0,0,0,0,0,0,0
local function pack(...) return {n=select("#",...),...} end
local function check(name,run)
    run()
    assert(reads==polls,"Only explicit observation polls may enumerate the direct inventory list, once per poll")
    assert(requests==nativeRequests,"Observation hooks cannot add requests to the native selection protocol")
    cases=cases+1
    print("PASS "..name)
end
local function ended(bridge,message)
    assert(bridge.inspectionIntent==nil and bridge.inspection==nil and bridge.mobileInspection==nil,message)
end

Events={}
for _,name in ipairs({"OnCreatePlayer","OnConnected","OnGameStart","OnTickEvenPaused","OnMainMenuEnter","OnSave","OnPostSave","OnDisconnect"}) do
    Events[name]={Add=function(fn) callbacks[name]=fn end}
end
getPlayer=function() return nil end
getSpecificPlayer=function(playerNum) return players[playerNum] end
getPlayerLoot=function(playerNum) return pages[playerNum] and pages[playerNum].loot end
getPlayerInventory=function(playerNum) return pages[playerNum] and pages[playerNum].inventory end
getFocusForPlayer=function(playerNum) return focus[playerNum] end
setJoypadFocus=function(playerNum,page) focus[playerNum]=page end
getTimestampMs=function() return wall end
getGameVersion=function() return "42.22.2" end
getGameTime=function() return {getRealworldSecondsSinceLastUpdate=function() return frameSeconds end,getWorldAgeHours=function() return 1 end} end
isClient=function() return true end
isGamePaused=function() return false end
local loadedSquares={}
getCell=function() return {getGridSquare=function(_,x,y,z) return loadedSquares[x..":"..y..":"..z] end} end
instanceof=function(object,class) return object and object.nativeClass==class or false end
Joypad={AButton=1,YButton=4,LBumper=5,RBumper=6}

local NativeElement={}
function NativeElement:isVisible() return self.visible end
function NativeElement:isReallyVisible() return self.visible and self.reallyVisible end
function NativeElement:setVisible(visible)
    if self.beforeMutation then self.beforeMutation() end
    self.visible=visible
end
function NativeElement:removeFromUIManager()
    if self.beforeMutation then self.beforeMutation() end
    self.removed=true
end
ISInventoryPane=setmetatable({},{__index=NativeElement})
ISInventoryPage=setmetatable({},{__index=NativeElement})
function ISInventoryPage:refreshBackpacks()
    if self.refreshSelection then self.inventoryPane.inventory=self.refreshSelection end
end
local nativeRefresh=ISInventoryPage.refreshBackpacks
ISInventoryPage.refreshBackpacks=function(self,...)
    self.refreshArgs=pack(...)
    nativeRefresh(self)
    return nil,"existing-mod-return",nil
end
function ISInventoryPage:selectContainer(button)
    self.selectionCalls=(self.selectionCalls or 0)+1
    if button.inventory~=self.inventoryPane.lastinventory and button.locked then return end
    self.inventoryPane.lastinventory=button.inventory
    self.inventoryPane.inventory=button.inventory
    if not button.inventory.explored then
        nativeRequests=nativeRequests+1
        button.inventory:requestServerItemsForContainer()
        button.inventory.explored=true
    end
    self:refreshBackpacks()
end
function ISInventoryPage:selectNextContainer() self:selectContainer(self.nextButton) end
function ISInventoryPage:selectPrevContainer() self:selectContainer(self.prevButton) end
function ISInventoryPage:onBackpackClick(button,...)
    self.clickArgs=pack(...)
    if self.clickAction then self.clickAction(self) end
    self:selectContainer(button)
    if self.clickFailure then error(self.clickFailure,0) end
end
function ISInventoryPage:onBackpackMouseUp()
    self.onclick(self.target,self)
    self.afterCachedClick()
    self.target:onBackpackClick(self)
end
function ISInventoryPage:onMouseWheel(delta)
    if not self.cycle then return false end
    if delta<0 then self:selectPrevContainer() else self:selectNextContainer() end
    return true
end
function ISInventoryPage:onJoypadDown(button)
    if self.joypadFailure then error(self.joypadFailure,0) end
    if button==Joypad.AButton then focus[self.player]={joyfocus=true} end
    if button==Joypad.YButton then setJoypadFocus(self.player,nil) end
    if button~=Joypad.LBumper and button~=Joypad.RBumper then return end
    local target=button==Joypad.LBumper and getPlayerInventory(self.player) or getPlayerLoot(self.player)
    if self.shoulderMode==1 then target:selectNextContainer()
    elseif self.shoulderMode==2 then
        if button==Joypad.LBumper then self:selectPrevContainer() else self:selectNextContainer() end
    elseif self.shoulderMode==3 then setJoypadFocus(self.player,target) end
end
function ISInventoryPage:onJoypadDirUp(data)
    if self.shoulderMode==3 and data.shoulder then
        local target=data.shoulder=="left" and getPlayerInventory(self.player) or getPlayerLoot(self.player)
        target:selectPrevContainer()
    end
end
function ISInventoryPage:onJoypadDirDown(data)
    if self.shoulderMode==3 and data.shoulder then
        local target=data.shoulder=="left" and getPlayerInventory(self.player) or getPlayerLoot(self.player)
        target:selectNextContainer()
    end
end
function ISInventoryPage:setNewContainer(container) self.inventoryPane.inventory=container end
function ISInventoryPage:close()
    self:setVisible(false)
    if self.beforeFocusChange then self.beforeFocusChange() end
    setJoypadFocus(self.player,nil)
end
function ISInventoryPage:collapseNow()
    if self.beforeMutation then self.beforeMutation() end
    self.isCollapsed=true
end
function ISInventoryPage:onToggleVisible() end
function ISInventoryPage:onLoseJoypadFocus() self.joyfocus=nil end
ISUIHandler={setVisibleAllUI=function(visible)
    for _,pair in pairs(pages) do
        for _,page in pairs(pair) do
            if page.beforeMutation then page.beforeMutation() end
            page.visible=visible
        end
    end
end}

local cachedClick,cachedClose=ISInventoryPage.onBackpackClick,ISInventoryPage.close
local function page(playerNum)
    local value=setmetatable({player=playerNum,visible=true,reallyVisible=true,isCollapsed=false,joyfocus=true,shoulderMode=1},{__index=ISInventoryPage})
    value.inventoryPane=setmetatable({inventoryPage=value,visible=true,reallyVisible=true},{__index=ISInventoryPane})
    return value
end
for playerNum=0,1 do
    players[playerNum]={getDescriptor=function() return {getID=function() return playerNum+1 end} end}
    pages[playerNum]={inventory=page(playerNum),loot=page(playerNum)}
    focus[playerNum]=pages[playerNum].loot
end
ISServerDisconnectUI_OnServerDisconnectUI=function(...) return ... end
require=function(name)
    if name=="KnoxAtlas/Storage" then return {new=function() return {load=function() return nil end} end} end
    if name=="KnoxAtlas/App" then return {new=function(bridge)
        return {bridge=bridge,scope=bridge:scope("default"),running=true,shutdown=function(self) self.bridge:shutdown() end}
    end} end
    if name=="KnoxAtlas/UI" then return {install=function() return function() end end,open=function(app) return app end} end
    if name=="KnoxAtlas/TransferObserver" then return {install=function() return function() end,function() end end} end
    return realRequire(name)
end
KnoxAtlas=nil
local atlas=realRequire("KnoxAtlas")
require=realRequire
local app=assert(atlas.open(0))
local other=assert(atlas.open(1))
assert(getmetatable(app.bridge)==Bridge,"The observer contract must use the actual Bridge")
local loot,inventory=pages[0].loot,pages[0].inventory
local b=app.bridge
local settings={["memory.dwellSeconds"]=1,["memory.settleMs"]=0}
local function poll()
    polls=polls+1
    if b.lastInspectionReadRaw and wall-b.lastInspectionReadRaw<200 then
        local elapsed=200-(wall-b.lastInspectionReadRaw)
        wall=wall+elapsed;frameSeconds=elapsed/1000;b:advance();frameSeconds=0
    end
    return b:inventoryObservation(settings).derivedSettledSample
end

local function container(kind,index)
    local value={explored=false}
    local square={getX=function() return 100+index end,getY=function() return 200 end,getZ=function() return 0 end}
    local chunk={}
    square.getChunk=function() return chunk end
    loadedSquares[(100+index)..":200:0"]=square
    local parent={getObjectIndex=function() return index end,getSquare=function() return square end,
        getContainerIndex=function() return 0 end,getContainerByIndex=function() return value end}
    square.getObjects=function() return {[index+1]=parent} end
    function value:getType() return kind=="vehicle" and "TruckBed" or "crate" end
    function value:getParent() return parent end
    function value:isInCharacterInventory() return false end
    function value:requestServerItemsForContainer() requests=requests+1 end
    function value:getItems()
        reads=reads+1
        return {size=function() return 1 end,get=function() return {getFullType=function() return "Base.Bandaid" end} end}
    end
    if kind=="vehicle" then
        parent.nativeClass="BaseVehicle"
        parent.getCurrentSquare=function() return square end
        parent.isRemovedFromWorld=function() return false end
        parent.getMovingObjectIndex=function() return 0 end
        square.getMovingObjects=function() return {parent} end
        local part={getIndex=function() return 0 end,getVehicle=function() return parent end,getItemContainer=function() return value end}
        parent.getPartByIndex=function() return part end
        value.isVehiclePart=function() return true end
        value.getVehiclePart=function() return part end
    end
    return {inventory=value}
end
local fixed,mobile,second=container("fixture",0),container("vehicle",1),container("fixture",2)
local function reset()
    b:endInspection()
    for _,pair in pairs(pages) do
        for _,value in pairs(pair) do
            value.visible=true;value.reallyVisible=true;value.isCollapsed=false;value.joyfocus=true;value.shoulderMode=1
            value.inventoryPane.visible=true;value.inventoryPane.reallyVisible=true
            value.beforeMutation=nil;value.beforeFocusChange=nil;value.inventoryPane.beforeMutation=nil
            value.refreshSelection=nil;value.clickAction=nil;value.clickFailure=nil;value.joypadFailure=nil;value.cycle=nil
        end
    end
    focus[0]=loot;focus[1]=pages[1].loot
    loot.nextButton=second;loot.prevButton=fixed
    inventory.nextButton=fixed;inventory.prevButton=second
end
local function advance(ms)
    wall=wall+ms;frameSeconds=ms/1000
    b:advance()
    frameSeconds=0
end
local function start(button,kind)
    reset()
    if kind=="joypad" then
        loot.nextButton=button
        loot:onJoypadDown(Joypad.RBumper)
    else loot:onBackpackClick(button) end
    assert(b.inspectionIntent,"A genuine native selection must open an inspection")
end

check("passive selection, refresh, context-only buttons, and unmodified directions start no inspection",function()
    reset()
    loot:selectContainer(fixed)
    loot:setNewContainer(second.inventory)
    loot.refreshSelection=fixed.inventory;loot:refreshBackpacks();loot.refreshSelection=nil
    loot:onJoypadDown(Joypad.AButton)
    focus[0]=loot
    loot:onJoypadDirUp({});loot:onJoypadDirDown({})
    ended(b,"Passive native UI and context activity must not claim deliberate inspection")
end)

check("native wheel cycling alone can begin inspection",function()
    reset()
    assert(loot:onMouseWheel(1)==false)
    ended(b,"A scroll without native container selection cannot begin inspection")
    loot.cycle=true
    assert(loot:onMouseWheel(1)==true and b.inspectionIntent)
    local _,selected=b:validateInspection()
    assert(selected==second.inventory,"Cycling must observe the selected native target")
end)

check("a genuine click rejected by native selection cannot authorize speculative contents",function()
    reset()
    loot:selectContainer(fixed)
    second.locked=true
    loot:onBackpackClick(second)
    second.locked=nil
    ended(b,"Only the actual native selected target can begin inspection")
end)

check("cached mouse callback first selects passively, then current native mouse-up dispatch begins inspection",function()
    reset()
    local calls=loot.selectionCalls or 0
    mobile.onclick=cachedClick;mobile.target=loot
    mobile.afterCachedClick=function() ended(b,"The cached onclick alone has no genuine input context") end
    ISInventoryPage.onBackpackMouseUp(mobile)
    assert(loot.selectionCalls==calls+2 and b.inspectionIntent and b.mobileInspection,
        "The native two-call route must retain the second genuine selection")
end)

for _,entry in ipairs({{name="fixed",button=fixed},{name="mobile",button=mobile}}) do
    check(entry.name.." same-open selection preserves dwell, visit, and replacement identity",function()
        start(entry.button)
        local initialReads,initialRequests=reads,requests
        assert(poll()==nil,"The independently configured one-second dwell has not elapsed")
        assert(reads==initialReads+1,"A single allowed observation poll reads the direct list once")
        advance(500)
        loot:onBackpackClick(entry.button)
        assert(reads==initialReads+1 and requests==initialRequests,"Observer hooks add no enumeration or request")
        advance(500)
        local first=assert(poll(),"A duplicate click cannot restart the one-second dwell")
        assert(first.counts["Base.Bandaid"]==1 and first.countsComplete and first.countSemantics=="direct_item_entries")
        local originalStart,token=first.inspectionStartedSessionMs,first.locator.replacementToken
        loot.nextButton=entry.button
        loot:onJoypadDown(Joypad.RBumper)
        local repeated=assert(poll())
        assert(repeated.inspectionId==first.inspectionId and repeated.inspectionStartedSessionMs==originalStart
            and repeated.locator.replacementToken==token,"A genuine same-target input change preserves the existing visit")
        loot:onJoypadDown(Joypad.AButton)
        ended(b,"The duplicate's joypad origin must take effect before context focus leaves the workspace")
    end)
end

check("mouse input replaces joypad focus policy without replacing the current visit",function()
    start(fixed,"joypad")
    poll();advance(1000)
    local first=assert(poll())
    loot:onBackpackClick(fixed)
    focus[0]={joyfocus=true};loot:onLoseJoypadFocus()
    local current=assert(poll())
    assert(current.inspectionId==first.inspectionId,"A same-target mouse click removes the controller focus condition")
end)

check("mode-one inventory shoulder observes the other loot page",function()
    reset();focus[0]=inventory;loot.nextButton=mobile
    inventory:onJoypadDown(Joypad.RBumper)
    local _,selected=b:validateInspection()
    assert(selected==mobile.inventory and b.mobileInspection,"Native mode one can select loot while inventory retains focus")
end)

check("mode-two shoulder and mode-three focus-only presses follow native selection",function()
    reset();loot.shoulderMode=2
    loot:onJoypadDown(Joypad.LBumper)
    local _,selected=b:validateInspection()
    assert(selected==fixed.inventory,"Mode two previous selection is a deliberate inspection")
    b:endInspection();inventory.shoulderMode=3;focus[0]=inventory
    inventory:onJoypadDown(Joypad.RBumper)
    assert(focus[0]==loot)
    ended(b,"A mode-three bumper changes focus without selecting a container")
end)

for _,direction in ipairs({"onJoypadDirUp","onJoypadDirDown"}) do
    check("mode-three "..direction.." observes only the native shoulder selection",function()
        reset();focus[0]=inventory;inventory.shoulderMode=3
        loot.prevButton=mobile;loot.nextButton=mobile
        inventory[direction](inventory,{shoulder="right"})
        local _,selected=b:validateInspection()
        assert(selected==mobile.inventory,"The other page's native selection must inherit the player's genuine input")
        b:endInspection()
        inventory[direction](inventory,{shoulder="left"})
        ended(b,"Selecting only the player's own inventory does not open a loot inspection")
    end)
end

for _,method in ipairs({"selectContainer","setNewContainer","refreshBackpacks"}) do
    check("passive "..method.." changes end the current visit without starting another",function()
        start(mobile)
        local beforeReads,beforeRequests=reads,requests
        if method=="selectContainer" then
            second.inventory.explored=true
            loot:selectContainer(second)
        elseif method=="setNewContainer" then loot:setNewContainer(second.inventory)
        else loot.refreshSelection=second.inventory;loot:refreshBackpacks() end
        ended(b,"A passive target change must release the former inspection immediately")
        assert(reads==beforeReads and requests==beforeRequests,"Inspection invalidation adds no reads or network requests")
    end)
end

for _,focused in ipairs({"inventory","loot"}) do
    for _,method in ipairs({"setVisible","cachedClose"}) do
        check("inventory "..method.." ends joypad inspection before native mutation with "..focused.." focus",function()
            start(mobile,"joypad");focus[0]=pages[0][focused]
            inventory.beforeMutation=function() ended(b,"Inventory validity must end before native visibility changes") end
            inventory.beforeFocusChange=function() ended(b,"A cached close must end inspection before clearing authoritative focus") end
            if method=="cachedClose" then cachedClose(inventory) else inventory:setVisible(false) end
            ended(b,"Inventory hide releases every active inspection reference")
            inventory.beforeMutation=nil;inventory.visible=true;focus[0]=pages[0][focused]
            b:advance()
            ended(b,"A hide and reopen between polls cannot revive a cleared inspection")
        end)
    end
end

check("a separate inventory hide preserves a mouse-origin loot visit",function()
    start(mobile)
    local token=b.mobileInspection.token
    inventory:setVisible(false)
    assert(b.inspectionIntent and b.mobileInspection.token==token,"Mouse inspection depends on the visible loot page and pane")
end)

for _,entry in ipairs({
    {name="loot page hide",apply=function() loot:setVisible(false) end,target=function() return loot end},
    {name="loot page close",apply=function() loot:close() end,target=function() return loot end},
    {name="loot collapse",apply=function() loot:collapseNow() end,target=function() return loot end},
    {name="loot removal",apply=function() loot:removeFromUIManager() end,target=function() return loot end},
    {name="loot pane hide",apply=function() loot.inventoryPane:setVisible(false) end,target=function() return loot.inventoryPane end},
    {name="loot pane removal",apply=function() loot.inventoryPane:removeFromUIManager() end,target=function() return loot.inventoryPane end},
    {name="global native hide",apply=function() ISUIHandler.setVisibleAllUI(false) end,target=function() return loot end},
}) do
    check(entry.name.." clears lifetime before native mutation and cannot resurrect on show",function()
        start(mobile)
        entry.target().beforeMutation=function() ended(b,"Loot lifetime must end before the native operation") end
        entry.apply()
        ended(b,"The ended mobile inspection must release its native reference")
        entry.target().beforeMutation=nil
        loot:setVisible(true);loot.inventoryPane:setVisible(true);loot.isCollapsed=false;focus[0]=loot
        if entry.name=="global native hide" then ISUIHandler.setVisibleAllUI(true) end
        b:advance()
        ended(b,"Showing or expanding alone cannot recreate genuine input")
        loot:onBackpackClick(mobile)
        assert(b.inspectionIntent and b.mobileInspection,"A later genuine native selection can begin a fresh inspection")
    end)
end

check("real visibility and workspace focus changes invalidate on native completion",function()
    start(mobile,"joypad");focus[0]=inventory
    loot:onLoseJoypadFocus()
    assert(b.inspectionIntent,"An authoritative focus transition within the workspace retains valid inspection")
    inventory.reallyVisible=false;inventory:onToggleVisible()
    ended(b,"An actually obscured focused workspace page cannot authorize joypad inspection")
    start(mobile);loot.inventoryPane.reallyVisible=false;loot:onToggleVisible()
    ended(b,"Native real visibility of the loot pane is required for every input kind")
end)

check("stale and unrelated pages cannot mutate another player's inspection",function()
    reset()
    local foreign=pages[1].loot
    loot.clickAction=function() foreign:selectContainer(second) end
    loot:onBackpackClick(mobile);loot.clickAction=nil
    ended(other.bridge,"One player's genuine input does not authorize another player's passive native selection")
    foreign:onBackpackClick(fixed)
    assert(other.bridge.inspectionIntent,"The second player has an independent genuine inspection")
    local token=b.mobileInspection.token
    local stale=page(0)
    stale.inventoryPane.inventory=mobile.inventory
    stale:setVisible(false);stale:onBackpackClick(second)
    foreign:setVisible(false)
    assert(b.inspectionIntent and b.mobileInspection.token==token,"Exact native page identity isolates player zero")
    ended(other.bridge,"Player one hide ends only player one's inspection")
end)

check("native nil argument and return arity survive observation",function()
    reset()
    local values=pack(loot:refreshBackpacks(nil,"native-argument",nil))
    assert(loot.refreshArgs.n==3 and loot.refreshArgs[1]==nil and loot.refreshArgs[2]=="native-argument" and loot.refreshArgs[3]==nil,
        "Native methods receive every nil argument")
    assert(values.n==3 and values[1]==nil and values[2]=="existing-mod-return" and values[3]==nil,"Existing native-method wrappers retain trailing nil returns")
    assert(pack(loot:onBackpackClick(fixed,nil,"click-argument",nil)).n==0,"A native void callback remains void")
    assert(loot.clickArgs.n==3 and loot.clickArgs[2]=="click-argument","Genuine input wrappers also retain nil arguments")
end)

check("native errors retain their exact value and clear the failed input context",function()
    reset()
    local failure={native=true}
    loot.clickFailure=failure
    local direct=pack(pcall(error,failure,0))
    local result=pack(pcall(loot.onBackpackClick,loot,mobile))
    assert(result.n==direct.n and result[1]==false and result[2]==failure,"Observation must rethrow the exact native error value")
    ended(b,"Failed native input releases the inspection it could not complete")
    loot.clickFailure=nil;loot:selectContainer(mobile)
    ended(b,"A subsequent passive selection cannot inherit failed genuine input")
end)

check("a nested input error restores the outer genuine input context",function()
    reset()
    local failure={nested=true}
    loot.clickAction=function(self)
        self.joypadFailure=failure
        local ok,value=pcall(self.onJoypadDown,self,Joypad.RBumper)
        self.joypadFailure=nil
        assert(not ok and value==failure)
    end
    loot:onBackpackClick(mobile)
    loot.clickAction=nil
    assert(b.inspectionIntent,"The outer mouse selection survives a caught nested native error")
    focus[0]={joyfocus=true};loot:onLoseJoypadFocus()
    assert(b.inspectionIntent,"The restored outer input is mouse input, so controller focus is irrelevant")
end)

check("detachment preserves composed callbacks, restores inherited ownership, and disables retained wrappers",function()
    reset()
    local retained=ISInventoryPage.onBackpackClick
    local composedCalls=0
    local composed=function(self,...)
        composedCalls=composedCalls+1
        return retained(self,...)
    end
    ISInventoryPage.onBackpackClick=composed
    callbacks.OnMainMenuEnter()
    assert(ISInventoryPage.onBackpackClick==composed,"Shutdown preserves a later mod's composed callback")
    assert(rawget(ISInventoryPage,"setVisible")==nil and rawget(ISInventoryPage,"removeFromUIManager")==nil
        and rawget(ISInventoryPane,"setVisible")==nil,"Shutdown restores the inherited native method slots")
    ended(b,"Shutdown ends the original inspection owner")
    app=assert(atlas.open(0));b=app.bridge
    retained(loot,mobile)
    ended(b,"A retained detached wrapper is a passive call even after a new app starts")
    loot:onBackpackClick(mobile)
    assert(composedCalls==1 and b.inspectionIntent,"Reinstallation composes with the preserved callback")
    local result=pack(ISServerDisconnectUI_OnServerDisconnectUI(nil,"disconnect",nil))
    assert(result.n==3 and result[1]==nil and result[2]=="disconnect" and result[3]==nil,"Disconnect forwarding preserves native arguments and arity")
    ended(b,"Disconnect releases the new inspection owner")
    assert(atlas.getApp(0)==nil and atlas.getApp(1)==nil,"Disconnected apps cannot retain inspection owners")
end)

return "PASS "..cases.." inspection adapter lifecycle contracts; actual controller, immediate game ordering, and reconnect remain native pending"
