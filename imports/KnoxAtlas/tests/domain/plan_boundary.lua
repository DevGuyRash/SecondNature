local root=(arg and arg[0] or ''):match('^(.*)/tests/domain/[^/]+$') or '.'
if package and package.path then package.path=root..'/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;'..package.path end
local Routing=require 'KnoxAtlas/Routing'
local Json=require 'KnoxAtlas/Json'
local Text=require 'KnoxAtlas/Text'
local Settings=require 'KnoxAtlas/Settings'
local passed,failed=0,0
local function test(name,body)
    local ok,err=pcall(body)
    if ok then passed=passed+1; print('PASS '..name)
    else failed=failed+1; print('FAIL '..name..'. '..tostring(err)) end
end
local function p(x,y,z) return {x=x,y=y or 0,z=z or 0} end
local function plan(settings)
    return assert(Routing.newPlan({p(20)}, {mode='fixed',point=p(0)}, settings or {}))
end
local function copy(value)
    if type(value)~='table' then return value end
    local out={}; for key,entry in pairs(value) do out[key]=copy(entry) end; return out
end
local function reject(value)
    local ok,valid,err=pcall(Routing.validatePlan,value)
    assert(ok,'validation must return an error instead of throwing')
    assert(not valid and type(err)=='string' and #err>0,'malformed plan must reject with a reason')
end
local function finish(task)
    for _=1,100000 do
        local state=task.step(100)
        if state.done then assert(not state.error,state.error); return state.result end
    end
    error('routing fixture did not finish')
end

test('SYS-08 direct plan boundaries reject executable data and scalar shapes without invoking hooks',function()
    reject(nil); reject(false); reject('plan'); reject(42)
    local called=false
    reject(setmetatable({}, {__index=function() called=true; error('untrusted hook') end}))
    local value=plan(); value.settings=setmetatable({}, {__index=function() called=true end}); reject(value)
    value=plan(); value.provenance={execute=function() called=true end}; reject(value)
    value=plan(); value.scope=value; reject(value)
    assert(not called,'the boundary cannot invoke imported functions or metatables')
    for _,raw in ipairs({false,1,'targets'}) do
        local ok,result,err=pcall(Routing.newPlan,raw)
        assert(ok and result==nil and type(err)=='string','malformed selected-target shape must return an error')
    end
    for _,field in ipairs({'changes','values','settings','stop','road','choice','origin','vehicleProfile'}) do
        local edit={type='settings'}; edit[field]='invalid'
        local ok,result,err=pcall(Routing.edit,plan(),edit)
        assert(ok and result==nil and type(err)=='string','malformed edit field must return an error')
    end
    local ok,result,err=pcall(Routing.edit,plan(),{type='settings',blocks=false})
    assert(ok and result==nil and type(err)=='string','a scalar closure edit must reject instead of becoming a no-op')
end)

test('NAV-20 dense arrays and count limits preserve legacy empty schema-one plans',function()
    local empty=assert(Routing.newPlan({})); assert(Routing.validatePlan(empty))
    empty.stops=assert(Json.decode('{}')); empty.roads=assert(Json.decode('{}'))
    empty.tags=assert(Json.decode('{}')); empty.blocks=assert(Json.decode('{}'))
    assert(Routing.validatePlan(empty),'legacy empty object arrays remain compatible')
    for _,field in ipairs({'stops','roads','tags','blocks'}) do
        local value=plan(); value[field]={hidden='unread constraint'}; reject(value)
        value=plan(); value[field]={[2]=value[field][1] or 'tag'}; reject(value)
    end
    local value=plan(); value.stops[1].dependsOn={hidden='missing-stop'}; reject(value)
    value=plan(); value.stops[1].tags={false}; reject(value)
    value=plan(); value.blocks={}; for i=1,257 do value.blocks[i]={x=10,y=0,radius=1} end; reject(value)
    value=plan(); value.tags={}; for i=1,257 do value.tags[i]='tag' end; reject(value)
end)

test('NAV-20 plan identifiers metadata and flags have scalar and UTF-8 byte contracts',function()
    local accent=assert(Text.fromCodepoint(233))
    local value=plan(); value.name=string.rep(accent,128); value.stops[1].id=string.rep(accent,128)
    assert(Routing.validatePlan(value),'256 encoded UTF-8 bytes must fit in either Lua engine')
    value.name=value.name..accent; reject(value)
    value=plan(); value.id=string.rep(accent,129); reject(value)
    for _,field in ipairs({'id','name','notes','created','modified','scope','favorite'}) do
        value=plan(); value[field]=field=='scope' and 'scope' or {}; reject(value)
    end
    for _,field in ipairs({'optional','locked','originReturn','durationSeconds','priority','label','note','targetId'}) do
        value=plan(); value.stops[1][field]={}; reject(value)
    end
    value=plan(); value.id=''; reject(value)
    value=plan(); value.stops[1].id='bad\nidentity'; reject(value)
    value=plan(); value.settings.returnToOrigin='true'; reject(value)
    value=plan(); value.scope={id={}}; reject(value)
end)

test('DAT-07 coordinates are finite bounded and floor aware before routing',function()
    for _,bad in ipairs({math.huge,-math.huge,0/0,10000001,-10000001,'10'}) do
        local value=plan(); value.stops[1].target.x=bad; reject(value)
    end
    for _,bad in ipairs({-33,65,0.5,'0'}) do
        local value=plan(); value.stops[1].target.z=bad; reject(value)
    end
    local value=plan(); value.stops[1].approach={x=10,y=0,z=0.5}; reject(value)
    value=plan(); value.origin.point.z=0.5; reject(value)
    value=plan(); value.stops[1].target={x=-10000000,y=10000000,z=-32}
    assert(Routing.validatePlan(value),'declared boundary coordinates must remain usable')
end)

test('NAV-20 road intervals and dependencies retain their authored meaning',function()
    local value=assert(Routing.newPlan({p(10),p(20)}, {mode='fixed',point=p(0)}, {}))
    value.stops[2].dependsOn={value.stops[1].id}; assert(Routing.validatePlan(value))
    value.stops[1].dependsOn={value.stops[2].id}; reject(value)
    value=plan(); value.roads={{id='road-choice',fromStopId='origin',toStopId=value.stops[1].id,
        mode='must',direction='forward',order=1,anchor={entry=p(5),exit=p(15),z=0,geometry={p(5),p(15)}}}}
    assert(Routing.validatePlan(value))
    value.roads[1].order=500
    assert(Routing.validatePlan(value),'road order is a finite integer sort key rather than a bounded array index')
    local original=copy(value)
    for _,mutation in ipairs({
        function(r) r.anchor.z=0.5 end,function(r) r.anchor.entry.z=0.5 end,function(r) r.anchor.entry.z=1 end,
        function(r) r.anchor.geometry={named=p(5)} end,function(r) r.direction='up' end,
        function(r) r.order=1.5 end,function(r) r.hard='yes' end,
        function(r) r.exception={approved='yes'} end,function(r) r.exception={reasons={highway_excluded='yes'}} end,
        function(r) r.toStopId={} end,function(r) r.anchor.sourceId={} end
    }) do value=copy(original); mutation(value.roads[1]); reject(value) end
end)

test('NAV-03 all saved routing vehicle and navigation preferences retain their declared types',function()
    local values={}
    for _,row in ipairs(Settings.schema) do
        if row.key:sub(1,6)=='route.' or row.key:sub(1,8)=='vehicle.' or row.key:sub(1,11)=='navigation.' then
            values[row.key]=row.default
            local value=plan(); value.settings[row.key]={}; reject(value)
            if row.type=='enum' then
                value=plan(); value.settings[row.key]='unsupported-value'; reject(value)
            end
        end
    end
    assert(Routing.validatePlan(plan(values)),'every current saved-profile default must round trip')
    for _,settings in ipairs({
        {objective='distance',avoidHighways='prefer',surfaceRule='prefer_paved',turnPenaltyCost=0,allowUTurns=false},
        {objective='time',returnToOrigin=true,turnSeconds=1,uTurnSeconds=2,turnFuel=0,uTurnFuel=1},
        {objective='balanced',weights={distance=1},normalizers={distance=10}},
        {maxSnapDistance=1,alternativeCount=0,maxMatchedEdgeJump=4,maxTelemetryGapSeconds=2},
        {excludedRegions={'region-a','region-b'},excludedSurfaces={gravel=true,dirt=false}}
    }) do assert(Routing.validatePlan(plan(settings))) end
    for _,settings in ipairs({
        {objective='shortcut'},{avoidHighways='excluded'},{surfaceRule='none'},
        {turnPenaltyCost=-1},{uTurnSeconds='30'},{allowUTurns='false'},{respectManualBlocks=0},
        {weights={distance=-1}},{weights={distance='1'}},{normalizers={distance=0}},
        {objective='balanced',weights={distance=0}},{preferredRoadFactor=2},
        {maxRouteStates='malformed-data'},{optimizeSweeps=21},{maxOptimizeAttempts=50001},
        {excludedRegions='region-a'},{excludedRegions={['region-a']=1}},{excludedRegions={'region-a',false}}
    }) do local value=plan(); value.settings=settings; reject(value) end
end)

test('NAV-18 omitted anchor floors bind only to the coherent known floor',function()
    local graph=finish(Routing.graphJob({
        {id='ground',points={p(0),p(20)},properties={}},
        {id='upper',points={p(0,0,1),p(20,0,1)},properties={}},
        {id='ramp',points={p(0,5),p(20,5,1)},properties={}}
    },{}))
    local choice={id='upper-section',mode='must',direction='forward',anchor={entry=p(5,0,1),exit=p(15,0,1),tolerance=0}}
    local choices=Routing.bindChoices(graph,{choice})
    assert(choices[1].binding=='matched' and choices[1].bound.roadId=='upper','equal known endpoint floors identify only that floor')
    assert(choice.anchor.z==nil,'binding normalizes its copy without rewriting saved intent')
    for _,anchor in ipairs({
        {entry={x=5,y=0},exit={x=15,y=0},tolerance=0},
        {entry=p(5),exit=p(15,0,1),tolerance=0},
        {entry=p(5,5),exit=p(15,5,1),tolerance=0},
        {entry=p(5,0,1),exit=p(15,0,1),z=0,tolerance=0}
    }) do
        local value=copy(choice); value.anchor=anchor; choices=Routing.bindChoices(graph,{value})
        assert(choices[1].binding=='needs_review' and choices[1].bound==nil,'unknown mixed ramp and disagreeing floors cannot silently substitute geometry')
    end
    local groundOnly=finish(Routing.graphJob({{id='ground',points={p(0),p(20)},properties={}}},{}))
    choices=Routing.bindChoices(groundOnly,{choice})
    assert(choices[1].binding=='needs_review','an unavailable upper-floor road cannot become a ground road')
end)

test('NAV-05 persisted vehicle capability numbers and units cannot break comparisons',function()
    local value=plan(); value.vehicleProfile={id='manual',minWidth=2,height=3,mass=1000,towing=true,
        dimensions={width=2,height=3,length=5,units='native_script_extents'},fuelUnits='l'}
    assert(Routing.validatePlan(value))
    for _,field in ipairs({'minWidth','height','mass','length','fuel','fuelCapacity'}) do
        value=plan(); value.vehicleProfile[field]='unknown'; reject(value)
        value=plan(); value.vehicleProfile[field]=-1; reject(value)
    end
    for _,profile in ipairs({false,{towing='false'},{fuelUnits={}},{dimensions={width='wide'}},{dimensions={units=false}}}) do
        value=plan(); value.vehicleProfile=profile; reject(value)
    end
end)

test('NAV-04 malformed hard closures cannot disappear through unchecked geometry',function()
    for _,block in ipairs({
        {x=10,y=0,radius='2'},{x=10,y=0,radius=-1},{x=10,y=0,radius=math.huge},
        {x1=8,y1=-2,x2='12',y2=2},{x1=8,y1=-2,x2=10000001,y2=2},
        {points={p(8),p(12)}},{points={[1]=p(8),[3]=p(12)}},{polygon={p(8),p(12),{x=10,y=2,z=0.5}}},
        {x=10,y=0,radius=2,z=0.5},{x=10,y=0,radius=2,points={p(8),p(12),p(10,2)}}
    }) do local value=plan(); value.blocks={block}; reject(value) end
end)

test('NAV-04 circle rectangle and polygon closures block the independently known straight path',function()
    local graph=finish(Routing.graphJob({
        {id='main',width=4,points={p(0),p(20)},properties={}},
        {id='detour',width=4,points={p(0),p(0,10),p(20,10),p(20)},properties={}}
    },{}))
    for _,block in ipairs({
        {x=10,y=0,radius=2,z=0},{x1=8,y1=-2,x2=12,y2=2,z=0},
        {points={p(8,-2),p(12,-2),p(10,2)},z=0},{polygon={p(8,-2),p(12,-2),p(10,2)},z=0}
    }) do
        local value=plan({alternativeCount=0,maxSnapDistance=1}); value.blocks={block}
        local result=finish(Routing.calculateJob(graph,value))
        assert(result.feasible and math.abs(result.distanceTiles-40)<0.000001,'a 20-tile closed road requires the 40-tile three-side detour')
        value.blocks[1].z=1
        if value.blocks[1].points then for _,vertex in ipairs(value.blocks[1].points) do vertex.z=1 end end
        if value.blocks[1].polygon then for _,vertex in ipairs(value.blocks[1].polygon) do vertex.z=1 end end
        result=finish(Routing.calculateJob(graph,value))
        assert(result.feasible and math.abs(result.distanceTiles-20)<0.000001,'a closure on another floor cannot close the ground road')
    end
    local value=plan({alternativeCount=0,maxSnapDistance=1})
    value.blocks={{x=10,y=0,radius=2,z=0}}
    value.roads={{id='must',fromStopId='origin',toStopId=value.stops[1].id,mode='must',direction='forward',order=1,
        anchor={entry=p(5),exit=p(15),z=0,tolerance=0},exception={approved=true,reasons={manual_block=true}}}}
    local result=finish(Routing.calculateJob(graph,value))
    assert(result.feasible==false,'a road exception cannot authorize traversing a manual hard closure')
    assert(value.roads[1].id=='must','a closure conflict must retain the required road identity')
end)

print('Plan boundary. '..passed..' passed, '..failed..' failed')
assert(failed==0,'plan boundary contracts failed')
return 'PASS route plan boundary contracts'
