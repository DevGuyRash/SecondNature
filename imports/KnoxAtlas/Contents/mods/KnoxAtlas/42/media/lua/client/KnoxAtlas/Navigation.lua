local Navigation = {}
local abs, sqrt, min, max, floor = math.abs, math.sqrt, math.min, math.max, math.floor
local huge, EPS = math.huge, 0.000001
local function finite(n) return type(n)=='number' and n==n and n~=huge and n~=-huge end
local function copy(value,seen)
    if type(value)~='table' then return value end
    seen=seen or {}; if seen[value] then return seen[value] end
    local out={}; seen[value]=out; for k,v in pairs(value) do out[k]=copy(v,seen) end; return out
end
local function point(p) return type(p)=='table' and finite(p.x) and finite(p.y) end
local function distance(a,b) return sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function project(p,a,b)
    local dx,dy=b.x-a.x,b.y-a.y; local den=dx*dx+dy*dy
    local t=den>0 and max(0,min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/den)) or 0
    local q={x=a.x+dx*t,y=a.y+dy*t,z=a.z,mapId=a.mapId}
    return t,distance(p,q),q
end
local function atan2(y,x)
    if math.atan2 then return math.atan2(y,x) end
    if x>0 then return math.atan(y/x) end
    if x<0 then return math.atan(y/x)+(y>=0 and math.pi or -math.pi) end
    return y>0 and math.pi/2 or y<0 and -math.pi/2 or 0
end
local function wrap(a) while a>180 do a=a-360 end; while a<=-180 do a=a+360 end; return a end
local function key(x,y) return tostring(x)..','..tostring(y) end
local function scopeId(scope) return type(scope)=='table' and scope.id or scope end
local function routeIndex(calculation)
    local index={edges={},grid={},cellSize=64,distance=0}
    for li,leg in ipairs(calculation.legs or {}) do
        for ei,e in ipairs(leg.edges or {}) do
            local row={edge=e,legIndex=li,edgeIndex=ei,startDistance=index.distance,index=#index.edges+1}
            index.edges[#index.edges+1]=row; index.distance=index.distance+e.distance
            local x0,y0=floor(min(e.a.x,e.b.x)/64),floor(min(e.a.y,e.b.y)/64)
            local x1,y1=floor(max(e.a.x,e.b.x)/64),floor(max(e.a.y,e.b.y)/64)
            for x=x0,x1 do for y=y0,y1 do
                local cell=key(x,y); local bucket=index.grid[cell] or {}; index.grid[cell]=bucket; bucket[#bucket+1]=row.index
            end end
        end
    end
    index.suffixSeconds={}; index.suffixFuel={}
    local seconds,fuel=0,0
    for i=#index.edges,1,-1 do
        local edge=index.edges[i].edge; local cost=edge.cost or {}
        if seconds~=nil then if cost.time==nil then seconds=nil else seconds=seconds+cost.time+(edge.turnSeconds or 0) end end
        if fuel~=nil then if cost.fuel==nil then fuel=nil else fuel=fuel+cost.fuel+(edge.turnFuel or 0) end end
        index.suffixSeconds[i]=seconds; index.suffixFuel[i]=fuel
    end
    return index
end
local function firstPending(execution,plan)
    for _,s in ipairs(plan and plan.stops or execution.stops or {}) do if not execution.reached[s.id] and not execution.skipped[s.id] then return s.id end end
end
local function same(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~='table' then return a==b end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local function fields(value,names)
    local out={}
    for _,name in ipairs(names) do out[name]=copy(value[name]) end
    return out
end
local function visitIntent(stop)
    return type(stop)=='table' and fields(stop,{'targetId','locationId','target','approach','approachRequired','approachReviewed','dependsOn','origin'}) or nil
end
local function intent(plan,scope,tripOrigin)
    local out={maps=type(scope)=='table' and scope.maps,rules=type(scope)=='table' and scope.rules,stops={},roads={}}
    for _,stop in ipairs(plan.stops or {}) do
        local value=visitIntent(stop); value.objectiveNote=stop.note
        out.stops[stop.id]=value
    end
    if plan.settings and plan.settings.returnToOrigin then out.stops['return-origin']={target=copy(tripOrigin),origin=copy(plan.origin)} end
    for _,road in ipairs(plan.roads or {}) do
        local value=fields(road,{'mode','direction','fromStopId','toStopId','order','anchor','hard','exception'})
        value.fromIntent=visitIntent(out.stops[road.fromStopId]); value.toIntent=visitIntent(out.stops[road.toStopId])
        out.roads[road.id]=value
    end
    return out
end
local function characterCompatible(execution,scope)
    if type(scope)~='table' or scope.characterIdentityQuality==nil then return true end
    if scope.characterIdentityQuality=='native_saved_descriptor' then
        return execution.characterIdentityQuality==scope.characterIdentityQuality and execution.character==scope.character
    end
    return scope.actorSession~=nil and execution.actorSession==scope.actorSession
end

function Navigation.compatible(execution,plan,scope)
    if not execution or not plan or execution.planId~=plan.id or execution.scopeId~=scopeId(scope) then return false,'This execution belongs to another plan or world' end
    if not characterCompatible(execution,scope) then return false,'This trip belongs to a different or unverified character. Start a new trip after reviewing the route.' end
    if execution.intent~=nil and type(execution.intent)~='table' then return false,'Review changed trip intent before resuming this trip' end
    local old=execution.intent or plan.scope or {}
    if type(scope)=='table' and (old.maps~=scope.maps or old.rules~=scope.rules) then return false,'The trip map or rules changed. Start a new trip after reviewing the route.' end
    if execution.planRevision~=plan.revision then return false,'Review changed trip intent before resuming this trip' end
    return true
end
function Navigation.serialize(execution)
    if not execution then return nil end
    local out=fields(execution,{'id','planId','planRevision','scopeId','scopeIdentityQuality','character','characterIdentityQuality','actorSession','intent','reached','skipped','objectives','objectiveHistory',
        'activeSeconds','startedGameHours','tripOrigin','settings','stops','currentStopId'})
    out.status=execution.status or 'paused'; out.roadProgress={}
    for id,value in pairs(execution.roadProgress or {}) do
        if value==true or type(value)=='table' and (value.satisfied or value.skipped) then out.roadProgress[id]=copy(value)
        else out.roadProgress[id]={satisfied=false,progress=0} end
    end
    return out
end
function Navigation.reconcile(previous,plan,scope)
    if not previous or not plan or previous.planId~=plan.id or previous.scopeId~=scopeId(scope) then return nil,'This execution belongs to another plan or world' end
    if not characterCompatible(previous,scope) then return nil,'This trip belongs to a different or unverified character. Start a new trip after reviewing the route.' end
    local old=type(previous.intent)=='table' and previous.intent or nil
    local authored=plan.scope or {}
    local frame={maps=old and old.maps or authored.maps,rules=old and old.rules or authored.rules}
    if type(scope)=='table' and (frame.maps~=scope.maps or frame.rules~=scope.rules) then return nil,'The trip map or rules changed. Start a new trip after reviewing the route.' end
    local current=intent(plan,scope,previous.tripOrigin)
    local execution=Navigation.serialize(previous)
    execution.status='paused'
    local oldStops=old and type(old.stops)=='table' and old.stops or {}
    local oldRoads=old and type(old.roads)=='table' and old.roads or {}
    local summary={preservedStops={},resetStops={},preservedRoads={},resetRoads={},archivedObjectives=0,
        missingIntent=not old or type(old.stops)~='table' or type(old.roads)~='table'}
    execution.reached={}; execution.skipped={}; execution.roadProgress={}; execution.objectives={}
    execution.objectiveHistory=execution.objectiveHistory or {}
    for id,value in pairs(current.stops) do
        if same(visitIntent(oldStops[id]),visitIntent(value)) then
            execution.reached[id]=copy((previous.reached or {})[id]); execution.skipped[id]=copy((previous.skipped or {})[id])
            summary.preservedStops[#summary.preservedStops+1]=id
        else summary.resetStops[#summary.resetStops+1]=id end
        if same(oldStops[id],value) then execution.objectives[id]=copy((previous.objectives or {})[id]) end
    end
    for id,value in pairs(previous.objectives or {}) do
        if execution.objectives[id]==nil then
            execution.objectiveHistory[#execution.objectiveHistory+1]={stopId=id,planRevision=previous.planRevision,intent=copy(oldStops[id]),completion=copy(value)}
            summary.archivedObjectives=summary.archivedObjectives+1
        end
    end
    for id,value in pairs(current.roads) do
        if same(oldRoads[id],value) then
            local progress=(previous.roadProgress or {})[id]
            if progress==true or type(progress)=='table' and (progress.satisfied or progress.skipped) then execution.roadProgress[id]=copy(progress) end
            summary.preservedRoads[#summary.preservedRoads+1]=id
        else summary.resetRoads[#summary.resetRoads+1]=id end
    end
    execution.intent=current; execution.planRevision=plan.revision; execution.stops=copy(plan.stops or {})
    execution.currentStopId=firstPending(execution); execution.settings=copy(plan.settings or {})
    return execution,summary
end
function Navigation.start(plan,calculation,scope,mode,previous)
    if type(plan)~='table' or not calculation or calculation.feasible==false or #(calculation.conflicts or {})>0 then return nil,'A feasible calculated route is required' end
    if calculation.planRevision~=plan.revision then return nil,'The calculated route belongs to another plan revision' end
    mode=mode or 'new'
    if type(mode)=='table' then mode=copy(mode) else mode={kind=mode} end
    local id=scopeId(scope)
    if mode.kind=='resume' then
        local valid,reason=Navigation.compatible(previous,plan,scope)
        if not valid then return nil,reason end
    end
    local execution=mode.kind=='resume' and Navigation.serialize(previous) or {
        id=mode.id or plan.id..'-trip-'..tostring(calculation.signature),planId=plan.id,planRevision=plan.revision,scopeId=id,
        reached={},skipped={},roadProgress={},objectives={},activeSeconds=0,status='active'}
    execution.status='active'; execution.arrivalEligible=true; execution.settings=copy(plan.settings or {}); execution.stops=copy(plan.stops or {})
    if calculation.returnStop then execution.stops[#execution.stops+1]=copy(calculation.returnStop) end
    execution.tripOrigin=execution.tripOrigin or copy(mode.tripOrigin or calculation.resolvedOrigin)
    execution.intent=intent(plan,scope,execution.tripOrigin)
    execution.calculationSignature=calculation.signature; execution.graphSignature=calculation.graphSignature
    execution.routeIndex=routeIndex(calculation); execution.matchNetwork=calculation.matchNetwork; execution.lastSample=nil; execution.match=nil; execution.deviationSince=nil; execution.lastRerouteMs=nil
    execution.scopeIdentityQuality=type(scope)=='table' and scope.identityQuality or nil
    execution.character=type(scope)=='table' and scope.character or nil
    execution.characterIdentityQuality=type(scope)=='table' and scope.characterIdentityQuality or nil
    execution.actorSession=type(scope)=='table' and scope.actorSession or nil
    if mode.kind=='fromStop' or mode.kind=='selected' then
        local selected=mode.stopId; local found=false
        for _,s in ipairs(execution.stops) do
            if s.id==selected then found=true; break end
            execution.skipped[s.id]={reason='Started from a later selected stop',explicit=true}
        end
        if not found then return nil,'The selected start stop is unavailable' end
    elseif mode.kind~='new' and mode.kind~='resume' then return nil,'Unknown trip start mode' end
    for _,o in ipairs(calculation.obligations or {}) do
        if o.mode=='must' and execution.roadProgress[o.id]==nil then execution.roadProgress[o.id]={satisfied=false,progress=0} end
        for _,leg in ipairs(calculation.legs or {}) do
            if leg.id==o.legId and execution.skipped[leg.toStopId] then execution.roadProgress[o.id]={satisfied=false,skipped=true,explicit=true,reason='Started from a later selected stop'} end
        end
    end
    execution.currentStopId=firstPending(execution)
    if not execution.currentStopId then execution.status='finished' end
    execution.startedGameHours=execution.startedGameHours or 0
    execution.events={}
    return execution
end
local function candidates(index,p,radius,current,execution)
    local out,seen={},{}
    local size=index.cellSize
    for x=floor((p.x-radius)/size),floor((p.x+radius)/size) do for y=floor((p.y-radius)/size),floor((p.y+radius)/size) do
        for _,id in ipairs(index.grid[key(x,y)] or {}) do
            if not seen[id] then
                seen[id]=true; local row=index.edges[id]; local e=row.edge
                local stopId=(execution.stops[row.legIndex] or {}).id
                if not execution.reached[stopId] and not execution.skipped[stopId] and (p.z==nil or e.a.z==nil or p.z==e.a.z) and (not p.mapId or not e.a.mapId or p.mapId==e.a.mapId) then
                    local t,d,q=project(p,e.a,e.b)
                    if d<=radius then
                        local score=d
                        if current and abs(id-current.index)<=1 then score=max(0,score-0.5) end
                        out[#out+1]={index=id,t=t,distance=d,point=q,edgeId=e.id,roadId=e.roadId,s=e.s0+(e.s1-e.s0)*t,
                            score=score,legIndex=row.legIndex,routeDistance=row.startDistance+e.distance*t,forward=e.forward,z=e.a.z}
                    end
                end
            end
        end
    end end
    table.sort(out,function(a,b) if a.score==b.score then return a.index<b.index end; return a.score<b.score end)
    return out
end
local function nativeZone(properties,id)
    for _,source in ipairs(properties and properties.provenance or {}) do
        if source.zoneId==id and (source.shape=='rectangle' or source.shape=='polygon') then return true end
    end
    return false
end
local function nativeAssociation(edge,p,telemetry)
    local association=telemetry and telemetry.roadAssociation
    if edge.sourceId~='local_game' or not edge.properties or edge.properties.coverage~='native_nav_corridor'
        or type(association)~='table' or association.source~='native_nav_contains'
        or not association.position or association.position.x~=p.x or association.position.y~=p.y or association.position.z~=p.z
        or association.mapSignature~=edge.mapSignature then return nil end
    local ids=association.zoneIds
    if type(ids)~='table' or #ids~=1 or not nativeZone(edge.properties,ids[1]) then return nil end
    return ids[1]
end
local function matchRoute(execution,p,radius,telemetry)
    local list=candidates(execution.routeIndex,p,radius,execution.match,execution); local best=list[1]
    if not best then return nil,'off_route' end
    local ambiguous=false
    for i=2,min(#list,8) do
        local other=list[i]
        if other.score-best.score<0.75 and abs(other.index-best.index)>1 then
            local a=execution.routeIndex.edges[best.index].edge; local b=execution.routeIndex.edges[other.index].edge
            local connected=a.to==b.from or a.from==b.to
            local same=best.roadId==other.roadId and abs(best.s-other.s)<0.5
            if not connected and not same then ambiguous=true end
        end
    end
    best.confidence=ambiguous and 'ambiguous' or best.distance>radius*0.7 and 'low' or 'validated'
    local selected=execution.routeIndex.edges[best.index].edge
    local identity=telemetry and telemetry.roadIdentityVerified==true and telemetry.roadId==best.roadId
    local zoneId=nativeAssociation(selected,p,telemetry)
    local established=p.z~=nil and best.z~=nil and (identity or zoneId or finite(selected.width) and selected.width>0 and best.distance<=selected.width/2)
    if not established and best.confidence=='validated' then best.confidence='estimated' end
    if not identity then
        local network=execution.matchNetwork
        if not network then if best.confidence=='validated' then best.confidence='estimated' end
        else
            local seen={}; local size=network.cellSize
            for x=floor((p.x-radius)/size),floor((p.x+radius)/size) do for y=floor((p.y-radius)/size),floor((p.y+radius)/size) do
                for _,id in ipairs(network.spatial[key(x,y)] or {}) do
                    if not seen[id] then
                        seen[id]=true; local segment=network.segments[id]
                        if segment.roadId~=best.roadId and (segment.z==nil or segment.z==p.z) then
                            local _,d,q=project(p,segment.a,segment.b)
                            local atKnownJunction=segment.z==p.z and (distance(q,selected.a)<EPS or distance(q,selected.b)<EPS) and distance(p,q)<0.1
                            local road=network.roadsById and network.roadsById[segment.roadId]
                            local otherNative=zoneId and road and road.sourceId=='local_game' and road.mapSignature==selected.mapSignature
                                and road.properties and road.properties.coverage=='native_nav_corridor'
                                and type(road.properties.provenance)=='table' and #road.properties.provenance>0
                            if d<=best.distance+0.5 and not atKnownJunction and not otherNative then best.confidence='ambiguous' end
                        end
                    end
                end
            end end
        end
    end
    if zoneId then best.association='native_nav_footprint'; best.nativeZoneId=zoneId end
    return best,best.confidence=='validated' and nil or 'uncertain_map_match'
end
local function continuous(execution,before,after,delta,dt,settings)
    if not before or not after or before.confidence~='validated' or after.confidence~='validated' then return false end
    local deltaRoute=after.routeDistance-before.routeDistance
    if deltaRoute<-0.5 then return false end
    if after.index<before.index or after.index-before.index>(settings.maxMatchedEdgeJump or 8) then return false end
    if deltaRoute>delta*(settings.maxPathToMotionRatio or 1.6)+2 then return false end
    if dt<=0 or deltaRoute/dt>(settings.maxPlausibleTilesPerSecond or 120) then return false end
    for i=before.index,after.index-1 do
        local a=execution.routeIndex.edges[i].edge; local b=execution.routeIndex.edges[i+1].edge
        if distance(a.b,b.a)>EPS or a.b.z~=b.a.z then return false end
    end
    return true
end
local function satisfied(execution,id)
    local p=execution.roadProgress[id]; return p==true or type(p)=='table' and (p.satisfied==true or p.skipped==true)
end
local function advanceRoads(execution,calculation,before,after,validMotion)
    if not validMotion then
        for id,p in pairs(execution.roadProgress) do if type(p)=='table' and not p.satisfied then p.progress=0; p.direction=nil; p.lastS=nil end end
        return
    end
    local index=execution.routeIndex
    local portions={}
    for i=before.index,after.index do
        local e=index.edges[i].edge
        local a=i==before.index and before.s or e.s0
        local b=i==after.index and after.s or e.s1
        portions[#portions+1]={roadId=e.roadId,from=a,to=b,z=e.a.z,legIndex=index.edges[i].legIndex}
    end
    local ordered=calculation.obligations or {}; local portionCursor=1; local currentLeg
    for i,leg in ipairs(calculation.legs or {}) do if leg.toStopId==execution.currentStopId then currentLeg=i; break end end
    for _,o in ipairs(ordered) do
        if o.mode=='must' and not satisfied(execution,o.id) then
            local p=execution.roadProgress[o.id] or {satisfied=false,progress=0}; execution.roadProgress[o.id]=p
            local bound=o.bound; local owningLeg
            for i,leg in ipairs(calculation.legs or {}) do if leg.id==o.legId then owningLeg=i; break end end
            if owningLeg~=currentLeg then break end
            if bound then
                local choices=o.direction=='either' and {'forward','reverse'} or {o.direction}
                for pi=portionCursor,#portions do
                    local portion=portions[pi]
                    if portion.legIndex==owningLeg and portion.roadId==bound.roadId then
                        for _,direction in ipairs(choices) do
                            local entry=direction=='reverse' and bound.endS or bound.startS
                            local exit=direction=='reverse' and bound.startS or bound.endS
                            local sign=exit>entry and 1 or -1
                            local from,to=portion.from*sign,portion.to*sign; local start,finish=entry*sign,exit*sign
                            if to>from+EPS and (not p.direction or p.direction==direction) then
                                if not p.direction and from<=start+EPS and to>=start-EPS then p.direction=direction; p.lastS=entry; p.progress=0 end
                                if p.direction==direction and from<=(p.lastS or entry)*sign+EPS and to>=(p.lastS or entry)*sign-EPS then
                                    p.lastS=min(to,finish)*sign; p.progress=max(0,min(1,(p.lastS-entry)/(exit-entry)))
                                    if to>=finish-EPS then
                                        p.satisfied=true; p.progress=1; p.completedAtSessionMs=execution.lastClockMs
                                        portion.from=exit; portionCursor=pi
                                        if abs(portion.to-exit)<EPS then portionCursor=pi+1 end
                                        execution.events[#execution.events+1]={kind='required_road_traversed',choiceId=o.id}; break
                                    end
                                end
                            end
                        end
                    elseif p.direction then p.direction=nil; p.lastS=nil; p.progress=0 end
                    if p.satisfied then break end
                end
            end
            if not p.satisfied then break end
        end
    end
end
local function remainingRoad(execution,calculation,stopId)
    for _,o in ipairs(calculation.obligations or {}) do
        if o.mode=='must' and not satisfied(execution,o.id) then
            for _,leg in ipairs(calculation.legs or {}) do if leg.id==o.legId and leg.toStopId==stopId then return true end end
        end
    end
    return false
end
local function heading(execution,telemetry,delta,dt)
    local previous=execution.headingDegrees
    local value=telemetry.headingDegrees
    if not finite(value) and finite(telemetry.headingRadians) then value=telemetry.headingRadians*180/math.pi end
    if not finite(value) and execution.lastSample and delta>0.25 and dt>0 then
        value=atan2(telemetry.position.y-execution.lastSample.position.y,telemetry.position.x-execution.lastSample.position.x)*180/math.pi
    end
    if not finite(value) then return previous end
    if previous then return previous+wrap(value-previous)*0.25 end
    return value
end
local function guidance(execution,calculation,telemetry,reason)
    local match=execution.match; local out={status=execution.status,currentStopId=execution.currentStopId,mapMatch=match and copy(match),
        headingDegrees=execution.headingDegrees,travelMode=telemetry.inVehicle and 'vehicle' or 'walking',reversing=execution.reversing==true,position=copy(telemetry.position),warning=reason,
        exactness=calculation.exactness,arrivalDoesNotCompleteObjective=true,pendingRoads={},activeSeconds=execution.activeSeconds}
    for _,o in ipairs(calculation.obligations or {}) do if o.mode=='must' and not satisfied(execution,o.id) then out.pendingRoads[#out.pendingRoads+1]=o.id end end
    if match then
        local remaining=max(0,execution.routeIndex.distance-match.routeDistance); out.remainingDistanceTiles=remaining
        local target; local maneuvers=calculation.maneuvers or {}; local low,high=1,#maneuvers
        while low<=high do local mid=floor((low+high)/2); if maneuvers[mid].distanceFromStart<match.routeDistance+0.5 then low=mid+1 else high=mid-1 end end
        for i=low,#maneuvers do local m=maneuvers[i]; if m.kind~='arrive' or not execution.reached[m.stopId] and not execution.skipped[m.stopId] then target=m; break end end
        if target then
            out.maneuver=copy(target); out.maneuver.distanceTiles=max(0,target.distanceFromStart-match.routeDistance)
            if execution.headingDegrees and target.point then
                local dx,dy=target.point.x-telemetry.position.x,target.point.y-telemetry.position.y
                out.relativeBearingDegrees=wrap(atan2(dy,dx)*180/math.pi-execution.headingDegrees)
                if target.edgeId then
                    for i=match.index,min(#execution.routeIndex.edges,match.index+16) do
                        local edge=execution.routeIndex.edges[i].edge
                        if edge.id==target.edgeId then
                            out.maneuver.relativeTurnDegrees=wrap(atan2(edge.b.y-edge.a.y,edge.b.x-edge.a.x)*180/math.pi-execution.headingDegrees)
                            local a=out.maneuver.relativeTurnDegrees
                            out.maneuver.vehicleRelativeKind=abs(a)>165 and 'u_turn' or abs(a)>30 and (a>0 and 'right' or 'left') or 'continue'
                            break
                        end
                    end
                end
            end
            local desired=max(0,min(1,out.maneuver.distanceTiles/100))
            out.zoomScale=execution.zoomScale and execution.zoomScale+max(-0.05,min(0.05,desired-execution.zoomScale)) or desired
        else out.zoomScale=execution.zoomScale or 1 end
        local currentEdge=execution.routeIndex.edges[match.index].edge; local cost=currentEdge.cost or {}
        local tailSeconds=match.index==#execution.routeIndex.edges and 0 or execution.routeIndex.suffixSeconds[match.index+1]
        local tailFuel=match.index==#execution.routeIndex.edges and 0 or execution.routeIndex.suffixFuel[match.index+1]
        out.expectedDrivingSeconds=cost.time~=nil and tailSeconds~=nil and cost.time*(1-match.t)+tailSeconds or nil
        out.expectedFuel=cost.fuel~=nil and tailFuel~=nil and cost.fuel*(1-match.t)+tailFuel or nil
        out.expectedTimeQuality='Remaining modeled edges and declared future turn delays. Active wall seconds exclude voluntary looting and AFK time.'
        local dwell=0
        for _,stop in ipairs(execution.stops or {}) do
            if not execution.reached[stop.id] and not execution.skipped[stop.id] then dwell=dwell+(stop.durationSeconds or 0) end
        end
        out.plannedDwellSeconds=dwell
        out.includingDwellSeconds=out.expectedDrivingSeconds and out.expectedDrivingSeconds+dwell or nil
        out.uncertaintyReason='Remaining-route error intervals require comparable held-out remaining-route forecasts.'
        local departure=telemetry.travelEstimate
        if departure then
            out.departureEstimate=copy(departure)
            if match.routeDistance<=EPS then
                out.uncertainty=copy(departure.uncertainty); out.fuelUncertainty=copy(departure.fuelUncertainty)
                out.uncertaintyReason=departure.uncertaintyReason
            end
        end
        local speed=telemetry.chosenCruiseTilesPerSecond or execution.stableCruiseTilesPerSecond
        if finite(speed) and speed>0 and not execution.reversing then out.steadyMotionSeconds=remaining/speed; out.steadyMotionAssumptions='Chosen cruise speed; ignores future stops and hazards.' end
    end
    for _,s in ipairs(execution.stops) do
        if s.id==execution.currentStopId and point(telemetry.position) then
            out.target=copy(s.target); out.approach=copy(s.approach)
            if not match or distance(telemetry.position,s.approach or s.target)<15 then
                out.finalGuidance={kind='off_network_bearing',drivable=false,target=copy(s.target),distanceTiles=distance(telemetry.position,s.target),floor=s.target.z}
            end
            break
        end
    end
    return out
end
function Navigation.update(previous,calculation,telemetry,clock)
    local execution={}; for k,v in pairs(previous) do execution[k]=v end
    execution.reached=copy(previous.reached or {}); execution.skipped=copy(previous.skipped or {}); execution.roadProgress=copy(previous.roadProgress or {})
    telemetry=telemetry or {}; clock=clock or {}; execution.events={}
    if telemetry.navigationSettings then
        local preferences=telemetry.navigationSettings; execution.settings=copy(execution.settings)
        if preferences['navigation.arrivalRadius']~=nil then execution.settings.arrivalRadiusTiles=preferences['navigation.arrivalRadius'] end
        if preferences['navigation.rerouteDistance']~=nil then execution.settings.deviationDistanceTiles=preferences['navigation.rerouteDistance']; execution.settings.matchRadiusTiles=max(preferences['navigation.rerouteDistance'],12) end
        if preferences['navigation.rerouteDelay']~=nil then execution.settings.deviationDebounceMs=preferences['navigation.rerouteDelay']*1000 end
    end
    if not calculation or calculation.feasible==false or #(calculation.conflicts or {})>0 then
        execution.status='paused'; execution.pauseReason='route_invalid'
        return execution,{status='paused',warning='The route is currently invalid.'},'route_invalid'
    end
    if calculation.planRevision~=execution.planRevision then
        execution.status='paused'; execution.pauseReason='plan_changed'
        return execution,{status='paused',warning='Resolve the edited plan before resuming guidance.'},'plan_changed'
    end
    if calculation.signature~=execution.calculationSignature then
        execution.routeIndex=routeIndex(calculation); execution.matchNetwork=calculation.matchNetwork; execution.calculationSignature=calculation.signature; execution.graphSignature=calculation.graphSignature
        execution.match=nil; execution.lastSample=nil
        if calculation.returnStop then
            execution.stops=copy(execution.stops)
            for i,s in ipairs(execution.stops) do if s.originReturn then execution.stops[i]=copy(calculation.returnStop) end end
        end
        for _,o in ipairs(calculation.obligations or {}) do if o.mode=='must' and not execution.roadProgress[o.id] then execution.roadProgress[o.id]={satisfied=false,progress=0} end end
    end
    if execution.status~='active' then return execution,guidance(execution,calculation,telemetry) end
    for _,o in ipairs(calculation.obligations or {}) do
        for _,leg in ipairs(calculation.legs or {}) do
            if o.mode=='must' and leg.id==o.legId and execution.skipped[leg.toStopId] and not satisfied(execution,o.id) then execution.roadProgress[o.id]={satisfied=false,skipped=true,explicit=true,reason='The owning stop was explicitly skipped'} end
        end
    end
    execution.currentStopId=firstPending(execution)
    if not execution.currentStopId then execution.status='finished'; return execution,guidance(execution,calculation,telemetry) end
    if not point(telemetry.position) then return execution,{status='active',warning='Position telemetry is unavailable.',currentStopId=execution.currentStopId},nil end
    local now=clock.sessionMs or clock.monotonicMs or clock.nowMs or telemetry.sessionMs
    if not finite(now) then return execution,guidance(execution,calculation,telemetry,'Monotonic clock unavailable.'),nil end
    local old=execution.lastSample; local dt=old and (now-old.sessionMs)/1000 or 0
    local delta=old and distance(old.position,telemetry.position) or 0
    local settings=execution.settings or {}; local clockValid=dt>0 and dt<=(settings.maxTelemetryGapSeconds or 3)
    local teleport=telemetry.teleported==true or old and (delta>(settings.teleportDistanceTiles or 150) or clockValid and delta/dt>(settings.maxPlausibleTilesPerSecond or 120))
    local paused=clock.paused==true or telemetry.paused==true
    if clockValid and not paused and not teleport then execution.activeSeconds=execution.activeSeconds+dt end
    if execution.startedGameHours==0 and finite(clock.gameHours) then execution.startedGameHours=clock.gameHours end
    execution.lastClockMs=now
    local before=execution.match; local matched,matchReason=matchRoute(execution,telemetry.position,settings.matchRadiusTiles or 12,telemetry)
    if telemetry.matchConfidence and telemetry.matchConfidence~='validated' then if matched then matched.confidence='low' end; matchReason='uncertain_map_match' end
    local validMotion=clockValid and not paused and not teleport and continuous(execution,before,matched,delta,dt,settings)
    if teleport then execution.arrivalEligible=false elseif validMotion and delta>0.5 then execution.arrivalEligible=true end
    local newHeading=heading(execution,telemetry,delta,dt); execution.headingDegrees=newHeading
    if old and delta>0.1 and finite(telemetry.headingDegrees) then
        local motion=atan2(telemetry.position.y-old.position.y,telemetry.position.x-old.position.x)*180/math.pi
        execution.reversing=abs(wrap(motion-telemetry.headingDegrees))>110
    else execution.reversing=telemetry.reversing==true end
    if execution.reversing then validMotion=false end
    execution.cruiseSamples=copy(execution.cruiseSamples or {})
    local observedCruise=telemetry.cruiseTilesPerSecond
    if validMotion and not execution.reversing and finite(observedCruise) and observedCruise>0.1 then
        execution.cruiseSamples[#execution.cruiseSamples+1]=observedCruise
        if #execution.cruiseSamples>8 then table.remove(execution.cruiseSamples,1) end
        local sum=0; for _,speed in ipairs(execution.cruiseSamples) do sum=sum+speed end
        local mean=sum/#execution.cruiseSamples; local variance=0
        for _,speed in ipairs(execution.cruiseSamples) do variance=variance+(speed-mean)^2 end
        execution.stableCruiseTilesPerSecond=#execution.cruiseSamples>=5 and sqrt(variance/#execution.cruiseSamples)/mean<0.15 and mean or nil
    else execution.cruiseSamples={}; execution.stableCruiseTilesPerSecond=nil end
    execution.match=matched
    advanceRoads(execution,calculation,before,matched,validMotion)
    local reroute
    local deviation=not matched or matched.distance>(settings.deviationDistanceTiles or 10)
    if teleport then
        execution.deviationSince=now; execution.match=nil; matchReason='Position jumped; road traversal was not credited.'; reroute='teleport'
    elseif deviation and clockValid and not paused then
        execution.deviationSince=execution.deviationSince or now
        if now-execution.deviationSince>=(settings.deviationDebounceMs or 2000) and (not execution.lastRerouteMs or now-execution.lastRerouteMs>=(settings.rerouteCooldownMs or 5000)) then reroute='deviation' end
    elseif matched and matched.confidence=='validated' then execution.deviationSince=nil end
    if reroute then
        execution.lastRerouteMs=now; execution.events[#execution.events+1]={kind='reroute_requested',reason=reroute}
        local turn=execution.pendingTurnEvidence
        if reroute=='deviation' and turn and now-turn.sessionMs<=10000 and not paused and not teleport and not execution.reversing then
            execution.events[#execution.events+1]={kind='navigation_anomaly',anomalyKind='missed_turn',
                encounterId=tostring(execution.id)..'|turn|'..turn.edgeId,sessionId=telemetry.sessionId,
                source='validated_navigation_observation',roadId=turn.roadId,targetRoadId=turn.targetRoadId,
                mapSignature=telemetry.mapSignature,point=copy(turn.point),sessionMs=now,
                meaning='Deviation after a validated approach to a planned turn. The cause is unknown.'}
            execution.pendingTurnEvidence=nil
        end
    end
    local current=execution.currentStopId
    for _,s in ipairs(execution.stops) do
        if s.id==current then
            local approach=s.approach or s.target
            local levelMatches=approach.z==nil or telemetry.position.z~=nil and approach.z==telemetry.position.z
            local near=distance(telemetry.position,approach)<=(settings.arrivalRadiusTiles or 5)
            if near and levelMatches and execution.arrivalEligible~=false and not teleport and clockValid and not paused and not remainingRoad(execution,calculation,s.id) then
                execution.arrivalSince=execution.arrivalSince or now
                if now-execution.arrivalSince>=(settings.arrivalDebounceMs or 500) then
                    execution.reached[s.id]={sessionMs=now,gameHours=clock.gameHours,kind='arrival',objectiveComplete=false}
                    execution.events[#execution.events+1]={kind='stop_arrived',stopId=s.id,objectiveComplete=false}; execution.arrivalSince=nil
                    execution.currentStopId=firstPending(execution)
                    if not execution.currentStopId then execution.status='finished' end
                end
            else execution.arrivalSince=nil end
            break
        end
    end
    execution.lastSample={position=copy(telemetry.position),sessionMs=now,vehicleId=telemetry.vehicleId,inVehicle=telemetry.inVehicle,validForLearning=validMotion and not execution.reversing and (not clock.timeMultiplier or clock.timeMultiplier==1)}
    local result=guidance(execution,calculation,telemetry,matchReason); execution.zoomScale=result.zoomScale
    if matched and matched.confidence=='validated' and not paused and not teleport and clockValid then
        local maneuver=result.maneuver
        if maneuver and maneuver.kind~='arrive' and maneuver.distanceTiles<=20 then
            local target
            for i=matched.index,min(#execution.routeIndex.edges,matched.index+8) do
                local edge=execution.routeIndex.edges[i].edge
                if edge.id==maneuver.edgeId then target=edge.roadId; break end
            end
            execution.pendingTurnEvidence={edgeId=maneuver.edgeId,roadId=matched.roadId,targetRoadId=target,
                point=copy(maneuver.point),sessionMs=now}
        end
        local target=result.approach or result.target
        local nearApproach=target and finite(target.z) and telemetry.position.z==target.z
            and distance(telemetry.position,target)<=25 and distance(telemetry.position,target)>(settings.arrivalRadiusTiles or 5)+2
        if nearApproach and execution.reversing then
            execution.approachDifficultySeconds=(execution.approachDifficultySeconds or 0)+dt
            if execution.approachDifficultySeconds>=4 then
                execution.events[#execution.events+1]={kind='navigation_anomaly',anomalyKind='approach_not_reached',
                    encounterId=tostring(execution.id)..'|approach|'..tostring(execution.currentStopId),sessionId=telemetry.sessionId,
                    source='validated_navigation_observation',roadId=matched.roadId,stopId=execution.currentStopId,
                    mapSignature=telemetry.mapSignature,point=copy(target),sessionMs=now,
                    meaning='Sustained reversing near the selected approach without arrival. Access and cause are unverified.'}
            end
        else execution.approachDifficultySeconds=0 end
    end
    result.events=copy(execution.events)
    return execution,result,reroute
end
return Navigation
