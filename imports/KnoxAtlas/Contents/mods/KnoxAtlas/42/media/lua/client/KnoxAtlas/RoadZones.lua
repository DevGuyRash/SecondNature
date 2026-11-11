local RoadZones={}
local abs,min,max,floor,sqrt=math.abs,math.min,math.max,math.floor,math.sqrt
local EPS=0.000001

local function finite(n) return type(n)=="number" and n==n and abs(n)<math.huge end
local function point(x,y,z,map) return {x=x,y=y,z=z,mapId=map} end
local function cross(a,b,c) return (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x) end
local function distance(a,b) return sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function midpoint(a,b) return point((a.x+b.x)/2,(a.y+b.y)/2,a.z,a.mapId) end
local function hash(text,pulse)
    local h,g=5381,7
    for i=1,#text do h=(h*33+text:byte(i))%4294967296; g=(g*65599+text:byte(i))%2147483647; if i%128==0 then pulse() end end
    return string.format("%08x%08x",h,g)
end
local function hashParts(parts,pulse)
    local h,g,spent=5381,7,0
    for index,text in ipairs(parts) do
        if index>1 then h=(h*33+124)%4294967296; g=(g*65599+124)%2147483647; spent=spent+1 end
        for i=1,#text do
            h=(h*33+text:byte(i))%4294967296; g=(g*65599+text:byte(i))%2147483647; spent=spent+1
            if spent>=128 then spent=0; pulse() end
        end
        if index%64==0 or index==#parts then pulse({phase="native_signature_hash",processed=index,total=#parts,progress=index/#parts}) end
    end
    return string.format("%08x%08x",h,g)
end
local function key(p) return string.format("%.9f,%.9f,%s",p.x,p.y,tostring(p.z)) end
local function bounds(points,pulse)
    local box={x0=math.huge,y0=math.huge,x1=-math.huge,y1=-math.huge}
    for _,p in ipairs(points) do
        box.x0=min(box.x0,p.x); box.y0=min(box.y0,p.y); box.x1=max(box.x1,p.x); box.y1=max(box.y1,p.y); pulse()
    end
    return box
end
local function overlaps(a,b) return a.x0<=b.x1+EPS and a.x1>=b.x0-EPS and a.y0<=b.y1+EPS and a.y1>=b.y0-EPS end
local function grid(box,size,visit,pulse)
    for x=floor(box.x0/size),floor(box.x1/size) do
        for y=floor(box.y0/size),floor(box.y1/size) do visit(x..","..y); pulse() end
    end
end
local function polygonArea(points,pulse)
    local area=0
    for i,a in ipairs(points) do local b=points[i%#points+1]; area=area+a.x*b.y-a.y*b.x; pulse() end
    return area/2
end
local function inTriangle(p,a,b,c) return cross(a,b,p)>=-EPS and cross(b,c,p)>=-EPS and cross(c,a,p)>=-EPS end
local function segmentCross(a,b,c,d)
    local rx,ry,sx,sy=b.x-a.x,b.y-a.y,d.x-c.x,d.y-c.y
    local den=rx*sy-ry*sx
    if abs(den)<EPS then return nil end
    local dx,dy=c.x-a.x,c.y-a.y
    local t,u=(dx*sy-dy*sx)/den,(dx*ry-dy*rx)/den
    if t>=-EPS and t<=1+EPS and u>=-EPS and u<=1+EPS then return t,u end
end

local function triangulate(points,pulse)
    local p={}
    for _,v in ipairs(points) do if #p==0 or distance(p[#p],v)>EPS then p[#p+1]=v end; pulse() end
    if #p>1 and distance(p[1],p[#p])<=EPS then p[#p]=nil end
    local changed=true
    while changed and #p>3 do
        changed=false
        for i=#p,1,-1 do
            local a,b,c=p[(i+#p-2)%#p+1],p[i],p[i%#p+1]
            if abs(cross(a,b,c))<=EPS and (b.x-a.x)*(b.x-c.x)+(b.y-a.y)*(b.y-c.y)<=EPS then table.remove(p,i); changed=true end
            pulse()
        end
    end
    if #p<3 then return nil,"degenerate_polygon" end
    local area=polygonArea(p,pulse)
    if abs(area)<=EPS then return nil,"degenerate_polygon" end
    if area<0 then local reversed={}; for i=#p,1,-1 do reversed[#reversed+1]=p[i]; pulse() end; p=reversed end
    for i=1,#p do for j=i+2,#p do
        if not (i==1 and j==#p) and segmentCross(p[i],p[i%#p+1],p[j],p[j%#p+1]) then return nil,"self_intersecting_polygon" end
        pulse()
    end end
    local nodes,queue={},{}
    for i,v in ipairs(p) do nodes[i]={point=v,previous=(i+#p-2)%#p+1,next=i%#p+1,live=true}; pulse() end
    local function ear(i)
        local n=nodes[i]; local a,b,c=nodes[n.previous].point,n.point,nodes[n.next].point
        if cross(a,b,c)<=EPS then return false end
        for j,other in ipairs(nodes) do
            pulse()
            if other.live and j~=i and j~=n.previous and j~=n.next and inTriangle(other.point,a,b,c) then return false end
        end
        return true
    end
    local function update(i)
        local n=nodes[i]; n.ear=ear(i); n.generation=(n.generation or 0)+1
        if n.ear then queue[#queue+1]={i=i,generation=n.generation} end
    end
    for i=1,#nodes do update(i) end
    local remaining,head,triangles=#nodes,1,{}
    while remaining>3 do
        local entry=queue[head]; head=head+1
        if not entry then return nil,"untriangulable_polygon" end
        local n=nodes[entry.i]
        if n.live and n.ear and entry.generation==n.generation then
            triangles[#triangles+1]={nodes[n.previous].point,n.point,nodes[n.next].point}
            n.live=false; remaining=remaining-1; nodes[n.previous].next=n.next; nodes[n.next].previous=n.previous
            update(n.previous); update(n.next)
        end
        pulse()
    end
    local last={}; for _,n in ipairs(nodes) do if n.live then last[#last+1]=n.point end; pulse() end
    triangles[#triangles+1]=last
    return triangles
end

local function intersection(subject,clip,pulse)
    local result=subject
    for i,a in ipairs(clip) do
        local b=clip[i%#clip+1]; local input=result; result={}
        if #input==0 then return result end
        local previous=input[#input]; local prior=cross(a,b,previous)
        for _,current in ipairs(input) do
            local side=cross(a,b,current)
            if side>=-EPS then
                if prior< -EPS then
                    local t=prior/(prior-side)
                    result[#result+1]=point(previous.x+(current.x-previous.x)*t,previous.y+(current.y-previous.y)*t,current.z,current.mapId)
                end
                result[#result+1]=current
            elseif prior>=-EPS then
                local t=prior/(prior-side)
                result[#result+1]=point(previous.x+(current.x-previous.x)*t,previous.y+(current.y-previous.y)*t,current.z,current.mapId)
            end
            previous,prior=current,side; pulse()
        end
    end
    return result
end
local function linePortal(a,b,polygon,pulse)
    local low,high=0,1
    for i,c in ipairs(polygon) do
        local d=polygon[i%#polygon+1]; local first,last=cross(c,d,a),cross(c,d,b)
        if first< -EPS and last< -EPS then return nil end
        if first< -EPS then low=max(low,first/(first-last)) end
        if last< -EPS then high=min(high,first/(first-last)) end
        if high<low-EPS then return nil end
        pulse()
    end
    local t=(low+high)/2
    return point(a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.z,a.mapId)
end
local function center(points,pulse)
    local x,y=0,0
    for _,p in ipairs(points) do x=x+p.x; y=y+p.y; pulse() end
    return point(x/#points,y/#points,points[1].z,points[1].mapId)
end
local function sort(values,pulse,phase)
    local width,buffer=1,{}
    local completed,total=0,0
    if phase then
        local span=1
        while span<#values do total=total+2*#values; span=span*2 end
        pulse({phase=phase,processed=0,total=total,progress=0})
    end
    while width<#values do
        for first=1,#values,width*2 do
            local left,right=first,first+width
            local leftEnd,rightEnd=min(first+width-1,#values),min(first+width*2-1,#values)
            for i=first,rightEnd do
                if left<=leftEnd and (right>rightEnd or values[left]<values[right]) then buffer[i]=values[left]; left=left+1
                else buffer[i]=values[right]; right=right+1 end
                pulse()
            end
        end
        for i=1,#values do values[i]=buffer[i]; pulse() end
        width=width*2
        if phase then completed=completed+2*#values; pulse({phase=phase,processed=completed,total=total,progress=completed/math.max(1,total)}) end
    end
end

local function zoneIdentity(zone,vertices,pulse)
    local parts={zone.kind,tostring(zone.z)}
    for _,p in ipairs(vertices) do parts[#parts+1]=key(p); pulse() end
    return table.concat(parts,"|")
end

function RoadZones.zoneId(zone,pulse)
    pulse=pulse or function() end
    if type(zone)~="table" or not finite(zone.z) or zone.z~=floor(zone.z) then return nil end
    local vertices={}
    if zone.kind=="rectangle" then
        if not finite(zone.x) or not finite(zone.y) or not finite(zone.width) or not finite(zone.height) or zone.width<=0 or zone.height<=0 then return nil end
        vertices={point(zone.x,zone.y,zone.z),point(zone.x+zone.width,zone.y,zone.z),point(zone.x+zone.width,zone.y+zone.height,zone.z),point(zone.x,zone.y+zone.height,zone.z)}
    elseif zone.kind=="polygon" or zone.kind=="polyline" then
        for _,p in ipairs(zone.points or {}) do
            if not finite(p.x) or not finite(p.y) then return nil end
            vertices[#vertices+1]=point(p.x,p.y,zone.z); pulse()
        end
        if #vertices<(zone.kind=="polygon" and 3 or 2) then return nil end
    else return nil end
    return "zone:"..hash(zoneIdentity(zone,vertices,pulse),pulse)
end

function RoadZones.build(zones,streets,mapSignature,pulse,consumer)
    pulse=pulse or function() end
    local roads,cells,seenZones,seenRoads={},{},{},{}
    local coverage={state="partial",source="active_native_nav_registry",zones=#zones,accepted=0,duplicates=0,invalid=0,omissions={},
        rectangles=0,polygons=0,polylines=0,unknownWidths=0,indexedCandidates=0,
        floor="explicit_native_zone",mapOverrides="native_registry_only_unverified",connectivity="contained_convex_portals_and_native_polyline_centerlines",
        exactness="Shortest paths are exact only within the published finite portal graph and frozen cost snapshot, not the continuous corridor area.",
        reason="Native Nav metadata does not establish current obstacles, vehicle fit, access rules, road class or surface. Polyline footprint width is unavailable through exposed Lua getters."}
    local function omit(reason)
        coverage.invalid=coverage.invalid+1; coverage.omissions[reason]=(coverage.omissions[reason] or 0)+1
    end
    local function addRoad(a,b,zone,role)
        if distance(a,b)<=EPS then return end
        local first,last=key(a),key(b)
        local identity=first<last and first.."|"..last or last.."|"..first
        if seenRoads[identity] then seenRoads[identity].provenanceZones[zone.id]=zone; return end
        local properties=not consumer and {coverage="native_nav_corridor",nativeZoneId=zone.id,nativeShape=zone.kind,nativeName=zone.name,
            sourceResolution="native_registry_only",level="explicit_native_metadata",physicalGrade="unverified",clearanceConfidence="unknown",vehicleSuitability="unknown",
            dynamicObstructions="unknown",directionConfidence="unknown",widthConfidence="unknown",connector=role,
            nativeCorridorWidth=zone.kind=="rectangle" and min(zone.width,zone.height) or nil}
        local road={id="nav:"..hash(identity,pulse),points={a,b},geometry={a,b},z=a.z,sourceId="local_game",
            mapSignature=mapSignature,properties=properties,provenanceZones={[zone.id]=zone},connector=consumer and role or nil,
            nativeCorridorWidth=consumer and zone.kind=="rectangle" and min(zone.width,zone.height) or nil}
        seenRoads[identity]=road; roads[#roads+1]=road
        coverage.unknownWidths=coverage.unknownWidths+1
    end
    local function addCell(poly,zone,line)
        local c={polygon=poly,zone=zone,line=line,z=zone.z}
        local vertices=poly or line; c.bounds=bounds(vertices,pulse); c.center=center(vertices,pulse)
        cells[#cells+1]=c
        if poly then for i,a in ipairs(poly) do addRoad(c.center,midpoint(a,poly[i%#poly+1]),zone,"cell_spoke"); pulse() end end
    end
    pulse({phase="native_geometry",processed=0,total=#zones,progress=0})
    for zoneIndex,zone in ipairs(zones) do
        local vertices={}; local invalid
        if not finite(zone.z) or zone.z~=floor(zone.z) then invalid="unknown_floor"
        elseif zone.kind=="rectangle" then
            if not finite(zone.x) or not finite(zone.y) or not finite(zone.width) or not finite(zone.height) or zone.width<=0 or zone.height<=0 then invalid="invalid_rectangle"
            else vertices={point(zone.x,zone.y,zone.z,mapSignature),point(zone.x+zone.width,zone.y,zone.z,mapSignature),point(zone.x+zone.width,zone.y+zone.height,zone.z,mapSignature),point(zone.x,zone.y+zone.height,zone.z,mapSignature)} end
        elseif zone.kind=="polygon" or zone.kind=="polyline" then
            for _,p in ipairs(zone.points or {}) do
                if not finite(p.x) or not finite(p.y) then invalid="invalid_point"; break end
                vertices[#vertices+1]=point(p.x,p.y,zone.z,mapSignature); pulse()
            end
            if #vertices<(zone.kind=="polygon" and 3 or 2) then invalid="missing_points" end
            if zone.kind=="polyline" and zone.hasFootprint~=true then invalid="unavailable_polyline_footprint" end
        else invalid="unsupported_shape" end
        if invalid then omit(invalid)
        else
            local identity=zoneIdentity(zone,vertices,pulse)
            if seenZones[identity] then
                coverage.duplicates=coverage.duplicates+1
                local existing=seenZones[identity]; existing.origins[#existing.origins+1]={name=zone.name,originalName=zone.originalName}
            else
                seenZones[identity]=zone; zone.id="zone:"..hash(identity,pulse); zone.origins={{name=zone.name,originalName=zone.originalName}}
                if zone.kind=="polyline" then
                    for i=2,#vertices do
                        if distance(vertices[i-1],vertices[i])>EPS then addRoad(vertices[i-1],vertices[i],zone,"native_centerline"); addCell(nil,zone,{vertices[i-1],vertices[i]}) end
                        pulse()
                    end
                    coverage.polylines=coverage.polylines+1; coverage.accepted=coverage.accepted+1
                elseif zone.kind=="rectangle" then addCell(vertices,zone); coverage.rectangles=coverage.rectangles+1; coverage.accepted=coverage.accepted+1
                else
                    local triangles,reason=triangulate(vertices,pulse)
                    if triangles then
                        for _,triangle in ipairs(triangles) do addCell(triangle,zone); pulse() end
                        coverage.polygons=coverage.polygons+1; coverage.accepted=coverage.accepted+1
                    else omit(reason) end
                end
            end
        end
        pulse({phase="native_geometry",processed=zoneIndex,total=#zones,progress=zoneIndex/#zones})
    end
    pulse({phase="native_portals",processed=0,total=#cells,progress=0})
    local index={}; local cellSize=128
    for i,c in ipairs(cells) do
        local visited={}
        grid(c.bounds,cellSize,function(cellKey)
            local bucket=index[cellKey] or {}; index[cellKey]=bucket
            for _,j in ipairs(bucket) do
                if not visited[j] then
                    visited[j]=true; local other=cells[j]
                    if c.z==other.z and overlaps(c.bounds,other.bounds) then
                        coverage.indexedCandidates=coverage.indexedCandidates+1
                        local portal
                        if c.polygon and other.polygon then
                            local shared=intersection(c.polygon,other.polygon,pulse)
                            if #shared>1 then
                                local extent=0
                                for _,v in ipairs(shared) do extent=max(extent,distance(shared[1],v)); pulse() end
                                if extent>EPS then portal=center(shared,pulse) end
                            end
                        elseif c.polygon then portal=linePortal(other.line[1],other.line[2],c.polygon,pulse)
                        elseif other.polygon then portal=linePortal(c.line[1],c.line[2],other.polygon,pulse) end
                        if portal then
                            if c.polygon then addRoad(c.center,portal,c.zone,"overlap_portal") end
                            if other.polygon then addRoad(other.center,portal,other.zone,"overlap_portal") end
                        end
                    end
                end
                pulse()
            end
            bucket[#bucket+1]=i
        end,pulse)
        pulse({phase="native_portals",processed=i,total=#cells,progress=i/#cells})
    end
    pulse({phase="native_street_index",processed=0,total=#(streets or {}),progress=0})
    local streetIndex={}
    for streetNumber,street in ipairs(streets or {}) do
        for i=2,#street.points do
            local a,b=street.points[i-1],street.points[i]
            if distance(a,b)>EPS then
                local width=finite(street.nativeNavWidth) and max(0,street.nativeNavWidth) or 0
                local segment={a=a,b=b,name=street.name,id=street.id,width=width}
                local box=bounds({a,b},pulse); box.x0=box.x0-width/2; box.y0=box.y0-width/2; box.x1=box.x1+width/2; box.y1=box.y1+width/2
                grid(box,cellSize,function(k) local list=streetIndex[k] or {}; streetIndex[k]=list; list[#list+1]=segment end,pulse)
            end
            pulse()
        end
        pulse({phase="native_street_index",processed=streetNumber,total=#streets,progress=streetNumber/#streets})
    end
    pulse({phase="native_road_publication",processed=0,total=#roads,progress=0})
    local roadSpatial={cellSize=1024,cells={},entries=0}; local byId={}; local signatures={mapSignature}; local observedUnlabelled=consumer and {}
    for roadNumber,road in ipairs(roads) do
        local a,b=road.points[1],road.points[2]; local label,ambiguous; local visited={}
        local lineage,lineageKeys,sourceIds,shapes,names={},{},{},{},{}
        for id,zone in pairs(road.provenanceZones) do
            sourceIds[#sourceIds+1]=id; shapes[zone.kind]=true
            for _,origin in ipairs(zone.origins) do
                local sourceKey=id.."|"..tostring(origin.name).."|"..tostring(origin.originalName)
                if not lineage[sourceKey] then
                    lineage[sourceKey]={zoneId=id,shape=zone.kind,nativeName=origin.name,originalName=origin.originalName,z=zone.z}
                    lineageKeys[#lineageKeys+1]=sourceKey
                end
                if origin.name and origin.name~="" then names[origin.name]=true end
                pulse()
            end
        end
        sort(sourceIds,pulse); sort(lineageKeys,pulse)
        road.properties=road.properties or {connector=road.connector,nativeCorridorWidth=road.nativeCorridorWidth}
        road.properties.provenance={}
        for _,id in ipairs(lineageKeys) do road.properties.provenance[#road.properties.provenance+1]=lineage[id]; pulse() end
        road.properties.nativeZoneId=#sourceIds==1 and sourceIds[1] or nil
        local shapeCount=0; for shape in pairs(shapes) do shapeCount=shapeCount+1; road.properties.nativeShape=shape; pulse() end
        if shapeCount>1 then road.properties.nativeShape="multiple" end
        local nameCount=0; road.properties.nativeName=nil
        for name in pairs(names) do nameCount=nameCount+1; road.properties.nativeName=name; pulse() end
        if nameCount>1 then road.properties.nativeName=nil end
        road.provenanceZones=nil
        grid(bounds(road.points,pulse),cellSize,function(k)
            for _,s in ipairs(streetIndex[k] or {}) do
                if not visited[s] then
                    visited[s]=true
                    local dx,dy=s.b.x-s.a.x,s.b.y-s.a.y; local den=dx*dx+dy*dy
                    local u=((a.x-s.a.x)*dx+(a.y-s.a.y)*dy)/den; local v=((b.x-s.a.x)*dx+(b.y-s.a.y)*dy)/den
                    local offset=max(abs(cross(s.a,s.b,a)),abs(cross(s.a,s.b,b)))/sqrt(den)
                    local parallel=abs(dx*(b.y-a.y)-dy*(b.x-a.x))<=EPS
                    if parallel and offset<=s.width/2+EPS and min(u,v)>=-EPS and max(u,v)<=1+EPS then
                        if label and label~=s.name then ambiguous=true else label=s.name end
                    end
                end
                pulse()
            end
        end,pulse)
        if label and not ambiguous then road.name=label; road.label=label; road.properties.nameEvidence="unique_parallel_native_street_footprint" end
        if consumer then
            consumer.road(roadNumber,road)
            observedUnlabelled[#observedUnlabelled+1]=road.id.."|nil|"..table.concat(lineageKeys,";")
            road.properties=nil
        else
        byId[road.id]=road
        grid(bounds(road.points,pulse),1024,function(k)
            local bucket=roadSpatial.cells[k] or {ids={}}; roadSpatial.cells[k]=bucket
            bucket.ids[#bucket.ids+1]=road.id; roadSpatial.entries=roadSpatial.entries+1
        end,pulse)
        end
        signatures[#signatures+1]=road.id.."|"..tostring(road.name).."|"..table.concat(lineageKeys,";"); pulse({phase="native_road_publication",processed=roadNumber,total=#roads,progress=roadNumber/#roads})
    end
    sort(signatures,pulse,"native_signature_sort")
    local unlabelled=observedUnlabelled or {}
    if not consumer then for _,road in ipairs(roads) do
        local origins={}
        for _,claim in ipairs(road.properties.provenance or {}) do origins[#origins+1]=claim.zoneId.."|"..tostring(claim.nativeName).."|"..tostring(claim.originalName);pulse() end
        sort(origins,pulse)
        unlabelled[#unlabelled+1]=road.id.."|nil|"..table.concat(origins,";");pulse()
    end
    end
    sort(unlabelled,pulse)
    local suffix={length=0,power1=1,power2=1,tail1=0,tail2=0}
    local hashed=0
    local function feed(byte)
        suffix.tail1=(suffix.tail1*33+byte)%4294967296;suffix.tail2=(suffix.tail2*65599+byte)%2147483647
        suffix.power1=(suffix.power1*33)%4294967296;suffix.power2=(suffix.power2*65599)%2147483647;suffix.length=suffix.length+1
        hashed=hashed+1;if hashed>=128 then hashed=0;pulse({phase="native_geometry_signature",processed=suffix.length}) end
    end
    for index,text in ipairs(unlabelled) do
        if index>1 then feed(124) end
        for i=1,#text do feed(text:byte(i)) end
    end
    coverage.count=#roads; coverage.convexCells=#cells
    if #roads==0 then coverage.state="unavailable"; coverage.reason="No usable active native Nav corridors. Named streets alone have unknown floor and cannot establish connectivity." end
    return {roads=not consumer and roads or nil,roadsById=not consumer and byId or nil,spatial=not consumer and roadSpatial or nil,signature=hashParts(signatures,pulse),unlabelledSuffix=suffix,coverage=coverage}
end

return RoadZones
