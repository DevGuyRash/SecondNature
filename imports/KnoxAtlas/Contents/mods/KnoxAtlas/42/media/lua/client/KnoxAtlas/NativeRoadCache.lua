local JobBoundary=require "KnoxAtlas/JobBoundary"
local check=JobBoundary.check
local Scheduler=require "KnoxAtlas/Scheduler"
local Source=require "KnoxAtlas/NativeRoadSource"
local Data=require "KnoxAtlas/NativeRoadData"
local Builtin=require "KnoxAtlas/BuiltinNativeRoads"
local Writer=require "KnoxAtlas/NativeRoadWriter"
local Versions=require "KnoxAtlas/GeometryVersions"
local Cache={}
local leases={}
local enabled=true
local graphLeases={}
local graphToken={}
local startup
local liveSources={}
local pendingWrites={}
local bindingKey={}
local readerBindings={}
local function viewBinding(value)
    local _,_,_,token=Data.owner(value)
    return type(token)=="function" and token(bindingKey)
end
local function readerBinding(record,identity,data)
    for binding in pairs(readerBindings) do
        if binding.identity==identity and binding.data==data and binding.mapSignature==record.mapSignature and Source.sameContext(binding.context,record) then return binding end
    end
    return {context=Source.context(record),identity=identity,data=data,mapSignature=record.mapSignature}
end
local function readerLease(binding)
    if not binding or not readerBindings[binding] then return nil end
    for _,lease in ipairs(leases) do
        if lease.data==binding.data and lease.identity==binding.identity and lease.mapSignature==binding.mapSignature
            and Source.sameContext(binding.context,lease.record) and Source.owns(lease.record,lease.identity) then return lease end
    end
end
local function pruneReaderBindings()
    for _,lease in ipairs(leases) do if not Source.owns(lease.record,lease.identity) then lease.context=nil end end
    for binding in pairs(readerBindings) do
        local retained=readerLease(binding)~=nil
        if not retained then
            for _,entry in ipairs(liveSources) do if entry.reader and viewBinding(entry.roads[1])==binding and Source.owns(entry.record,entry.identity) then retained=true;break end end
        end
        if not retained then binding.context=nil;readerBindings[binding]=nil end
    end
end
local function rememberSource(entry)
    -- Both source paths retain complete geometry and (for columns) a writer.
    -- Limit the shared compiler fallback; published graph leases are separate.
    liveSources[#liveSources+1]=entry
    if #liveSources>4 then table.remove(liveSources,1) end
    pruneReaderBindings()
end
local function inputSignature(record,identity)return table.concat({record.signature,identity,Versions.source,Versions.graph},"|")end
local function geometrySignature(reader,first,second,settings)
    return table.concat({reader.source().geometrySignature,Versions.graph,string.format("%08x%08x",first,second),
        tostring(settings.spatialCellSize or 128),tostring(math.min(250000,settings.maxSegments or 250000)),settings.inferCrossings and "inferred" or "known"},":")
end
local function registerGraph(graph,lease)
    table.insert(graphLeases,1,{graph=graph,lease=lease,nodes=graph.nodes,edges=graph.edges,roads=graph.roads,segments=graph.segments,spatial=graph.spatial})
    if #graphLeases>4 then table.remove(graphLeases) end
end
local function graphAuthority(graph,lease)
    return setmetatable({graph=graph,lease=lease,nodes=graph.nodes,edges=graph.edges,roads=graph.roads,segments=graph.segments,spatial=graph.spatial},graphToken)
end
function Cache.publishGraph(graph,token)
    check(type(token)=="table" and getmetatable(token)==graphToken and token.graph==graph and token.nodes==graph.nodes and token.edges==graph.edges and token.roads==graph.roads and token.segments==graph.segments and token.spatial==graph.spatial,"Native graph publication requires its exact owned construction token")
    registerGraph(graph,token.lease)
end
local function graphLease(graph)
    for _,entry in ipairs(graphLeases) do
        if entry.graph==graph then
            if entry.nodes==graph.nodes and entry.edges==graph.edges and entry.roads==graph.roads and entry.segments==graph.segments and entry.spatial==graph.spatial then return entry.lease,true end
            return nil,true
        end
    end
    return nil,false
end
local function graphView(graph)
    return type(graph)=="table" and type(graph.roads)=="table" and graph.roads[1] and Data.owner(graph.roads[1])~=nil
end
local function adopt(bridge,chosen)
    local owner=bridge.nativeRoadCacheOwner
    for index=#leases,1,-1 do
        local lease=leases[index]
        if lease~=chosen and lease.owners[owner] then
            lease.owners[owner]=nil
            local retained=false;for _ in pairs(lease.owners) do retained=true;break end
            if not retained then
                if lease.identity~=chosen.identity or lease.record.navSignature~=chosen.record.navSignature or lease.mapSignature~=chosen.mapSignature then lease.active=false;Source.release(lease.record) end
                lease.reader.clear();lease.context=nil;table.remove(leases,index)
            end
        end
    end
    bridge.nativeRoadCacheLease=chosen
    pruneReaderBindings()
end
local function allowed()
    if not ISWorldMap or type(ISWorldMap.IsAllowed)~="function" then return false end
    local ok,value=pcall(ISWorldMap.IsAllowed)
    return ok and value==true
end
local function await(job,budget)
    while true do
        local state=job.step(64,budget())
        if state.done then return state.result,state.error end
        coroutine.yield(state)
    end
end
local function safeMetadata(value,record)
    return type(value)=="table" and value.schema==1 and value.format=="knoxatlas-native-road-columns-v1" and value.wordBytes==3
        and type(value.source)=="table" and value.source.build==record.build and value.source.rawSignature==record.rawSignature
        and type(value.provenance)=="table" and value.provenance.noncommercial==true
end
function Cache.sourceJob(bridge,mapUI,geometryOnly)
    return Scheduler.job("native-roads",4,bridge.mapSignature,function(pulse,budget)
        if not enabled or not allowed() then return {available=false,reason="Native map presentation is unavailable."} end
        local record,failure=await(Source.job(bridge,mapUI,geometryOnly),budget)
        if failure or not record or not record.available then return {available=false,reason=failure or record and record.reason or "Native source unavailable."} end
        coroutine.yield({phase="native_cache_source_verified",progress=0})
        local identity=bridge:mapSourceIdentity()
        local lease
        for _,candidate in ipairs(leases) do
            if candidate.identity==identity and candidate.raw==record.rawSignature and candidate.mapSignature==record.mapSignature and candidate.record.complete==record.complete and Source.sameContext(candidate.context,record) then lease=candidate;break end
        end
        if lease then
            if lease.record~=record then Source.release(lease.record) end
            lease.record=record;lease.owners[bridge.nativeRoadCacheOwner]=true
            lease.identity=identity;lease.reader.registeredZones(record.registeredZones)
            adopt(bridge,lease)
            local result=lease.reader.source();result.recordSource=lease.reader.recordSource(result.signature);result.available=true;result.nativeIdentity=identity;result.nativeInputSignature=inputSignature(record,identity);return result
        end
        local value=Builtin.lookup(record,identity)
        local fixed=value~=nil
        if not value and bridge.nativeRoadCacheStore and bridge.nativeRoadCacheStore.loadPublicGraphJob then
            local loaded,loadError=await(bridge.nativeRoadCacheStore:loadPublicGraphJob(),budget)
            if not loadError and loaded and loaded.value and not loaded.status.readOnly and safeMetadata(loaded.value,record) then
                return {available=false,reason="Local native geometry requires verification against the current derivation.",source=record,identity=identity}
            end
        end
        if not value then return {available=false,reason="No compatible native geometry cache.",source=record,identity=identity} end
        local binding=readerBinding(record,identity,value)
        local reader=Data.open(value,{mapSignature=record.mapSignature,registeredZones=record.registeredZones,labelsVerified=record.complete,pulse=pulse,nativeKey=bindingKey,nativeBinding=binding})
        local summary
        if fixed then
            check(Builtin.owns(value) and value.invariants.graphDigest=="4e8f965aa1ebd0bdc0bc8db21352c78dae54c92348e4f037887dd5d6e8f756e0","Owned native graph invariant mismatch")
            summary={eligible=true,edges=value.sections.edges.count,highway=value.sections.edges.count,surface=value.sections.edges.count}
        else summary=reader.validate(pulse) end
        local current=await(Source.verifyJob(record,identity),budget)
        if not current or not Source.owns(record,identity) or not allowed() then return {available=false,reason="Native cache authority changed during restoration."} end
        readerBindings[binding]=true
        lease={reader=reader,data=value,record=record,identity=identity,raw=record.rawSignature,mapSignature=record.mapSignature,summary=summary,owners={[bridge.nativeRoadCacheOwner]=true},fixed=fixed,context=Source.context(record)}
        leases[#leases+1]=lease
        adopt(bridge,lease)
        local result=reader.source();result.recordSource=reader.recordSource(result.signature);result.available=true;result.nativeIdentity=identity;result.nativeInputSignature=inputSignature(record,identity)
        return result
    end)
end
function Cache.rememberLive(bridge,result,record,identity)
    if not record or not record.complete or not Source.owns(record,identity) then return end
    rememberSource({roads=result.roads,source=result,record=record,identity=identity,store=bridge.nativeRoadCacheStore,scheduler=bridge.nativeRoadCacheScheduler,owner=bridge.nativeRoadCacheOwner,bridge=bridge})
end
function Cache.compactSourceJob(bridge,result,record,identity)
    return Scheduler.job("native-source-columns",4,result.signature,function(pulse)
        check(Source.owns(record,identity),"Native source changed before column normalization")
        local writer=Writer.new(result,record,pulse)
        local value=writer.sourceColumns()
        local binding=readerBinding(record,identity,value)
        local reader=Data.open(value,{mapSignature=record.mapSignature,registeredZones=record.registeredZones,pulse=pulse,nativeKey=bindingKey,nativeBinding=binding})
        local compact=reader.source();compact.nativeIdentity=result.nativeIdentity;compact.revision=result.revision
        compact.unlabelledSuffix=result.unlabelledSuffix
        compact.geometrySignature=result.geometrySignature or compact.geometrySignature;compact.sourceState='verified_native_source';compact.labelsVerified=true
        compact.nativeInputSignature=inputSignature(record,identity)
        compact.recordSource=reader.recordSource(result.signature)
        writer.replaceSource(compact)
        check(Source.owns(record,identity) and allowed() and enabled,"Native source changed during column normalization")
        readerBindings[binding]=true
        rememberSource({roads=compact.roads,source=compact,record=record,identity=identity,store=bridge.nativeRoadCacheStore,scheduler=bridge.nativeRoadCacheScheduler,owner=bridge.nativeRoadCacheOwner,writer=writer,reader=reader,bridge=bridge})
        return compact
    end)
end
function Cache.compiler(roads,settings,pulse)
    if not enabled or not settings.contentSignature or (settings.spatialCellSize or 128)~=128 then return nil end
    for _,entry in ipairs(liveSources) do
        local same=entry.roads==roads
        if not same and #entry.roads==#roads then same=true;for index,road in ipairs(roads) do if road~=entry.roads[index] then same=false;break end end end
        if same and entry.store and entry.scheduler and Source.owns(entry.record,entry.identity) then
            local writer=entry.writer or Writer.new(entry.source,entry.record,pulse);writer.setPulse(pulse)
            writer.beginGraph()
            return {entry=entry,writer=writer,pairCount=0,properties=entry.reader and entry.reader.storage.commonProperties}
        end
    end
end
function Cache.compiled(compiler,graph,settings,pulse)
    local entry=compiler.entry
    check(Source.owns(entry.record,entry.identity),"Native source changed before compact publication")
    compiler.writer.setPulse(pulse)
    local value=compiler.writer.finish(graph,nil,nil)
    local binding=entry.reader and viewBinding(entry.roads[1]) or readerBinding(entry.record,entry.identity,value)
    binding.data=value;readerBindings[binding]=true
    local reader=Data.open(value,{mapSignature=entry.record.mapSignature,registeredZones=entry.record.registeredZones,pulse=pulse,nativeKey=bindingKey,nativeBinding=binding})
    local lease={reader=reader,data=value,record=entry.record,identity=entry.identity,raw=entry.record.rawSignature,mapSignature=entry.record.mapSignature,owners={[entry.owner]=true},fixed=false,context=Source.context(entry.record)}
    leases[#leases+1]=lease
    adopt(entry.bridge,lease)
    local result=reader.graph();result.settings=settings;result.signature=graph.signature
    local first,second=7,17
    for index=1,#reader.roadIds do first=(first*65599+index)%2147483647;second=(second*33+index)%4294967296;pulse() end
    result.geometrySignature=geometrySignature(reader,first,second,settings)
    local record,identity,store,owner=entry.record,entry.identity,entry.store,entry.owner
    for index=#liveSources,1,-1 do if liveSources[index]==entry then table.remove(liveSources,index) end end
    entry.writer=nil;entry.reader=nil;entry.source=nil;entry.roads=nil
    local save=Scheduler.job("native-cache-save",5,record.signature,function(_,budget)
        if not Source.owns(record,identity) then return {state="obsolete"} end
        local receipt,failure=await(store:saveJob("public_graph",value),budget)
        if failure then JobBoundary.fail(failure) end
        return receipt
    end)
    Cache.lastWrite={state="pending"}
    pendingWrites[#pendingWrites+1]={owner=owner,job=save,completed=function(receipt,failure)
        Cache.lastWrite={state=failure and "failed" or "saved",error=failure,receipt=receipt}
    end}
    return result,graphAuthority(result,lease)
end
function Cache.submitPending(bridge,scheduler)
    for index=#pendingWrites,1,-1 do
        local item=pendingWrites[index]
        if item.owner==bridge.nativeRoadCacheOwner then table.remove(pendingWrites,index);scheduler:submit(item.job,item.completed) end
    end
end
function Cache.peek(bridge)
    if not enabled or not allowed() then return nil end
    local identity=bridge:mapSourceIdentity()
    local chosen
    for _,lease in ipairs(leases) do
        if lease.identity==identity and Source.owns(lease.record,identity) and (not chosen or lease.record.complete) then chosen=lease end
    end
    if not chosen then return nil end
    if chosen.bootstrapOwner then chosen.owners[chosen.bootstrapOwner]=nil;chosen.bootstrapOwner=nil end
    chosen.owners[bridge.nativeRoadCacheOwner]=true
    adopt(bridge,chosen)
    local result=chosen.reader.source();result.recordSource=chosen.reader.recordSource(result.signature);result.nativeIdentity=identity;result.nativeInputSignature=inputSignature(chosen.record,identity)
    return result
end
function Cache.bootstrap(bridge)
    if type(isIngameState)~="function" or isIngameState()~=false or not allowed() then return false end
    local existing=Cache.peek(bridge)
    if existing then bridge.nativeRoadCacheLease.bootstrapOwner=bridge.nativeRoadCacheOwner;return true end
    local job=Cache.sourceJob(bridge,nil,true)
    local start=bridge:wallNow()
    local limit={clock=function()return bridge:wallNow()end,deadline=start+2000}
    while limit.clock()<limit.deadline do
        local state=job.step(1000,limit)
        if state.done then
            if state.error or not state.result or not state.result.available then bridge.roadCacheBootstrapStatus={state="unavailable",reason=state.error or state.result and state.result.reason,elapsedMs=bridge:wallNow()-start};return false end
            for _,lease in ipairs(leases) do if lease.owners[bridge.nativeRoadCacheOwner] then lease.bootstrapOwner=bridge.nativeRoadCacheOwner end end
            bridge.roadCacheBootstrapMs=bridge:wallNow()-start
            return true
        end
    end
    startup={job=job,identity=bridge:mapSourceIdentity(),owner=bridge.nativeRoadCacheOwner}
    bridge.roadCacheBootstrapStatus={state="pending",reason="Preplay cache preparation reached its startup bound.",elapsedMs=bridge:wallNow()-start}
    return false
end
function Cache.bind(bridge,store,scheduler)
    if startup and startup.identity==bridge:mapSourceIdentity() then
        local pending=startup;startup=nil
        bridge.nativeRoadCachePreparing=true
        pending.job.key="native-road-bootstrap"
        scheduler:submit(pending.job,function(value,failure)
            bridge.nativeRoadCachePreparing=false
            if not failure and value and value.available then
                for _,lease in ipairs(leases) do
                    if lease.owners[pending.owner] then lease.owners[pending.owner]=nil;lease.owners[bridge.nativeRoadCacheOwner]=true end
                end
                bridge.nativeRoadGeometryReady=true
            end
        end)
    end
end
function Cache.preparing(bridge)return bridge.nativeRoadCachePreparing==true end
function Cache.graph(roads,settings,pulse)
    if not roads[1] then return nil end
    local reader,_,_,token=Data.owner(roads[1])
    if not reader then return nil end
    local binding=type(token)=="function" and token(bindingKey)
    local lease=readerLease(binding)
    if not lease then
        pruneReaderBindings()
        for _,entry in ipairs(liveSources) do if entry.reader==reader and Source.owns(entry.record,entry.identity) then return nil end end
    end
    if not enabled or not lease or not allowed() or not Source.owns(lease.record,lease.identity) then return false,"Cached native source requires current verification and presentation permission." end
    local first,second=7,17
    for _,road in ipairs(roads) do local owner,index,kind=Data.owner(road);if owner~=reader or kind~="road" then return nil end;first=(first*65599+index)%2147483647;second=(second*33+index)%4294967296;pulse() end
    if (settings.spatialCellSize or 128)~=lease.data.cellSize or not settings.contentSignature then return nil end
    local graph,summary=lease.reader.project(roads,settings,pulse)
    graph.geometrySignature=geometrySignature(lease.reader,first,second,settings)
    return graph,summary,graphAuthority(graph,lease)
end
function Cache.fence(graph)
    local lease,known=graphLease(graph)
    if not lease then return not known and not graphView(graph) end
    return enabled and lease.active~=false and allowed() and Source.owns(lease.record,lease.identity)
end
function Cache.verify(graph,budget)
    local lease,known=graphLease(graph)
    if not lease then return not known and not graphView(graph) end
    if not Cache.fence(graph) then return false end
    local current,failure=await(Source.verifyJob(lease.record,lease.identity),budget)
    if failure or current~=true then
        lease.active=false;Source.invalidate(lease.identity);pruneReaderBindings();return false
    end
    return Cache.fence(graph)
end
function Cache.releaseGraph(graph)
    local removed=false
    for index=#graphLeases,1,-1 do if graphLeases[index].graph==graph then table.remove(graphLeases,index);removed=true end end
    return removed
end
function Cache.verifyPrimed(bridge,budget)
    local identity=bridge:mapSourceIdentity()
    local chosen
    for _,lease in ipairs(leases) do
        if lease.identity==identity and Source.owns(lease.record,identity) and (not chosen or lease.record.complete) then chosen=lease end
    end
    if chosen then
        local current=await(Source.verifyJob(chosen.record,identity),budget)
        if current then return Cache.peek(bridge) end
        chosen.active=false
    end
end
function Cache.release(bridge)
    local owner=bridge.nativeRoadCacheOwner
    if not owner then return end
    local identities={}
    for index=#pendingWrites,1,-1 do if pendingWrites[index].owner==owner then pendingWrites[index].job.cancel();table.remove(pendingWrites,index) end end
    for index=#liveSources,1,-1 do if liveSources[index].owner==owner then identities[liveSources[index].identity]=true;table.remove(liveSources,index) end end
    for index=#leases,1,-1 do
        local lease=leases[index];if lease.owners[owner] then identities[lease.identity]=true end;lease.owners[owner]=nil
        local retained=false;for _ in pairs(lease.owners) do retained=true;break end
        if not retained then lease.active=false;lease.reader.clear();lease.context=nil;Source.release(lease.record);table.remove(leases,index) end
    end
    bridge.nativeRoadCacheLease=nil
    for identity in pairs(identities) do
        local retained=false
        for _,lease in ipairs(leases) do if lease.identity==identity then retained=true;break end end
        if not retained then for _,entry in ipairs(liveSources) do if entry.identity==identity then retained=true;break end end end
        if not retained then Source.invalidate(identity) end
    end
    pruneReaderBindings()
end
function Cache.invalidate()
    if startup then startup.job.cancel();startup=nil end
    for _,lease in ipairs(leases) do lease.active=false;lease.reader.clear();lease.context=nil end
    leases={};graphLeases={};Source.invalidate()
    for binding in pairs(readerBindings) do binding.context=nil end
    readerBindings={}
    liveSources={}
    for _,item in ipairs(pendingWrites) do item.job.cancel() end;pendingWrites={}
end
function Cache.setEnabled(value)enabled=value==true;if not enabled then Cache.invalidate() end end
function Cache.unwrap(value)return Data.unwrap(value)end
function Cache.exportGraph(graph)
    local lease=graphLease(graph)
    local reader=lease and lease.reader or graph and graph.roads and graph.roads[1] and Data.owner(graph.roads[1])
    if not reader then return graph end
    local data=lease and lease.data or reader.storage
    local value={nodes={},nodeIds=graph.nodeIds,nodeKeys={},edges={},edgeIds=graph.edgeIds,roads={},roadsById={},segments={},spatial={},cellSize=graph.cellSize,coverage=graph.coverage,warnings=graph.warnings}
    for _,id in ipairs(graph.nodeIds) do
        local node=graph.nodes[id];value.nodes[id]=node
        local p=node.point;value.nodeKeys[string.format('%.6f,%.6f,%s,%s',p.x,p.y,tostring(p.z or 'inferred'),tostring(p.mapId or ''))]=id
    end
    for _,id in ipairs(graph.edgeIds) do value.edges[id]=graph.edges[id] end
    for i,road in ipairs(graph.roads) do local own=Data.unwrap(road);value.roads[i]=own;value.roadsById[own.id]=graph.roadsById[own.id] end
    for i,segment in ipairs(graph.segments) do value.segments[i]=Data.unwrap(segment) end
    for i=1,data.sections.spatial.count do
        local key=reader.text(reader.column('spatial',i,1));local ids=graph.spatial[key]
        if ids then value.spatial[key]=ids end
    end
    return value
end
function Cache.exportSource(source)
    local value={roads={},roadsById={},spatial={cellSize=source.spatial.cellSize,entries=source.spatial.entries,cells={}},signature=source.signature,mapSignature=source.mapSignature,coverage=source.coverage,nativeIdentity=source.nativeIdentity,revision=source.revision}
    local reader=source.roads[1] and Data.owner(source.roads[1])
    if not reader then return source end
    for i,proxy in ipairs(source.roads) do
        local row=Data.unwrap(proxy)
        local own={id=row.id,points=row.points,geometry=row.geometry,z=row.z,sourceId=row.sourceId,mapSignature=row.mapSignature,name=row.name,label=row.label,properties=row.properties}
        value.roads[i]=own;value.roadsById[own.id]=own
    end
    for i=1,reader.storage.sections.roadSpatial.count do local key=reader.text(reader.column('roadSpatial',i,1));value.spatial.cells[key]=source.spatial.cells[key] end
    return value
end
return Cache
