local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/native/[^/]+$")) or "."
if package and package.path then
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local Catalog=require "KnoxAtlas/Catalog"
local Json=require "KnoxAtlas/Json"
local Scheduler=require "KnoxAtlas/Scheduler"
local unicode="Café 😀 漢字"

local function raw(name)
    return {id="item:literal",kind="item",name=name,aliases={"literal"},
        properties={weight=0,enabled=false,text=unicode,values=Json.array({false,"",0,Json.null})},
        claims={{id="literal-claim",evidence="definition",applicability="matched",certainty="active_definition"}}}
end

local function record(source,name)
    assert(source.count==1 and source.idAt(1)=="item:literal" and source.indexOf("item:literal")==1,"completed source identity changed")
    assert(source.indexOf("missing")==nil and source.resolve("missing")==nil,"missing strong identity changed")
    assert(source.resolveAt(0)==nil and source.resolveAt(2)==nil,"completed source ordinal bounds changed")
    local resolved=source.resolveAt(1)
    assert(resolved.id=="item:literal" and resolved.kind=="item" and resolved.name==name,"completed record values changed")
    assert(resolved.aliases[1]=="literal" and #resolved.aliases==1,"completed record aliases changed")
    assert(resolved.properties.weight==0 and resolved.properties.enabled==false and resolved.properties.text==unicode,"completed record scalars changed")
    local values=resolved.properties.values
    assert(Json.isArray(values) and #values==4 and values[1]==false and values[2]=="" and values[3]==0 and values[4]==Json.null,"completed record array or null changed")
    local claim=resolved.claims[1]
    assert(claim.id=="literal-claim" and claim.evidence=="definition" and claim.applicability=="matched" and claim.certainty=="active_definition","completed claim changed")
    assert(source.resolve("item:literal").name==name,"strong identity resolution changed")
    if type(probeSameReference)=="function" then
        assert(probeSameReference(unicode,resolved.properties.text),"completed record replaced the original scalar reference")
    end
end

local builder=Catalog.recordBuilder("fixture","lineage")
local input=raw("Old literal")
assert(builder.add(input)==1 and builder.count()==1,"record addition ordinal changed")
local old=builder.finish("old-literal")
record(old,"Old literal")
assert(not pcall(builder.finish,"repeat") and not pcall(builder.add,raw("invalid")),"finished builder accepted more work")
assert(input.name=="Old literal" and input.properties.enabled==false and input.properties.weight==0,"finish mutated its raw input")
input.name="Changed raw input"
input.properties.weight=99
record(old,"Old literal")

local replacement=Catalog.recordBuilder("fixture","lineage")
replacement.add(raw("New literal"))
replacement=replacement.finish("new-literal")
record(replacement,"New literal");record(old,"Old literal")
local empty=Catalog.recordBuilder("fixture","lineage").finish("empty-literal")
assert(empty.count==0 and empty.resolveAt(1)==nil and empty.resolve("missing")==nil and empty.idAt(1)==nil,"empty record source changed")
print("PASS completed and empty record sources, finish lifecycle, raw input isolation, and held old reader")

local phase="add"
local finishing,published,completed=0,0,0
local job=Scheduler.job("freeze-cancel",5,"literal",function(pulse)
    local pending=Catalog.recordBuilder("fixture","lineage",function()
        if phase=="finish" then finishing=finishing+1 end
        pulse({phase=phase})
    end)
    pending.add(raw("Cancelled literal"))
    phase="finish"
    local source=pending.finish("cancelled-literal")
    published=published+1
    return source
end)
local clock=type(probeNanos)=="function" and function() return probeNanos()/1000000 end or function() return os.clock()*1000 end
local scheduler=Scheduler.new(clock)
scheduler:submit(job,function() completed=completed+1 end)
for _=1,10000 do
    if finishing>0 then break end
    scheduler:tick(1,1)
end
assert(finishing>0,"record finish offered no cancellable checkpoint")
assert(published==0 and completed==0,"partly frozen record source was published")
scheduler:cancel("freeze-cancel")
assert(#scheduler:status().queued==0 and published==0 and completed==0,"cancelled record source was published")
local cancelled=job.step(64)
assert(cancelled.done and cancelled.error=="Cancelled" and cancelled.result==nil,"cancelled finish returned a source")
local fresh=Catalog.recordBuilder("fixture","lineage")
fresh.add(raw("Fresh literal"))
fresh=fresh.finish("fresh-literal")
record(fresh,"Fresh literal");record(old,"Old literal")
print("PASS finish yields before publication, cancellation returns no source, and a fresh source still completes")
return "PASS portable completed record-source node-column contracts"
