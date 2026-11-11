local JobBoundary=require "KnoxAtlas/JobBoundary"
local check=JobBoundary.check
local Scheduler=require "KnoxAtlas/Scheduler"
local Source={}
local FORMAT="knoxatlas-native-road-source-v2"
local floor,abs=math.floor,math.abs
local authorities={}
local function copy(values)
    local result={};for i,value in ipairs(values or {}) do result[i]=value end;return result
end
local function same(values,other)
    if type(other)~="table" or #other~=#values then return false end
    for i,value in ipairs(values) do if other[i]~=value then return false end end
    return true
end

local function size(value)
    if type(value)=="table" and type(value.size)~="function" then return #value end
    return value and value:size() or 0
end
local function at(value,index)
    if type(value)=="table" and type(value.get)~="function" then return value[index+1] end
    return value:get(index)
end
local function sameActive(values,name)
    if type(_G[name])~="function" then return false end
    local ok,current=pcall(_G[name])
    if not ok or not current or size(current)~=#values then return false end
    for i,value in ipairs(values) do if tostring(at(current,i-1))~=value then return false end end
    return true
end
local function hash(pulse)
    local first,second=5381,7
    local function feed(value)
        first=(first*65599+value)%2147483647
        second=(second*33+value)%4294967296
    end
    local function number(value)
        check(type(value)=="number" and value==value and abs(value)<math.huge,"Native source number unavailable")
        feed(1)
        if value==floor(value) and abs(value)<=9007199254740991 then
            feed((value<0 or value==0 and 1/value<0) and 1 or 0)
            value=abs(value);feed(value%16777216);feed(floor(value/16777216))
        else
            local mantissa,exponent=math.frexp(value)
            feed(mantissa<0 and 1 or 0);mantissa=abs(mantissa)*9007199254740992
            feed(exponent+1075);feed(mantissa%16777216);feed(floor(mantissa/16777216)%16777216);feed(floor(mantissa/281474976710656))
        end
        pulse()
    end
    local function text(value)
        check(type(value)=="string" and #value<=4096,"Native source text unavailable")
        feed(2);feed(#value)
        for i=1,#value do feed(value:byte(i));if i%128==0 then pulse() end end
        pulse()
    end
    return {number=number,text=text,finish=function()return string.format("%08x%08x",first,second)end}
end
local function capture(context,pulse,pass)
    local digest=hash(pulse)
    local witness=pass==2 and {grid=context.grid,zones=context.zones,refs={},types={},nav={},streetData={},context=context} or nil
    if witness and ArrayList and type(ArrayList.new)=="function" and type(context.zones.equals)=="function" then witness.sequence=ArrayList.new() end
    digest.text(FORMAT);digest.text(context.build)
    digest.text(string.format("%.9f",0.5));digest.text(string.format("%.6f",0.5))
    local count=size(context.zones)
    check(count<=100000,"Native registry exceeds cache bounds")
    local nav,rectangles,polygons,polylines,unsupported,pointCount=0,0,0,0,0,0
    for i=0,count-1 do
        local zone=at(context.zones,i)
        local zoneType=zone:getType()
        if witness then witness.refs[i+1]=zone;witness.types[i+1]=zoneType;if witness.sequence then witness.sequence:add(zone) end end
        if zoneType=="Nav" then
            nav=nav+1
            local kind
            if zone:isRectangle() then kind=1;rectangles=rectangles+1
            elseif zone:isPolygon() then kind=2;polygons=polygons+1
            elseif zone:isPolyline() then kind=3;polylines=polylines+1
            else kind=4;unsupported=unsupported+1 end
            local z,x,y,width,height,name,originalName=zone:getZ(),zone:getX(),zone:getY(),zone:getWidth(),zone:getHeight(),zone:getName(),zone:getOriginalName()
            local row=witness and {kind,z,x,y,width,height,name,originalName,{},false}
            if witness then witness.nav[i+1]=row end
            digest.number(kind);digest.number(z);digest.number(x);digest.number(y)
            digest.number(width);digest.number(height);digest.text(name);digest.text(originalName)
            if kind==2 or kind==3 then
                local points=zone:getPointsToLua()
                if row and ArrayList and type(ArrayList.new)=="function" and type(points.equals)=="function" then row.pointList=ArrayList.new(points);points=row.pointList end
                local n=size(points);if row then row.pointCount=n end
                check(n%2==0 and pointCount+n<=1048576,"Native points exceed cache bounds")
                pointCount=pointCount+n;digest.number(n)
                for j=0,n-1 do local value=at(points,j);digest.number(value);if row and not row.pointList then row[9][j+1]=value end end
                if kind==3 then local footprint=zone:getPolylineOutlineTriangles()~=nil;digest.number(footprint and 1 or 0);if row then row[10]=footprint end end
            end
        end
        if (i+1)%32==0 or i==count-1 then pulse({phase="native_source_nav",domain=pass,processed=i+1,total=count,progress=(i+1)/math.max(1,count)}) else pulse() end
    end
    check(size(context.zones)==count,"Native registry changed during fingerprinting")
    digest.number(nav)
    local navSignature=digest.finish()
    local datasets=context.geometryOnly and 0 or context.streets:getStreetDataCount()
    check(type(datasets)=="number" and datasets>=0 and datasets<=1024,"Native streets unavailable")
    digest.number(datasets)
    local streets=0
    for d=0,datasets-1 do
        local data=context.streets:getStreetDataByIndex(d)
        local entries=check(context.entries(data),"Native street enumeration unavailable")
        local n=size(entries);check(streets+n<=32768,"Native streets exceed cache bounds")
        digest.number(n)
        local observed=witness and {data=data,refs={},rows={}};if witness then witness.streetData[d+1]=observed end
        for i=0,n-1 do
            local street=at(entries,i);local points=street:getNumPoints()
            check(type(points)=="number" and points>=0 and points<=65536 and pointCount+points*2<=1048576,"Native street points exceed cache bounds")
            pointCount=pointCount+points*2
            local name,width=street:getTranslatedText() or street:getUntranslatedText(),street:getWidth()
            local row=observed and {name,width,points,{}}
            if row and StreetPoints and type(StreetPoints.new)=="function" and type(street.getPoints)=="function" then
                local native=street:getPoints()
                if native and type(native.equals)=="function" then row.nativePoints=StreetPoints.new();row.zeroPoints={} end
            end
            if observed then observed.refs[i+1]=street;observed.rows[i+1]=row end
            digest.text(name);digest.number(width);digest.number(points)
            for j=0,points-1 do
                local x,y=street:getPointX(j),street:getPointY(j);digest.number(x);digest.number(y)
                if row then
                    if row.nativePoints then row.nativePoints:add(x,y);if x==0 then row.zeroPoints[j*2]=1/x end;if y==0 then row.zeroPoints[j*2+1]=1/y end
                    else row[4][j*2+1]=x;row[4][j*2+2]=y end
                end
            end
            streets=streets+1
            if (i+1)%16==0 or i==n-1 then pulse({phase="native_source_streets",domain=pass,processed=i+1,total=n,progress=(i+1)/math.max(1,n)}) else pulse() end
        end
        check(size(entries)==n,"Native streets changed during fingerprinting")
    end
    if not context.geometryOnly then check(context.streets:getStreetDataCount()==datasets,"Native street datasets changed during fingerprinting") end
    local environment=hash(pulse)
    environment.text(FORMAT);environment.text(context.build);environment.number(#context.maps)
    for _,name in ipairs(context.maps) do environment.text(name) end
    local raw=context.geometryOnly and navSignature or digest.finish();environment.text(context.geometryOnly and "nav" or "full");environment.text(raw)
    return {schema=1,format=FORMAT,available=true,rawSignature=raw,signature=environment.finish(),build=context.build,maps=context.maps,
        navSignature=navSignature,complete=not context.geometryOnly,
        nav=nav,rectangles=rectangles,polygons=polygons,polylines=polylines,unsupported=unsupported,streets=streets,
        datasets=datasets,registeredZones=count,pointValues=pointCount,mapSignature=context.mapSignature},witness
end

local function observationTime()
    local read=_G.getTimestampMs
    if type(read)~="function" then return nil end
    local value=read()
    if type(value)=="number" and value==value and value>0 and value<math.huge then return value end
end

function Source.job(bridge,mapUI,geometryOnly)
    return Scheduler.job("native-road-source",4,bridge.mapSignature,function(pulse)
        local context=bridge:roadSourceContext(mapUI)
        if not context then return {available=false,state="unavailable",reason="Native source context unavailable."} end
        context.geometryOnly=geometryOnly==true
        if not context or not context.zones or not context.geometryOnly and not context.streets or context.allowed~=true or context.build=="unknown" or #context.maps==0 then
            return {available=false,state="unavailable",reason="Active native road source and presentation permission are required."}
        end
        local identity=bridge:mapSourceIdentity()
        local first=capture(context,pulse,1)
        local observedFrom=observationTime()
        local second,witness=capture(context,pulse,2)
        local observedTo=observationTime()
        witness.observedBetween=observedFrom and observedTo and observedTo>=observedFrom and {fromMs=observedFrom,toMs=observedTo,clock="wall_ms"} or {clock="unavailable"}
        if first.signature~=second.signature or identity~=bridge:mapSourceIdentity() then
            return {available=false,state="changed",reason="Native road metadata changed during verification."}
        end
        for _,entry in ipairs(authorities) do
            if entry.identity==identity and entry.raw==second.rawSignature and entry.complete==second.complete then
                local old=entry.witness;local equal=old and #old.refs==#witness.refs
                if equal then for i,reference in ipairs(witness.refs) do if old.refs[i]~=reference then equal=false;break end end end
                if equal and #old.streetData~=#witness.streetData then equal=false end
                if equal then for d,data in ipairs(witness.streetData) do
                    local previous=old.streetData[d]
                    if previous.data~=data.data or #previous.refs~=#data.refs then equal=false;break end
                    for i,reference in ipairs(data.refs) do if previous.refs[i]~=reference then equal=false;break end end
                    if not equal then break end
                end end
                if equal then witness=old;break end
            end
        end
        second.gridIdentity=tostring(context.grid)
        authorities[#authorities+1]={record=second,signature=second.signature,raw=second.rawSignature,nav=second.navSignature,identity=identity,build=second.build,
            maps=copy(context.maps),mods=copy(context.mods),grid=second.gridIdentity,registeredZones=second.registeredZones,mapSignature=second.mapSignature,complete=second.complete,witness=witness}
        if #authorities>4 then table.remove(authorities,1) end
        return second
    end)
end

function Source.owns(record,identity)
    if type(record)~="table" or record.schema~=1 or record.format~=FORMAT or record.available~=true then return false end
    for _,entry in ipairs(authorities) do
        if entry.record==record and entry.signature==record.signature and entry.raw==record.rawSignature and entry.nav==record.navSignature and entry.identity==identity and entry.build==record.build and entry.mapSignature==record.mapSignature and entry.complete==record.complete and entry.registeredZones==record.registeredZones and same(entry.maps,record.maps) then
            local ok,current=pcall(function()
                local grid=getWorld():getMetaGrid()
                return tostring(grid)==entry.grid and size(grid:getZones())==entry.registeredZones
                    and sameActive(entry.maps,"getLotDirectories") and sameActive(entry.mods,"getActivatedMods")
            end)
            return ok and current==true
        end
    end
    return false
end
function Source.context(record)
    for _,entry in ipairs(authorities) do
        if entry.record==record then return {grid=entry.witness.grid,maps=copy(entry.maps),mods=copy(entry.mods),build=entry.build} end
    end
end
function Source.sameContext(context,record)
    if not context then return false end
    for _,entry in ipairs(authorities) do
        if entry.record==record then return context.grid==entry.witness.grid and context.build==entry.build and same(context.maps,entry.maps) and same(context.mods,entry.mods) end
    end
    return false
end

function Source.verifyJob(record,identity)
    return Scheduler.job("native-source-current",1,record and record.signature,function(pulse)
        if not Source.owns(record,identity) then return false end
        local witness
        for _,entry in ipairs(authorities) do if entry.record==record then witness=entry.witness;break end end
        if not witness then return false end
        local grid=getWorld():getMetaGrid()
        local zones=grid:getZones()
        if grid~=witness.grid or zones:size()~=#witness.refs then Source.invalidate(identity);return false end
        local spent,compared=0,1
        local function changed()Source.invalidate(identity);return false end
        if witness.sequence then
            if not zones:equals(witness.sequence) then return changed() end
            compared=compared+#witness.refs;pulse()
        end
        for i,reference in ipairs(witness.refs) do
            local zone=witness.sequence and reference or zones:get(i-1)
            if not witness.sequence then compared=compared+1;spent=spent+1;if zone~=reference then return changed() end end
            compared=compared+1;spent=spent+1
            if zone:getType()~=witness.types[i] then return changed() end
            local row=witness.nav[i]
            if row then
                local shape=row[1]==1 and zone:isRectangle() or row[1]==2 and zone:isPolygon() or row[1]==3 and zone:isPolyline()
                if row[1]==4 then shape=not zone:isRectangle() and not zone:isPolygon() and not zone:isPolyline() end
                compared=compared+8;spent=spent+8
                if not shape or zone:getZ()~=row[2] or zone:getX()~=row[3] or zone:getY()~=row[4] or zone:getWidth()~=row[5] or zone:getHeight()~=row[6] or zone:getName()~=row[7] or zone:getOriginalName()~=row[8] then return changed() end
                if row[1]==2 or row[1]==3 then
                    local points=zone:getPointsToLua();compared=compared+1;spent=spent+1
                    if row.pointList then
                        if not points:equals(row.pointList) then return changed() end
                        compared=compared+row.pointCount;spent=0;pulse()
                    else
                        if points:size()~=#row[9] then return changed() end
                        for j,value in ipairs(row[9]) do
                            compared=compared+1;spent=spent+1
                            if points:get(j-1)~=value then return changed() end
                            if spent>=32 then spent=0;pulse() end
                        end
                    end
                end
                if row[1]==3 then
                    compared=compared+1;spent=spent+1
                    if (zone:getPolylineOutlineTriangles()~=nil)~=row[10] then return changed() end
                end
            end
            if spent>=32 then spent=0;pulse({phase="native_source_current_nav",processed=i,total=#witness.refs,compared=compared,progress=i/#witness.refs}) end
        end
        local context=witness.context
        if not context.geometryOnly then
            if context.streets:getStreetDataCount()~=#witness.streetData then return changed() end
            for d,observed in ipairs(witness.streetData) do
                local data=context.streets:getStreetDataByIndex(d-1)
                if data~=observed.data then return changed() end
                local entries=context.entries(data)
                if not entries or size(entries)~=#observed.refs then return changed() end
                for i,reference in ipairs(observed.refs) do
                    local street=at(entries,i-1);local row=observed.rows[i];compared=compared+4;spent=spent+4
                    if street~=reference or (street:getTranslatedText() or street:getUntranslatedText())~=row[1] or street:getWidth()~=row[2] or street:getNumPoints()~=row[3] then return changed() end
                    if row.nativePoints then
                        local native=street:getPoints()
                        if not native:equals(row.nativePoints) then return changed() end
                        for index,sign in pairs(row.zeroPoints) do local value=native:get(index);if value~=0 or 1/value~=sign then return changed() end end
                        compared=compared+row[3]*2;spent=0;pulse()
                    else
                        for j=0,row[3]-1 do
                            local x,y=street:getPointX(j),street:getPointY(j);local px,py=row[4][j*2+1],row[4][j*2+2]
                            compared=compared+2;spent=spent+2
                            if x~=px or y~=py or x==0 and 1/x~=1/px or y==0 and 1/y~=1/py then return changed() end
                            if spent>=32 then spent=0;pulse() end
                        end
                    end
                    if spent>=32 then spent=0;pulse({phase="native_source_current_streets",processed=i,total=#observed.refs,compared=compared,progress=i/#observed.refs}) end
                end
            end
        end
        return Source.owns(record,identity)
    end)
end

function Source.observationWindow(record,identity)
    if not Source.owns(record,identity) then return nil end
    for _,entry in ipairs(authorities) do
        if entry.record==record then
            local window=entry.witness.observedBetween
            if not window then return {clock="unavailable"} end
            return {fromMs=window.fromMs,toMs=window.toMs,clock=window.clock}
        end
    end
end

function Source.derivationFacts(record,identity,pulse)
    check(Source.owns(record,identity),"Native derivation requires a privately captured source")
    pulse=pulse or function()end
    local witness
    for _,entry in ipairs(authorities) do if entry.record==record then witness=entry.witness;break end end
    check(witness and record.complete,"Native derivation requires complete native metadata")
    local zones,streets={},{}
    local kinds={"rectangle","polygon","polyline","unsupported"}
    for i=1,#witness.refs do
        local row=witness.nav[i]
        if row then
            local value={kind=kinds[row[1]],z=row[2],x=row[3],y=row[4],width=row[5],height=row[6],name=row[7],originalName=row[8],hasFootprint=row[10]}
            if row[1]==2 or row[1]==3 then
                value.points={}
                local n=row.pointList and row.pointCount or #row[9]
                for j=0,n-1,2 do
                    local x=row.pointList and at(row.pointList,j) or row[9][j+1]
                    local y=row.pointList and at(row.pointList,j+1) or row[9][j+2]
                    value.points[#value.points+1]={x=x,y=y,z=value.z};pulse()
                end
            end
            zones[#zones+1]=value
        end
        pulse()
    end
    for _,data in ipairs(witness.streetData) do
        for _,row in ipairs(data.rows) do
            local value={id="native-street-"..(#streets+1),name=row[1],nativeNavWidth=row[2],points={}}
            for j=0,row[3]-1 do
                local x=row.nativePoints and row.nativePoints:get(j*2) or row[4][j*2+1]
                local y=row.nativePoints and row.nativePoints:get(j*2+1) or row[4][j*2+2]
                if row.zeroPoints and row.zeroPoints[j*2] then x=1/row.zeroPoints[j*2] end
                if row.zeroPoints and row.zeroPoints[j*2+1] then y=1/row.zeroPoints[j*2+1] end
                value.points[#value.points+1]={x=x,y=y};pulse()
            end
            streets[#streets+1]=value;pulse()
        end
    end
    check(Source.owns(record,identity),"Native source changed during derivation input")
    return zones,streets
end

function Source.invalidate(identity)
    for i=#authorities,1,-1 do if identity==nil or authorities[i].identity==identity then table.remove(authorities,i) end end
end
function Source.release(record)
    for i=#authorities,1,-1 do if authorities[i].record==record then table.remove(authorities,i) end end
end

Source.format=FORMAT
return Source
