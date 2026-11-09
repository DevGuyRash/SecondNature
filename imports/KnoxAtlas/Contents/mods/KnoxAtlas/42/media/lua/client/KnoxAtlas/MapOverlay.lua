local Overlay = {}

local colors = {
    selected={0.98,0.80,0.24}, observation={0.25,0.82,0.79}, annotation={0.95,0.88,0.66},
    inference={0.80,0.64,0.95}, placement={0.83,0.84,0.86}, possible_source={0.84,0.66,0.43},
    route={0.20,0.73,0.94}, preview={0.97,0.77,0.24}, highlight={1,1,1}
}

local function setting(view,key,default)
    local values = view.settings and (view.settings.values or view.settings) or {}
    if values[key] == nil then return default end
    return values[key]
end

local function known(view,record)
    return setting(view,"map.reveal","explored") == "full" or record.explored == true
        or record.evidence == "observation" or record.evidence == "annotation"
end

local function project(map,p)
    if not p or type(p.x)~="number" or type(p.y)~="number" then return nil end
    return map.mapAPI:worldToUIX(p.x,p.y),map.mapAPI:worldToUIY(p.x,p.y)
end

local function visibleFloor(view,p)
    local floor = view.map and view.map.floor
    if setting(view,"map.floor","native")=="selected" then floor=setting(view,"map.selectedFloor",0) end
    return floor == nil or p.z == nil or p.z == floor
end

local function clip(x1,y1,x2,y2,w,h)
    local t0,t1=0,1
    local dx,dy=x2-x1,y2-y1
    local ps,qs={-dx,dx,-dy,dy},{x1,w-x1,y1,h-y1}
    for i=1,4 do
        if ps[i]==0 then if qs[i]<0 then return nil end
        else
            local r=qs[i]/ps[i]
            if ps[i]<0 then if r>t1 then return nil end; t0=math.max(t0,r)
            else if r<t0 then return nil end; t1=math.min(t1,r) end
        end
    end
    return x1+t0*dx,y1+t0*dy,x1+t1*dx,y1+t1*dy
end

local function polylines(map,view,records,color,cap,alpha)
    local count=0
    if records.geometry then records={records} end
    for _,record in ipairs(records) do
        if known(view,record) then
            local points=record.geometry or record.points or record
            for i=2,#points do
                if count>=cap then return count end
                if visibleFloor(view,points[i-1]) and visibleFloor(view,points[i]) then
                    local x1,y1=project(map,points[i-1]); local x2,y2=project(map,points[i])
                    if x1 and x2 then
                        local ax,ay,bx,by=clip(x1,y1,x2,y2,map.width,map.height)
                        if ax then map:drawLine2(ax,ay,bx,by,alpha,color[1],color[2],color[3]) end
                    end
                end
                count=count+1
            end
        end
    end
    return count
end

local function clusters(map,view)
    local out,grid={},{}
    local data=view.map or {}
    local max=math.min(setting(view,"search.markerCap",500),2000)
    local cluster=setting(view,"map.clustering",true)
    local cell=cluster and 34 or 1
    local input=0
    for _,marker in ipairs(data.markers or {}) do
        input=input+1
        if input>max then break end
        if known(view,marker) and visibleFloor(view,marker.point or {}) then
            local x,y=project(map,marker.point)
            if x and x>=-12 and y>=-12 and x<=map.width+12 and y<=map.height+12 then
                local key=tostring(math.floor(x/cell))..":"..tostring(math.floor(y/cell))
                local existing=grid[key]
                if existing and cluster and not marker.selected and not existing.selected then
                    existing.count=existing.count+1
                else
                    local row={x=x,y=y,count=1,marker=marker,selected=marker.selected}
                    grid[key]=row; out[#out+1]=row
                end
            end
        end
    end
    return out
end

function Overlay.draw(map,view)
    if not map.mapAPI or not view or not view.map then return end
    local mini=map.knoxAtlasMini
    local alpha=setting(view,"map.opacity",0.9)
    local cap=math.min(setting(view,"performance.overlayCap",2000),10000)
    if not mini or setting(view,"map.minimapRoute",true) then
        local used=polylines(map,view,view.map.route or {},colors.route,cap,alpha)
        used=used+polylines(map,view,view.map.previewRoute or {},colors.preview,math.max(0,cap-used),alpha)
        polylines(map,view,view.map.highlight or {},colors.highlight,math.max(0,cap-used),alpha)
    end
    if not mini or setting(view,"map.minimapMarkers",true) then
        for _,row in ipairs(clusters(map,view)) do
            local marker=row.marker
            local c=colors[marker.selected and "selected" or marker.evidence] or colors.placement
            if setting(view,"map.contrast","standard")=="high" and not marker.selected then c={1,1,1} end
            if setting(view,"map.contrast","standard")=="colorblind" then
                c=marker.selected and {1,0.85,0.25} or marker.evidence=="observation" and {0.35,0.77,1} or marker.evidence=="inference" and {0.94,0.63,0.26} or {0.92,0.92,0.92}
            end
            local x,y=math.floor(row.x),math.floor(row.y)
            if row.count>1 then
                map:drawRect(x-10,y-8,20,16,alpha,0.10,0.13,0.16)
                map:drawRectBorder(x-10,y-8,20,16,alpha,c[1],c[2],c[3])
                map:drawTextCentre(tostring(row.count),x,y-8,c[1],c[2],c[3],alpha,UIFont.Small)
            elseif marker.evidence=="observation" then
                map:drawRect(x-4,y-4,8,8,alpha,c[1],c[2],c[3])
                map:drawRectBorder(x-6,y-6,12,12,alpha,c[1],c[2],c[3])
            elseif marker.evidence=="inference" or marker.evidence=="possible_source" then
                map:drawLine2(x,y-6,x+6,y,alpha,c[1],c[2],c[3])
                map:drawLine2(x+6,y,x,y+6,alpha,c[1],c[2],c[3])
                map:drawLine2(x,y+6,x-6,y,alpha,c[1],c[2],c[3])
                map:drawLine2(x-6,y,x,y-6,alpha,c[1],c[2],c[3])
            else map:drawRectBorder(x-5,y-5,10,10,alpha,c[1],c[2],c[3]) end
            if marker.selected then map:drawRectBorder(x-8,y-8,16,16,alpha,c[1],c[2],c[3]) end
            if not mini and setting(view,"map.labels",true) and (not marker.memory or setting(view,"memory.labels",true)) and row.count==1 and marker.label then
                map:drawText(tostring(marker.label):sub(1,60),x+10,y-8,c[1],c[2],c[3],alpha,UIFont.Small)
            end
        end
    end
end

local function segmentDistance(x,y,ax,ay,bx,by)
    local dx,dy=bx-ax,by-ay
    local d=dx*dx+dy*dy
    local t=d==0 and 0 or math.max(0,math.min(1,((x-ax)*dx+(y-ay)*dy)/d))
    return (x-ax-t*dx)^2+(y-ay-t*dy)^2,t
end

function Overlay.section(road,index,fraction,maxLength)
    if road.mode or road.section then return road end
    local points=road.geometry or {}; index=math.min(math.max(1,index or 1),#points-1)
    local a,b=points[index],points[index+1]
    if not a or not b then return road end
    local dx,dy=b.x-a.x,b.y-a.y; local length=math.sqrt(dx*dx+dy*dy)
    local center=fraction or 0.5; local half=length>0 and math.min(0.5,(maxLength or 80)/2/length) or 0.5
    local start=math.max(0,math.min(1-half*2,center-half)); local finish=math.min(1,start+half*2)
    local entry={x=a.x+dx*start,y=a.y+dy*start,z=a.z,mapId=a.mapId}
    local exit={x=a.x+dx*finish,y=a.y+dy*finish,z=b.z or a.z,mapId=b.mapId or a.mapId}
    local old=road.anchor or {}
    return {id=road.id,label=road.label or road.name,explored=road.explored,section=true,geometry={entry,exit},
        anchor={mapSignature=old.mapSignature,z=entry.z,sourceId=old.sourceId,geometry={entry,exit},entry=entry,exit=exit,width=old.width,contextSignature=old.contextSignature}}
end

function Overlay.hitTest(map,x,y,view)
    if not map.mapAPI or not view or not view.map then return nil end
    for _,row in ipairs(clusters(map,view)) do
        if (x-row.x)^2+(y-row.y)^2<=144 then
            if row.count>1 then return {kind="cluster",point=row.marker.point,count=row.count} end
            return {kind="entity",id=row.marker.id,point=row.marker.point}
        end
    end
    local nearest,best=nil,64
    local count=0
    for _,road in ipairs(view.map.roads or {}) do
        if known(view,road) then
            local points=road.geometry or {}
            for i=2,#points do
                count=count+1
                if count>2000 then return nearest end
                if visibleFloor(view,points[i]) then
                    local ax,ay=project(map,points[i-1]); local bx,by=project(map,points[i])
                    if ax and bx then
                        local d,fraction=segmentDistance(x,y,ax,ay,bx,by)
                        if d<best then best=d; nearest={kind="road",road=Overlay.section(road,i-1,fraction,setting(view,"route.roadSectionLength",80))} end
                    end
                end
            end
        end
    end
    return nearest
end

return Overlay
