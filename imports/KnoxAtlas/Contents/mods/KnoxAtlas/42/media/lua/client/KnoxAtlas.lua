if KnoxAtlas and KnoxAtlas.installed then return KnoxAtlas end

local Bridge=require "KnoxAtlas/Bridge"
local Storage=require "KnoxAtlas/Storage"
local Settings=require "KnoxAtlas/Settings"
local App=require "KnoxAtlas/App"
local UI=require "KnoxAtlas/UI"
local TransferObserver=require "KnoxAtlas/TransferObserver"

KnoxAtlas={version="0.1.1",installed=true,apps={},detachers={},pending={},errors={},sessionSynchronized=false}
local Atlas=KnoxAtlas
local observers={}
local inputContexts={}

local function pack(...)
    return {n=select("#",...),...}
end

local function observeMethod(owner,name,after,before)
    if not owner or type(owner[name])~="function" then return end
    local original=owner[name]
    local record={owner=owner,name=name,original=rawget(owner,name),active=true}
    local wrapper=function(self,...)
        if not record.active then return original(self,...) end
        local args=pack(...)
        local captured
        if before then
            local ok,value=pcall(before,self,unpack(args,1,args.n))
            if ok then captured=value else print("KnoxAtlas observation preparation: "..tostring(value)) end
        end
        local results=pack(pcall(original,self,unpack(args,1,args.n)))
        if after then
            local ok,failure=pcall(after,self,captured,results[1],unpack(args,1,args.n))
            if not ok then print("KnoxAtlas observation: "..tostring(failure)) end
        end
        if not results[1] then error(results[2],0) end
        return unpack(results,2,results.n)
    end
    owner[name]=wrapper
    record.wrapper=wrapper
    observers[#observers+1]=record
end

local function installObservers()
    if Atlas.transferDetach then return end
    local function lootApp(page)
        local app=page and Atlas.apps[page.player or 0]
        if app and type(getPlayerLoot)=="function" and page==getPlayerLoot(app.playerNum) then return app end
    end
    local function workspaceApp(page)
        local app=lootApp(page)
        if app then return app end
        app=page and Atlas.apps[page.player or 0]
        if app and type(getPlayerInventory)=="function" and page==getPlayerInventory(app.playerNum) then return app end
    end
    local function inputFinished(page,captured,succeeded)
        if captured then inputContexts[captured.playerNum]=captured.previous end
        local app=workspaceApp(page)
        if app then
            if succeeded then app.bridge:validateInspection() else app.bridge:endInspection() end
        end
    end
    local function inputStarted(kind,accept)
        return function(page,...)
            if not workspaceApp(page) then return end
            if accept and not accept(...) then return end
            local playerNum=page.player or 0
            local captured={playerNum=playerNum,previous=inputContexts[playerNum]}
            inputContexts[playerNum]=kind
            return captured
        end
    end
    observeMethod(ISInventoryPage,"onBackpackClick",inputFinished,inputStarted("mouse"))
    observeMethod(ISInventoryPage,"onMouseWheel",inputFinished,inputStarted("mouse"))
    observeMethod(ISInventoryPage,"onJoypadDown",inputFinished,inputStarted("joypad",function(button)
        return Joypad and (button==Joypad.LBumper or button==Joypad.RBumper)
    end))
    observeMethod(ISInventoryPage,"onJoypadDirUp",inputFinished,inputStarted("joypad"))
    observeMethod(ISInventoryPage,"onJoypadDirDown",inputFinished,inputStarted("joypad"))
    local function selectionBefore(page,button)
        local app=lootApp(page)
        if app then
            local input=inputContexts[page.player or 0]
            return {app=app,container=page.inventoryPane and page.inventoryPane.inventory,
                request=input and button and app.bridge:inspectionSelectionAttempt(button.inventory,input)}
        end
    end
    local function selectionChanged(page,captured,succeeded)
        if not captured then return end
        local container=page.inventoryPane and page.inventoryPane.inventory
        if not captured.request and (not succeeded or container~=captured.container) then captured.app.bridge:endInspection("passive_selection_changed") end
        captured.app.bridge:validateInspection()
    end
    observeMethod(ISInventoryPage,"selectContainer",function(page,captured,succeeded,button)
        selectionChanged(page,captured,succeeded)
        local input=inputContexts[page.player or 0]
        if captured and input and button then
            captured.app.bridge:inspectionSelectionResult(captured.request,button.inventory,succeeded,input)
        end
    end,selectionBefore)
    observeMethod(ISInventoryPage,"setNewContainer",selectionChanged,selectionBefore)
    observeMethod(ISInventoryPage,"refreshBackpacks",selectionChanged,selectionBefore)
    local function endPage(page)
        local app=workspaceApp(page)
        local intent=app and app.bridge.inspectionIntent
        if app and (lootApp(page) or intent and intent.inputKind=="joypad") then app.bridge:endInspection() end
    end
    local function validatePage(page)
        local app=workspaceApp(page)
        if app then app.bridge:validateInspection() end
    end
    local function endPane(pane)
        local page=pane.inventoryPage
        if page and page.inventoryPane==pane then endPage(page) end
    end
    local function validatePane(pane)
        local page=pane.inventoryPage
        if page and page.inventoryPane==pane then validatePage(page) end
    end
    for _,name in ipairs({"close","collapseNow","removeFromUIManager"}) do
        observeMethod(ISInventoryPage,name,validatePage,endPage)
    end
    observeMethod(ISInventoryPage,"setVisible",validatePage,function(page,visible)
        if visible==false then endPage(page) end
    end)
    observeMethod(ISInventoryPage,"onToggleVisible",validatePage,endPage)
    local function validateWorkspace(page)
        local app=workspaceApp(page)
        if app then app.bridge:validateInspection() end
    end
    observeMethod(ISInventoryPage,"onLoseJoypadFocus",validateWorkspace,validateWorkspace)
    observeMethod(ISInventoryPane,"setVisible",validatePane,function(pane,visible)
        if visible==false then endPane(pane) end
    end)
    observeMethod(ISInventoryPane,"removeFromUIManager",validatePane,endPane)
    observeMethod(ISUIHandler,"setVisibleAllUI",nil,function(visible)
        if visible==false then
            for _,app in pairs(Atlas.apps) do
                if app.bridge.inspectionIntent then app.bridge:endInspection() end
            end
        end
    end)
    Atlas.transferDetach,Atlas.transferForget=TransferObserver.install(function(playerNum) return Atlas.apps[playerNum] end)
end

local function closeSlot(playerNum)
    local app=Atlas.apps[playerNum]
    if not app then return end
    if Atlas.transferForget then Atlas.transferForget(playerNum) end
    local detach=Atlas.detachers[playerNum]
    if detach then pcall(detach) end
    app:shutdown()
    app.actor=nil
    Atlas.apps[playerNum]=nil; Atlas.detachers[playerNum]=nil
end

local function start(playerNum,globalOverride)
    playerNum=playerNum or 0
    local previous=Atlas.apps[playerNum]
    if previous then
        local character,quality=previous.bridge:characterIdentity()
        if previous.running and previous.actor==previous.bridge:player() and previous.scope.character==character
            and previous.scope.characterIdentityQuality==quality then return previous end
        closeSlot(playerNum)
    end
    local bridge=Bridge.new(playerNum)
    if not bridge:player() then bridge:shutdown(); return nil end
    bridge:advance()
    local io=bridge:storageIO()
    local globals,globalFailure=Storage.new(io,{id="global"})
    if not globals then error(globalFailure) end
    local prefs,prefsStatus=globals:load("settings")
    local globalRecovery=prefsStatus and prefsStatus.readOnly and {value=prefs,status=prefsStatus} or nil
    local globalValues=not globalRecovery and (globalOverride or prefs and prefs.values) or {}
    local effectiveGlobal=Settings.resolve(globalValues)
    local scope=bridge:scope(effectiveGlobal["privacy.profile"])
    local storage,failure=Storage.new(io,scope.storageIdentity or scope)
    if not storage then error(failure) end
    local publicStore,publicFailure=Storage.new(io,{id="dataset:"..bridge.build..":"..scope.maps..":"..scope.mods})
    if not publicStore then error(publicFailure) end
    local app=App.new(bridge,storage,{globalStore=globals,publicStore=publicStore,global=globalValues,globalRecovery=globalRecovery})
    app.playerNum=playerNum
    app.actor=bridge:player()
    Atlas.apps[playerNum]=app
    Atlas.detachers[playerNum]=UI.install(app)
    installObservers()
    print("KnoxAtlas client initialized player="..playerNum.." build="..bridge.build.." scope="..scope.id)
    return app
end

function Atlas.getApp(playerNum) return Atlas.apps[playerNum or 0] end

function Atlas.open(playerNum)
    local app=start(playerNum)
    if app then return UI.open(app) end
    return false
end

function Atlas.diagnostics(playerNum)
    local app=Atlas.apps[playerNum or 0]
    if not app then return {version=Atlas.version,initialized=false} end
    return {version=Atlas.version,initialized=true,viewRevision=app.revision,
        capabilities=app.bridge:capabilities(),jobs=app.scheduler:status(),errors=app.diagnosticMessages}
end

local function shutdown()
    if Bridge.releaseAllRoadCaches then Bridge.releaseAllRoadCaches() end
    for playerNum in pairs(Atlas.apps) do
        local ok,failure=pcall(closeSlot,playerNum)
        if not ok then print("KnoxAtlas shutdown: "..tostring(failure)) end
    end
    Atlas.apps={}; Atlas.detachers={}; Atlas.pending={}
    Atlas.sessionSynchronized=false
    for _,record in ipairs(observers) do
        record.active=false
        if record.owner[record.name]==record.wrapper then record.owner[record.name]=record.original end
    end
    observers={}
    inputContexts={}
    if Atlas.transferDetach then Atlas.transferDetach(); Atlas.transferDetach=nil end
    Atlas.transferForget=nil
end

if type(ISServerDisconnectUI_OnServerDisconnectUI)~="function" then require "ISUI/ISServerDisconnectUI" end
local disconnectUI=ISServerDisconnectUI_OnServerDisconnectUI
ISServerDisconnectUI_OnServerDisconnectUI=function(...)
    shutdown()
    return disconnectUI(...)
end

local function tick()
    for playerNum in pairs(Atlas.pending) do
        local ok,failure=pcall(start,playerNum)
        if ok and failure then Atlas.pending[playerNum]=nil
        elseif not ok and Atlas.errors[playerNum]~=tostring(failure) then
            Atlas.errors[playerNum]=tostring(failure); print("KnoxAtlas initialization: "..tostring(failure))
        end
    end
    for playerNum,app in pairs(Atlas.apps) do
        if app.profileChangeRequested then
            local values=App.copy(app.prefs.global)
            values["privacy.profile"]=app.settings["privacy.profile"]
            closeSlot(playerNum)
            local ok,replacement=pcall(start,playerNum,values)
            if not ok then Atlas.errors[playerNum]=tostring(replacement); Atlas.pending[playerNum]=true end
        else
            local ok,failure=pcall(function() app:tick() end)
            if not ok then app:_error("Runtime",failure) end
            local drawn,drawFailure=pcall(UI.update,app)
            if not drawn then app:_error("Map workspace",drawFailure) end
        end
    end
end

Events.OnCreatePlayer.Add(function(playerNum)
    if type(isIngameState)=="function" and isIngameState()==false then Bridge.new(playerNum or 0):bootstrapRoadCache() end
    Atlas.pending[playerNum or 0]=true
end)
Events.OnConnected.Add(function() Atlas.sessionSynchronized=true end)
Events.OnGameStart.Add(function() Atlas.pending[0]=true end)
local function containerLocationChanged(object,reason)
    for _,app in pairs(Atlas.apps) do app.bridge:containerLocationChanged(object,reason) end
end
if Events.OnObjectAboutToBeRemoved then Events.OnObjectAboutToBeRemoved.Add(function(object) containerLocationChanged(object,"observed_object_removal") end) end
if Events.OnObjectAdded then Events.OnObjectAdded.Add(function(object) containerLocationChanged(object,"observed_object_addition") end) end
if Events.LoadGridsquare then Events.LoadGridsquare.Add(function(square) containerLocationChanged(square,"loaded_tile_continuity_changed") end) end
if Events.ReuseGridsquare then Events.ReuseGridsquare.Add(function(square) containerLocationChanged(square,"observed_square_reuse") end) end
local tickEvent=Events.OnTickEvenPaused or Events.OnTick
tickEvent.Add(tick)
Events.OnMainMenuEnter.Add(shutdown)
if Events.OnSave then Events.OnSave.Add(function() for _,app in pairs(Atlas.apps) do app:flush() end end) end
if Events.OnPostSave then Events.OnPostSave.Add(shutdown) end
if Events.OnDisconnect then Events.OnDisconnect.Add(shutdown) end
if type(getPlayer)=="function" and getPlayer() then Atlas.pending[0]=true end

return Atlas
