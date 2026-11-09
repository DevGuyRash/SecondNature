local Scheduler=require "KnoxAtlas/Scheduler"
local Rules=require "KnoxAtlas/Rules"
local Text=require "KnoxAtlas/Text"
local CatalogRelations=require "KnoxAtlas/CatalogRelations"
local Bridge={}
Bridge.__index=Bridge

local function call(object,method,...)
    if not object then return nil end
    if type(object)=="userdata" and getmetatable(object)==nil then return nil end
    local member=object[method]
    if type(member)~="function" then return nil end
    local ok,value=pcall(member,object,...)
    if ok then return value end
    return nil
end

local function global(name,...)
    if type(_G[name])~="function" then return nil end
    local ok,value=pcall(_G[name],...)
    if ok then return value end
end

local function size(list)
    if not list then return 0 end
    if type(list)=="table" and not list.size then return #list end
    return call(list,"size") or 0
end

local function at(list,index)
    if type(list)=="table" and not list.get then return list[index+1] end
    return call(list,"get",index)
end

local function hash(text)
    local h=5381
    for i=1,#text do h=(h*33+text:byte(i))%4294967296 end
    return string.format("%08x",h)
end

local function strings(list)
    local result={}
    for i=0,size(list)-1 do result[#result+1]=tostring(at(list,i)) end
    return result
end

local function point(object)
    local x,y,z=call(object,"getX"),call(object,"getY"),call(object,"getZ")
    if x and y then return {x=x,y=y,z=z or 0} end
end

local function read(reader,maxBytes)
    if not reader then return nil,"not_found" end
    local parts,n={},0
    local ok,failure=pcall(function()
        while true do
            local line=reader:readLine()
            if line==nil then break end
            line=tostring(line); n=n+#line+(#parts>0 and 1 or 0)
            if n>(maxBytes or 2097152) then error("File exceeds size limit") end
            parts[#parts+1]=line
        end
    end)
    local closed,closeFailure=pcall(function() reader:close() end)
    if not ok then return nil,tostring(failure) end
    if not closed then return nil,tostring(closeFailure) end
    return table.concat(parts,"\n")
end

local function openReader(name,...)
    if type(_G[name])~="function" then return nil,"Native file reader unavailable" end
    local ok,reader=pcall(_G[name],...)
    if not ok then return nil,tostring(reader) end
    if not reader then return nil,"not_found" end
    return reader
end

function Bridge.new(playerNum)
    local self=setmetatable({playerNum=playerNum or 0,sessionMs=0,activeSeconds=0,
        lastWall=global("getTimestampMs") or 0,inspectionCounter=0,samples={},diagnostics={},
        sessionId=tostring(global("getTimestampMs") or 0),mapRevision=0},Bridge)
    self.mods=strings(global("getActivatedMods"))
    self.maps=strings(global("getLotDirectories"))
    self.modSignature=hash(table.concat(self.mods,"|"))
    self.mapSignature=hash(table.concat(self.maps,"|"))
    self.nativeBuild=tostring(global("getGameVersion") or "unknown")
    self.build=tostring(call(global("getCore"),"getGameAndBuildVersion") or self.nativeBuild)
    return self
end

function Bridge:player()
    return global("getSpecificPlayer",self.playerNum) or (self.playerNum==0 and global("getPlayer"))
end

function Bridge:scope(profile)
    local world=global("getWorld")
    local save=tostring(call(world,"getWorld") or "unknown-world")
    local username=tostring(call(self:player(),"getUsername") or global("getCurrentUserProfileName") or "local")
    local multiplayer=global("isClient")==true
    local identity=save.."|"..username.."|"..tostring(profile or "default")
    local rules=self:rules()
    return {id=hash(identity),world=save,generation="native-save-identity",mods=self.modSignature,
        maps=self.mapSignature,rules=rules.signature or "unknown",character=hash(username),
        profile=profile or "default",identityQuality=multiplayer and "ambiguous" or "native_save",
        warning=multiplayer and "Server generations may reuse this client save identity. Use a separate Atlas profile after a server reset." or nil}
end

function Bridge:advance()
    local now=global("getTimestampMs") or self.lastWall
    local elapsed=math.max(0,math.min(1,(now-self.lastWall)/1000))
    self.clockDiscontinuity=false
    if now<self.lastWall or now-self.lastWall>1000 then self.clockDiscontinuity=true end
    self.lastWall=now
    local gameTime=global("getGameTime")
    local dt=call(gameTime,"getRealworldSecondsSinceLastUpdate")
    if type(dt)=="number" and dt>=0 and dt<=1 then
        self.clockQuality="native_frame_delta"; elapsed=dt
    else self.clockQuality="clamped_wall_delta" end
    self.sessionMs=self.sessionMs+elapsed*1000
    local paused=global("isGamePaused")==true
    if not paused and self:player() then self.activeSeconds=self.activeSeconds+elapsed end
    self.gameHours=call(gameTime,"getWorldAgeHours")
    self.multiplier=call(gameTime,"getTrueMultiplier")
    self.paused=paused
end

function Bridge:clock()
    return {wallMs=self.lastWall,sessionMs=self.sessionMs,gameHours=self.gameHours,
        activeSeconds=self.activeSeconds,paused=self.paused,multiplier=self.multiplier,timeMultiplier=self.multiplier,
        quality=self.clockQuality,discontinuity=self.clockDiscontinuity,sessionId=self.sessionId}
end

function Bridge:wallNow() return global("getTimestampMs") or self.lastWall end

function Bridge:capabilities()
    local allowed=not (ISWorldMap and ISWorldMap.IsAllowed) or ISWorldMap.IsAllowed()
    return {clientLua=true,build=self.build,multiplayer=global("isClient")==true,
        nativeMap=allowed,fullAtlas=allowed,privateFiles=type(getFileReader)=="function" and type(getFileWriter)=="function",
        snapshotPacks=type(getModFileReader)=="function",https=false,guidanceSound=type(getSoundManager)=="function",
        observationSynchronization=global("isClient")==true and "stabilization_heuristic" or "local",
        clock=self.clockQuality or "unprobed",coverage=self.coverage or {},diagnostics=self.diagnostics}
end

function Bridge:storageIO()
    return {read=function(path,limit)
        if path:find("..",1,true) or path:sub(1,1)=="/" then return nil,"Unsafe storage path" end
        local reader,error=openReader("getFileReader",path,false)
        if not reader then return nil,error end
        return read(reader,limit)
    end,write=function(path,text)
        if path:find("..",1,true) or path:sub(1,1)=="/" then return nil,"Unsafe storage path" end
        local writer=global("getFileWriter",path,true,false)
        if not writer then return nil,"Native file writer unavailable" end
        local ok,failure=pcall(function() writer:write(text) end)
        local closed,closeFailure=pcall(function() writer:close() end)
        if not ok then return nil,tostring(failure) end
        if not closed then return nil,tostring(closeFailure) end
        return true
    end}
end

function Bridge:readModFile(modId,path,limit)
    if type(path)~="string" or path:find("..",1,true) or path:sub(1,1)=="/" or path:find("\\",1,true) then
        return nil,"Unsafe snapshot path"
    end
    local reader,error=openReader("getModFileReader",modId,path,false)
    if not reader then return nil,error end
    return read(reader,limit)
end

function Bridge:readModFileJob(modId,path,limit)
    local reader
    local function close()
        if reader then pcall(reader.close,reader); reader=nil end
    end
    local job=Scheduler.job("read-snapshot:"..tostring(modId)..":"..tostring(path),6,tostring(path),function(pulse)
        if type(path)~="string" or path:find("..",1,true) or path:sub(1,1)=="/" or path:find("\\",1,true) then
            return {error="Unsafe snapshot path"}
        end
        local error
        reader,error=openReader("getModFileReader",modId,path,false)
        if not reader then return {error=error} end
        local parts,bytes={},0
        while true do
            local ok,line=pcall(reader.readLine,reader)
            if not ok then close(); return {error=tostring(line)} end
            if line==nil then break end
            line=tostring(line)
            local separator=#parts>0 and 1 or 0
            local encoded,failure=Text.toBytes(line,(limit or 8388608)-bytes-separator,pulse)
            if not encoded then close(); return {error=failure} end
            bytes=bytes+#encoded+separator
            if bytes>(limit or 8388608) then close(); return {error="Snapshot byte limit exceeded"} end
            parts[#parts+1]=line
            pulse(bytes/math.max(1,limit or 8388608))
        end
        close()
        return {text=table.concat(parts,"\n"),bytes=bytes}
    end)
    local step,cancel=job.step,job.cancel
    job.step=function(maxOps,budget) local result=step(maxOps,budget); if result.done then close() end; return result end
    job.cancel=function() close(); cancel() end
    return job
end

function Bridge:catalogJob(onDefinitions)
    local bridge=self
    return Scheduler.job("native-definitions",5,self.modSignature..self.mapSignature,function(pulse)
        local records,relations,coverage={},{},{}
        local report={phase="definitions",progress=0,processed=0,records=0,relations=0}
        local function checkpoint()
            if report.phase=="linking" then report.processed=report.processed+1 end
            report.records,report.relations=#records,#relations
            pulse(report)
        end
        local function phase(name,domain,total)
            report.phase,report.domain,report.total=name,domain,total
            report.processed,report.progress=0,0
            checkpoint()
        end
        local manager=global("getScriptManager")
        local domains={{kind="item",method="getAllItems"},{kind="vehicle",method="getAllVehicleScripts"},
            {kind="recipe",method="getAllRecipes"},{kind="recipe",method="getAllCraftRecipes"}}
        local seen,itemDefinitions={},{}
        local joins=CatalogRelations.new({call=call,size=size,at=at,hash=hash,pulse=checkpoint,
            items=itemDefinitions,resolveItem=function(value) return call(manager,"FindItem",value) end,
            build=bridge.build,modSignature=bridge.modSignature,mapSignature=bridge.mapSignature},records,relations,coverage,seen)
        local function publishDefinitions(stage)
            if not onDefinitions then return end
            local definitions,definitionRelations={},{}
            phase("definitions_publication",stage,#records+#relations)
            for _,record in ipairs(records) do
                definitions[#definitions+1]=record
                report.processed=report.processed+1; report.progress=report.processed/math.max(1,report.total); checkpoint()
            end
            for _,relation in ipairs(relations) do
                definitionRelations[#definitionRelations+1]=relation
                report.processed=report.processed+1; report.progress=report.processed/math.max(1,report.total); checkpoint()
            end
            onDefinitions({sourceId="local_game",signature=bridge.build..":"..bridge.modSignature..":definitions:"..stage,
                manifest={providerId="local_game",lineageId=bridge.build..":"..bridge.modSignature,sourceClass="local",enabled=true},
                records=definitions,relations=definitionRelations,coverage={state="partial",definitions=stage,
                    recipes=stage=="complete" and "indexed" or "indexing",locations="indexing"}})
        end
        for _,domain in ipairs(domains) do
            local list=call(manager,domain.method)
            coverage[domain.method]={state=list and "available" or "unavailable",count=size(list)}
            phase("definitions",domain.method,math.min(size(list),50000))
            for i=0,math.min(size(list),50000)-1 do
                local value=at(list,i)
                local canonical=domain.kind=="recipe" and (domain.method=="getAllRecipes" and call(value,"getFullType")
                    or call(value,"getScriptObjectFullType")) or call(value,"getFullName")
                if canonical then
                    canonical=tostring(canonical)
                    local id=domain.kind..":"..(domain.kind=="recipe" and (domain.method=="getAllRecipes" and "legacy:" or "craft:") or "")..canonical
                    if not seen[id] then
                        seen[id]=true
                        local properties={canonicalId=canonical,category=domain.kind}
                        if domain.kind=="item" then
                            itemDefinitions[canonical]=value
                            properties.category=tostring(call(value,"getDisplayCategory") or "item")
                            properties.weight=call(value,"getActualWeight")
                        elseif domain.kind=="vehicle" then
                            properties.mass=call(value,"getMass")
                            properties.engineForce=call(value,"getEngineForce")
                        end
                        local record={id=id,kind=domain.kind,
                            name=tostring(domain.kind=="item" and call(value,"getDisplayName") or call(value,"getName") or canonical),
                            aliases={canonical},properties=properties,claims={{id="definition:"..id,
                                sourceId="local_game",lineageId=bridge.build..":"..bridge.modSignature,
                                evidence="definition",applicability="matched",certainty="active_definition"}},
                            definitionSignature=bridge.modSignature}
                        records[#records+1]=record
                        if domain.kind=="recipe" then joins:recipe(value,record,domain.method=="getAllRecipes") end
                    end
                end
                report.processed=i+1; report.progress=report.processed/math.max(1,report.total)
                checkpoint()
            end
            if domain.method=="getAllVehicleScripts" then publishDefinitions("items_and_vehicles") end
        end
        publishDefinitions("complete")
        local world=global("getWorld")
        local grid=call(world,"getMetaGrid")
        local buildings=call(grid,"getBuildings")
        coverage.buildings={state=buildings and "static_metadata" or "unavailable",count=size(buildings)}
        report.buildings=math.min(size(buildings),60000)
        phase("buildings",nil,report.buildings)
        for i=0,math.min(size(buildings),60000)-1 do
            if #records>=60000 then coverage.recordLimit={state="partial",limit=60000,reason="Native extraction cap reached"}; break end
            local building=at(buildings,i)
            report.building=i+1
            local x,y=call(building,"getX"),call(building,"getY")
            if x and y then
                local w,h=call(building,"getW") or 1,call(building,"getH") or 1
                local id="building:"..bridge.mapSignature..":"..tostring(call(building,"getIDString") or (x..","..y))
                local p={x=x+w/2,y=y+h/2,z=0,mapId=bridge.mapSignature}
                local rooms=call(building,"getRooms")
                local categories={}
                phase("rooms",nil,math.min(size(rooms),256))
                for j=0,math.min(size(rooms),256)-1 do
                    if #records>=60000 then break end
                    local room=at(rooms,j)
                    local label=tostring(call(room,"getName") or "room")
                    categories[label]=true
                    local rx,ry=call(room,"getX") or x,call(room,"getY") or y
                    local rp={x=rx+(call(room,"getW") or 1)/2,y=ry+(call(room,"getH") or 1)/2,z=call(room,"getZ") or 0,mapId=bridge.mapSignature}
                    local rid="room:"..bridge.mapSignature..":"..tostring(call(room,"getIDString") or (id..":"..j))
                    records[#records+1]={id=rid,kind="room",name=label,point=rp,
                        approach={x=x-2,y=y+h/2,z=0,mapId=bridge.mapSignature},
                        properties={category=label,buildingId=id,floor=rp.z},claims={{id="placement:"..rid,
                            sourceId="local_game",lineageId=bridge.mapSignature,evidence="placement",point=rp,
                            applicability="matched",certainty="static_metadata"}}}
                    relations[#relations+1]={id=rid..":building",from=rid,to=id,kind="within"}
                    joins:room(label,rid)
                    report.processed=j+1; report.progress=report.processed/math.max(1,report.total)
                    checkpoint()
                end
                local labels={}; for label in pairs(categories) do labels[#labels+1]=label end; table.sort(labels)
                records[#records+1]={id=id,kind="building",name=#labels>0 and table.concat(labels,", ") or "Mapped building",
                    point=p,approach={x=x-2,y=y+h/2,z=0,mapId=bridge.mapSignature},
                    properties={category="building",roomCategories=labels,width=w,height=h},claims={{id="placement:"..id,
                        sourceId="local_game",lineageId=bridge.mapSignature,evidence="placement",point=p,
                        applicability="matched",certainty="static_metadata"}}}
            end
            report.phase,report.domain,report.total="buildings",nil,report.buildings
            report.processed=i+1; report.progress=report.processed/math.max(1,report.total)
            checkpoint()
        end
        phase("linking",nil,nil)
        joins:finish(_G.SuburbsDistributions,_G.ProceduralDistributions)
        coverage.fixtures={state="partial",reason="Only static mapped rooms and legitimately inspected containers are indexed."}
        bridge.coverage=coverage
        return {sourceId="local_game",signature=bridge.build..bridge.modSignature..bridge.mapSignature,
            manifest={providerId="local_game",lineageId=bridge.build,sourceClass="local",localGame=true,enabled=true,license="local game access",domains={"definitions","recipes","distributions","buildings","rooms"}},
            records=records,relations=relations,coverage=coverage}
    end)
end

function Bridge:mapJob(mapUI)
    local bridge=self
    return Scheduler.job("native-roads",4,self.mapSignature,function(pulse)
        local canvas=mapUI and (mapUI.mapUI or mapUI)
        local object=canvas and canvas.javaObject
        local api=mapUI and mapUI.mapAPI or call(object,"getAPIv3")
        local streets=call(api,"getStreetsAPI")
        if not streets then return {roads={},coverage={state="unavailable",reason="Native street enumeration unavailable"}} end
        local roads={}
        local count=call(streets,"getStreetDataCount") or 0
        local seen={}
        for d=0,count-1 do
            local data=call(streets,"getStreetDataByIndex",d)
            local entries=global("getStreets",data)
            local n=size(entries)
            for i=0,n-1 do
                local street=at(entries,i)
                local p={}
                local pn=math.min(call(street,"getNumPoints") or 0,16384)
                for j=0,pn-1 do
                    local x,y=call(street,"getPointX",j),call(street,"getPointY",j)
                    if x and y then p[#p+1]={x=x,y=y,mapId=bridge.mapSignature} end
                    pulse((d+i/math.max(1,n))/math.max(1,count))
                end
                if #p>1 then
                    local label=tostring(call(street,"getTranslatedText") or call(street,"getUntranslatedText") or "Mapped street")
                    local signature=label..":"..p[1].x..":"..p[1].y..":"..p[#p].x..":"..p[#p].y
                    if not seen[signature] then
                        seen[signature]=true
                        roads[#roads+1]={id="road:"..hash(signature),points=p,geometry=p,name=label,label=label,
                            sourceId="local_game",mapSignature=bridge.mapSignature,
                            properties={coverage="street_metadata",level="unknown",clearance="unknown",labelWidth=call(street,"getWidth")}}
                    end
                end
                pulse((d+i/math.max(1,n))/math.max(1,count))
            end
        end
        local spatial={cellSize=1024,cells={},entries=0}
        local byId={}
        for _,road in ipairs(roads) do
            byId[road.id]=road
            for j=2,#road.points do
                local a,b=road.points[j-1],road.points[j]
                local x0,x1=math.floor(math.min(a.x,b.x)/1024),math.floor(math.max(a.x,b.x)/1024)
                local y0,y1=math.floor(math.min(a.y,b.y)/1024),math.floor(math.max(a.y,b.y)/1024)
                if (x1-x0+1)*(y1-y0+1)<=4096 and spatial.entries<200000 then
                    for x=x0,x1 do for y=y0,y1 do
                        local key=x..","..y
                        local bucket=spatial.cells[key] or {ids={},seen={}}; spatial.cells[key]=bucket
                        if not bucket.seen[road.id] then bucket.seen[road.id]=true; bucket.ids[#bucket.ids+1]=road.id; spatial.entries=spatial.entries+1 end
                        pulse()
                    end end
                else spatial.partial=true end
            end
        end
        for _,bucket in pairs(spatial.cells) do bucket.seen=nil; pulse() end
        return {roads=roads,spatial=spatial,roadsById=byId,coverage={state="partial",count=#roads,reason="Named-street geometry; drivable coverage, direction and crossing levels are unverified."}}
    end)
end

function Bridge:isExplored(p)
    if not p or not WorldMapVisited then return false end
    local ok,value=pcall(function() return WorldMapVisited.getInstance():isKnown(math.floor(p.x),math.floor(p.y)) end)
    return ok and value==true
end

function Bridge:telemetry()
    local player=self:player()
    if not player then return nil end
    local p=point(player)
    local vehicle=call(player,"getVehicle")
    local record={position=p,heading=call(player,"getDirectionAngle"),walking=vehicle==nil,
        sessionMs=self.sessionMs,activeSeconds=self.activeSeconds,gameHours=self.gameHours,
        sessionId=self.sessionId,paused=self.paused,clockQuality=self.clockQuality,discontinuity=self.clockDiscontinuity}
    if vehicle then
        local script=call(vehicle,"getScript")
        local parts=call(vehicle,"getPartCount") or 0
        local fuel,capacity,tankId
        local conditions={}
        for i=0,math.min(parts,128)-1 do
            local part=call(vehicle,"getPartByIndex",i)
            local id=tostring(call(part,"getId") or i)
            conditions[id]=call(part,"getCondition")
            if id=="GasTank" then
                fuel=call(part,"getContainerContentAmount"); capacity=call(part,"getContainerCapacity"); tankId=id
            end
        end
        record.vehicle={id=tostring(call(vehicle,"getId") or "unknown"),definition=tostring(call(vehicle,"getScriptName") or "unknown"),
            mass=call(vehicle,"getMass"),speedKmHour=call(vehicle,"getCurrentSpeedKmHour"),
            engineRunning=call(vehicle,"isEngineRunning"),engineCondition=call(vehicle,"getEngineCondition"),
            fuel=fuel,fuelCapacity=capacity,tankId=tankId,fuelUnits="l",fuelUnitsVerified=true,
            fuelSynchronization=global("isClient")==true and "unverified" or "local",parts=conditions,
            towing=call(vehicle,"getVehicleTowing")~=nil,towed=call(vehicle,"getVehicleTowedBy")~=nil,
            maxSpeed=call(script,"getMaxSpeed"),enginePower=call(script,"getEnginePower")}
        record.speedKmHour=record.vehicle.speedKmHour
    end
    return record
end

function Bridge:vehicleProfile(id)
    if type(id)~="string" or #id>256 then return nil end
    id=id:gsub("^vehicle:","")
    local script=call(global("getScriptManager"),"getVehicle",id)
    if not script then return nil end
    local extents=call(script,"getExtents")
    return {id="manual:"..id,definition=call(script,"getFullName") or id,mass=call(script,"getMass"),
        dimensions={width=call(extents,"x"),height=call(extents,"y"),length=call(extents,"z"),units="native_script_extents"},
        provenance="manually_selected_script_definition",fuelSynchronization="unavailable"}
end

function Bridge:riskCellTiles()
    local value=global("getChunkSizeInSquares")
    if type(value)=="number" and value>0 and value<=64 and value%1==0 then return value end
end

function Bridge:visibleRiskSample()
    local player=self:player()
    local actors=call(player,"getSpottedList")
    if not actors then return nil,"Native spotted-actor list is unavailable" end
    local sightings={}
    for i=0,math.min(size(actors),256)-1 do
        local actor=at(actors,i)
        local square=call(actor,"getCurrentSquare")
        if global("instanceof",actor,"IsoZombie")==true and call(actor,"isDead")==false and call(square,"isCanSee",player)==true then
            local p=point(actor)
            if p then sightings[#sightings+1]=p end
        end
    end
    return {scopeId=self.scopeId,mapSignature=self.mapSignature,rulesSignature=self:rules().signature,
        gameHours=self.gameHours,cellTiles=self:riskCellTiles(),source="native_player_spotted_list",sightings=sightings}
end

function Bridge:staticPopulationAt(x,y,z)
    if z~=0 or type(x)~="number" or type(y)~="number" then return nil end
    local grid=call(global("getWorld"),"getMetaGrid")
    local chunk=call(grid,"getChunkDataFromTile",math.floor(x),math.floor(y))
    local value=call(chunk,"getUnadjustedZombieIntensity")
    if type(value)=="number" and value>=0 and value<=255 then return value end
end

function Bridge:containerLocator(container)
    local square=call(container,"getSourceGrid")
    local parent=call(container,"getParent")
    if not square then square=call(parent,"getSquare") end
    local p=point(square)
    if not p then return nil end
    local sprite=call(call(parent,"getSprite"),"getName")
    local index=call(parent,"getContainerIndex",container) or 0
    local objectIndex=call(parent,"getObjectIndex")
    local kind=tostring(call(container,"getType") or "unknown")
    return {id=table.concat({self.mapSignature,p.x,p.y,p.z,kind,index,objectIndex or "?"},":"),
        mapId=self.mapSignature,x=p.x,y=p.y,z=p.z,objectType=kind,sprite=tostring(sprite or "unknown"),
        containerIndex=index,objectIndex=objectIndex,replacementToken=tostring(sprite or "unknown")..":"..tostring(objectIndex or "?")}
end

function Bridge:beginInspection(container)
    local locator=self:containerLocator(container)
    if locator then self.inspectionIntent={id=locator.id,sessionMs=self.sessionMs}; self.inspection=nil end
end

function Bridge:containerCounts(container,limit)
    local list=call(container,"getItems")
    if not list or size(list)>(limit or 512) then return nil end
    local counts={}
    for i=0,size(list)-1 do
        local id=call(at(list,i),"getFullType")
        if id then counts[tostring(id)]=(counts[tostring(id)] or 0)+1 end
    end
    return counts
end

function Bridge:visibleInventorySample(settings)
    local loot=global("getPlayerLoot",self.playerNum)
    if not loot or not loot.inventoryPane or loot.collapsed or call(loot,"isVisible")==false then
        self.inspection=nil; return nil
    end
    local container=loot.inventoryPane.inventory
    if not container or call(container,"isInCharacterInventory",self:player()) then self.inspection=nil; return nil end
    local locator=self:containerLocator(container)
    if not locator then return nil end
    if not self.inspectionIntent or self.inspectionIntent.id~=locator.id then return nil end
    local items=call(container,"getItems")
    if size(items)>4096 then return nil,"Container exceeds inspection item limit" end
    local counts={}
    for i=0,size(items)-1 do
        local item=at(items,i)
        local id=call(item,"getFullType")
        if id then counts[tostring(id)]=(counts[tostring(id)] or 0)+1 end
    end
    local tokens={}; for id,n in pairs(counts) do tokens[#tokens+1]=id.."="..n end; table.sort(tokens)
    local signature=hash(table.concat(tokens,"|"))
    local current=self.inspection
    if not current or current.id~=locator.id then
        self.inspectionCounter=self.inspectionCounter+1
        current={id=locator.id,signature=signature,startMs=self.sessionMs,changedMs=self.sessionMs,
            visitId=self.sessionId..":"..self.inspectionCounter}; self.inspection=current
    elseif current.signature~=signature then current.signature=signature; current.changedMs=self.sessionMs end
    local dwell=(settings["memory.dwellSeconds"] or 1)*1000
    local settle=settings["memory.settleMs"] or 750
    if self.sessionMs-current.startMs<dwell or self.sessionMs-current.changedMs<settle then return nil end
    local pending=0
    if ISTimedActionQueue then
        local queue=ISTimedActionQueue.getTimedActionQueue(self:player())
        for _,action in ipairs(queue and queue.queue or {}) do
            if action.srcContainer==container or action.destContainer==container then pending=pending+1 end
        end
    end
    local building=call(call(container,"getSourceGrid"),"getBuilding")
    local buildingDef=call(building,"getDef")
    local kind="fixture"
    local parent=call(container,"getParent")
    if call(container,"isVehiclePart") or call(container,"isVehicleSeat") then kind="vehicle"
    elseif type(instanceof)=="function" and parent and instanceof(parent,"IsoDeadBody") then kind="corpse"
    elseif call(container,"getContainingItem") then kind="bag"
    elseif locator.objectType=="floor" then kind="floor" end
    return {scopeId=self.scopeId,locator=locator,identityQuality="composed",origin=(kind=="vehicle" or kind=="corpse" or kind=="bag") and "mobile" or "unknown",containerKind=kind,
        containerClass=locator.objectType,counts=counts,gameHours=self.gameHours,sessionMs=self.sessionMs,
        sessionId=self.sessionId,sync=global("isClient")==true and "stabilized" or "verified",
        visible=true,inspectionId=current.visitId,visitId=current.visitId,inspectionStartedSessionMs=current.startMs,settled=pending==0,
        pendingTransfers=pending,countSemantics="direct_item_entries",contamination={},
        buildingId=buildingDef and tostring(call(buildingDef,"getIDString")) or nil}
end

function Bridge:rules()
    local client=global("isClient")
    local mode
    if type(client)=="boolean" then mode=client end
    local synchronized=KnoxAtlas and KnoxAtlas.sessionSynchronized==true
    return Rules.snapshot({build=self.build,multiplayer=mode,sessionReady=self:player()~=nil,
        sandboxSynchronized=synchronized,publicOptionsSynchronized=synchronized,definitionSignature=self.modSignature,
        readSandbox=function(name) return call(call(global("getSandboxOptions"),"getOptionByName",name),"getValue") end,
        readPublicOption=function(name)
            if name~="SafehousePreventsLootRespawn" then return nil end
            return call(global("getServerOptions"),"getOption",name)
        end})
end

function Bridge:shutdown()
    self.inspection=nil
end

Bridge.hash=hash
Bridge.call=call
Bridge.listSize=size
Bridge.listAt=at
return Bridge
