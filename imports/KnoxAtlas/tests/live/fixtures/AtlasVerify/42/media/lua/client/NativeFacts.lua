local Json=require "KnoxAtlas/Json"
local Subject=require "AtlasVerifySubject"
local pending,finished,lastUI

local function call(object,name,...)
    if not object then return nil end
    local method=object[name]
    if type(method)~="function" then return nil end
    local ok,value=pcall(method,object,...)
    if ok then return value end
end

local function size(list)
    return call(list,"size") or (type(list)=="table" and #list) or 0
end

local function at(list,index)
    return call(list,"get",index) or (type(list)=="table" and list[index+1])
end

local function write(path,value)
    local text,failure=Json.encode(value,{maxBytes=4194304,maxNodes=100000})
    if not text then error(failure) end
    local writer=getFileWriter(path,true,false)
    if writer then writer:write(text); writer:close() end
end

local function values(list,limit)
    local result={}
    for index=0,math.min(size(list),limit)-1 do result[#result+1]=tostring(at(list,index)) end
    return result
end

local function zoneRow(zone,index)
    local shape=call(zone,"isRectangle") and "rectangle" or call(zone,"isPolyline") and "polyline" or call(zone,"isPolygon") and "polygon" or call(zone,"isPoint") and "point" or "unknown"
    local points=call(zone,"getPointsToLua")
    local row={index=index,name=call(zone,"getName"),originalName=call(zone,"getOriginalName"),type=call(zone,"getType"),
        x=call(zone,"getX"),y=call(zone,"getY"),z=call(zone,"getZ"),width=call(zone,"getWidth"),height=call(zone,"getHeight"),
        shape=shape,pointValues=size(points),points={}}
    for point=0,math.min(size(points),96)-1 do row.points[#row.points+1]=at(points,point) end
    return row
end

local function acquire()
    local world=getWorld()
    local grid=call(world,"getMetaGrid")
    local zones=call(grid,"getZones")
    if not zones then return nil end
    return coroutine.create(function()
        local player=getSpecificPlayer(0)
        local position=player and {x=player:getX(),y=player:getY(),z=player:getZ()}
        local report={schema=1,subject=Subject.capture(),gameVersion=getCore():getVersion(),capturedAtMs=getTimestampMs(),
            lotDirectories=values(getLotDirectories(),1024),gridLotDirectories=values(call(grid,"getLotDirectories"),1024),
            position=position,zoneCount=size(zones),buildingCount=size(call(grid,"getBuildings")),
            bounds={minX=call(grid,"getMinX"),minY=call(grid,"getMinY"),maxX=call(grid,"getMaxX"),maxY=call(grid,"getMaxY")},
            types={},nav={count=0,shapes={},floors={},samples={},nearPlayer={}},errors={},readOnly=true}
        local sampleKeys={}
        for index=0,size(zones)-1 do
            local zone=at(zones,index)
            local kind=tostring(call(zone,"getType") or "unknown")
            report.types[kind]=(report.types[kind] or 0)+1
            if kind=="Nav" then
                local row=zoneRow(zone,index)
                local nav=report.nav
                nav.count=nav.count+1
                nav.shapes[row.shape]=(nav.shapes[row.shape] or 0)+1
                local floor=tostring(row.z or "unknown")
                nav.floors[floor]=(nav.floors[floor] or 0)+1
                local key=floor..":"..row.shape
                sampleKeys[key]=(sampleKeys[key] or 0)+1
                if sampleKeys[key]<=5 then nav.samples[#nav.samples+1]=row end
                if position and row.x and row.y and position.x>=row.x-800 and position.x<=row.x+row.width+800 and position.y>=row.y-800 and position.y<=row.y+row.height+800 and #nav.nearPlayer<64 then nav.nearPlayer[#nav.nearPlayer+1]=row end
            end
            if index%256==0 then coroutine.yield() end
        end
        report.finishedAtMs=getTimestampMs()
        write("AtlasVerify/native-facts.json",report)
        print("AtlasVerify native facts complete zones="..report.zoneCount.." Nav="..report.nav.count)
        return report
    end)
end

local function uiReport()
    local app=KnoxAtlas and KnoxAtlas.getApp(0)
    local map=app and app.mapUI
    if type(map)~="table" then return end
    local rows,seen,aliases,fields={},{},{},{}
    local workspace
    for _,child in pairs(map.children or {}) do
        if type(child)=="table" and child.Type=="KnoxAtlasWorkspace" then workspace=child; break end
    end
    if not workspace then return end
    for key,item in pairs(workspace.sheet and workspace.sheet.controls or {}) do
        if type(item)=="table" and type(item.control)=="table" then
            aliases[item.control]="atlas/sheet/field/"..tostring(key)
            fields[item.control]={key=key,label=item.field and item.field.label}
        end
    end
    local function visit(control,path,depth,parentVisible)
        if type(control)~="table" or seen[control] or depth>8 or #rows>=600 then return end
        seen[control]=true
        path=aliases[control] or path
        local visible=parentVisible~=false and call(control,"isVisible")~=false
        local text
        if control.Type=="ISTextEntryBox" and type(control.isMasked)=="function" and not control:isMasked() then text=control:getText() end
        local field=fields[control]
        rows[#rows+1]={path=path,type=control.Type,title=type(control.title)=="string" and control.title or nil,
            text=text,fieldKey=field and field.key,fieldLabel=field and field.label,
            visible=visible,enabled=control.enable,x=call(control,"getAbsoluteX"),y=call(control,"getAbsoluteY"),
            width=call(control,"getWidth"),height=call(control,"getHeight")}
        for key,child in pairs(control.children or {}) do
            if type(child)=="table" then
                local names={}
                for name,value in pairs(control) do
                    if value==child and type(name)=="string" and name~="parent" then names[#names+1]=name end
                end
                table.sort(names)
                visit(child,path.."/"..tostring(names[1] or key),depth+1,visible)
            end
        end
    end
    visit(workspace,"atlas",0,call(map,"isVisible")~=false)
    write("AtlasVerify/controls.json",{capturedAtMs=getTimestampMs(),controls=rows,sheetErrors=workspace.sheet and workspace.sheet.errorLines})
end

local tick=Events.OnTickEvenPaused or Events.OnTick
tick.Add(function()
    if not finished and getSpecificPlayer(0) then
        pending=pending or acquire()
        if pending then
            local ok,failure=coroutine.resume(pending)
            if not ok then print("AtlasVerify native facts failed "..tostring(failure)); finished=true
            elseif coroutine.status(pending)=="dead" then finished=true end
        end
    end
    local now=getTimestampMs()
    if not lastUI or now-lastUI>=1000 then
        lastUI=now
        local ok,failure=pcall(uiReport)
        if not ok then print("AtlasVerify controls failed "..tostring(failure)) end
    end
end)
