local Catalog=require "KnoxAtlas/Catalog"
local Data=require "KnoxAtlas/CatalogData"
local Query=require "KnoxAtlas/Query"
local Candidates=require "KnoxAtlas/LocationCandidates"
local Json=require "KnoxAtlas/Json"
local checks=0
local function finish(job)
    for _=1,200000 do
        local state=job.step(31)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("The declared row evidence consumer exceeded its bound")
end
local function claim(label,id,app)
    return {id=id,sourceId="row-source",lineageId="row-lineage",evidence="possible_source",certainty="conditional",
        applicability=app or "matched",effectiveDate="2099-04-01",observedGameHours=0,fetchedAtUtc="",ageSeconds=0,scopeId="row-scope",
        locationId="room:a",point={x=17,y=29,z=0,mapId="row-map"},
        conditions={label=label,enabled=false,zero=0,empty="",nested={flag=true,list=Json.array({false,0,"x"})}}}
end
local records={{id="item:a",kind="item",name="A"},{id="room:a",kind="room",name="Room",point={x=17,y=29,z=0,mapId="row-map"}}}
local function store(claims,count,rooms)
    local builder=Data.builder()
    for at=1,count or #claims do
        builder.add({id="edge:"..at,from="item:a",to=rooms and rooms[at] or "room:a",kind="possible_source",claim=claims[(at-1)%#claims+1]})
    end
    return Data.owned(builder.store)
end
local function partition(id,stores,ownedRecords)
    return {sourceId=id,signature=id,manifest={sourceClass="local",lineageId=id},records=ownedRecords or records,relations={},relationStores=stores}
end
local function catalog(stores)
    return finish(Catalog.buildJob({partition("row",stores)}))
end
local function clean(value,seen)
    if type(value)~="table" then return end
    seen=seen or {};if seen[value] then return end;seen[value]=true
    for key,item in pairs(value) do
        assert(key~="_locationClaimTag" and key~="segment" and key~="position" and key~="reference" and key~="claimIdentities" and key~="owner",
            "Private claim identities must not enter public evidence")
        clean(item,seen)
    end
end
local function labels(values,expectedIds)
    local out={}
    for _,entry in ipairs(values or {}) do
        clean(entry)
        if entry.sourceId=="row-source" then
            assert(entry.value==nil,"Public claim DTOs contain no reader cache")
            local label=entry.conditions.label
            out[label]=(out[label] or 0)+1
            assert(entry.id==expectedIds[label],"Claims retain their declared absent, false, numeric or explicit ID")
            assert(entry.lineageId=="row-lineage" and entry.evidence=="possible_source" and entry.certainty=="conditional")
            assert(entry.effectiveDate=="2099-04-01" and entry.observedGameHours==0 and entry.fetchedAtUtc=="" and entry.ageSeconds==0 and entry.scopeId=="row-scope")
            assert(entry.locationId=="room:a" and entry.point.x==17 and entry.point.y==29 and entry.point.z==0 and entry.point.mapId=="row-map")
            assert(entry.conditions.enabled==false and entry.conditions.zero==0 and entry.conditions.empty=="")
            assert(entry.conditions.nested.flag==true and entry.conditions.nested.list[1]==false and entry.conditions.nested.list[2]==0 and entry.conditions.nested.list[3]=="x")
            assert(entry.applicability==(label=="unknown" and "unknown" or "matched"),"Claim context must not rewrite eligibility")
        end
    end
    return out
end
local function same(actual,expected)
    for label,count in pairs(expected) do assert(actual[label]==count,"Public row evidence must contain each declared identity once for "..label..", got "..tostring(actual[label])) end
    for label,count in pairs(actual) do assert(expected[label]==count,"Public evidence contains an undeclared or duplicated claim "..label) end
end
local queries={
    'ANY(id = "item:a") WITHIN room',
    'ANY(kind = "item") WITHIN room',
    'ANY(id = "missing", kind = "item") WITHIN room',
    'ANY(kind = "place", id = "item:a") WITHIN room',
    'ALL(id = "item:a", id = "item:a") WITHIN room',
    'ALL(kind = "item", kind = "item") WITHIN room',
    'ALL(id = "item:a", kind = "item") WITHIN room',
    'ALL(kind = "item", id = "item:a") WITHIN room',
    'ALL(id = "item:a" AND kind = "item", kind = "item") WITHIN room',
    'ALL(id = "missing" OR id = "item:a", kind = "item") WITHIN room',
    'ALL(kind = "place" OR kind = "item", id = "item:a") WITHIN room',
    'ANY(id = "item:a") WITHIN room AND ANY(kind = "item") WITHIN room',
    'ANY(kind = "item") WITHIN room AND ANY(id = "item:a") WITHIN room',
    'ANY(id = "item:a") WITHIN room OR ANY(kind = "item") WITHIN room'}
local function expectRow(row,expected,ids,exactTrace)
    same(labels(Candidates.evidence(row.evidence),ids),expected)
    for _,trace in ipairs(row.matchedBy) do
        clean(trace)
        if exactTrace then
            same(labels(trace.evidence,ids),expected)
            same(labels(trace.joinEvidence,ids),expected)
        end
    end
    local encoded=assert(Json.encode({evidence=Candidates.evidence(row.evidence),matchedBy=row.matchedBy}))
    local clone=assert(Json.decode(encoded))
    same(labels(clone.evidence,ids),expected)
    clean(clone)
end
local function variants(original,expected,ids)
    local fallback={};for key,value in pairs(original) do fallback[key]=value end;fallback.locationLinks=nil
    for _,source in ipairs({original,Catalog.project(original),fallback}) do
        for _,text in ipairs(queries) do
            local result=finish(Query.searchJob(source,assert(Query.parse(text)),{},{deferDetails=true,basicRows=true}))
            assert(result.total==1 and not result.partial and result.unknown==0 and result.selectionComplete)
            expectRow(result.rows[1],expected,ids or {},true)
            checks=checks+1
        end
        local result=finish(Query.searchJob(source,assert(Query.parse(queries[7])),{},{deferDetails=true,basicRows=true}))
        local detailed=finish(result._pageFactory(1))
        assert(detailed.total==1 and not detailed.partial)
        expectRow(detailed.rows[1],expected,ids or {},true)
        checks=checks+1
    end
end
variants(catalog({store({claim("one")},300)}),{one=1})
local first=store({claim("equal")},300)
local second=store({claim("equal")},300)
variants(catalog({first,second}),{equal=2})
local aliases=finish(Catalog.buildJob({partition("alias-one",{first}),partition("alias-two",{first})}))
variants(aliases,{equal=1})
variants(catalog({store({claim("legacy-false",false),claim("legacy-number",17),claim("explicit","global-id"),claim("unknown",nil,"unknown"),claim("ineligible",nil,"incompatible")},600)}),
    {["legacy-false"]=1,["legacy-number"]=1,explicit=1,unknown=1},{["legacy-false"]=false,["legacy-number"]=17,explicit="global-id"})
variants(catalog({store({claim("explicit","global-id")}),store({claim("explicit","global-id")})}),{explicit=1},{explicit="global-id"})
local plain=catalog({})
plain.locationLinks=nil
local shared=claim("plain")
plain.relationSources={{kind="plain",limit=3,records={
    {id="plain:1",from="item:a",to="room:a",kind="possible_source",claim=shared},
    {id="plain:2",from="item:a",to="room:a",kind="possible_source",claim=shared},
    {id="plain:3",from="item:a",to="room:a",kind="possible_source",claim=claim("plain")}}}}
variants(plain,{plain=2})
local multiRecords={records[1],records[2],{id="room:b",kind="room",name="Second",point={x=19,y=29,z=0,mapId="row-map"}}}
local old=finish(Catalog.buildJob({partition("old",{store({claim("old")},2,{"room:a","room:b"})},multiRecords)}))
local ast=assert(Query.parse(queries[7]))
local held=finish(Query.searchJob(old,ast,{},{deferDetails=true,basicRows=true,maxResults=1}))
assert(held.total==2 and held.pageCount==2 and held.rows[1].id=="room:a")
local current=finish(Catalog.buildJob({partition("current",{store({claim("current")},2,{"room:a","room:b"})},multiRecords)},old))
local currentResult=finish(Query.searchJob(current,ast,{},{deferDetails=true,basicRows=true,maxResults=1}))
expectRow(currentResult.rows[1],{current=1},{},true)
for _,page in ipairs({2,1,2}) do
    local result=finish(held._pageFactory(page,nil,true))
    assert(result.total==1 and result.rows[1].id==(page==1 and "room:a" or "room:b") and not result.partial)
    expectRow(result.rows[1],{old=1},{},true)
    checks=checks+1
end
expectRow(held.rows[1],{old=1},{},true)
checks=checks+1
for _,count in ipairs({255,256,257}) do
    local declared,expected={},{ }
    for at=1,count do declared[at]=claim("cap:"..at);expected["cap:"..at]=1 end
    local result=finish(Query.searchJob(catalog({store(declared)}),ast,{},{deferDetails=true,basicRows=true}))
    assert(result.total==1 and result.partial==(count>256),"The per-trace evidence bound must remain honest")
    local actual=labels(Candidates.evidence(result.rows[1].evidence),{})
    local retained=0
    for label,n in pairs(actual) do assert(expected[label]==1 and n==1);retained=retained+1 end
    assert(retained==math.min(count,256))
    for _,trace in ipairs(result.rows[1].matchedBy) do assert(#trace.evidence==math.min(count,256) and #trace.joinEvidence==math.min(count,256)) end
    if count<=256 then same(actual,expected) end
    checks=checks+1
end
return "PASS "..checks.." public row-evidence identity checks across logical combinations, owners, aliases, legacy IDs, eligibility, DTOs, JSON clones, pages, snapshots and caps"
