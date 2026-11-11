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
    require "TimedActions/ISTimedActionQueue"
    local owner=ISInventoryTransferAction
    if type(getApp)~="function" or type(owner)~="table" then return function() end end
    local pending,frames,hooks,actionFacts={},{},{},{}
    local activeCount=0
    local attached=true

    local function current(action)
        local playerNum=Bridge.call(action.character,"getPlayerNum")
        if type(playerNum)~="number" then return nil end
        local app=getApp(playerNum)
        if app and action.character~=app.actor then return nil end
        return app,playerNum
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
        value.factId=actionFacts[action]
        for index,container in ipairs({action.srcContainer,action.destContainer}) do
            value.sides[index]={locator=app.bridge:containerLocator(container)}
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
        if not any then return false end
        for index,container in ipairs({action.srcContainer,action.destContainer}) do
            local side=value.sides[index]
            local locator=app.bridge:containerLocator(container)
            if side and locator and side.locator and side.locator.id==locator.id then
                local sign=index==1 and -1 or 1
                local signed={}
                for id,count in pairs(deltas) do signed[id]=sign*count end
                local factId=(value.factId or value.id)..":"..sign
                app.bridge:inspectionOwnAction(container,factId,"confirmed",signed)
                local capture=app.bridge:inspectionCapture()
                app:observeTransfer({id=factId,capture=capture,scopeId=value.scopeId,playerNum=value.playerNum,
                    sessionId=value.sessionId,locator=locator,confirmed=true,playerOrigin=true,
                    deltas=signed,
                    gameHours=clock.gameHours,sessionMs=clock.sessionMs,
                    source=value.network and "native_item_transaction" or "native_inventory_transfer",
                    confirmation=value.network and "server_transaction_done" or "singleplayer_transfer_complete",
                    nativeTransactionId=value.network and value.transactionId or nil,
                    sync=value.network and "stabilized" or "verified",countSemantics="direct_item_entries"})
            end
        end
        return true
    end

    local function ownFact(action,phase)
        local app=current(action)
        if not app then return end
        if not actionFacts[action] then
            local count=0;for _ in pairs(actionFacts) do count=count+1 end
            if count>=MAX_ACTIONS then app.bridge:_inspectionEvent("Invalidated",{reason="own_action_capacity"});return end
            sequence=sequence+1;actionFacts[action]="own-action:"..app.bridge.sessionId..":"..sequence
        end
        local id=actionFacts[action]
        for index,container in ipairs({action.srcContainer,action.destContainer}) do
            app.bridge:inspectionOwnAction(container,id..":"..(index==1 and -1 or 1),phase)
        end
    end

    local function wrap(target,name,before,after,failed)
        local original=target[name]
        local previous=rawget(target,name)
        if type(original)~="function" then return end
        local wrapper=function(action,...)
            if not attached then return original(action,...) end
            local frame
            if before then
                local ok,value=pcall(before,action,...)
                if ok then frame=value end
            end
            local result=invoke(original,action,...)
            if result[1] and after then pcall(after,action,frame,result,...)
            elseif not result[1] and failed then pcall(failed,action,frame,result,...) end
            if not result[1] and action.srcContainer and action.destContainer then ownFact(action,"pending");release(action) end
            return returned(result)
        end
        target[name]=wrapper
        hooks[#hooks+1]={target=target,name=name,original=previous,wrapper=wrapper}
    end

    local function transferAction(action)
        return type(action)=="table" and action.Type==owner.Type and action.srcContainer~=nil and action.destContainer~=nil
    end
    local function queued(action)
        if transferAction(action) and not actionFacts[action] then ownFact(action,"pending") end
    end
    wrap(ISTimedActionQueue,"addToQueue",function(queue,action) queued(action) end)
    local function queuedResult(action,result)
        local queue=result[2]
        for _,candidate in ipairs(queue and queue.queue or {}) do
            if candidate==action then queued(action);return end
        end
    end
    wrap(ISTimedActionQueue,"add",nil,function(action,frame,result)
        queuedResult(action,result)
    end)
    wrap(ISTimedActionQueue,"addAfter",nil,function(previous,frame,result,action)
        queuedResult(action,result)
    end)
    wrap(owner,"forceCancel",nil,function(action)
        ownFact(action,"cancelled");release(action);actionFacts[action]=nil
    end)
    wrap(owner,"start",function(action) ownFact(action,"started") end,remember)
    local function beforeMerge(action)
        local queue=ISTimedActionQueue.getTimedActionQueue(action.character)
        local index=queue:indexOf(action)
        local candidates={queue=queue}
        if index<0 then return candidates end
        for position=index+1,#queue.queue do
            local candidate=queue.queue[position]
            local id=actionFacts[candidate]
            if id then candidates[#candidates+1]={action=candidate,id=id,item=candidate.item,
                source=candidate.srcContainer,destination=candidate.destContainer} end
        end
        return candidates
    end
    local function afterMerge(action,candidates)
        for _,candidate in ipairs(candidates or {}) do
            local removed=candidates.queue:indexOf(candidate.action)==-1
            local wiped=true
            for _ in pairs(candidate.action) do wiped=false;break end
            local moved=false
            for _,batch in ipairs(action.queueList or {}) do
                for _,item in ipairs(batch.items or {}) do if item==candidate.item then moved=true;break end end
                if moved then break end
            end
            if removed and wiped and moved and candidate.source==action.srcContainer and candidate.destination==action.destContainer then
                release(candidate.action);actionFacts[candidate.action]=nil
                if not actionFacts[action] then ownFact(action,"pending") end
                local id=actionFacts[action]
                local app=current(action)
                if id and app then
                    for index,container in ipairs({action.srcContainer,action.destContainer}) do
                        local sign=index==1 and -1 or 1
                        app.bridge:inspectionOwnAction(container,id..":"..sign,"coalesced",nil,candidate.id..":"..sign)
                    end
                end
            end
        end
    end
    wrap(owner,"checkQueueList",beforeMerge,function(action,candidates)
        afterMerge(action,candidates)
        local frame=frames[action]
        if frame and nativeClient()==false then
            frame.items=batchItems(action)
            frame.batch=capture(action,frame.items)
        end
    end,afterMerge)
    wrap(owner,"perform",function(action)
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
        if not frame or not report(action,frame) then ownFact(action,"confirmed") end
        actionFacts[action]=nil
        if action.started~=false and action.queueList and #action.queueList>0 then
            ownFact(action,"pending");remember(action)
        end
    end)
    wrap(owner,"stop",nil,function(action) ownFact(action,"cancelled");release(action);actionFacts[action]=nil end)

    local function detach()
        if not attached then return end
        attached=false
        pending,frames,actionFacts={},{},{}
        activeCount=0
        for _,hook in ipairs(hooks) do
            if hook.target[hook.name]==hook.wrapper then hook.target[hook.name]=hook.original end
        end
        hooks={}
    end
    return detach,function(playerNum)
        for action,value in pairs(pending) do if value.playerNum==playerNum then release(action);actionFacts[action]=nil end end
        for action in pairs(actionFacts) do
            if Bridge.call(action.character,"getPlayerNum")==playerNum then release(action);actionFacts[action]=nil end
        end
    end
end

return TransferObserver
