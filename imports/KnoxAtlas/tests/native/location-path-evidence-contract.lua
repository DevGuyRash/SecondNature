local Catalog=require "KnoxAtlas/Catalog"
local Data=require "KnoxAtlas/CatalogData"
local Query=require "KnoxAtlas/Query"
local Json=require "KnoxAtlas/Json"
local checks=0
local function finish(job)
    for _=1,150000 do
        local state=job.step(43)
        assert(not state.error,state.error)
        if state.done then return assert(state.result) end
    end
    error("Declared path evidence exceeded its work bound")
end
local function claim(label,applicability)
    return {sourceId="declared",lineageId="declared",evidence="possible_source",applicability=applicability or "matched",
        conditions={label=label,enabled=false,nested={value=label}}}
end
local function graph(edges,aliases)
    local builder=Data.builder()
    local records,seen={},{ }
    for at,edge in ipairs(edges) do
        builder.add({id="edge:"..at,from=edge[1],to=edge[2],kind="possible_source",claim=edge[3]})
        for _,id in ipairs({edge[1],edge[2]}) do
            if not seen[id] then
                seen[id]=true
                local kind=id:match("^(%w+):")
                records[#records+1]={id=id,kind=kind,name=id,point=kind=="room" and {x=1,y=2,z=0,mapId="declared"} or nil}
            end
        end
    end
    local partitions={}
    for at=1,aliases or 1 do
        partitions[at]={sourceId="declared:"..at,signature="declared:"..at,manifest={sourceClass="local",lineageId="declared"},
            records=records,relations={},relationStores={Data.owned(builder.store)}}
    end
    return finish(Catalog.buildJob(partitions))
end
local function variants(catalog,run)
    run(catalog)
    local fallback={}
    for key,value in pairs(catalog) do fallback[key]=value end
    fallback.locationLinks=nil
    run(fallback)
end
local queries={'ANY(id = "item:a") WITHIN room','ANY(kind = "item") WITHIN room',
    'ALL(id = "item:a", kind = "item") WITHIN room'}
local function search(catalog,text,options)
    options=options or {}
    options.deferDetails=true;options.basicRows=true
    return finish(Query.searchJob(catalog,assert(Query.parse(text)),{},options))
end
local function exact(catalog,expected)
    for _,text in ipairs(queries) do
        local result=search(catalog,text)
        assert(result.total==1 and result.rows[1].id=="room:a" and not result.partial and result.unknown==0,
            "The complete declared graph must return its exact room without uncertainty")
        for _,trace in ipairs(result.rows[1].matchedBy) do
            local labels,count={},0
            for _,entry in ipairs(trace.joinEvidence) do
                local label=entry.conditions.label
                assert(expected[label] and not labels[label],"Path evidence must retain each declared claim exactly once")
                labels[label]=true;count=count+1
                assert(entry.conditions.enabled==false and entry.conditions.nested.value==label)
                assert(entry._locationClaimTag==nil and entry.reference==nil and entry.segment==nil and entry.position==nil)
            end
            local expectedCount=0
            for label in pairs(expected) do expectedCount=expectedCount+1;assert(labels[label],"Missing path claim "..label) end
            assert(count==expectedCount)
        end
        assert(Json.encode(result.rows))
        checks=checks+1
    end
end
local first,left,right=claim("shared-first"),claim("left-path"),claim("right-path","conditional")
local fork,upperLeft,upperRight,tail=claim("shared-fork"),claim("upper-left"),claim("upper-right","unknown"),claim("common-tail")
local edges={{"item:a","container:left",first},{"item:a","container:right",first},
    {"container:left","container:join",left},{"container:right","container:join",right},
    {"container:join","container:upper-left",fork},{"container:join","container:upper-right",fork},
    {"container:upper-left","container:merge",upperLeft},{"container:upper-right","container:merge",upperRight},
    {"container:merge","room:a",tail},
    {"item:a","room:a",claim("excluded","incompatible")}}
local expected={["shared-first"]=true,["left-path"]=true,["right-path"]=true,["shared-fork"]=true,
    ["upper-left"]=true,["upper-right"]=true,["common-tail"]=true}
variants(graph(edges),function(catalog) exact(catalog,expected) end)
local duplicateEdges={}
for _=1,12 do for _,edge in ipairs(edges) do duplicateEdges[#duplicateEdges+1]=edge end end
variants(graph(duplicateEdges,2),function(catalog) exact(catalog,expected) end)
local cyclic={}
for _,edge in ipairs(edges) do cyclic[#cyclic+1]=edge end
cyclic[#cyclic+1]={"container:merge","container:join",claim("cycle")}
local cycleExpected={}
for label in pairs(expected) do cycleExpected[label]=true end
cycleExpected.cycle=true
variants(graph(cyclic),function(catalog) exact(catalog,cycleExpected) end)
variants(graph(edges),function(catalog)
    for _,text in ipairs(queries) do
        for _,options in ipairs({{maxJoinDepth=2},{maxJoinVisits=3}}) do
            local result=search(catalog,text,options)
            assert(result.partial and result.unknown>0,"A bounded proof must report the unknown room")
            checks=checks+1
        end
    end
end)
local fan={{"container:join","room:a",claim("cap-tail")}}
for at=1,257 do
    fan[#fan+1]={"item:a","container:branch:"..at,first}
    fan[#fan+1]={"container:branch:"..at,"container:join",claim("branch:"..at)}
end
variants(graph(fan),function(catalog)
    for _,text in ipairs(queries) do
        local result=search(catalog,text)
        assert(result.total==1 and result.partial,"The evidence cap must retain the match and report partial proof")
        for _,trace in ipairs(result.rows[1].matchedBy) do assert(#trace.joinEvidence==256,"The evidence cap must remain unchanged") end
        checks=checks+1
    end
end)
return "PASS "..checks.." native path evidence checks across deeper diamonds, common suffixes, duplicates, cycles, aliases, conditions, ANY/ALL, fallback and unchanged caps"
