local Bridge=require "KnoxAtlas/Bridge"
local TransferObserver={}
local sequence=0
local MAX_ACTIONS=16
local MAX_ITEMS=128

local function pack(...)
    return {n=select("#",...),...}
end

local function nativeClient()
    if type(isClient)~="function" then return nil end
    local value=isClient()
    if type(value)=="boolean" then return value end
end

local function nativeConfirmed(id)
    if type(id)~="number" or id==0 then return false end
    if type(isItemTransactionDone)~="function" or type(isItemTransactionRejected)~="function" then return false end
    return isItemTransactionDone(id)==true and isItemTransactionRejected(id)==false
end

local function batchItems(action)
    local queued=action.queueList and action.queueList[1]
    local items=queued and queued.items
    if type(items)~="table" or #items==0 or #items>MAX_ITEMS then return nil end
    local result={}
    for _,item in ipairs(items) do result[#result+1]=item end
    return result
end

local function entries(items,source)
    if not items then return nil end
    local result={}
    for _,item in ipairs(items) do
        local id=Bridge.call(item,"getFullType")
        if type(id)~="string" then return nil end
        local instanceId=Bridge.call(item,"getID")
        if type(instanceId)~="number" and type(instanceId)~="string" then instanceId=nil end
        result[#result+1]={id=id,instanceId=instanceId,wasSource=Bridge.call(item,"getContainer")==source}
    end
    return result
end

local function matches(expected,actual)
    if not expected or not actual or #expected~=#actual then return false end
    for index,item in ipairs(expected) do
        local value=actual[index]
        if item.id~=value.id or item.instanceId~=value.instanceId then return false end
    end
    return true
end

local function invoke(original,action,...)
    return pack(pcall(original,action,...))
end

local function returned(result)
    if not result[1] then error(result[2],0) end
    return unpack(result,2,result.n)
end

function TransferObserver.install(getApp)
    require "TimedActions/ISInventoryTransferAction"
    local owner=ISInventoryTransferAction
    if type(getApp)~="function" or type(owner)~="table" then return function() end end
    local pending,frames,hooks={},{},{}
    local activeCount=0
    local attached=true

    local function current(action)
        local playerNum=Bridge.call(action.character,"getPlayerNum")
        if type(playerNum)~="number" then return nil end
        return getApp(playerNum),playerNum
    end

    local function release(action)
        if pending[action] then activeCount=activeCount-1 end
        pending[action]=nil
        frames[action]=nil
    end

    local function capture(action,items)
        local app,playerNum=current(action)
        if not attached or not app or not app.bridge or not app.scope then return nil end
        local values=entries(items or batchItems(action),action.srcContainer)
        if not values or action.srcContainer==action.destContainer or nativeClient()==nil then return nil end
        sequence=sequence+1
        local clock=app.bridge:clock()
        local value={id="native-transfer:"..tostring(clock.sessionId or app.bridge.sessionId)..":"..sequence,
            playerNum=playerNum,scopeId=app.scope.id,sessionId=clock.sessionId or app.bridge.sessionId,
            transactionId=action.transactionId,items=values,network=nativeClient(),sides={}}
        local beforeAvailable=true
        for _,item in ipairs(values) do if not item.wasSource then beforeAvailable=false end end
        for index,container in ipairs({action.srcContainer,action.destContainer}) do
            value.sides[index]={locator=app.bridge:containerLocator(container),
                beforeCounts=beforeAvailable and app.bridge:containerCounts(container) or nil}
        end
        return value
    end

    local function remember(action)
        local value=capture(action)
        if not value then release(action); return end
        if not pending[action] then
            if activeCount>=MAX_ACTIONS then return end
            activeCount=activeCount+1
        end
        pending[action]=value
    end

    local function report(action,frame)
        local value=frame.batch
        if not value or not frame.items then return end
        local app,playerNum=current(action)
        if not app or not app.bridge or not app.scope or playerNum~=value.playerNum or app.scope.id~=value.scopeId then return end
        local clock=app.bridge:clock()
        if (clock.sessionId or app.bridge.sessionId)~=value.sessionId then return end
        if value.network and not frame.confirmed then return end
        local deltas={}
        for index,item in ipairs(frame.items) do
            local expected=value.items[index]
            local arrived=item
            local sourceCleared=true
            if value.network then
                arrived=expected and expected.instanceId and
                    Bridge.call(action.destContainer,"getItemWithID",expected.instanceId)
                sourceCleared=expected and expected.instanceId and
                    Bridge.call(action.srcContainer,"containsID",expected.instanceId)==false
            end
            if expected and (value.network or expected.wasSource)
                and sourceCleared and Bridge.call(arrived,"getFullType")==expected.id
                and Bridge.call(arrived,"getContainer")==action.destContainer then
                deltas[expected.id]=(deltas[expected.id] or 0)+1
            end
        end
        local any=false
        for _ in pairs(deltas) do any=true; break end
        if not any then return end
        for index,container in ipairs({action.srcContainer,action.destContainer}) do
            local side=value.sides[index]
            local locator=app.bridge:containerLocator(container)
            local after=app.bridge:containerCounts(container)
            if side and locator and after and side.locator and side.locator.id==locator.id then
                local sign=index==1 and -1 or 1
                local signed={}
                for id,count in pairs(deltas) do signed[id]=sign*count end
                app:observeTransfer({id=value.id..":"..sign,scopeId=value.scopeId,playerNum=value.playerNum,
                    sessionId=value.sessionId,locator=locator,confirmed=true,playerOrigin=true,
                    deltas=signed,beforeCounts=side.beforeCounts,afterCounts=after,
                    gameHours=clock.gameHours,sessionMs=clock.sessionMs,
                    source=value.network and "native_item_transaction" or "native_inventory_transfer",
                    confirmation=value.network and "server_transaction_done" or "singleplayer_transfer_complete",
                    nativeTransactionId=value.network and value.transactionId or nil,
                    sync=value.network and "stabilized" or "verified",countSemantics="direct_item_entries"})
            end
        end
    end

    local function wrap(name,before,after)
        local original=owner[name]
        if type(original)~="function" then return end
        local wrapper=function(action,...)
            if not attached then return original(action,...) end
            local frame
            if before then
                local ok,value=pcall(before,action)
                if ok then frame=value end
            end
            local result=invoke(original,action,...)
            if result[1] and after then pcall(after,action,frame) end
            if not result[1] then release(action) end
            return returned(result)
        end
        owner[name]=wrapper
        hooks[#hooks+1]={name=name,original=original,wrapper=wrapper}
    end

    wrap("start",nil,remember)
    wrap("checkQueueList",nil,function(action)
        local frame=frames[action]
        if frame and nativeClient()==false then
            frame.items=batchItems(action)
            frame.batch=capture(action,frame.items)
        end
    end)
    wrap("perform",function(action)
        local items=batchItems(action)
        local values=entries(items,action.srcContainer)
        local value=pending[action]
        if value and (value.transactionId~=action.transactionId or not matches(value.items,values)) then
            value=false
        end
        if value==nil then value=capture(action,items) end
        local frame={batch=value,items=items,confirmed=nativeClient() and nativeConfirmed(action.transactionId)}
        frames[action]=frame
        return frame
    end,function(action,frame)
        release(action)
        if frame then report(action,frame) end
        if nativeClient() and action.transactionId~=0 and action.started~=false then remember(action) end
    end)
    wrap("stop",nil,release)

    return function()
        if not attached then return end
        attached=false
        pending,frames={},{}
        activeCount=0
        for _,hook in ipairs(hooks) do
            if owner[hook.name]==hook.wrapper then owner[hook.name]=hook.original end
        end
        hooks={}
    end
end

return TransferObserver
