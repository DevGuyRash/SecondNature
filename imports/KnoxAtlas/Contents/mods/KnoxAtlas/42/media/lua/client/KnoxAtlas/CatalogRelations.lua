local CatalogRelations={}
CatalogRelations.__index=CatalogRelations

local function data(value)
    return type(value)=="table" and getmetatable(value)==nil
end

local function name(value)
    return type(value)=="string" and #value>0 and #value<=180 and not value:find("[%z\1-\31]")
end

local conditionFields={"min","max","forceForItems","forceForRooms","forceForZones","forceForTiles",
    "weightChance","zoneRequires","zoneDisallows","roomTypes","specificId","containerChance","fillRand"}

local function conditions(value,roomName,containerName,path,index)
    local out={eligibility="unverified",roomCategory=roomName,containerType=containerName,
        containerPresence="unverified",tablePath=path,nativeEntryIndex=index}
    for _,key in ipairs(conditionFields) do
        local item=rawget(value,key)
        if type(item)=="string" and #item<=4096 or type(item)=="boolean"
            or type(item)=="number" and item==item and math.abs(item)<math.huge then out[key]=item end
    end
    return out
end

function CatalogRelations.new(context,records,relations,coverage,seen)
    local self=setmetatable({context=context,records=records,relations=relations,coverage=coverage,
        seen=seen,edges={},rooms={},itemCache={},unresolved={},unresolvedCount=0,skipped=0},CatalogRelations)
    coverage.recipeRelations={state="unavailable",count=0,unresolvedItems=0,unsupportedResources=0,
        reason="No accessible recipe definition has been enumerated."}
    return self
end

function CatalogRelations:gap(value)
    self.unresolvedCount=self.unresolvedCount+1
    if #self.unresolved<24 then self.unresolved[#self.unresolved+1]=tostring(value):sub(1,180) end
end

function CatalogRelations:item(value)
    local canonical=type(value)=="string" and value or self.context.call(value,"getFullName")
    if not name(canonical) then self:gap("unreadable item"); return end
    local cached=self.itemCache[canonical]
    if cached==false then self:gap(canonical); return end
    if cached then return cached.id,cached.canonical,cached.obsolete end
    local definition=self.context.items[canonical] or self.context.resolveItem(canonical)
    local resolved=self.context.call(definition,"getFullName")
    if name(resolved) and self.seen["item:"..resolved] then
        cached={id="item:"..resolved,canonical=resolved,obsolete=self.context.call(definition,"getObsolete")==true}
        self.itemCache[canonical]=cached
        return cached.id,cached.canonical,cached.obsolete
    end
    self.itemCache[canonical]=false
    self:gap(canonical)
end

function CatalogRelations:claim(id,evidence,certainty,extra)
    return {id=id..":claim",sourceId="local_game",lineageId=self.context.build..":"..self.context.modSignature,
        evidence=evidence,applicability=evidence=="definition" and "matched" or "unknown",
        certainty=certainty,conditions=extra or {}}
end

function CatalogRelations:edge(from,to,kind,evidence,extra,slot)
    local key=from.."\0"..to.."\0"..kind.."\0"..tostring(slot or "")
    if self.edges[key] then return end
    local count=self.context.relationCount and self.context.relationCount() or #self.relations
    if count>=350000 then self.skipped=self.skipped+1;return end
    self.edges[key]=true
    local id="native-relation:"..self.context.hash(key)..":"..tostring(count+1)
    local relation={id=id,from=from,to=to,kind=kind,conditions=extra or {},
        claim=self:claim(id,evidence,evidence=="definition" and "active_definition" or "candidate_requires_conditions",extra)}
    if self.context.relationSink then self.context.relationSink(relation) else self.relations[#self.relations+1]=relation end
end

function CatalogRelations:record(id,kind,label,properties)
    if self.seen[id] then return true end
    local count=self.context.recordCount and self.context.recordCount() or #self.records
    if count>=78000 then self.skipped=self.skipped+1;return false end
    self.seen[id]=true
    local record={id=id,kind=kind,name=label,properties=properties,claims={self:claim(id,"definition","active_definition")}}
    if self.context.recordSink then self.context.recordSink(record) else self.records[#self.records+1]=record end
    return true
end

function CatalogRelations:recipe(recipe,record,legacy)
    local ctx=self.context
    local stats=self.coverage.recipeRelations
    stats.state,stats.reason="available",nil
    local first=self.context.relationCount and self.context.relationCount() or #self.relations
    record.properties.ingredients,record.properties.tools,record.properties.results={},{},{}
    local function items(list,role,slot,detail)
        local amount=ctx.size(list)
        if amount>4096 then stats.partial=true end
        for i=0,math.min(amount,4096)-1 do
            local value=ctx.at(list,i)
            local id,canonical=self:item(value)
            if id then
                local field=role=="produced_by" and "results" or role=="tool_for" and "tools" or "ingredients"
                local values=record.properties[field]
                if #values<4096 then values[#values+1]=canonical end
                self:edge(id,record.id,role,"definition",detail,slot..":"..i)
            end
            ctx.pulse()
        end
    end
    if legacy then
        local inputs=ctx.call(recipe,"getSource")
        if not inputs then stats.partial=true end
        for i=0,math.min(ctx.size(inputs),1024)-1 do
            local input=ctx.at(inputs,i)
            local keep=ctx.call(input,"isKeep")==true
            items(ctx.call(input,"getItems"),keep and "tool_for" or "ingredient_for","input:"..i,
                {slot=i+1,alternatives=true,kept=keep,count=ctx.call(input,"getCount"),uses=ctx.call(input,"getUse")})
            ctx.pulse()
        end
        local outputs=ctx.call(recipe,"getResults")
        for i=0,math.min(ctx.size(outputs),1024)-1 do
            local output=ctx.at(outputs,i)
            items({ctx.call(output,"getFullType")},"produced_by","output:"..i,
                {slot=i+1,count=ctx.call(output,"getCount"),drainableCount=ctx.call(output,"getDrainableCount")})
            ctx.pulse()
        end
    else
        local queue,visited={},{}
        for _,side in ipairs({{method="getInputs",output=false},{method="getOutputs",output=true}}) do
            local lines=ctx.call(recipe,side.method)
            if not lines then stats.partial=true end
            if ctx.size(lines)>1024 then stats.partial=true end
            for i=0,math.min(ctx.size(lines),1024)-1 do
                queue[#queue+1]={line=ctx.at(lines,i),output=side.output,path=side.method..":"..i,slot=i+1}
                ctx.pulse()
            end
        end
        local head=1
        while head<=#queue do
            local entry=queue[head]
            head=head+1
            local line=entry.line
            if line and not visited[line] then
                visited[line]=true
                local resource=ctx.call(line,"getResourceType")
                if resource and tostring(resource)=="Item" then
                    local role=entry.output and "produced_by"
                        or (ctx.call(line,"isTool")==true or ctx.call(line,"isKeep")==true) and "tool_for" or "ingredient_for"
                    local values=ctx.call(line,entry.output and "getPossibleResultItems" or "getPossibleInputItems")
                    if ctx.size(values)==0 then stats.partial=true end
                    items(values,role,entry.path,
                        {slot=entry.slot,alternatives=true,amount=ctx.call(line,"getAmount"),maxAmount=ctx.call(line,"getMaxAmount"),
                            automationOnly=ctx.call(line,"isAutomationOnly"),handcraftOnly=ctx.call(line,"isHandcraftOnly"),
                            eligibility="recipe_conditions_unverified"})
                else stats.unsupportedResources=stats.unsupportedResources+1 end
                for _,link in ipairs(entry.output and {{method="getCreateToItemScript",output=true}}
                    or {{method="getCreateToItemScript",output=true},{method="getConsumeFromItemScript",output=false},{method="getReplaceOutputScript",output=true}}) do
                    local child=ctx.call(line,link.method)
                    if child then
                        if #queue<4096 then queue[#queue+1]={line=child,output=link.output,path=entry.path.."/"..link.method,slot=entry.slot}
                        else stats.partial=true end
                    end
                    ctx.pulse()
                end
            end
            ctx.pulse()
        end
    end
    stats.count=stats.count+(self.context.relationCount and self.context.relationCount() or #self.relations)-first
end

function CatalogRelations:room(label,id)
    local rooms=self.rooms[label]
    if not rooms then rooms={}; self.rooms[label]=rooms end
    if not rooms[id] then rooms[id]=true; rooms[#rooms+1]=id end
end

function CatalogRelations:distribution(id,label,value,path)
    if not data(value) then self.skipped=self.skipped+1; return end
    if not self:record(id,"distribution",label,{category="loot_distribution",declarative=true}) then return end
    local function itemList(list,suffix,rolls)
        if not data(list) then return end
        if type(rolls)=="number" and rolls<=0 then return end
        local count=#list
        if count>20000 or count%2~=0 then self.skipped=self.skipped+1 end
        for i=1,math.min(count,20000)-1,2 do
            local raw,weight=rawget(list,i),rawget(list,i+1)
            if type(raw)=="string" and type(weight)=="number" and weight>0 and weight<math.huge then
                local item,canonical,obsolete=self:item(raw)
                if item and not obsolete then self:edge(item,id,"possible_source","possible_source",
                    {nativeWeight=weight,weightIsProbability=false,nativeRolls=type(rolls)=="number" and rolls or nil,
                        tablePath=path..suffix,nativeEntryIndex=i,eligibility="unverified"},suffix..":"..i) end
            elseif type(raw)~="string" or type(weight)~="number" then self.skipped=self.skipped+1 end
            self.context.pulse()
        end
    end
    itemList(rawget(value,"items"),".items",rawget(value,"rolls"))
    for _,part in ipairs({"junk","bags"}) do
        local child=rawget(value,part)
        if data(child) then itemList(rawget(child,"items"),"."..part..".items",rawget(child,"rolls")) end
    end
end

function CatalogRelations:finish(suburbs,procedural)
    local ctx=self.context
    self.coverage.recipeRelations.unresolvedItems=self.unresolvedCount
    if self.coverage.recipeRelations.partial or self.unresolvedCount>0 or self.coverage.recipeRelations.unsupportedResources>0 then
        self.coverage.recipeRelations.state="partial"
        self.coverage.recipeRelations.reason="Only enumerated item inputs, retained tools, and item outputs are linked. Fluid, energy, wildcard, and dynamic recipe conditions are not evaluated."
    end
    local recipeUnresolved=self.unresolvedCount
    local stats={state="unavailable",count=0,roomClasses=0,unmappedClasses=0,unresolvedProcedural=0,
        reason="Resolved client loot tables are unavailable. Server scripts and debug-only file readers are not used."}
    self.coverage.distributions=stats
    self.coverage.zones={state="unavailable",reason="Distribution zone conditions are retained as unverified conditions; no mapped zone join is proven."}
    if data(suburbs) then
        stats.state,stats.reason="partial","Possible room sources require the declared container and unverified native conditions. Dynamic callbacks and unmapped classes are not evaluated."
        local proc=data(procedural) and rawget(procedural,"list")
        if not data(proc) then proc=nil end
        local used={}
        for roomName,room in pairs(suburbs) do
            if name(roomName) and data(room) then
                local classId
                for containerName,container in pairs(room) do
                    if name(containerName) and data(container) then
                        if not classId then
                            local id="location_class:"..ctx.hash(roomName)
                            if self:record(id,"location_class",roomName,
                                {category="possible_loot_source",roomCategory=roomName}) then
                                classId=id
                                stats.roomClasses=stats.roomClasses+1
                                if ctx.roomCount and ctx.bindRoomClass then
                                    local count=roomName~="all" and ctx.roomCount(roomName) or 0
                                    if count==0 then stats.unmappedClasses=stats.unmappedClasses+1 end
                                    if ctx.bindRoomClass(classId,roomName,count)<count then self.skipped=self.skipped+1 end
                                else
                                    local rooms=roomName~="all" and self.rooms[roomName] or {}
                                    if #rooms==0 then stats.unmappedClasses=stats.unmappedClasses+1 end
                                    for i=1,#rooms do
                                        self:edge(classId,rooms[i],"possible_source","possible_source",{roomCategory=roomName,eligibility="unverified"})
                                        ctx.pulse()
                                    end
                                end
                            end
                        end
                        if classId then
                            local path="SuburbsDistributions."..roomName.."."..containerName
                            if rawget(container,"procedural")==true then
                                local list=rawget(container,"procList")
                                if data(list) then
                                    if #list>4096 then self.skipped=self.skipped+1 end
                                    for i=1,math.min(#list,4096) do
                                        local entry=rawget(list,i)
                                        if data(entry) and name(rawget(entry,"name")) then
                                            local key=rawget(entry,"name")
                                            local value=proc and rawget(proc,key)
                                            local maximum=rawget(entry,"max")
                                            if maximum==nil or type(maximum)=="number" and maximum>0 then
                                                if data(value) then
                                                    local id="distribution:procedural:"..key
                                                    if not used[id] then self:distribution(id,key,value,"ProceduralDistributions.list."..key); used[id]=true end
                                                    if self.seen[id] then
                                                        self:edge(id,classId,"possible_source","possible_source",
                                                            conditions(entry,roomName,containerName,path..".procList",i),containerName..":"..i)
                                                        stats.count=stats.count+1
                                                    end
                                                else stats.unresolvedProcedural=stats.unresolvedProcedural+1 end
                                            end
                                        else self.skipped=self.skipped+1 end
                                        ctx.pulse()
                                    end
                                else self.skipped=self.skipped+1 end
                            else
                                local id="distribution:room:"..ctx.hash(roomName.."\0"..containerName)
                                self:distribution(id,roomName.." / "..containerName,container,path)
                                if self.seen[id] then
                                    self:edge(id,classId,"possible_source","possible_source",conditions(room,roomName,containerName,path))
                                    stats.count=stats.count+1
                                end
                            end
                        end
                    end
                    ctx.pulse()
                end
            end
            ctx.pulse()
        end
    end
    stats.unresolvedItems,stats.unresolvedExamples,stats.skipped=self.unresolvedCount-recipeUnresolved,self.unresolved,self.skipped
    if self.skipped>0 then stats.partial=true end
end

return CatalogRelations
