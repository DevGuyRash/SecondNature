local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Catalog=require "KnoxAtlas/Catalog"
local Composition=require "KnoxAtlas/CatalogComposition"
local Query=require "KnoxAtlas/Query"
local Json=require "KnoxAtlas/Json"
local passed=0
local function finish(job)
    for _=1,1000000 do
        local update=job.step(1000)
        assert(not update.error,update.error)
        if update.done then return assert(update.result) end
    end
    error("catalog composition contract did not finish")
end
local function point(x,map,z) return {x=x,y=10,z=z or 0,mapId=map or "fixture"} end
local function claim(id,evidence,p) return {id=id,evidence=evidence or "annotation",applicability="matched",point=p} end
local function partition(id,class,records,relations,precedence)
    return {sourceId=id,signature=id..":1",manifest={sourceClass=class,lineageId=id,fieldPrecedence=precedence},
        records=records,relations=relations or {},coverage={}}
end
local function record(id,kind,name,p,properties)
    return {id=id,kind=kind,name=name,point=p,properties=properties or {},claims={claim(id..":claim","annotation",p)}}
end
local function build(parts,allowance)
    return finish(Catalog.buildJob(parts,nil,{metadataMiB=96,textBytes=2048,byteAllowance=allowance}))
end
local function compose(private,public)
    local result=finish(Composition.job(private,public,{metadataMiB=96}))
    assert(not result.budgetLimited,"fixture catalogs must fit their shared budget")
    return result.catalog
end
local function ids(result)
    local list={}
    for _,row in ipairs(result.rows) do list[#list+1]=row.id end
    table.sort(list)
    return table.concat(list,"|")
end
local function search(catalog,text,scope)
    return finish(Query.searchJob(catalog,assert(Query.parse(text)),scope or {},{fuzzy=false,maxFieldBytes=2048,maxResults=10000}))
end
local function check(name,fn) fn(); passed=passed+1; print("PASS "..name) end
local axe=record("item:axe","item","Native axe",nil,{canonicalId="Base.Axe"}); axe.aliases={"chopper"}
local publicPlace=record("place:collision","place","Public label",point(100),{public=true,tags={"public"}})
publicPlace.claims={claim("public:claim","definition")}
local native=partition("native","local",{axe,record("building:group","building","Group",point(600)),record("item:zulu","item","Zulu tool")})
local pack=partition("pack","snapshot",{publicPlace},{{id="relation:future",from="item:zulu",to="a:private",kind="located_in",claim=claim("edge:claim","placement",point(600))}})
local privatePlace=record("place:collision","place","Private label",point(900),{tags={"private"},buildingId="building:group"})
privatePlace.aliases={"newalias"}
local privateRecord=record("a:private","waypoint","New camp",point(600),{buildingId="building:group"})
privateRecord.aliases={"campalias"}
local remembered=record("memory:axe","remembered_item","Base.Axe",point(610),{itemId="axe",buildingId="building:group"})
local manual=partition("knoxatlas:private","private",{privateRecord,privatePlace})
local memory=partition("knoxatlas:private-memory","private",{remembered})
local public=build({native,pack})
local private=build({manual,memory})
local composed=compose(private,public)
local full=build({native,pack,manual,memory})
check("composition preserves flat entity merge ranks claims aliases and cross-record names",function()
    assert(Catalog.count(composed)==Catalog.count(full))
    for index=1,Catalog.count(full) do
        local id=Catalog.idAt(full,index)
        assert(Json.encode(Catalog.resolve(composed,id))==Json.encode(Catalog.resolve(full,id)),"ordinary merge differs for "..id)
        assert(Catalog.resolve(composed,id)._ranks==nil,"published entities discard merge ranks")
    end
    assert(Catalog.resolve(composed,"place:collision").name=="Private label","equal rank uses the existing private-first source order")
    assert(Catalog.resolve(composed,"memory:axe").name=="Native axe","memory names use current public definitions")
end)
check("public ordinal text chunks remain shared while private fallbacks stay sorted",function()
    for ordinal=1,Catalog.count(public) do local id=Catalog.idAt(public,ordinal);assert(Catalog.idAt(composed,ordinal)==id,"public ordinal must stay unchanged") end
    assert(composed.postings.text.gramBlocks==public.postings.text.gramBlocks and type(public.postings.text.gramBlocks)=="table")
    assert(composed.coverage.relationCount==public.coverage.relationCount)
    local previous
    for _,id in ipairs(composed.postings.text.fallbackIds) do assert(not previous or previous<id); previous=id end
end)
check("ordinary and composed catalog queries retain exact kind text alias scope and grouping matches",function()
    for _,text in ipairs({"kind = waypoint","camp","campalias","Private label","newalias","Native axe","chopper","kind = remembered_item AND axe","Zulu",'ALL_OF("New camp", "Native axe") WITHIN building'}) do
        local a,b=search(composed,text),search(full,text)
        assert(ids(a)==ids(b),text.." lost matching IDs")
        assert(a.total==b.total and a.unknown==b.unknown,text.." changed exact or unknown counts")
    end
    local scope={area={center=point(900),radius=50}}
    assert(ids(search(composed,"",scope))==ids(search(full,"",scope)))
    assert(composed.coverage.unresolvedRelations==0 and not composed.coverage.partial,"private records resolve public relation endpoints")
end)
check("private collision moves retain every map and floor while old public cells filter exactly",function()
    local old=Catalog.pointCandidates(composed,{minX=99,minY=9,maxX=101,maxY=11,mapId="fixture"},0,100)
    assert(#old==0,"an old public cell must not retain the replaced private collision point")
    local moved=Catalog.pointCandidates(composed,{minX=899,minY=9,maxX=901,maxY=11,mapId="fixture"},0,100)
    assert(#moved==1 and moved[1]=="place:collision")
    local revised=partition("knoxatlas:private","private",{record("place:collision","place","Moved",point(300,"other",2))})
    local changed=compose(build({revised,memory}),public)
    local found=Catalog.pointCandidates(changed,{minX=299,minY=9,maxX=301,maxY=11,mapId="other"},2,100)
    assert(#found==1 and found[1]=="place:collision" and changed.spatial.maps.other and changed.spatial.floors[2])
end)
check("recomposition starts from the public base so private deletion and rename cannot linger",function()
    local empty=build({partition("knoxatlas:private","private",{}),partition("knoxatlas:private-memory","private",{})})
    local deleted=compose(empty,public)
    assert(not Catalog.resolve(deleted,"a:private") and not Catalog.resolve(deleted,"memory:axe"))
    assert(Catalog.resolve(deleted,"place:collision").name=="Public label")
    assert(search(deleted,"New camp").total==0 and search(deleted,"newalias").total==0)
    local renamed=partition("knoxatlas:private","private",{record("a:private","waypoint","Renamed camp",point(700))})
    local changed=compose(build({renamed}),public)
    assert(search(changed,"Renamed camp").total==1 and search(changed,"New camp").total==0)
end)
check("combined retained accounting includes both lanes and composition under one 96 MiB total",function()
    assert(composed.resources.accountedBytes==private.resources.accountedBytes+public.resources.accountedBytes+composed.resources.components.composition)
    assert(composed.resources.accountedBytes<=96*1048576)
    assert(composed.resources.excludes:find("JVM heap",1,true))
    local larger={}
    for i=1,200 do larger[i]=record("waypoint:"..i,"waypoint","Private "..i,nil,{note=string.rep("x",1024)}) end
    local growing=build({partition("knoxatlas:private","private",larger)})
    local initial=Composition.allowance(private,96*1048576)
    local reduced=Composition.allowance(growing,96*1048576)
    assert(reduced<initial,"completed private growth reduces the next public allowance")
    local bounded=build({native,pack},reduced)
    assert(bounded.resources.budgetBytes==reduced and bounded.resources.metadataMiB==96)
    assert(compose(growing,bounded).resources.accountedBytes<=96*1048576)
end)
check("composition remains sliced and stops at the next expired native frame boundary",function()
    local job=Composition.job(private,public,{metadataMiB=96})
    local calls=0
    local first=job.step(100000,{clock=function() calls=calls+1; return calls end,deadline=1})
    assert(not first.done and calls<=2,"an expired frame yields before traversing the whole catalog")
    local result=finish(job)
    assert(result.catalog and Catalog.count(result.catalog)==Catalog.count(full))
end)
check("merged alias truncation reports the same incomplete coverage as an ordinary catalog",function()
    local first=record("waypoint:alias-collision","waypoint","Alias collision")
    local second=record("waypoint:alias-collision","waypoint","Alias collision")
    first.aliases={}; second.aliases={}
    for i=1,64 do first.aliases[i]="privatealias"..i; second.aliases[i]="publicalias"..i end
    local a=partition("knoxatlas:private","private",{first})
    local b=partition("installed:fixture","snapshot",{second})
    local ordinary=build({a,b})
    local combined=compose(build({a}),build({b}))
    assert(#Catalog.resolve(combined,first.id).aliases==64 and combined.coverage.truncatedAliases==64)
    assert(ordinary.coverage.partial and combined.coverage.partial)
    local actual,expected=search(combined,"publicalias64"),search(ordinary,"publicalias64")
    assert(actual.total==0 and expected.total==0 and actual.partial and expected.partial)
    local found=false
    for _,gap in ipairs(combined.coverage.gaps) do if gap.reason=="merged entity alias limit exceeded" then found=true end end
    assert(found,"The ordinary merged alias gap must remain available to consumers")
end)
print("Catalog composition checks "..passed.." passed")
return "PASS catalog composition behavior"
