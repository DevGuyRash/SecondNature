local Candidates=require "KnoxAtlas/LocationCandidates"
require "ISUI/ISPanelJoypad"
require "ISUI/ISButton"
require "ISUI/ISTextEntryBox"
require "ISUI/ISComboBox"
require "ISUI/ISLabel"
require "ISUI/ISContextMenu"
require "ISUI/Maps/ISWorldMap"
require "ISUI/Maps/ISMiniMap"

local Settings = require "KnoxAtlas/Settings"
local Overlay = require "KnoxAtlas/MapOverlay"
local Query = require "KnoxAtlas/Query"
local Regex = require "KnoxAtlas/Regex"
local Text = require "KnoxAtlas/Text"
local Distance = require "KnoxAtlas/Distance"
local MapMotion = require "KnoxAtlas/MapMotion"
local UI = {}
local attached = {}
local installs = {}
local playerNumber
local updateSearchVisibility
local presentation
local restorePresentation
local optionsApp
local locationRequest=0
local C={base={0.075,0.10,0.13},raised={0.13,0.17,0.21},line={0.31,0.39,0.45},text={0.94,0.94,0.91},muted={0.67,0.74,0.78},accent={0.29,0.78,0.83},warning={0.99,0.78,0.31}}

local function clean(value)
    return tostring(value==nil and "" or value):gsub("[%z\1-\8\11\12\14-\31]", " ")
end

local function label(value,...)
    local fallback=clean(value)
    local translated=getTextOrNull("UI_KnoxAtlas_"..fallback:gsub("[^%w]","_"),...)
    if translated then return translated end
    local arguments={...}
    for i=1,#arguments do fallback=fallback:gsub("%%"..i,function() return clean(arguments[i]) end) end
    return fallback
end

local function values(view)
    return view.settings and (view.settings.values or view.settings) or Settings.defaults()
end

local function distance(view,tiles)
    local text,unit=Distance.format(tiles,values(view)["navigation.units"],(view.capabilities or {}).distanceConversion==true)
    return text and text.." "..label(unit) or label("Distance unavailable")
end

local function filterJoin(view)
    return ({all="AND",any="OR",["not"]="NOT"})[values(view)["search.combine"]] or "AND"
end

local function combineFilter(text,predicate,join)
    if join=="NOT" then predicate={type="not",child=predicate} end
    if text=="" then return predicate end
    local current,error=Query.parse(text)
    if not current then return nil,error end
    return {type=join=="OR" and "or" or "and",children={current,predicate}}
end

local Body

local function mode(view) return view.mode or "Explore" end
local function lower(value) return string.lower(clean(value)) end
local function array(value) return type(value)=="table" and (value.rows or value.records or value) or {} end
local function contains(list,value)
    if list[value] then return true end
    for _,v in ipairs(list) do if v==value then return true end end
    return false
end

local function describe(value,depth)
    if type(value)~="table" then return clean(value) end
    if (depth or 0)>=3 then return label("More detail available in export") end
    local out={}; local count=0
    for key,item in pairs(value) do
        count=count+1; if count>16 then out[#out+1]="..."; break end
        out[#out+1]=clean(key).." "..describe(item,(depth or 0)+1)
    end
    table.sort(out); return table.concat(out,", ")
end

local function optionValue(option)
    if type(option)=="table" then return option.value end
    return option
end

local function ownsJoypadFocus(panel,joypad)
    local focus=joypad and joypad.focus
    while focus do
        if focus==panel then return true end
        focus=focus.parent
    end
    return false
end

local function symbolsVisible(map)
    local symbols=map.symbolsUI
    return symbols and symbols.isVisible and symbols:isVisible() or false
end

local function guidanceRight(work)
    local right=work.width-12
    if symbolsVisible(work.map) then right=math.min(right,work.map.symbolsUI:getAbsoluteX()-work:getAbsoluteX()-12) end
    return right
end

local function queryFields(view)
    local found={id=true,kind=true,name=true,alias=true,category=true,source=true,map=true,mod=true,region=true,floor=true,evidence=true,
        applicability=true,certainty=true,["observed.age"]=true,["memory.state"]=true,access=true,["route.detour"]=true}
    for field in pairs(view.results and view.results.facets or {}) do found[field]=true end
    for field in pairs(view.results and view.results.fieldMetadata or {}) do found[field]=true end
    for _,row in ipairs(view.results and view.results.rows or {}) do
        for field,value in pairs(row.properties or {}) do
            if type(value)~="table" or value.value~=nil then found[field]=true end
        end
    end
    local fields={}; for field in pairs(found) do fields[#fields+1]=field end
    table.sort(fields); return fields
end

local function normalizeQuery(node)
    if not node then return nil end
    local result={}
    for key,value in pairs(node) do if key~="children" and key~="child" then result[key]=value end end
    if node.children then
        result.children={}
        for _,child in ipairs(node.children) do
            local normalized=normalizeQuery(child)
            if normalized then result.children[#result.children+1]=normalized end
        end
        if #result.children==0 then return nil end
        if #result.children==1 and node.type~="group" then return result.children[1] end
    elseif node.type=="not" then
        result.child=normalizeQuery(node.child)
        if not result.child then return nil end
    end
    return result
end

local function typedPredicate(v)
    local field=v.indexedField~="" and v.indexedField or v.field
    local node={type="predicate",field=field,op=v.op}
    if v.op=="known" or v.op=="unknown" then return node end
    local function literal(text)
        if v.literalType=="typed" then
            local parsed,err=Query.parse("value = "..text)
            if not parsed then return nil,err end
            if parsed.type~="predicate" or parsed.field~="value" or parsed.op~="=" then return nil,"Enter one typed literal per line." end
            return parsed.value
        end
        local value={type=v.literalType,value=text}
        if v.literalType=="number" then
            value.value=tonumber(text)
            if not value.value or value.value~=value.value or math.abs(value.value)==math.huge then return nil,"Enter a finite number." end
            value.unit=v.unit~="" and v.unit or nil
        elseif v.literalType=="boolean" then
            if text~="true" and text~="false" then return nil,"Enter true or false." end
            value.value=text=="true"
        end
        return value
    end
    if v.op=="in" or v.op=="not_in" then
        node.values={}
        for text in (v.value.."\n"):gmatch("(.-)\n") do
            if text~="" then
                local value,err=literal(text); if not value then return nil,err end
                node.values[#node.values+1]=value
            end
        end
        if #node.values==0 then return nil,"Enter at least one value." end
    else
        local value,err=literal(v.value); if not value then return nil,err end
        node.value=value
        if v.op=="matches" then node.flags=v.flags end
    end
    local formatted,err=Query.format(node)
    if not formatted then return nil,err end
    return node
end

local function revealControl(control,body)
    if not body then return end
    local ancestor=control.parent
    while ancestor and ancestor~=body do ancestor=ancestor.parent end
    if not ancestor then return end
    local top=control:getAbsoluteY()-body:getAbsoluteY()
    local scroll=body:getYScroll()
    if top<6 then scroll=scroll+6-top
    elseif top+control.height>body.height-6 then scroll=scroll+body.height-6-top-control.height end
    body:setYScroll(math.min(0,math.max(body.height-body:getScrollHeight(),scroll)))
end

local function fitText(text,width,font)
    text=clean(text); font=font or UIFont.Small; width=math.max(0,width)
    local manager=getTextManager()
    if manager:MeasureStringX(font,text)<=width then return text end
    if manager:MeasureStringX(font,"...")>width then return "" end
    local chars={}; for character in Text.characters(text) do chars[#chars+1]=character end
    local first,last=0,#chars
    while first<last do
        local middle=math.floor((first+last+1)/2)
        if manager:MeasureStringX(font,table.concat(chars,"",1,middle).."...")<=width then first=middle else last=middle-1 end
    end
    return table.concat(chars,"",1,first).."..."
end

local function lines(text,width,font)
    font=font or UIFont.Small
    local out={}
    for paragraph in (clean(text).."\n"):gmatch("(.-)\n") do
        local current=""
        for word in paragraph:gmatch("%S+") do
            local nextLine=current=="" and word or current.." "..word
            if getTextManager():MeasureStringX(font,nextLine)<=width then current=nextLine
            else
                if current~="" then out[#out+1]=current; current="" end
                for character in Text.characters(word) do
                    if current~="" and getTextManager():MeasureStringX(font,current..character)>width then out[#out+1]=current; current="" end
                    current=current..character
                end
            end
        end
        out[#out+1]=current
    end
    return out
end

local function paint(panel)
    panel.backgroundColor={r=C.base[1],g=C.base[2],b=C.base[3],a=0.96}
    panel.borderColor={r=C.line[1],g=C.line[2],b=C.line[3],a=1}
end

local function button(parent,text,x,y,w,action,tooltip)
    local title=label(text)
    local b=ISButton:new(x,y,w,math.max(28,getTextManager():getFontHeight(UIFont.Small)+8),fitText(title,w-12),parent,function() action() end)
    b.atlasTitle=title; b.atlasWidth=w
    b:initialise(); b.tooltip=tooltip and label(tooltip) or title
    b.backgroundColor={r=C.raised[1],g=C.raised[2],b=C.raised[3],a=1}
    b.borderColor={r=C.line[1],g=C.line[2],b=C.line[3],a=1}
    parent:addChild(b)
    if parent.insertNewLineOfButtons then parent:insertNewLineOfButtons(b) end
    if parent.atlasSheet and parent.atlasSheet.ready then parent.atlasSheet:autoGenerateJoypadButtonsLists() end
    return b
end

-- UIManager paints after panels. Reserve its pause rectangle before pause changes.
local function nativePauseBounds(panel)
    local manager,core=getTextManager(),getCore()
    local width=manager:MeasureStringX(UIFont.Small,getText("IGUI_GamePaused"))+32
    local height=math.ceil(manager:getFontHeight(UIFont.Small)*1.5)
    local x=math.floor(core:getScreenWidth()/2)-math.floor(width/2)-panel:getAbsoluteX()
    local y=math.floor(core:getScreenHeight()/6)-math.floor(height/2)-panel:getAbsoluteY()
    return {left=x,top=y,right=x+width,bottom=y+height}
end

local function clearPauseRow(pause,x,y,width,height,gap)
    if x<pause.right and x+width>pause.left and y<pause.bottom and y+height>pause.top then return pause.bottom+gap end
    return y
end

local function sheetBounds(work,desiredHeight)
    local width=math.min(640,work.width-48)
    local height=math.min(work.height-100,desiredHeight)
    local x,y=(work.width-width)/2,(work.height-height)/2
    y=clearPauseRow(nativePauseBounds(work),x,y,width,height,6)
    return x,y,width,math.min(height,work.height-y-50)
end

local function flowButtons(buttons,width,x,y,gap,rowStart,pause)
    local start=rowStart or x; local rowHeight=0
    for _,control in ipairs(buttons) do
        local w=math.min(control.atlasWidth or control.width,width-start)
        if x+w>width and x>start then x=start; y=y+rowHeight+gap; rowHeight=0 end
        if pause and clearPauseRow(pause,x,y,w,control.height,gap)~=y then
            if pause.right+gap+w<=width then x=pause.right+gap
            else x=start; y=math.max(y+rowHeight+gap,pause.bottom+gap); rowHeight=0 end
        end
        control:setX(x); control:setY(y); control:setWidth(w)
        control:setTitle(fitText(control.atlasTitle or control.title,w-12))
        rowHeight=math.max(rowHeight,control.height); x=x+w+gap
    end
    return y+rowHeight
end

local function guidanceContent(owner,view,width)
    local g=view.guidance or {}; local maneuver=g.maneuver or {}
    local instructions={left="Turn left",right="Turn right",u_turn="Make a U-turn",arrive="Approach the destination",continue="Continue along the route"}
    local kind=maneuver.vehicleRelativeKind or maneuver.kind
    local text=maneuver.vehicleRelativeKind and instructions[kind] and label(instructions[kind]) or maneuver.instruction or maneuver.text or instructions[kind] and label(instructions[kind]) or kind or g.warning or label("No active guidance")
    if maneuver.roadName and maneuver.roadName~="" then text=text.." | "..clean(maneuver.roadName) end
    if g.reversing then text=label("Reversing").." | "..text end
    if g.finalGuidance then text=label("Final approach bearing. No drivable road is confirmed.") end
    local size=values(view)["navigation.maneuverSize"]
    local font=size=="normal" and UIFont.Small or size=="extra_large" and UIFont.Large or UIFont.Medium
    local rows={}; local y=2
    local function append(value,rowFont,color,gap)
        local height=getTextManager():getFontHeight(rowFont)
        for _,line in ipairs(lines(value,width,rowFont)) do rows[#rows+1]={text=line,font=rowFont,color=color,y=y}; y=y+height end
        y=y+gap
    end
    append(text,font,C.text,6)
    append(distance(view,maneuver.distanceTiles or g.finalGuidance and g.finalGuidance.distanceTiles),UIFont.Large,C.accent,8)
    append((values(view)["navigation.follow"]=="browse" and label("Browse. Recenter to follow.") or label("Follow")).." | "..tostring(owner.tripArrived or 0).."/"..tostring(owner.tripTotal or 0).." "..label("arrived"),UIFont.Small,C.muted,4)
    local estimates=g.expectedDrivingSeconds and tostring(math.floor(g.expectedDrivingSeconds+0.5)).." "..label("estimated driving seconds")
        or g.steadyMotionSeconds and tostring(math.floor(g.steadyMotionSeconds+0.5)).." "..label("steady-motion seconds") or label("Driving time unavailable")
    append(estimates,UIFont.Small,C.muted,2)
    return rows,y,text
end

local function guidanceKeyBody(panel,key)
    if key~=Keyboard.KEY_PRIOR and key~=Keyboard.KEY_NEXT then return end
    local body=panel and panel.atlasGuidanceBody
    local core=getCore and getCore()
    if body and panel:isReallyVisible() and body:isReallyVisible() and body:isMouseOver()
        and body:getScrollHeight()>body.height and not (core and core:isDoingTextEntry()) then return body end
end

local function layoutGuidance(owner,panel,buttons,view,maxHeight)
    local rows,contentHeight,maneuver=guidanceContent(owner,view,panel.width-104)
    panel.atlasGuidanceRows=rows
    buttons[3].atlasTitle=label(values(view)["navigation.sound"] and "Mute" or "Unmute")
    for _,control in ipairs(buttons) do
        control.atlasGuidanceWidth=control.atlasGuidanceWidth or control.atlasWidth or control.width
        control.atlasWidth=math.max(control.atlasGuidanceWidth,getTextManager():MeasureStringX(UIFont.Small,control.atlasTitle)+12)
    end
    local footerHeight=flowButtons(buttons,panel.width-10,10,0,6)
    local bodyHeight=math.min(contentHeight,math.max(1,maxHeight-footerHeight-20))
    panel:setHeight(bodyHeight+footerHeight+20)
    flowButtons(buttons,panel.width-10,10,bodyHeight+12,6)
    local body=panel.atlasGuidanceBody
    if not body then
        panel.onMouseWheel=function() return true end
        body=Body:new(8,4,panel.width-76,bodyHeight); body:initialise(); body.background=false
        body:addScrollBars(); body:setWantKeyEvents(true); panel:addChild(body); panel.atlasGuidanceBody=body
        body.onKeyRelease=function(target,key)
            if not guidanceKeyBody(panel,key) then return false end
            target:onMouseWheel((key==Keyboard.KEY_PRIOR and -1 or 1)*target.height/36)
            return true
        end
    end
    body:setWidth(panel.width-76); body:setHeight(bodyHeight); body:setScrollHeight(contentHeight)
    if body.atlasManeuver~=maneuver then body:setYScroll(0); body.atlasManeuver=maneuver end
    body:setYScroll(math.min(0,math.max(body.height-contentHeight,body:getYScroll())))
end

local function entry(workspace,parent,text,x,y,w)
    local e=ISTextEntryBox:new(clean(text),x,y,w,math.max(28,getTextManager():getFontHeight(UIFont.Small)+12))
    local nativeOtherKey=e.onOtherKey
    e.onOtherKey=function(control,key)
        if key==Keyboard.KEY_TAB then
            GameKeyboard.eatKeyPress(key)
            workspace.keyboardControl=control
            return workspace:keyboard(key)
        end
        if nativeOtherKey then return nativeOtherKey(control,key) end
    end
    e:initialise(); parent:addChild(e)
    e:setClearButton(true)
    if parent.insertNewLineOfButtons then parent:insertNewLineOfButtons(e) end
    if parent.atlasSheet and parent.atlasSheet.ready then parent.atlasSheet:autoGenerateJoypadButtonsLists() end
    return e
end

local function textLabel(parent,text,x,y,w)
    local e=ISLabel:new(x,y,getTextManager():getFontHeight(UIFont.Small)+4,label(text),C.text[1],C.text[2],C.text[3],1,UIFont.Small,true)
    e:initialise(); parent:addChild(e)
    if w then e:setWidth(w) end
    return e
end

local function routeActionWidth(width)
    return math.min(math.floor(width*0.4),math.max(54,getTextManager():MeasureStringX(UIFont.Small,label("Route"))+8))
end

local List=ISPanelJoypad:derive("KnoxAtlasVirtualList")
function List:new(x,y,w,h,workspace,kind)
    local o=ISPanelJoypad.new(self,x,y,w,h)
    o.workspace=workspace; o.kind=kind; o.rows={}; o.top=1; o.cursor=1; o.rowHeight=math.max(54,getTextManager():getFontHeight(UIFont.Small)*2+12)
    o:setWantKeyEvents(true); o:setWantMouseEvents(true)
    o.autoAddJoypadButton=true
    paint(o); return o
end
function List:setRows(rows)
    local selected=self.kind=="route" and self.rows[self.cursor] and self.rows[self.cursor].id
    self.rows=rows or {};
    if selected then for index,row in ipairs(self.rows) do if row.id==selected then self.cursor=index; break end end end
    self.cursor=math.max(1,math.min(self.cursor,#self.rows))
    self.top=math.max(1,math.min(self.top,math.max(1,#self.rows-math.floor(self.height/self.rowHeight)+1)))
end
function List:prerender()
    ISPanelJoypad.prerender(self)
    local keyboardFocused=self.joypadFocused and self.workspace.keyboardControl==self and not self.workspace.sheet
    local reorderStop
    if keyboardFocused and self.kind=="route" then
        local row=self.rows[self.cursor]; local plan=self.workspace:editPlan()
        local stop=plan and row and row.stopIndex and plan.stops[row.stopIndex]
        reorderStop=stop and stop.id==row.id and not stop.locked and #plan.stops>1
    end
    local last=math.min(#self.rows,self.top+math.ceil(self.height/self.rowHeight)-1)
    self:setStencilRect(1,1,self.width-2,self.height-2)
    for i=self.top,last do
        local row=self.rows[i]; local y=(i-self.top)*self.rowHeight
        if i==self.cursor then self:drawRect(1,y,self.width-2,self.rowHeight,0.8,0.15,0.23,0.28) end
        self:drawRect(6,y+self.rowHeight-1,self.width-12,1,0.6,C.line[1],C.line[2],C.line[3])
        local prefix=""
        if self.kind=="results" or self.kind=="memory" or self.kind=="facet" then
            self:drawRectBorder(8,y+12,14,14,1,C.muted[1],C.muted[2],C.muted[3])
            if self.kind=="facet" and row.checked or self.kind~="facet" and self.workspace.app:selectionContains(row.id) then self:drawText("x",10,y+8,C.accent[1],C.accent[2],C.accent[3],1,UIFont.Small) end
        elseif row.kind=="leg" then prefix="~ "
        elseif row.stopIndex then prefix=tostring(row.stopIndex)..". " end
        local x=(self.kind=="results" or self.kind=="memory" or self.kind=="facet") and 30 or 10
        local actionWidth=(self.kind=="results" or self.kind=="memory") and routeActionWidth(self.width)+8 or 10
        self:drawText(fitText(prefix..clean(row.name or row.label or row.id),self.width-x-actionWidth),x,y+6,C.text[1],C.text[2],C.text[3],1,UIFont.Small)
        local subtitle=row.subtitle or label(row.kind or "")
        local evidence=Candidates.evidence(row.evidence)
        if not row.subtitle and evidence and evidence[1] then subtitle=subtitle.." | "..label(evidence[1].evidence or "") end
        if row.detailsPending then subtitle=label("Locations not prepared").." | "..subtitle end
        if i==self.cursor and reorderStop then subtitle=label("Ctrl+Up/Down to reorder").." | "..subtitle end
        self:drawText(fitText(subtitle,self.width-x-actionWidth),x,y+getTextManager():getFontHeight(UIFont.Small)+10,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
        if self.kind=="results" or self.kind=="memory" then self:drawText(fitText(label("Route"),actionWidth-16),self.width-actionWidth+4,y+12,C.accent[1],C.accent[2],C.accent[3],1,UIFont.Small) end
        if self.dragTarget==i then self:drawRect(1,y,self.width-2,3,1,C.warning[1],C.warning[2],C.warning[3]) end
    end
    if #self.rows==0 then
        self:drawText(label(self.emptyText or "No results. Change the search or check source coverage."),10,14,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
    end
    self:clearStencilRect()
    if #self.rows>0 then
        self:drawTextRight(tostring(self.top).." / "..tostring(#self.rows),self.width-8,self.height-18,C.muted[1],C.muted[2],C.muted[3],0.8,UIFont.Small)
    end
    if keyboardFocused then
        self:drawRectBorder(0,0,self.width,self.height,1,C.accent[1],C.accent[2],C.accent[3])
        self:drawRectBorder(1,1,self.width-2,self.height-2,1,C.accent[1],C.accent[2],C.accent[3])
    end
end
function List:onMouseWheel(delta)
    self.top=math.max(1,math.min(math.max(1,#self.rows-math.floor(self.height/self.rowHeight)+1),self.top+delta*3)); return true
end
function List:rowAt(y) return self.top+math.floor(y/self.rowHeight) end
function List:activate(row,navigate,checkbox)
    if not row then return end
    local w=self.workspace
    if self.kind=="results" or self.kind=="memory" then
        if w.app:view().results and w.app:view().results.pagePending then w.status=label("Loading results page. Wait before choosing a result."); return end
        if checkbox then w:send({type="select",ids={row.id},selected=not w.app:selectionContains(row.id)})
        elseif navigate then w:createRoute({row.id})
        else w:send({type="inspect",id=row.id,matchedBy=row.matchedBy,evidence=Candidates.evidence(row.evidence)}) end
    elseif self.kind=="route" then
        if row.kind=="departure" then
            if row.selected then w:changeDeparture(row.previewId) else w:departureChoice(row.previewId) end
        elseif row.kind=="return" then
            local p=row.returnStop.target or {}
            w:form("Return to origin",{},{{label="Close",run=function() end}},label("This is a derived return leg. It is not an additional editable destination.").."\n"..clean(p.x)..", "..clean(p.y).." | "..label("Floor").." "..clean(p.z).."\n"..label("Distance").." "..distance(w.app:view(),row.returnLeg and row.returnLeg.distanceTiles))
        elseif row.kind=="road" then w:editRoad(row.road,row.leg)
        elseif row.kind=="leg" then w:editLeg(row)
        else w:editStop(row.stop,row.stopIndex) end
    elseif self.onActivate then self.onActivate(row) end
end
function List:onMouseDown(x,y)
    self.cursor=self:rowAt(y)
    if not self.rows[self.cursor] then return true end
    if self.kind=="route" and self.rows[self.cursor].stopIndex then self.dragIndex=self.cursor; self.dragY=y; self.draggingRow=false end
    self.downX=x; return true
end
function List:onMouseMove(dx,dy)
    if self.dragIndex and math.abs(self:getMouseY()-self.dragY)>6 then
        self.draggingRow=true; self.dragTarget=math.max(1,math.min(#self.rows,self:rowAt(self:getMouseY())))
    end
    return true
end
function List:onMouseUp(x,y)
    if self.draggingRow and self.dragTarget then
        local from,to=self.rows[self.dragIndex],self.rows[self.dragTarget]
        if from and to and from.stopIndex and (to.stopIndex or to.insertIndex) then
            self.workspace:moveStop(from.id,to.stopIndex or to.insertIndex)
        end
    else self:activate(self.rows[self:rowAt(y)],x>self.width-routeActionWidth(self.width)-8,x<28) end
    self.dragIndex=nil; self.dragTarget=nil; self.draggingRow=false; return true
end
function List:onMouseUpOutside() self.dragIndex=nil; self.dragTarget=nil; self.draggingRow=false end
function List:moveCursor(delta)
    self.cursor=math.max(1,math.min(#self.rows,self.cursor+delta))
    local count=math.max(1,math.floor(self.height/self.rowHeight))
    if self.cursor<self.top then self.top=self.cursor end
    if self.cursor>=self.top+count then self.top=self.cursor-count+1 end
end
function List:onJoypadDirUp() self:moveCursor(-1) end
function List:onJoypadDirDown() self:moveCursor(1) end
function List:onJoypadDown(key,joypadData)
    if key==Joypad.AButton then self:activate(self.rows[self.cursor],false,false)
    elseif key==Joypad.XButton then
        if self.kind=="route" then self.reorder=not self.reorder; self.workspace.status=label(self.reorder and "Reorder mode. Use left and right. Press X to finish." or "Reorder complete.")
        else self:activate(self.rows[self.cursor],false,true) end
    elseif key==Joypad.YButton then self:activate(self.rows[self.cursor],true,false)
    elseif key==Joypad.LBumper and self.kind=="results" then self.workspace:changePage(-1)
    elseif key==Joypad.RBumper and self.kind=="results" then self.workspace:changePage(1)
    elseif key==Joypad.BButton then setJoypadFocus(joypadData.player,self.joypadParent or self.workspace) end
end
function List:onJoypadDownInParent(key,data)
    if key==Joypad.AButton then setJoypadFocus(data.player,self); return true end
    return false
end
function List:reorderBy(delta)
    local row=self.rows[self.cursor]
    if not row or not row.stopIndex then return end
    local view=self.workspace.app:view(); local plan=self.workspace:editPlan(view)
    for index,stop in ipairs(plan and plan.stops or {}) do
        if stop.id==row.id then self.workspace:moveStop(row.id,math.max(1,math.min(#plan.stops,index+delta))); return end
    end
end
function List:onJoypadDirLeft() if self.reorder then self:reorderBy(-1) end end
function List:onJoypadDirRight() if self.reorder then self:reorderBy(1) end end
function List:onKeyRelease(key)
    if key==Keyboard.KEY_UP then if isCtrlKeyDown() and self.kind=="route" then self:reorderBy(-1) else self:moveCursor(-1) end; return true end
    if key==Keyboard.KEY_DOWN then if isCtrlKeyDown() and self.kind=="route" then self:reorderBy(1) else self:moveCursor(1) end; return true end
    if key==Keyboard.KEY_SPACE then self:activate(self.rows[self.cursor],false,true); return true end
    if key==Keyboard.KEY_RETURN then self:activate(self.rows[self.cursor],false,false); return true end
end

Body=ISPanelJoypad:derive("KnoxAtlasFormBody")
function Body:prerender() ISPanelJoypad.prerender(self); self:setStencilRect(1,1,self.width-2,self.height-2) end
function Body:render() self:clearStencilRect() end
function Body:onMouseWheel(delta) self:setYScroll(math.min(0,math.max(self.height-self:getScrollHeight(),self:getYScroll()-delta*36))); return true end

local Workspace=ISPanelJoypad:derive("KnoxAtlasWorkspace")
function Workspace:new(map,app)
    local o=ISPanelJoypad.new(self,0,0,map.width,map.height)
    o.map=map; o.app=app; o.background=false; o:setWantMouseEvents(false); o.active=true; o.status=""; o.lastRevision=-1
    return o
end
function Workspace:editPlan(view)
    view=view or self.app:view()
    local preview=view.preview
    if preview and preview.kind=="edit" and preview.status~="stale" and preview.plan and preview.inputRevision==(view.plan and view.plan.revision)
        and (not preview.inputPlanId or preview.inputPlanId==(view.plan and view.plan.id)) then
        return preview.plan,preview.id
    end
    return view.plan
end

function Workspace:targetPlan(context)
    local view=self.app:view()
    if context then
        local preview=view.preview
        if not preview or preview.id~=context.previewId then self.status=label("This route preview changed. Reopen the review."); return nil end
        return preview.plan,preview.calculation
    end
    return view.plan,view.plan and view.plan.calculation
end

function Workspace:previewChange(edit,scope,context)
    local accepted=self:send({type="previewEdit",edit=edit,scope=scope,previewId=context and context.previewId})
    if accepted and context then self:previewActions(); return false end
    return accepted
end

function Workspace:resolveCoordinate(context,payload)
    local action={type="resolvePreviewCoordinate",previewId=context.previewId,issueIndex=context.resolveIndex}
    for key,value in pairs(payload) do action[key]=value end
    if self:send(action) then self:previewActions() end
    return false
end

function Workspace:moveStop(stopId,index,context)
    if context then return self:previewChange({type="moveStop",stopId=stopId,index=index},nil,context) end
    local _,previewId=self:editPlan()
    return self:send({type="previewEdit",previewId=previewId,edit={type="moveStop",stopId=stopId,index=index}})
end

function Workspace:send(action)
    local queryAction=action.type=="query" or action.type=="setQueryAst"
    local inputRevision=queryAction and (self.app:view().revision or 0)
    local ok,err=self.app:dispatch(action)
    if ok==false then self.status=clean(err or "Action could not be applied."); return false,self.status end
    if action.type=="export" then self.exportText=nil end
    if queryAction then
        local text=action.type=="query" and (action.text or "") or Query.format(action.ast)
        if self.search and self.search:getText()~=text then self.search:setText(text) end
        self.lastObservedText=text; self.pendingText=nil; self.searchChanged=false
        self.querySubmission={text=text,revision=inputRevision}; self.status=label("Searching...")
    end
    if action.type=="import" and action.apply and action.kind=="plan" and self.app:view().preview then self:previewActions() end
    if action.type=="export" or action.type=="import" or action.type=="compareSelection" then
        self:updateDialogs(self.app:view(),action.type=="compareSelection" and "comparison" or action.type)
    end
    self.lastRevision=-1; return true
end
function Workspace:closeSheet()
    if self.selectionPreparation and self.selectionPreparation.sheet==self.sheet then self.selectionPreparation=nil end
    if self.savedQueryReviewSheet==self.sheet then self.savedQueryReviewSheet=nil end
    if not self.keepRoadEdit then self.roadEdit=nil end
    if self.keyboardControl and self.keyboardControl.unfocus then self.keyboardControl:unfocus() end
    self.keyboardControl=nil; self.tabIndex=0
    if self.sheet then
        local player=playerNumber and playerNumber(self.app) or 0
        local joypad=JoypadState and JoypadState.players[player+1]
        local restore=ownsJoypadFocus(self.sheet,joypad)
        for _,item in pairs(self.sheet.controls or {}) do if item.control.unfocus then item.control:unfocus() end end
        if self.sheet.search then self.sheet.search:unfocus() end
        self.sheet:setVisible(false); self:removeChild(self.sheet); self.sheet=nil
        self:autoGenerateJoypadButtonsLists()
        if restore then setJoypadFocus(player,self.active and self or self.map) end
    end
end
function Workspace:setActive(active)
    self.active=active; self:setVisible(active)
    local state=attached[self.map]
    if state then
        if active then presentation(state,self.app:view()) else restorePresentation(state) end
    end
    if active then self:layout() else self:releaseFocus() end
    updateSearchVisibility(self.app)
end

function Workspace:opened()
    local view=self.app:view()
    local player=getSpecificPlayer(playerNumber(self.app))
    if values(view)["navigation.drivingFirst"] and player and player.getVehicle and player:getVehicle() and mode(view)~="Navigate" then
        self:send({type="setMode",mode="Navigate"})
    end
    local number=playerNumber(self.app)
    if values(view)["controls.controller"]=="atlas" and JoypadState and JoypadState.players[number+1] then self:focus(number) end
end
function Workspace:focus(player)
    if self.map.getJoypadFocus then
        self.map.prevFocus=getJoypadFocus(player)
        self.map.getJoypadFocus=false
    end
    setJoypadFocus(player,self)
end
function Workspace:releaseFocus()
    self.search:unfocus(); self:closeSheet()
    local player=playerNumber and playerNumber(self.app) or 0
    local data=JoypadState and JoypadState.players[player+1]
    if ownsJoypadFocus(self,data) then setJoypadFocus(player,self.map) end
end
function Workspace:keyboard(key)
    if key==Keyboard.KEY_TAB then
        local root=self.sheet or self
        local controls={}
        for _,control in ipairs(root.allJoypadButtons or {}) do
            if control:isReallyVisible() and not control.disabled and control.enable~=false then controls[#controls+1]=control end
        end
        if #controls==0 then return true end
        local current=0
        for i,control in ipairs(controls) do if control==self.keyboardControl then current=i; break end end
        if current==0 and isShiftKeyDown() then current=1 end
        self.tabIndex=current+(isShiftKeyDown() and -1 or 1)
        if self.tabIndex<1 then self.tabIndex=#controls
        elseif self.tabIndex>#controls then self.tabIndex=1 end
        if self.keyboardControl then
            if self.keyboardControl.unfocus then self.keyboardControl:unfocus() end
            if self.keyboardControl.setJoypadFocused then self.keyboardControl:setJoypadFocused(false) end
        end
        self.keyboardControl=controls[self.tabIndex]
        revealControl(self.keyboardControl,root.body)
        if self.keyboardControl.focus then self.keyboardControl:focus()
        elseif self.keyboardControl.setJoypadFocused then self.keyboardControl:setJoypadFocused(true) end
        return true
    end
    local c=self.keyboardControl
    if c and not c:isReallyVisible() then self.keyboardControl=nil; return false end
    if key==Keyboard.KEY_RETURN and c and c.forceClick then c:forceClick(); return true end
    if c and c.activate and c.rows then return c:onKeyRelease(key) or false end
    if c and c.options and (key==Keyboard.KEY_UP or key==Keyboard.KEY_DOWN) then
        c.selected=c.selected+(key==Keyboard.KEY_DOWN and 1 or -1)
        if c.selected<1 then c.selected=math.max(1,#c.options)
        elseif c.selected>#c.options then c.selected=1 end
        if c.onChange then c.onChange(c.target,c,(c.onChangeArgs or {})[1],(c.onChangeArgs or {})[2]) end
        return true
    end
    return false
end
function Workspace:form(title,fields,actions,description,desiredHeight)
    self:closeSheet()
    self.search:unfocus()
    local lineHeight=getTextManager():getFontHeight(UIFont.Small)+4
    local controlHeight=math.max(28,lineHeight+8)
    local headerHeight=math.max(44,controlHeight+16)
    local footerHeight=controlHeight+14
    desiredHeight=desiredHeight or math.max(220,headerHeight+footerHeight+64+#fields*(lineHeight+controlHeight+10))
    local x,y,width,height=sheetBounds(self,desiredHeight)
    local sheet=ISPanelJoypad:new(x,y,width,height)
    sheet:initialise(); paint(sheet); self:addChild(sheet); self.sheet=sheet
    local closeWidth=math.min(width/3,math.max(60,getTextManager():MeasureStringX(UIFont.Small,label("Close"))+20))
    local titleLabel=textLabel(sheet,fitText(label(title),width-closeWidth-40),14,10,width-closeWidth-40)
    local closeButton=button(sheet,"Close",width-closeWidth-12,8,closeWidth,function() self:closeSheet() end)
    local errorLineHeight=getTextManager():getFontHeight(UIFont.Small)
    local errorHeight=errorLineHeight*2+8
    sheet.errorLines={}
    sheet.render=function(panel)
        ISPanelJoypad.render(panel)
        for i,line in ipairs(panel.errorLines) do
            panel:drawText(line,14,panel.height-footerHeight-8-errorHeight+(i-1)*errorLineHeight,C.warning[1],C.warning[2],C.warning[3],1,UIFont.Small)
        end
    end
    local body=Body:new(10,headerHeight,width-20,math.max(lineHeight,height-headerHeight-footerHeight-14-errorHeight)); body:initialise(); paint(body)
    body.atlasSheet=sheet
    body:addScrollBars(false); body:setScrollChildren(true); sheet:addChild(body)
    local y=8; local controls={}
    if description and description~="" then
        for _,line in ipairs(lines(description,width-58)) do textLabel(body,line,10,y); y=y+lineHeight end
        y=y+8
    end
    for _,field in ipairs(fields) do
        for _,line in ipairs(lines(label(field.label or field.key),width-60)) do textLabel(body,line,10,y,width-55); y=y+lineHeight end
        y=y+3
        local control
        if field.options then
            control=ISComboBox:new(10,y,width-60,controlHeight,body,nil); control:initialise()
            for i,option in ipairs(field.options) do
                control:addOption(label(type(option)=="table" and option.label or option))
                if optionValue(option)==field.value then control.selected=i end
            end
            body:addChild(control); body:insertNewLineOfButtons(control)
        else control=entry(self,body,field.value,10,y,width-60) end
        local fieldHeight=controlHeight
        if field.multiline and control.setMultipleLine then
            fieldHeight=180; control:setMultipleLine(true); control:setMaxLines(1024); control:setHeight(fieldHeight)
        end
        if field.description then control.tooltip=label(field.description) end
        if field.readOnly then
            if control.setEditable then control:setEditable(false) else control.disabled=true end
            if control.setClearButton then control:setClearButton(false) end
        end
        controls[field.key]={control=control,field=field}; y=y+fieldHeight+10
    end
    body:setScrollHeight(y+12)
    sheet.controls=controls; sheet.body=body
    local function read()
        local out={}
        for key,item in pairs(controls) do
            local f,c=item.field,item.control
            if f.options then out[key]=optionValue(f.options[c.selected])
            elseif f.type=="number" then out[key]=tonumber(c:getText())
            else out[key]=c:getText() end
        end
        return out
    end
    local count=#actions; local bw=(width-24-(count-1)*6)/math.max(1,count)
    sheet.actionButtons={}
    for i,action in ipairs(actions) do
        sheet.actionButtons[i]=button(sheet,action.label,12+(i-1)*(bw+6),height-footerHeight,bw,function()
            sheet.errorLines={}
            local previousStatus=self.status
            self.status=""
            local result,reason=action.run(read())
            local actionStatus=self.status
            if self.status=="" then self.status=previousStatus end
            if self.sheet~=sheet then return end
            if result~=false then self:closeSheet()
            elseif reason or actionStatus~="" then
                sheet.errorLines=lines(reason or actionStatus,width-28)
                if #sheet.errorLines>2 then
                    sheet.errorLines={sheet.errorLines[1],fitText(table.concat(sheet.errorLines," ",2),width-28)}
                end
            end
        end)
    end
    sheet.onJoypadDown=function(_,key,data) if key==Joypad.BButton then self:closeSheet(); if self.active then setJoypadFocus(data.player,self) end else ISPanelJoypad.onJoypadDown(sheet,key,data) end end
    sheet:autoGenerateJoypadButtonsLists()
    sheet.ensureVisible=function(panel)
        if not panel.joyfocus then return end
        local children=panel:getVisibleChildren(panel.joypadIndexY)
        local control=children[panel.joypadIndex]
        if control then revealControl(control,panel.body) end
    end
    sheet.refit=function(panel)
        local x,y,width,height=sheetBounds(self,desiredHeight)
        if panel.x==x and panel.y==y and panel.width==width and panel.height==height then return end
        local widthChange=width-panel.width
        panel:setX(x); panel:setY(y); panel:setWidth(width); panel:setHeight(height)
        local closeWidth=math.min(width/3,math.max(60,getTextManager():MeasureStringX(UIFont.Small,label("Close"))+20))
        titleLabel:setWidth(width-closeWidth-40); titleLabel:setName(fitText(label(title),titleLabel.width))
        closeButton:setX(width-closeWidth-12); closeButton:setWidth(closeWidth)
        body:setWidth(width-20); body:setHeight(math.max(lineHeight,height-headerHeight-footerHeight-14-errorHeight))
        if widthChange~=0 then
            for _,child in pairs(body:getChildren()) do
                if child~=body.vscroll and child~=body.hscroll then child:setWidth(child.width+widthChange) end
            end
        end
        body:setYScroll(math.min(0,math.max(body.height-body:getScrollHeight(),body:getYScroll())))
        local bw=(width-24-(count-1)*6)/math.max(1,count)
        for i,control in ipairs(panel.actionButtons) do
            control:setX(12+(i-1)*(bw+6)); control:setY(height-footerHeight); control:setWidth(bw)
        end
    end
    sheet.ready=true
    local player=playerNumber and playerNumber(self.app) or self.app.playerNum or 0
    local joypad=JoypadState and JoypadState.players[player+1]
    if ownsJoypadFocus(self,joypad) then setJoypadFocus(player,sheet) end
    return sheet
end
function Workspace:confirm(title,description,action)
    self:form(title,{},{{label="Confirm",run=action},{label="Cancel",run=function() end}},description)
end
function Workspace:prompt(title,key,value,action)
    self:form(title,{{key=key,label=title,value=value}},{{label="Save",run=function(v) return action(v[key]) end},{label="Cancel",run=function() end}})
end
function Workspace:createChildren()
    self.header=ISPanelJoypad:new(220,10,math.max(600,self.width-450),112)
    self.header:initialise(); paint(self.header); self:addChild(self.header)
    self.header.render=function(panel)
        ISPanelJoypad.render(panel)
        local lineHeight=getTextManager():getFontHeight(UIFont.Small)+4
        for i,line in ipairs(self.diagnosticLines or {}) do
            panel:drawText(line,12,panel.height-self.diagnosticsHeight-4+(i-1)*lineHeight,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
        end
    end
    textLabel(self.header,"KnoxAtlas",12,4)
    local modes={"Explore","Plan","Navigate","Memory"}
    self.headerButtons={}
    for i,name in ipairs(modes) do self.headerButtons[#self.headerButtons+1]=button(self.header,name,110+(i-1)*84,4,80,function()
        self:send({type="setMode",mode=name})
        if self.header.joyfocus then setJoypadFocus(self.header.joyfocus.player,name=="Plan" and self.routeList or name=="Navigate" and self.guidance or self.list) end
    end) end
    self.header.onJoypadDown=function(panel,key,data) if key==Joypad.BButton then setJoypadFocus(data.player,self.map) else ISPanelJoypad.onJoypadDown(panel,key,data) end end
    self.headerButtons[#self.headerButtons+1]=button(self.header,"Sources",448,4,78,function() self:showSources() end)
    self.headerButtons[#self.headerButtons+1]=button(self.header,"Settings",530,4,78,function() self:showSettings() end)
    self.headerButtons[#self.headerButtons+1]=button(self.header,"Results",612,4,90,function() self.resultsCollapsed=not self.resultsCollapsed; self.lastRevision=-1 end)
    self.search=entry(self,self.header,"",12,43,self.header.width-190)
    self.search:setPlaceholderText(label("Search names, IDs, places, or an expression"))
    self.lastObservedText=self.search:getText()
    self.search.onTextChange=function()
        local text=self.search:getText()
        if text~=self.lastObservedText then
            self.searchChanged=true; self.pendingText=text; self.pendingAt=getTimestampMs(); self.querySubmission=nil
        end
    end
    self.search.onCommandEntered=function() self:runSearch() end
    self.filterButton=button(self.header,"Filters",self.header.width-82,43,70,function() self:showFilters() end)
    self.suggestButton=button(self.header,"Suggestions",self.header.width-174,43,86,function() self:showSuggestions() end)
    self.scopeChip=button(self.header,"Same entity",12,79,140,function() self:showFilters() end)
    self.facetButtons={self.scopeChip}
    local facetLabels={kind="Entity type",evidence="Evidence",source="Source",floor="Floor",region="Region"}
    for i,field in ipairs({"kind","evidence","source","floor","region"}) do
        self.facetButtons[#self.facetButtons+1]=button(self.header,facetLabels[field],158+(i-1)*114,79,108,function() self:facetPicker(field) end)
    end
    self.left=ISPanelJoypad:new(12,130,300,math.max(200,self.height-265)); self.left:initialise(); paint(self.left); self:addChild(self.left)
    self.resultCount=textLabel(self.left,"Catalog loading",12,8)
    self.list=List:new(6,38,self.left.width-12,self.left.height-120,self,"results"); self.list:initialise(); self.left:addChild(self.list)
    self.pagePrev=button(self.left,"Previous",8,self.left.height-72,133,function() self:changePage(-1) end)
    self.pageNext=button(self.left,"Next",145,self.left.height-72,147,function() self:changePage(1) end)
    self.pageSelect=button(self.left,"Select this page",8,self.left.height-37,133,function() self:selectResultPage() end)
    self.allSelect=button(self.left,"Select all matching",145,self.left.height-37,147,function() self:send({type="selectAll"}) end)
    self.right=ISPanelJoypad:new(self.width-342,130,330,math.max(200,self.height-265)); self.right:initialise(); paint(self.right); self:addChild(self.right)
    self.rightLines={label("Choose a result to inspect its evidence.")}
    self.right.prerender=function(panel)
        ISPanelJoypad.prerender(panel)
        panel:setStencilRect(8,8,panel.width-16,panel.height-60)
        local lineHeight=getTextManager():getFontHeight(UIFont.Small)+4
        for i,line in ipairs(self.rightLines) do
            if i*lineHeight>panel.height-60 then break end
            panel:drawText(line,12,8+(i-1)*lineHeight,C.text[1],C.text[2],C.text[3],1,UIFont.Small)
        end
        panel:clearStencilRect()
    end
    self.inspectButton=button(self.right,"Actions",10,self.right.height-40,110,function() self:inspectorActions() end)
    self.routeList=List:new(8,75,self.right.width-16,self.right.height-170,self,"route"); self.routeList:initialise(); self.right:addChild(self.routeList); self.routeList:setVisible(false)
    self.routeTools={
        button(self.right,"Save",8,36,70,function() self:savePlan(false) end),
        button(self.right,"Save as",82,36,80,function() self:savePlan(true) end),
        button(self.right,"Load",166,36,66,function() self:showLibrary() end),
        button(self.right,"Start",236,36,85,function() self:startTrip() end),
        button(self.right,"Optimize",8,self.right.height-82,98,function() self:send({type="optimize"}) end),
        button(self.right,"Undo",110,self.right.height-82,66,function() self:send({type="undo"}) end),
        button(self.right,"Redo",180,self.right.height-82,66,function() self:send({type="redo"}) end),
        button(self.right,"More",250,self.right.height-82,70,function() self:planActions() end)
    }
    self.tray=ISPanelJoypad:new(12,self.height-124,math.min(720,self.width-340),68); self.tray:initialise(); paint(self.tray); self:addChild(self.tray)
    self.selectionLabel=textLabel(self.tray,"0 selected",10,4)
    self.selectionMore=button(self.tray,"More",608,2,78,function() self:selectionActions() end)
    self.selectionButtons={}
    for i,spec in ipairs({{"Show on map","showSelection"},{"Save collection","saveCollection"},{"Add to route","addToPlan"},{"Create route","createPlan"}}) do
        self.selectionButtons[#self.selectionButtons+1]=button(self.tray,spec[1],10+(i-1)*170,31,164,function()
            if spec[2]=="saveCollection" then
                local token=(self.app:view().selection or {}).token
                self:prompt("Collection name","name","",function(name) return self:send({type="saveCollection",name=name,selectionToken=token}) end)
            elseif spec[2]=="createPlan" then self:createRoute()
            elseif spec[2]=="addToPlan" or spec[2]=="showSelection" then self:prepareLocations(spec[2])
            else self:send({type=spec[2]}) end
        end)
    end
    self.guidance=ISPanelJoypad:new((self.width-420)/2,self.height-250,420,112); self.guidance:initialise(); paint(self.guidance); self:addChild(self.guidance)
    self.guidance.prerender=function(panel) self:drawGuidance(panel) end
    self.guidanceButtons={
        button(self.guidance,"Recenter",10,76,98,function() self:send({type="recenter"}); self:recenter() end),
        button(self.guidance,"Pause",114,76,84,function() self:send({type="pauseTrip"}) end),
        button(self.guidance,"Mute",204,76,84,function() local v=values(self.app:view()); self:send({type="setSetting",key="navigation.sound",value=not v["navigation.sound"],scope="session"}) end),
        button(self.guidance,"View",294,76,110,function() self:showNavigation() end)
    }
    self.muteButton=self.guidanceButtons[3]
    self:sync()
end

function Workspace:browser(title,rows,onActivate,description,back)
    local sheet=self:form(title,{},{{label=back and "Back to preview" or "Close",run=back or function() end}},nil,600)
    local y=8
    if description and description~="" then
        local height=getTextManager():getFontHeight(UIFont.Small)+4
        for _,line in ipairs(lines(description,sheet.body.width-42)) do textLabel(sheet.body,line,10,y,sheet.body.width-42); y=y+height end
        y=y+8
    end
    local search=entry(self,sheet.body,"",10,y,sheet.body.width-40)
    sheet.search=search
    search:setPlaceholderText(label("Search this list"))
    y=y+search.height+10
    local list=List:new(8,y,sheet.body.width-36,math.max(54,sheet.body.height-y-10),self,"browser")
    list:initialise(); sheet.body:addChild(list); list.onActivate=onActivate; list:setRows(rows)
    list.joypadParent=sheet; sheet:autoGenerateJoypadButtonsLists()
    sheet.body:setScrollHeight(math.max(sheet.body.height,y+list.height+10))
    search.onTextChange=function()
        local query=lower(search:getText()); local filtered={}
        for _,row in ipairs(rows) do if (lower(row.name or row.label or row.id).." "..lower(row.subtitle).." "..lower(row.searchText)):find(query,1,true) then filtered[#filtered+1]=row end end
        list:setRows(filtered)
    end
    return sheet,list,search
end

function Workspace:runSearch()
    local text=self.search:getText()
    self.pendingText=nil; self.searchChanged=false; self.lastObservedText=text
    local view=self.app:view(); local kind=values(view)["search.scope"] or "entity"
    self:send({type="query",text=text,scope=view.effectiveQueryScope or {kind=kind}})
end

local function queryScopeFields(scope,view)
    scope=scope or {kind=values(view)["search.scope"] or "entity"}
    local area=scope.area or {}; local center=area.center or view.map and view.map.position or {}
    local mapId=view.diagnostics and view.diagnostics.scope and view.diagnostics.scope.maps
    return {{key="scope",label="Match within",value=scope.kind,options={"entity","container","room","building",{label="Area group coverage",value="area"},"route"}},
        {key="scopeFloor",label="Floor when Nearby is off, blank for all floors",value=scope.floor,type="number"},
        {key="areaFilter",label="Limit results to nearby area",value=scope.area~=nil,options={{label="No",value=false},{label="Yes",value=true}}},
        {key="areaOrigin",label="Nearby center",value=area.center and "fixed" or "current",options={{label="Current player position",value="current"},{label="Coordinates below",value="fixed"}}},
        {key="areaX",label="Nearby center X",value=center.x,type="number"},{key="areaY",label="Nearby center Y",value=center.y,type="number"},
        {key="areaZ",label="Nearby center floor",value=center.z or 0,type="number"},{key="areaMap",label="Nearby map identity",value=center.mapId or mapId or ""},
        {key="areaRadius",label="Nearby radius in tiles",value=area.radius or 100,type="number"}}
end

function Workspace:queryScope(v,previous)
    local scope={kind=v.scope,floor=v.scopeFloor}
    if v.scope=="area" or v.areaFilter then
        if not v.areaRadius or v.areaRadius<0 then self.status=label("Enter a nonnegative nearby radius."); return nil end
        local old=previous and previous.area or {}
        scope.floor=nil;scope.area={radius=v.areaRadius,id=old.id,name=old.name}
        if v.areaOrigin=="fixed" then
            if not v.areaX or not v.areaY or not v.areaZ or clean(v.areaMap)=="" then self.status=label("Enter the nearby center, floor, and active map identity."); return nil end
            scope.area.center={x=v.areaX,y=v.areaY,z=v.areaZ,mapId=v.areaMap}
        end
    end
    return scope
end

function Workspace:showSuggestions()
    local results=self.app:view().results or {}; local rows={}; local seen={}
    for _,suggestion in ipairs(results.suggestions or {}) do
        local text=type(suggestion)=="table" and (suggestion.text or suggestion.name or suggestion.value) or suggestion
        if text and not seen[text] then rows[#rows+1]={id=text,name=text,subtitle=type(suggestion)=="table" and suggestion.kind or "",text=text}; seen[text]=true end
        if #rows>=30 then break end
    end
    if #rows==0 then
        for i=1,math.min(30,#(results.rows or {})) do
            local row=results.rows[i]
            if row.name and not seen[row.name] then rows[#rows+1]={id=row.id,name=row.name,subtitle=row.kind,text=row.name}; seen[row.name]=true end
        end
    end
    self:browser("Search suggestions",rows,function(row) self:closeSheet(); self.search:setText(row.text); self.search:focus(); self.pendingText=row.text; self.pendingAt=getTimestampMs() end)
end

function Workspace:facetPicker(field)
    local facet=self.app:view().results and self.app:view().results.facets and self.app:view().results.facets[field] or {}
    local rows={}
    for value,count in pairs(facet.values or {}) do rows[#rows+1]={id=clean(value),name=clean(value),subtitle=clean(count).." "..label("matching records")..(facet.partial and " | "..label("Partial coverage") or ""),value=value,checked=false} end
    table.sort(rows,function(a,b) return lower(a.name)<lower(b.name) end)
    local description
    if facet.partialReason=="joined_locations_not_prepared" then
        description=label("Locations not prepared").." | "..clean(facet.unpreparedCount or 0).." "..label("results with unprepared locations").."\n"..label("Values include direct locations only.")
    end
    local sheet,list=self:browser(label(field),rows,function(row) row.checked=not row.checked end,description)
    if description and #rows==0 then list.emptyText="Locations not prepared" end
    list.kind="facet"; list:setHeight(list.height-38)
    button(sheet.body,"Apply selected values",10,sheet.body.height-36,200,function()
        local selected={}; for _,row in ipairs(rows) do if row.checked then selected[#selected+1]={type=type(row.value)=="number" and "number" or "string",value=row.value} end end
        if #selected==0 then self.status=label("Select at least one filter value."); return end
        local predicate={type="predicate",field=field,op="in",values=selected}
        local ast,err=combineFilter(self.search:getText(),predicate,filterJoin(self.app:view()))
        if not ast then self.status=clean(err); return end
        if self:send({type="setQueryAst",ast=ast}) then self.search:setText(Query.format(ast)); self.pendingText=nil; self:closeSheet() end
    end)
end

function Workspace:showFilters()
    local view=self.app:view(); local facets=view.results and view.results.facets or {}
    local operators={"IN","NOT IN","=","!=","<=",">=","IS UNKNOWN"}
    if values(view)["search.regex"]~=false then table.insert(operators,#operators,"MATCHES") end
    local fields={{key="text",label="Expression",value=self.search:getText()},
        {key="join",label="Combine with current expression",value=filterJoin(view),options={"AND","OR","NOT"}},
        {key="field",label="Field",value="kind",options=queryFields(view)},
        {key="operator",label="Comparison",value="IN",options=operators},
        {key="value",label="Values or regular expression",value=""}}
    for _,field in ipairs(queryScopeFields(view.effectiveQueryScope,view)) do fields[#fields+1]=field end
    local description=label("Expressions preserve parentheses and unknown values. IN uses a comma-separated list. MATCHES uses /expression/flags. A definition is not a confirmed location.").."\n"..label("Nearby defaults to your current position, floor, and map with a 100-tile radius. Coordinate centers must belong to the active map. Saved searches retain the exact area.").."\n"..label("For nearby named results, choose entity and limit results to the nearby area. Area group coverage matches the area itself; use explicit ALL or ANY groups WITHIN area to match its members. Changing scope does not rewrite your expression.")
    self:form("Search and filters",fields,{
        {label="Run expression",run=function(v) local scope=self:queryScope(v,view.effectiveQueryScope); if not scope then return false end; return self:send({type="query",text=v.text,scope=scope}) end},
        {label="Add filter",run=function(v)
            local scope=self:queryScope(v,view.effectiveQueryScope); if not scope then return false end
            local clause=v.field.." "..v.operator
            if v.operator=="IN" or v.operator=="NOT IN" then clause=clause.." ("..v.value..")"
            elseif v.operator~="IS UNKNOWN" then clause=clause.." "..v.value end
            local text=v.text
            if v.join=="NOT" then clause="NOT ("..clause..")" end
            text=text=="" and clause or "("..text..") "..(v.join=="OR" and "OR" or "AND").." ("..clause..")"
            self.search:setText(text); return self:send({type="query",text=text,scope=scope})
        end},
        {label="Facet values",run=function() self:showFacets(facets); return false end},
        {label="Save query",run=function(v)
            local scope=self:queryScope(v,view.effectiveQueryScope); if not scope then return false end
            self:prompt("Saved search name","name","",function(name) return self:send({type="saveQuery",name=name,text=v.text,scope=scope}) end); return false
        end}
    },description)
end

function Workspace:showFacets(facets)
    local rows={{id="builder",name=label("Edit nested query groups"),subtitle=label("ANY, ALL, NOT, and same-location scope"),builder=true},
        {id="help",name=label("Query and regex help"),subtitle=label("Grammar, units, unknown values, and supported expressions"),help=true}}
    for field,options in pairs(facets) do
        if options.partialReason=="joined_locations_not_prepared" then
            rows[#rows+1]={id=field..":coverage",name=field.." | "..label("Locations not prepared"),
                subtitle=clean(options.unpreparedCount or 0).." "..label("results with unprepared locations").." | "..label("Values include direct locations only."),coverage=true}
        end
        for key,option in pairs(type(options)=="table" and (options.values or options) or {}) do
            local value=type(option)=="table" and (option.value or option.id or option.name) or key
            local count=type(option)=="table" and option.count or option
            rows[#rows+1]={id=field..":"..clean(value),name=field.." = "..clean(value),subtitle=clean(count).." "..label("matching records")..(options.partial and " | "..label("Partial coverage") or "")..((options.unknown or 0)>0 and " | "..clean(options.unknown).." "..label("unknown") or ""),field=field,value=value}
        end
    end
    table.sort(rows,function(a,b) return a.name<b.name end)
    self:browser("Indexed filter values",rows,function(row)
        if row.builder then self:showQueryBuilder(); return end
        if row.help then self:showQueryHelp(); return end
        if row.coverage then return end
        local predicate={type="predicate",field=row.field,op="in",values={{type=type(row.value)=="number" and "number" or "string",value=row.value}}}
        local ast,err=combineFilter(self.search:getText(),predicate,filterJoin(self.app:view()))
        if not ast then self.status=clean(err); return end
        if self:send({type="setQueryAst",ast=ast}) then self.search:setText(Query.format(ast)); self.pendingText=nil; self:closeSheet() end
    end)
end

function Workspace:showQueryHelp()
    local text=""
    for _,key in ipairs({"operators","groups","text","unknown","numbers","grouping","corridor","limits"}) do text=text..label(Query.grammar[key]).."\n\n" end
    for _,key in ipairs({"engine","encoding","caseFolding","flags","anchors","supported","unsupported"}) do text=text..label(Regex.semantics[key]).."\n\n" end
    self:form("Query and regex help",{},{{label="Close",run=function() end}},text,600)
end

function Workspace:showQueryBuilder(draft)
    if not draft then
        local err; draft,err=Query.parse(self.search:getText())
        if not draft then self.status=clean(err); return end
    end
    local normalized=normalizeQuery(draft) or {type="text",value=""}
    local formatted,err=Query.format(normalized)
    if not formatted then self.status=clean(err); return end
    draft=Query.parse(formatted)
    local rows={}
    local function visit(node,parent,key,depth)
        if #rows>=256 then return end
        rows[#rows+1]={id=tostring(#rows+1),name=string.rep("  ",depth)..clean(node.type)..(node.within and " "..node.within or ""),subtitle=Query.format(node),node=node,parent=parent,key=key}
        for i,child in ipairs(node.children or {}) do visit(child,node.children,i,depth+1) end
        if node.child then visit(node.child,node,"child",depth+1) end
    end
    visit(draft,nil,nil,0)
    local sheet,list=self:browser("Nested query builder",rows,function(row)
        local node=row.node; local literal=node.value or node.values and node.values[1] or {}
        local literalValues={}; local individualTypes=false
        for _,value in ipairs(node.values or {}) do
            if value.type~=literal.type or value.unit~=literal.unit or value.type=="string" and (value.value=="" or value.value:find("\n",1,true)) then individualTypes=true end
        end
        for _,value in ipairs(node.values or {}) do
            if individualTypes then
                local expression=Query.format({type="predicate",field="value",op="=",value=value})
                literalValues[#literalValues+1]=expression:sub(9)
            else literalValues[#literalValues+1]=tostring(value.value) end
        end
        local indexed={{label="Use entered field",value=""}}
        for _,field in ipairs(queryFields(self.app:view())) do indexed[#indexed+1]={label=field,value=field} end
        local operators={"=","!=","<","<=",">",">=","in","not_in","known","unknown"}
        if values(self.app:view())["search.regex"]~=false then operators[#operators+1]="matches" end
        self:form("Edit query group",{{key="expression",label="This group's expression",value=Query.format(node),multiline=true},
            {key="field",label="Field name",value=node.field or "kind"},
            {key="indexedField",label="Choose an indexed field",value="",options=indexed},
            {key="op",label="Comparison",value=node.op or "=",options=operators},
            {key="literalType",label="Value type",value=individualTypes and "typed" or literal.type or "string",options={"string","number","boolean",{label="Typed values with individual units",value="typed"}}},
            {key="value",label="Value, one per line for IN",value=node.values and table.concat(literalValues,"\n") or (literal.value==nil and "" or tostring(literal.value)),multiline=true},
            {key="unit",label="Numeric unit",value=literal.unit or "",options={"","tiles","m","km","game_hours","game_days","seconds","minutes","hours","l","ml","kg","g","percent"}},
            {key="flags",label="Regular expression flags",value=node.flags or ""},
            {key="mode",label="New group operator",value="and",options={{label="ALL, same entity",value="and"},{label="ANY",value="or"},{label="ALL within one location",value="all_location"}}},
            {key="within",label="Location group scope",value="building",options={"container","room","building","area","route"}}},
            {{label="Apply typed condition",run=function(v)
                local replacement,failure=typedPredicate(v); if not replacement then self.status=clean(failure); return false end
                if row.parent then row.parent[row.key]=replacement else draft=replacement end
                self:showQueryBuilder(draft); return false
            end},{label="Replace group",run=function(v)
                local replacement,err=Query.parse(v.expression); if not replacement then self.status=clean(err); return false end
                if row.parent then row.parent[row.key]=replacement else draft=replacement end
                self:showQueryBuilder(draft); return false
            end},{label="Negate",run=function()
                local replacement={type="not",child=row.node}; if row.parent then row.parent[row.key]=replacement else draft=replacement end
                self:showQueryBuilder(draft); return false
            end},{label="Add group",run=function(v)
                local child={type="text",value=""}; local replacement
                if v.mode=="all_location" then replacement={type="group",mode="all",within=v.within,children={row.node,child}}
                else replacement={type=v.mode,children={row.node,child}} end
                if row.parent then row.parent[row.key]=replacement else draft=replacement end
                self:showQueryBuilder(draft); return false
            end},{label="Remove",run=function()
                if type(row.key)=="number" then table.remove(row.parent,row.key)
                elseif row.parent then row.parent[row.key]=nil
                else draft=nil end
                draft=normalizeQuery(draft) or {type="text",value=""}
                self:showQueryBuilder(draft); return false
            end},{label="Back to draft",run=function() self:showQueryBuilder(draft); return false end}},label("Typed conditions preserve text, numbers, booleans, units, and unknown values. Replace group accepts the full expression grammar. Draft changes run only when Apply query is chosen."),600)
    end)
    list:setHeight(list.height-38)
    button(sheet.body,"Apply query",10,sheet.body.height-36,160,function()
        if self:send({type="setQueryAst",ast=draft}) then self.search:setText(Query.format(draft)); self.pendingText=nil; self:closeSheet() end
    end)
end

function Workspace:showSettings()
    local view=self.app:view(); local effective=values(view); local rows={}
    for _,spec in ipairs(Settings.schema) do
        local subtitle=spec.group.." | "..(spec.advanced and label("Advanced") or label("Basic")).." | "..clean(effective[spec.key])
        for _,failure in ipairs(view.settings and view.settings.errors or {}) do if failure.key==spec.key then subtitle=subtitle.." | "..label("Rejected override").." "..clean(failure.error) end end
        rows[#rows+1]={id=spec.key,name=label(spec.label),subtitle=subtitle,spec=spec}
    end
    rows[#rows+1]={id="actions",name=label("Data and privacy actions"),subtitle=label("Import, export, cache purge, reset learning, forget profile"),action=true}
    rows[#rows+1]={id="diagnostics",name=label("Coverage and diagnostics"),subtitle=label("Capability gaps, background work, and source status"),diagnostics=true}
    local sheet,list,search=self:browser("Atlas settings",rows,function(row)
        if row.action then self:dataActions() elseif row.diagnostics then self:showDiagnostics() else self:editSetting(row.spec) end
    end)
    search:setWidth(search.width-104)
    local advanced=false
    local function filter()
        local q=lower(search:getText()); local filtered={}
        for _,row in ipairs(rows) do
            if (advanced or not row.spec or not row.spec.advanced) and (lower(row.name.." "..row.subtitle.." "..row.id.." "..clean(row.searchText))):find(q,1,true) then filtered[#filtered+1]=row end
        end
        list:setRows(filtered)
    end
    button(sheet.body,"Advanced",sheet.body.width-128,8,100,function() advanced=not advanced; filter() end)
    search.onTextChange=filter; filter()
end

function Workspace:dataActions()
    local rows={{id="import",name=label("Import data"),subtitle=label("Validate a route, waypoints, or settings preset")},
        {id="export",name=label("Export settings preset"),subtitle=label("Keep preferences separate from observations")},
        {id="waypoints",name=label("Export private waypoints"),subtitle=label("Review coordinates and private names")},
        {id="purge",name=label("Purge public cache"),subtitle=label("Keep private routes, waypoints, and observations")},
        {id="learning",name=label("Reset private learning"),subtitle=label("Keep authored routes and observation records")},
        {id="forget",name=label("Forget this Atlas profile"),subtitle=label("Delete this profile's private Atlas records after confirmation")}}
    local preview=self.app:view().importPreview
    if preview then table.insert(rows,1,{id="reviewImport",name=label("Review import"),subtitle=label(preview.status or "ready").." | "..clean(preview.summary)}) end
    self:browser("Data and privacy",rows,function(row)
        if row.id=="reviewImport" then self:updateDialogs(self.app:view(),"import")
        elseif row.id=="import" then self:importData()
        elseif row.id=="export" then self:exportData("settings")
        elseif row.id=="waypoints" then self:exportData("waypoints")
        elseif row.id=="purge" then self:confirm("Purge public cache",label("Private records and native map notes remain intact."),function() return self:send({type="purgePublic"}) end)
        elseif row.id=="learning" then self:confirm("Reset private learning",label("This removes Atlas travel and revisit estimates for this profile."),function() return self:send({type="resetLearning"}) end)
        elseif row.id=="forget" then self:confirm("Forget this Atlas profile",label("Export any routes and waypoints you want to keep. Native map notes and the game save are separate."),function() return self:send({type="forgetProfile",confirm=true}) end) end
    end)
end

function Workspace:showDiagnostics()
    local view=self.app:view(); local d=view.diagnostics or {}; local rows={}
    for _,message in ipairs(d.messages or {}) do rows[#rows+1]={name=clean(type(message)=="table" and (message.message or message.error) or message),subtitle=clean(type(message)=="table" and message.domain or "Atlas status")} end
    for key,value in pairs(view.capabilities or {}) do rows[#rows+1]={name=clean(key),subtitle=clean(type(value)=="table" and (value.reason or value.status) or value)} end
    for key,value in pairs(d.coverage or {}) do rows[#rows+1]={name=label("Coverage").." "..clean(key),subtitle=clean(type(value)=="table" and (value.reason or value.status) or value)} end
    for _,record in ipairs(d.storageRecovery or {}) do
        local state=record.state=="future" and label("Unsupported newer schema") or label(record.state or "Unknown")
        rows[#rows+1]={id="recovery:"..clean(record.kind),name=label("Storage recovery").." | "..clean(record.kind),
            subtitle=state.." | "..label(record.readOnly and "Read only" or "Unknown write state").." | "..label(record.exportAvailable and "Recovery export available" or "Recovery export unavailable"),recovery=record}
    end
    if view.travelEstimate or view.travelProposals then rows[#rows+1]={id="travel",name=label("Travel estimates and evidence"),subtitle=label("Fuel availability, uncertainty and source-review notes"),travel=true} end
    self:browser("Coverage and diagnostics",rows,function(row)
        if row.travel then self:showTravelEstimate(); return end
        if not row.recovery then self:form(row.name,{},{{label="Close",run=function() end}},row.subtitle,280); return end
        local record=row.recovery
        local sheet=self:form("Storage recovery",{},{{label="Export recovery copy",run=function()
            if not record.exportAvailable then self.status=label("Recovery export unavailable"); return false end
            return self:send({type="export",kind="recovery",record=record.kind})
        end},{label="Close",run=function() end}},row.name.."\n"..row.subtitle.."\n"..
            label("The stored data is quarantined and remains unchanged. Recovery exports include original private data in a JSON envelope. Review before sharing."),420)
        if sheet.actionButtons then sheet.actionButtons[1]:setEnable(record.exportAvailable==true) end
    end)
end

function Workspace:editSetting(spec)
    local view=self.app:view(); local value=values(view)[spec.key]
    local options=spec.options
    if spec.type=="boolean" then options={{label="On",value=true},{label="Off",value=false}} end
    local reason=spec.capability and not (view.capabilities or {})[spec.capability] and spec.unsupported or nil
    local origin=view.settings and view.settings.origins and view.settings.origins[spec.key] or "default"
    local description=label(spec.description).." "..label("Default").." "..clean(spec.default)..(spec.units~="" and " "..spec.units or "").." "..label("Effective scope").." "..label(origin)
    if reason then description=description.." "..label(reason) end
    for _,failure in ipairs(view.settings and view.settings.errors or {}) do
        if failure.key==spec.key then description=description.."\n"..label("Rejected override").." | "..label(failure.scope).." | "..clean(failure.error) end
    end
    if value=="" and spec.group=="Controls" then description=description.."\n"..label("This shortcut is disabled. The Atlas map button remains available.") end
    local scopes=Settings.allowedScopes(spec.key)
    local selectedScope=#scopes==1 and scopes[1] or "world"
    local sheet=self:form(spec.label,{{key="value",label=label(spec.label)..(spec.units~="" and " ("..label(spec.units)..")" or ""),value=value,options=options,type=spec.type,readOnly=reason~=nil},
        {key="scope",label="Apply to",value=selectedScope,options=scopes}},
        {{label="Apply",run=function(v)
            if reason then self.status=reason; return false end
            local valid,err=Settings.validate(spec.key,v.value,values(view))
            if not valid then self.status=err; return false end
            return self:send({type="setSetting",key=spec.key,value=v.value,scope=v.scope})
        end},{label="Reset",run=function(v) return self:send({type="resetSetting",key=spec.key,scope=v.scope}) end},
        {label="Back",run=function() self:showSettings(); return false end}},description)
    if reason then sheet.actionButtons[1]:setEnable(false); sheet.actionButtons[1].tooltip=reason end
end

function Workspace:showSources()
    local rows={}
    for _,source in ipairs(array(self.app:view().sources)) do
        rows[#rows+1]={id=source.id or source.sourceId,name=source.name or source.id or source.sourceId,
            subtitle=(source.enabled and label("Enabled") or label("Disabled")).." | "..clean(source.status or source.applicability or "unknown"),source=source}
    end
    local sheet,list=self:browser("Installed data sources",rows,function(row) self:editSource(row.source) end)
    list:setHeight(list.height-38)
    button(sheet.body,"Check enabled packs",10,sheet.body.height-36,178,function() self:send({type="refreshSources",all=true}) end)
    button(sheet.body,"Rebuild local index",194,sheet.body.height-36,175,function() self:send({type="rebuildLocal"}) end)
end

local function configuredSourceText(source)
    local text=label("Configured preferences")
    if source.policyPending then text=text.."\n"..label("Validation pending. Accepted preferences are shown here. Available contributions may differ until the source check finishes.") end
    if source.configuredPolicyError then text=text.."\n"..clean(source.configuredPolicyError) end
    return text
end

function Workspace:editSource(source)
    local id=source.id or source.sourceId
    local configured=source.configuredPolicy;local config=configured and configured.config or {}
    local enabled=source.enabled==true;if config.enabled~=nil then enabled=config.enabled end
    local domains
    if configured then domains=config.domains else domains=source.enabledDomains or source.domains or source.availableDomains or source.manifest and source.manifest.domains end
    local domainMode=domains==nil and "all" or #domains==0 and "none" or "selected"
    local contribution=configured and configured.precedence or source.precedence or "supplementary"
    local previous=source.previousSnapshot
    local retained=not previous and source.retainedSnapshot;local metadata=retained or previous and (source.rejectedSource or source) or source
    local coverage={}
    for key,value in pairs(metadata.coverage or {}) do coverage[#coverage+1]=key.." "..describe(value) end
    table.sort(coverage)
    if #coverage==0 then
        coverage[1]=label("No validated coverage metadata is available.")
        local declared=metadata.accessStatus=="approved" and type(metadata.manifest)=="table" and metadata.manifest.domains
        if type(declared)=="table" and #declared>0 then coverage[#coverage+1]=label("Declared domains").." "..table.concat(declared,", ") end
    end
    local revisionLabel=retained and "Retained data revision" or "Data revision"
    local coverageLabel=metadata.contentHash and "Retained snapshot coverage" or "Coverage"
    local description=configuredSourceText(source).."\n"..clean(source.description)
    if retained then
        description=description.."\n"..label(retained.contributionState=="active" and "The last valid snapshot remains active under the current source policy. The installed manifest was rejected."
            or "Retained snapshot metadata is for inspection only. This source currently contributes no data. The installed manifest was rejected.")
        if retained.reason then description=description.."\n"..label(retained.reason) end
    end
    description=description.."\n"..label(retained and "Retained lineage" or "Lineage").." "..clean(metadata.lineageId).."\n"..label(retained and "Retained license" or "License").." "..clean(metadata.license or metadata.attribution).."\n"..label(retained and "Retained attribution" or "Attribution").." "..clean(metadata.attribution).."\n"..label(revisionLabel).." "..clean(metadata.datasetVersion or metadata.revision or metadata.version).."\n"..label(retained and "Retained dataset date" or "Dataset date").." "..clean(metadata.datasetDate).."\n"..label(coverageLabel).." "..table.concat(coverage,", ").."\n"..clean(source.error or source.reason).."\n"..label("Pack checks reread installed files. Steam Workshop delivers updates.")
    if retained then
        local rejected=source.rejectedSource or source
        description=description.."\n"..label("Rejected installed manifest lineage").." "..clean(rejected.lineageId).."\n"..label("Rejected installed manifest license").." "..clean(rejected.license).."\n"..label("Rejected installed manifest attribution").." "..clean(rejected.attribution).."\n"..label("Rejected installed manifest revision").." "..clean(rejected.datasetVersion).."\n"..label("Rejected installed manifest dataset date").." "..clean(rejected.datasetDate)
    elseif source.contentHash and source.manifest and (source.manifest.datasetVersion~=source.datasetVersion or source.manifest.effectiveDate~=source.datasetDate) then
        description=description.."\n"..label("Installed manifest revision").." "..clean(source.manifest.datasetVersion).."\n"..label("Installed manifest dataset date").." "..clean(source.manifest.effectiveDate)
    end
    if metadata.checkedAtMs then description=description.."\n"..label(retained and "Hours since retained snapshot check" or "Hours since successful check").." "..string.format("%.1f",math.max(0,getTimestampMs()-metadata.checkedAtMs)/3600000) end
    if previous then
        local coverage={}
        for key,value in pairs(previous.coverage or {}) do coverage[#coverage+1]=key.." "..describe(value) end
        table.sort(coverage)
        if #coverage==0 then coverage[1]=label("No validated coverage metadata is available.") end
        description=description.."\n"..label("The previous validated snapshot is shown for inspection while this check is pending. It does not establish current contributions.")
        for _,field in ipairs({{"lineageId","Previous snapshot lineage"},{"license","Previous snapshot license"},{"attribution","Previous snapshot attribution"},
            {"datasetVersion","Previous snapshot revision"},{"datasetDate","Previous snapshot dataset date"},{"contentHash","Previous snapshot content hash"}}) do
            description=description.."\n"..label(field[2]).." "..clean(previous[field[1]])
        end
        description=description.."\n"..label("Previous snapshot coverage").." "..table.concat(coverage,", ")
        if previous.checkedAtMs then description=description.."\n"..label("Hours since previous snapshot check").." "..string.format("%.1f",math.max(0,getTimestampMs()-previous.checkedAtMs)/3600000) end
        if previous.lastAttemptAtMs then description=description.."\n"..label("Hours since previous snapshot attempt").." "..string.format("%.1f",math.max(0,getTimestampMs()-previous.lastAttemptAtMs)/3600000) end
    end
    if source.localData then description=description.."\n"..label("Bundled game facts load with the mod. They describe possible vanilla sources; server changes and current contents remain unknown.") end
    self:form(source.name or id,{{key="enabled",label="Use this source",value=enabled,options={{label="Enabled",value=true},{label="Disabled",value=false}}},
        {key="domainMode",label="Allowed domain policy",value=domainMode,options={{label="All domains",value="all"},{label="Selected domains",value="selected"},{label="No domains",value="none"}}},
        {key="domains",label="Allowed domains, comma separated",value=table.concat(domains or {},",")},
        {key="policy",label="Installed pack check policy",value=config.policy or source.policy or "manual",options={"manual","on_load","interval","combined"}},
        {key="hours",label="Check interval in hours",value=config.intervalHours or source.intervalHours or 24,type="number"},
        {key="precedence",label="Contribution",value=contribution,options={"fallback","supplementary"}}},
        {{label="Apply",run=function(v)
            local domains={}; for d in v.domains:gmatch("[^,%s]+") do domains[#domains+1]=d end
            if v.domainMode=="selected" and #domains==0 then self.status=label("Choose domains or explicitly select All domains or No domains.");return false end
            local precedence=v.precedence
            if configured and config.precedence==nil and precedence==contribution then precedence=nil end
            return self:send({type="setSource",sourceId=id,enabled=v.enabled,domains=v.domainMode=="none" and {} or domains,allDomains=v.domainMode=="all",policy=v.policy,intervalHours=v.hours,precedence=precedence})
        end},{label="Regions",run=function() self:sourceRegions(source); return false end},
        {label="Field precedence",run=function() self:sourceFields(source); return false end},
        {label="Check installed",run=function() return self:send({type="refreshSources",sourceIds={id},revalidate=true}) end},
        {label="Purge cache",run=function() self:confirm("Purge this source cache",label("Private routes, notes, and observations are retained."),function() return self:send({type="purgePublic",sourceId=id}) end); return false end}},description)
end

function Workspace:sourceRegions(source)
    local allowed=source.effectiveAllowedRegions;local restricted=source.regionsRestricted
    if source.configuredPolicy then allowed=source.configuredPolicy.config.regions;restricted=allowed~=nil end
    local regions={}; local seen={}
    for _,id in ipairs(source.knownRegions or {}) do regions[#regions+1]=id; seen[id]=true end
    for _,id in ipairs(allowed or {}) do if not seen[id] then regions[#regions+1]=id; seen[id]=true end end
    table.sort(regions)
    local rows={}
    for _,id in ipairs(regions) do rows[#rows+1]={id=id,name=id,checked=restricted~=true or contains(allowed or {},id),
        subtitle=label("Exact source region identifier")} end
    local currentPolicy=restricted and (#(allowed or {})==0 and "No regions" or "Selected regions") or "All regions"
    local description=configuredSourceText(source).."\n"..label("Configured region policy").." "..label(currentPolicy).."\n"..label("All regions includes records with unknown regions. Selected regions excludes unknown or conflicting region identities. No regions excludes every contribution from this source.")
    if source.knownRegionsPartial then description=description.."\n"..label("Region discovery is partial. The list may omit region identifiers.") end
    if source.regionRestrictionReason then description=description.."\n"..clean(source.regionRestrictionReason) end
    if source.regionIdentityReason then description=description.."\n"..clean(source.regionIdentityReason) end
    local sheet,list=self:browser("Allowed source regions",rows,function(row) row.checked=not row.checked end,description)
    list.kind="facet"; list:setHeight(math.max(54,list.height-38))
    list.emptyText="No declared regions. All regions remains available; a restricted empty list excludes this source."
    local function apply(regions,all)
        if self:send({type="setSource",sourceId=source.id or source.sourceId,regions=regions,allRegions=all}) then self:closeSheet() end
    end
    local width=(sheet.body.width-32)/3
    local footerY=math.max(sheet.body.height-36,list.y+list.height+10)
    button(sheet.body,"Use selected",10,footerY,width,function()
        local selected={}; for _,row in ipairs(rows) do if row.checked then selected[#selected+1]=row.id end end
        apply(selected,false)
    end)
    button(sheet.body,"All regions",16+width,footerY,width,function() apply(nil,true) end)
    local last=button(sheet.body,"No regions",22+width*2,footerY,width,function() apply({},false) end)
    sheet.body:setScrollHeight(math.max(sheet.body.height,footerY+last.height+12))
end

function Workspace:sourceFields(source)
    local fields={}; local choices={{label="Inherit source contribution",value="inherit"}}
    for _,choice in ipairs(source.fieldChoices or {"fallback","supplementary","preferred"}) do choices[#choices+1]=choice end
    local description=configuredSourceText(source).."\n"..label("Field precedence controls this source's contribution. Preferred external definitions and placements remain below authoritative game facts. Inherit removes the field override.")
    local configured=source.configuredPolicy
    local origins=configured and configured.fieldOrigins or source.fieldPolicyOrigins or {}
    local modes=configured and configured.fieldModes or source.effectiveFieldPrecedence or {}
    for _,key in ipairs(source.fieldKeys or {"definition","placement","labels","classifications"}) do
        local origin=origins[key]
        fields[#fields+1]={key=key,label=key,value=origin=="field" and modes[key] or "inherit",options=choices}
        description=description.."\n"..label(key).." | "..label("Configured").." "..label(modes[key] or "fallback").." | "..label("Inherited from").." "..clean(origin or "source")
        if source.policyPending then description=description.." | "..label("Last validated").." "..label((source.effectiveFieldPrecedence or {})[key] or "Unknown") end
    end
    self:form("Source field precedence",fields,{{label="Apply",run=function(v)
        local overrides={}; for _,field in ipairs(fields) do if v[field.key]~="inherit" then overrides[field.key]=v[field.key] end end
        return self:send({type="setSource",sourceId=source.id or source.sourceId,fieldPrecedence=overrides})
    end},{label="Reset all fields",run=function() return self:send({type="setSource",sourceId=source.id or source.sourceId,fieldPrecedence={}}) end},
        {label="Cancel",run=function() end}},description)
end

function Workspace:reviewSavedQuery()
    local view=self.app:view(); local preview=view.savedQueryPreview
    if not preview then return end
    local fields=queryScopeFields(preview.scope,view)
    local description=label("Review saved search applicability before running it. The saved expression and nested query groups are preserved.").."\n"..clean(preview.text)
    for _,warning in ipairs(preview.warnings or {}) do description=description.."\n"..clean(type(warning)=="table" and (warning.message or warning.code) or warning) end
    local function areaText(scope)
        local area=scope and scope.area; local center=area and area.center
        if not center then return label("No fixed nearby area") end
        return clean(center.x)..", "..clean(center.y).." | "..label("Floor").." "..clean(center.z).." | "..clean(center.mapId).." | "..label("Radius").." "..clean(area.radius)
    end
    description=description.."\n"..label("Saved area").." "..areaText(preview.originalScope).."\n"..label("Reviewed area").." "..areaText(preview.scope)
    self.savedQueryReviewSheet=self:form("Saved search review",fields,{{label="Confirm and run",run=function(v)
        local scope=self:queryScope(v,preview.scope); if not scope then return false end
        local ok=self:send({type="confirmSavedQuery",id=preview.id,scope=scope})
        if not ok and self.app:view().savedQueryPreview~=preview then self:reviewSavedQuery() end
        return ok
    end},{label="Cancel",run=function() return self:send({type="cancelSavedQuery"}) end}},description)
end

local function locationTarget(row,candidate)
    local entity=row.entity or row; local metadata=candidate or row
    local properties=metadata.properties or not candidate and entity.properties or {}
    local locationId=metadata.locationId or entity.locationId
    local identity=locationId or row.id or ""
    local required=metadata.approachRequired==true or properties.approachRequired==true or identity:match("^room:") or identity:match("^building:")
    local approach
    if not required then approach=metadata.approach or not candidate and entity.approach or nil end
    return {id=row.id,target=metadata.point or entity.point,label=row.name or entity.name,locationId=locationId,
        approach=approach,approachRequired=required and true or nil,
        approachReason=metadata.approachReason or properties.approachReason}
end

function Workspace:resolveLocations(rows,completed,index,targets)
    index=index or 1; targets=targets or {}
    local row=rows[index]
    if not row then return completed(targets) end
    local candidates=row.locationCandidates or row.entity and row.entity.locationCandidates or {}
    if Candidates.count(candidates)==0 and (row.point or row.entity and row.entity.point) and not row.requiresLocationChoice then
        targets[#targets+1]=locationTarget(row);return self:resolveLocations(rows,completed,index+1,targets)
    end
    local choices={}
    for number,candidate in Candidates.iter(candidates) do
        local point=candidate.point
        if point then choices[#choices+1]={id=tostring(number),name=clean(row.name or row.id).." | "..clean(candidate.locationId or number),candidate=candidate,
            subtitle=clean(point.x)..", "..clean(point.y).." | "..label("Floor").." "..clean(point.z==nil and label("Unknown") or point.z)..(candidate.possible and " | "..label("Possible source") or "")..(candidate.approachRequired and " | "..label("Approach needs review") or "")} end
    end
    if #choices==0 then
        self:form("Location required",{},{{label="Cancel",run=function() end}},label("No usable location candidate is available for this result. Change the selection or inspect its source coverage before routing or pinning.").."\n"..clean(row.name or row.id)); return false
    end
    local description=label("Choose a location explicitly for this result. Shared coordinates can belong to different rooms or buildings. The chosen location identity and approach review requirement are retained.").."\n"..tostring(index).." / "..tostring(#rows)
    if row.locationsComplete==false then description=description.."\n"..label("Location coverage is partial. More candidates may be unavailable.") end
    self:browser("Choose a location candidate",choices,function(choice)
        targets[#targets+1]=locationTarget(row,choice.candidate); self:resolveLocations(rows,completed,index+1,targets)
    end,description)
end

function Workspace:requestLocationBatch(preparation)
    local batch={}
    if preparation.ids then
        for index=preparation.cursor,math.min(preparation.cursor+99,preparation.count) do batch[#batch+1]=preparation.ids[index] end
    else
        local page,failure=self.app:selectionIds(preparation.cursor-1,100,preparation.selectionToken)
        if not page then
            self.selectionPreparation=nil
            self:form("Selection locations unavailable",{},{{label="Close",run=function() end}},clean(failure))
            return false
        end
        batch=page.ids
    end
    locationRequest=locationRequest+1
    preparation.requestId="ui-locations-"..tostring(locationRequest); preparation.batchIds=batch
    preparation.sheet=nil
    local sheet=self:form("Preparing selection locations",{},{{label="Cancel",run=function() self.selectionPreparation=nil end}},label("Reading locations for this selected batch. No route or guidance starts during preparation.").."\n"..tostring(preparation.cursor).." - "..tostring(preparation.cursor+#batch-1).." / "..tostring(preparation.count))
    preparation.sheet=sheet; self.selectionPreparation=preparation
    if not self:send({type="prepareSelectionDetails",ids=batch,requestId=preparation.requestId,selectionToken=preparation.selectionToken}) then
        self.selectionPreparation=nil
        self:form("Selection locations unavailable",{},{{label="Close",run=function() end}},self.status)
        return false
    end
    self:selectionDetails(self.app:view())
    return true
end

function Workspace:prepareLocations(kind,ids)
    local view=self.app:view(); local selection=view.selection or {}
    local count=ids and #ids or selection.count or 0
    if count==0 then self.status=label("Select at least one result.");return false end
    local route=kind=="createPlan" or kind=="addToPlan"
    if kind=="addToPlan" and not view.plan then self.status=label("Create a plan first.");return false end
    local remaining=(values(view)["route.maxStops"] or 100)-(kind=="addToPlan" and #(view.plan.stops or {}) or 0)
    if route and count>remaining then self.status=label("Selection exceeds the remaining route stop limit.");return false end
    local explicit
    if ids then explicit={};for index,id in ipairs(ids) do explicit[index]=id end end
    return self:requestLocationBatch({kind=kind,ids=explicit,count=count,selectionToken=not ids and selection.token or nil,
        cursor=1,resolve=route or kind=="waypoint",rows={},preparedIds={}})
end

function Workspace:selectionDetails(view)
    local preparation=self.selectionPreparation
    if not preparation then return end
    local details=view.selection and view.selection.details
    if not details or details.requestId~=preparation.requestId or details.status=="pending" then return end
    preparation.sheet=nil;self.selectionPreparation=nil
    if details.status~="ready" then
        self:form("Selection locations unavailable",{},{{label="Close",run=function() end}},clean(details.error or label("The selection or its source context changed. Prepare it again.")));return
    end
    if preparation.selectionToken and preparation.selectionToken~=(view.selection or {}).token then
        self:form("Selection locations unavailable",{},{{label="Close",run=function() end}},label("The selection or its source context changed. Prepare it again."));return
    end
    if preparation.contextToken and preparation.contextToken~=details.contextToken then
        self:form("Selection locations unavailable",{},{{label="Close",run=function() end}},label("The selection or its source context changed. Prepare it again."));return
    end
    preparation.contextToken=details.contextToken
    local byId={};for _,row in ipairs(details.rows or {}) do byId[row.id]=row end
    local rows={}
    for _,id in ipairs(preparation.batchIds) do
        if not byId[id] then self:form("Selection locations unavailable",{},{{label="Close",run=function() end}},label("A selected result is unavailable in the held snapshot. Prepare the selection again.").."\n"..clean(id));return end
        rows[#rows+1]=byId[id]
    end
    if preparation.resolve then
        for _,row in ipairs(rows) do preparation.rows[#preparation.rows+1]=row; preparation.preparedIds[#preparation.preparedIds+1]=row.id end
        preparation.cursor=preparation.cursor+#preparation.batchIds
        if preparation.cursor<=preparation.count then return self:requestLocationBatch(preparation) end
        return self:resolveLocations(preparation.rows,function(locations)
            if preparation.kind=="createPlan" then self:routeForm(preparation.preparedIds,locations,preparation.contextToken,preparation.selectionToken)
            elseif preparation.kind=="waypoint" then self:waypoint(nil,locations[1].target)
            elseif self:send({type="addToPlan",ids=preparation.preparedIds,targets=locations,selectionContextToken=preparation.contextToken,selectionToken=preparation.selectionToken}) then self:closeSheet() end
        end)
    end
    local description=label("This action uses only the prepared batch. Continue prepares the next selected identities. Marker limits can hide some candidate points; an entity count is not a marker count.").."\n"..tostring(preparation.cursor).." - "..tostring(preparation.cursor+#rows-1).." / "..tostring(preparation.count)
    local actions={{label=preparation.kind=="pinSelection" and "Pin this batch" or "Show this batch",run=function()
        if preparation.kind=="pinSelection" then
            self:resolveLocations(rows,function(locations)
                local pins={};for _,target in ipairs(locations) do pins[#pins+1]={id=target.id,point=target.target,locationId=target.locationId} end
                if self:send({type="pinSelection",ids=preparation.batchIds,locations=pins,pinned=true,selectionContextToken=preparation.contextToken,selectionToken=preparation.selectionToken}) then self:locationBatchComplete(preparation,"Pinned the prepared batch.") end
            end);return false
        end
        if self:send({type="showSelection",ids=preparation.batchIds,selectionContextToken=preparation.contextToken,selectionToken=preparation.selectionToken}) then self:locationBatchComplete(preparation,"Showing the prepared batch. Continue replaces these shown identities with the next batch.") end
        return false
    end}}
    local nextCursor=preparation.cursor+#rows
    if nextCursor<=preparation.count then actions[#actions+1]={label="Skip to next batch",run=function() preparation.cursor=nextCursor;self:requestLocationBatch(preparation);return false end} end
    actions[#actions+1]={label="Cancel",run=function() end}
    self:form("Prepared selection locations",{},actions,description)
end

function Workspace:locationBatchComplete(preparation,message)
    local actions={{label="Done",run=function() end}}
    local nextCursor=preparation.cursor+#preparation.batchIds
    if nextCursor<=preparation.count then table.insert(actions,1,{label="Continue",run=function() preparation.cursor=nextCursor;self:requestLocationBatch(preparation);return false end}) end
    self:form("Selection batch complete",{},actions,label(message).."\n"..tostring(preparation.cursor).." - "..tostring(nextCursor-1).." / "..tostring(preparation.count).."\n"..label("Marker limits can hide candidate points. Continue is an explicit action on the next selected batch."))
end

function Workspace:createRoute(ids)
    return self:prepareLocations("createPlan",ids)
end

function Workspace:routeForm(ids,targets,selectionContextToken,selectionToken)
    local view=self.app:view()
    self:form("Create route",{{key="origin",label="Origin",value="current",options={"current","fixed"}},
        {key="x",label="Fixed origin X",value="",type="number"},{key="y",label="Fixed origin Y",value="",type="number"},{key="z",label="Fixed origin floor",value=0,type="number"},
        {key="returnToOrigin",label="Endpoint",value=false,options={{label="Last selected stop",value=false},{label="Return to origin",value=true}}},
        {key="objective",label="Objective",value=values(view)["route.objective"],options={"shortest","fastest","fuel","exposure","balanced"}},
        {key="vehicle",label="Vehicle preference",value="current",options={"current","manual","walking"}}},
        {{label="Create plan",run=function(v)
            if v.origin=="fixed" and (not v.x or not v.y or not v.z) then self.status=label("Enter a complete fixed origin."); return false end
            if v.vehicle=="manual" and clean(values(view)["vehicle.manualProfile"]):match("^%s*$") then
                self.status=label("Choose a manual vehicle script in Vehicle settings before creating this plan."); return false
            end
            return self:send({type="createPlan",ids=ids,targets=targets,selectionContextToken=selectionContextToken,selectionToken=selectionToken,
                origin={mode=v.origin,point=v.origin=="fixed" and {x=v.x,y=v.y,z=v.z} or nil},
                returnToOrigin=v.returnToOrigin,objective=v.objective,vehicle=v.vehicle})
        end},{label="Cancel",run=function() end}},label("Selection order is retained. Locations without usable coordinates require a location candidate before routing."))
end

function Workspace:selectionActions()
    self:browser("Selection and saved searches",{{id="clear",name=label("Clear selection"),subtitle=label("Keep the search, plan, shown results, and pins")},
        {id="pin",name=label("Pin selected results"),subtitle=label("Retain visual pins independently of filtering")},
        {id="tag",name=label("Tag selected results"),subtitle=label("Private annotations")},
        {id="compare",name=label("Compare selected results"),subtitle=label("Properties, evidence, and unknown values")},
        {id="collections",name=label("My collections"),subtitle=label("Restore a stable set of selected identities")},
        {id="searches",name=label("Saved searches"),subtitle=label("Restore an expression and its scope")},
        {id="waypoint",name=label("Add waypoint"),subtitle=label("Private floor-aware annotation")}},function(row)
        if row.id=="clear" then
            self.selectionPreparation=nil
            if self:send({type="clearSelection"}) then self:closeSheet() end
        elseif row.id=="pin" then self:prepareLocations("pinSelection")
        elseif row.id=="tag" then
            local token=(self.app:view().selection or {}).token
            self:prompt("Tags, comma separated","tags","",function(text) local tags={}; for tag in text:gmatch("[^,]+") do tags[#tags+1]=tag end; return self:send({type="batchTag",tags=tags,selectionToken=token}) end)
        elseif row.id=="compare" then self:send({type="compareSelection",selectionToken=(self.app:view().selection or {}).token})
        elseif row.id=="waypoint" then self:waypoint()
        elseif row.id=="searches" then
            local rows={}; for _,saved in pairs(self.app:view().searches or {}) do rows[#rows+1]={id=saved.id,name=saved.name,subtitle=saved.text or saved.expression,saved=saved} end
            self:browser("Saved searches",rows,function(r)
                if self:send({type="loadSavedQuery",id=r.id}) then
                    if self.app:view().savedQueryPreview then self:reviewSavedQuery() else self:closeSheet() end
                end
            end)
        elseif row.id=="collections" then
            local rows={}; for _,saved in pairs(self.app:view().collections or {}) do rows[#rows+1]={id=saved.id,name=saved.name,subtitle=tostring(#(saved.entityIds or saved.ids or {})).." "..label("saved identities"),saved=saved} end
            self:browser("My collections",rows,function(r) self:send({type="select",ids=r.saved.entityIds or r.saved.ids,selected=true}); self:closeSheet() end)
        end
    end)
end

function Workspace:savePlan(asNew)
    local plan=self.app:view().plan
    if not plan then self.status=label("Create a plan first."); return end
    self:prompt(asNew and "Save route as" or "Route name","name",plan.name or "",function(name)
        if name:match("^%s*$") then self.status=label("Enter a route name."); return false end
        return self:send({type=asNew and "savePlanAs" or "savePlan",name=name})
    end)
end

local function modifiedText(modified,clock)
    local now=clock and clock.wallMs
    if type(modified)~="number" or modified<=0 or type(now)~="number" or now<modified then return label("Modified time unavailable") end
    local seconds=math.floor((now-modified)/1000)
    if seconds<60 then return label("Modified just now") end
    if seconds<3600 then return label("Modified %1 minutes ago",math.floor(seconds/60)) end
    if seconds<86400 then return label("Modified %1 hours ago",math.floor(seconds/3600)) end
    return label("Modified %1 days ago",math.floor(seconds/86400))
end

function Workspace:showLibrary()
    local rows={}; local view=self.app:view()
    for _,plan in ipairs(array(view.library)) do
        rows[#rows+1]={id=plan.id,name=(plan.favorite and "* " or "")..clean(plan.name),
            subtitle=tostring(#(plan.stops or {})).." "..label("stops").." | "..tostring(#(plan.roads or {})).." "..label("road choices").." | "..table.concat(plan.tags or {},", ").." | "..modifiedText(plan.modified,view.clock).." | "..label(plan.compatibility or "Compatibility checked on load"),
            searchText=plan.notes,plan=plan}
    end
    table.sort(rows,function(a,b) return lower(a.name)<lower(b.name) end)
    local sheet,list,search=self:browser("My routes",rows,function(row) self:libraryActions(row.plan) end)
    search:setWidth(search.width-130)
    local sort=ISComboBox:new(sheet.body.width-152,8,122,28,sheet.body,function(_,combo)
        table.sort(rows,function(a,b)
            if combo.selected==2 then return (a.plan.modified or 0)>(b.plan.modified or 0) end
            if combo.selected==3 and a.plan.favorite~=b.plan.favorite then return a.plan.favorite==true end
            return lower(a.name)<lower(b.name)
        end)
        list:setRows(rows); search.onTextChange()
    end)
    sort:initialise(); sort:addOption(label("Name")); sort:addOption(label("Modified")); sort:addOption(label("Favorites")); sheet.body:addChild(sort)
end

function Workspace:replaceDraft(action)
    local current=self.app:view().plan
    if current and current.dirty and values(self.app:view())["library.confirmReplace"]~=false then
        self:form("Unsaved route changes",{{key="name",label="Save current route as",value=current.name or ""}},
            {{label="Save and continue",run=function(v) if not self:send({type="savePlan",name=v.name}) then return false end; return action() end},
            {label="Discard and continue",run=function() return action() end},{label="Cancel",run=function() end}},label("The named saved route changes only when you save it."))
    else action() end
end

local routeAliases={
    ["route.objective"]="objective",["route.highways"]="avoidHighways",["route.surface"]="surfaceRule",["route.allowUTurns"]="allowUTurns",
    ["route.turnPenalty"]="turnPenaltyCost",["route.uTurnPenalty"]="uTurnPenaltyCost",["route.manualBlocks"]="respectManualBlocks",
    ["route.enforceRegions"]="enforceRegions",["route.optimizeSweeps"]="optimizeSweeps"
}

local function routeValue(settings,key,fallback)
    local value=routeAliases[key] and settings[routeAliases[key]]
    if value==nil then value=settings[key] end
    local component=key:match("^route%.(.-)Weight$")
    if component and settings.weights and settings.weights[component]~=nil then value=settings.weights[component] end
    if value==nil then value=fallback end
    if key=="route.objective" then value=({distance="shortest",time="fastest",risk="exposure"})[value] or value end
    if key=="route.highways" and value=="prefer" then value="prefer_avoid" end
    return value
end

local function preferenceComparison(plan,current)
    local result={}; local settings=plan.settings or {}
    for _,spec in ipairs(Settings.schema) do
        if spec.key:match("^route%.") or spec.key:match("^vehicle%.") or spec.key:match("^navigation%.") then
            local saved=routeValue(settings,spec.key,current[spec.key])
            if saved~=current[spec.key] then result[#result+1]=label(spec.label).." | "..label("Saved").." "..clean(saved).." | "..label("Current").." "..clean(current[spec.key]) end
        end
    end
    return #result>0 and table.concat(result,"\n") or label("Saved and current preferences agree.")
end

function Workspace:resumeEligibility(plan)
    local view=self.app:view(); local current,execution=view.plan,view.execution
    if not current or current.id~=plan.id or not execution or execution.planId~=plan.id then return false,label("No current trip belongs to this route. Load a template and start a new trip instead.") end
    local scope=view.diagnostics and view.diagnostics.scope or current.scope
    if scope and scope.id and execution.scopeId~=scope.id then return false,label("This trip belongs to another world or profile. Its progress cannot transfer.") end
    if execution.planRevision~=current.revision then return false,label("The route intent changed. Review the current route before resuming this trip.") end
    if execution.status=="finished" or execution.status=="complete" then return false,label("This trip has finished. Start a new trip to reset execution progress.") end
    return true,label("Resume keeps current trip progress and recalculates from the current position. The saved template remains unchanged.")
end

function Workspace:libraryActions(plan)
    local warnings={}
    for _,warning in ipairs(plan.warnings or {}) do warnings[#warnings+1]=clean(type(warning)=="table" and warning.message or warning) end
    local preference=values(self.app:view())["library.loadSettings"] or "saved"
    local fields={{key="name",label="Name",value=plan.name},{key="tags",label="Tags, comma separated",value=table.concat(plan.tags or {},",")},
        {key="favorite",label="Favorite",value=plan.favorite==true,options={{label="Yes",value=true},{label="No",value=false}}},
        {key="notes",label="Notes",value=plan.notes or ""}}
    table.insert(fields,1,{key="settings",label="Route preferences",value=preference=="ask" and "choose" or preference,
        options={{label="Choose saved or current preferences",value="choose"},{label="Keep saved settings",value="saved"},{label="Apply current settings",value="current"}}})
    self:form(plan.name or "Saved route",fields,{
        {label="Load preview",run=function(v)
            local selected=v.settings
            if selected=="choose" then self.status=label("Choose saved or current preferences."); return false end
            self:replaceDraft(function()
                if self:send({type="loadPlan",planId=plan.id,preview=true,settings=selected,discardDraft=true}) then self:previewActions() end
                return false
            end)
            return false
        end},
        {label="Edit details",run=function(v)
            if not self:send({type="renamePlan",planId=plan.id,name=v.name}) then return false end
            local tags={}; for tag in v.tags:gmatch("[^,]+") do tags[#tags+1]=tag:match("^%s*(.-)%s*$") end
            return self:send({type="setPlanMetadata",planId=plan.id,notes=v.notes,tags=tags,favorite=v.favorite})
        end},
        {label="More",run=function()
            local eligible,resumeReason=self:resumeEligibility(plan)
            local more=self:form("Saved route actions",{},{{label="Append stops",run=function()
                if not self.app:view().plan then self.status=label("Create or load the receiving route before appending stops."); return false end
                if self:send({type="appendPlan",planId=plan.id,preview=true}) then self:previewActions() end
                return false
            end},{label="Resume this trip",run=function()
                local canResume,reason=self:resumeEligibility(plan)
                if not canResume then self.status=reason; return false end
                return self:send({type="startTrip",mode="resume"})
            end},{label="Duplicate",run=function() return self:send({type="duplicatePlan",planId=plan.id}) end},
            {label="Export",run=function() self:exportData("plan",plan.id,"saved"); return false end},
            {label="Delete",run=function()
                local remove=function() return self:send({type="deletePlan",planId=plan.id}) end
                if values(self.app:view())["library.confirmDelete"]~=false then self:confirm("Delete saved route",clean(plan.name),remove); return false end
                return remove()
            end}},label("Append adds stops and road intent through a separate preview. It preserves the receiving route's preferences.").."\n"..resumeReason.."\n"..label("Deleting a template does not mark objectives complete."))
            if more.actionButtons then more.actionButtons[2]:setEnable(eligible); more.actionButtons[2].tooltip=resumeReason end
            local current=self.app:view().plan
            if current and current.id==plan.id then self:addTripReview(more,current) end
            return false end},
        {label="Back",run=function() self:showLibrary(); return false end}
    },label("Load previews planning intent and compatibility. It does not start guidance.").."\n"..
        tostring(#(plan.stops or {})).." "..label("stops").." | "..tostring(#(plan.roads or {})).." "..label("road choices").."\n"..
        label("Origin").." "..describe(plan.origin).."\n"..label("Return to origin").." "..clean(plan.settings and plan.settings.returnToOrigin==true).."\n"..
        label("Vehicle preference").." "..clean(plan.vehicleProfile and plan.vehicleProfile.preference or "current").."\n"..
        label("Saved versus current preferences").."\n"..preferenceComparison(plan,values(self.app:view())).."\n"..table.concat(warnings,"\n"))
end

function Workspace:exportData(kind,id,target)
    local prefs=values(self.app:view())
    local fields={{key="redact",label="Redact private profile identity",value=prefs["privacy.redactExport"]~=false,options={{label="Yes",value=true},{label="No",value=false}}},
        {key="privateNames",label="Include private names and notes",value=prefs["privacy.includePrivateNames"]==true,options={{label="No",value=false},{label="Yes",value=true}}}}
    if kind=="plan" then fields[#fields+1]={key="includeExecution",label="Include eligible current trip progress",value=values(self.app:view())["library.exportProgress"]==true,options={{label="No",value=false},{label="Yes",value=true}}} end
    self:form("Export review",fields,
        {{label="Export",run=function(v) return self:send({type="export",kind=kind,id=id,target=target or "draft",includeExecution=v.includeExecution==true,redaction={profile=v.redact,privateNames=not v.privateNames}}) end},
        {label="Cancel",run=function() end}},label("Exported routes contain destination coordinates. Review the file before sharing it."))
end

function Workspace:importData()
    self:form("Import data",{{key="kind",label="Import kind",value="plan",options={"plan","waypoints","settings"}},
        {key="text",label="Paste JSON data",value="",multiline=true}},{{label="Validate preview",run=function(v) return self:send({type="import",kind=v.kind,text=v.text,preview=true}) end},
        {label="Cancel",run=function() end}},label("Imports are validated before replacing any data. Observations and trip progress do not transfer to another world."))
end

function Workspace:editStop(stop,index,context)
    if not stop then return end
    if context and not self:targetPlan(context) then return end
    if context then
        local preview=self.app:view().preview
        for _,issue in ipairs(preview.coordinateIssues or {}) do if issue.stopId==stop.id then self:reviewCoordinates(preview); return end end
    else self:send({type="inspectStop",stopId=stop.id}) end
    local p=stop.target or {}; local a=stop.approach or {}
    local identity=stop.locationId or stop.targetId or ""
    local approachRequired=stop.approachRequired==true or identity:match("^room:") or identity:match("^building:")
    local fields={
        {key="label",label="Label",value=stop.label},{key="note",label="Note",value=stop.note},
        {key="x",label="Target X",value=p.x,type="number"},{key="y",label="Target Y",value=p.y,type="number"},{key="z",label="Target floor",value=p.z or 0,type="number"},
        {key="ax",label=approachRequired and "Reviewed approach X" or "Approach X, blank for target",value=a.x,type="number"},{key="ay",label="Approach Y",value=a.y,type="number"},{key="az",label="Approach floor",value=a.z or 0,type="number"},
        {key="duration",label="Planned stop seconds",value=stop.durationSeconds or 0,type="number"},
        {key="optional",label="Visit",value=stop.optional==true,options={{label="Required",value=false},{label="Optional",value=true}}},
        {key="locked",label="Order lock",value=stop.locked==true,options={{label="Unlocked",value=false},{label="Keep position",value=true}}},
        {key="depends",label="Required preceding stop IDs, comma separated",value=table.concat(stop.dependsOn or {},",")},
        {key="priority",label="Optimize order priority, 0 to 100",value=stop.priority or 0,type="number"}}
    if approachRequired then fields[#fields+1]={key="approachReview",label="Approach review",value="keep",options={{label=stop.approachReviewed and "Keep reviewed approach" or "Keep pending review",value="keep"},{label="I reviewed the approach coordinates above",value="review"},{label="Clear approach and require review",value="clear"}}} end
    local description=label("Target and parking approach remain separate. A vehicle route ends at the approach.").."\n"..label("Priority changes order only when you explicitly choose Optimize order. Higher values prefer earlier visits before route cost. Locks, dependencies, and feasibility remain enforced; route cost may increase.")
    if approachRequired then description=description.."\n"..label(stop.approachReviewed and "Approach reviewed" or "Approach needs review").." | "..clean(stop.approachReason).."\n"..label("An interior target needs an explicitly reviewed approach, including ground-floor rooms and buildings. Review old saved approach coordinates before using them. Editing the label alone does not review the approach.") end
    self:form(label("Edit stop %1",index),fields,
        {{label="Preview changes",run=function(v)
            if not v.x or not v.y or not v.z or not v.duration or v.duration<0 then self.status=label("Enter valid coordinates and a nonnegative duration."); return false end
            if (v.ax and not v.ay) or (v.ay and not v.ax) then self.status=label("Enter both approach coordinates."); return false end
            if not v.priority or v.priority%1~=0 or v.priority<0 or v.priority>100 then self.status=label("Enter an integer priority from 0 to 100."); return false end
            local deps={}; for id in v.depends:gmatch("[^,%s]+") do deps[#deps+1]=id end
            local changes={label=v.label,note=v.note,target={x=v.x,y=v.y,z=v.z,mapId=p.mapId},durationSeconds=v.duration,optional=v.optional,locked=v.locked,dependsOn=deps,priority=v.priority}
            if approachRequired then
                if v.x==p.x and v.y==p.y and v.z==(p.z or 0) then changes.target=nil end
                if v.approachReview=="review" then
                    if not v.ax or not v.ay or not v.az then self.status=label("Enter complete approach coordinates before confirming review."); return false end
                    changes.approach={x=v.ax,y=v.ay,z=v.az,mapId=a.mapId or p.mapId}
                elseif v.approachReview~="clear" and (v.ax~=a.x or v.ay~=a.y or v.az~=(a.z or 0)) then self.status=label("Confirm approach review to change these coordinates."); return false end
            else changes.approach=v.ax and {x=v.ax,y=v.ay,z=v.az or 0,mapId=a.mapId or p.mapId} or {x=v.x,y=v.y,z=v.z,mapId=p.mapId} end
            return self:previewChange({type="updateStop",stopId=stop.id,changes=changes,clearApproach=approachRequired and v.approachReview=="clear" or nil},nil,context)
        end},{label="Move",run=function() self:form("Move stop",{{key="index",label="Requested position",value=index,type="number"}},
            {{label="Preview order",run=function(v) return self:moveStop(stop.id,v.index,context) end},
            {label="Cancel",run=function() end}},label("Locked positions and dependencies remain enforced.")); return false end},
        {label="More",run=function()
            local actions={{label="Remove",run=function() return self:previewChange({type="removeStop",stopId=stop.id},nil,context) end}}
            if not context then
                table.insert(actions,1,{label="Confirm objective",run=function() return self:send({type="completeObjective",stopId=stop.id}) end})
                table.insert(actions,1,{label="Skip this trip",run=function() return self:send({type="skipStop",stopId=stop.id}) end})
            end
            self:form("Stop actions",{},actions,label(context and "This edits candidate planning intent. Trip progress remains separate until Apply." or "Arrival and completing an inspection or acquisition objective are separate.")); return false
        end},
        {label="Cancel",run=function() end}},description)
end

local coordinateNames={stopTarget="Stop target",stopApproach="Parking approach",origin="Fixed origin",roadAnchor="Road interval",block="Manual closure"}

local function copyGeometry(value)
    if type(value)~="table" then return value end
    local result={}; for key,item in pairs(value) do result[key]=copyGeometry(item) end
    return result
end

local function currentAnchor(work,anchor)
    local result=copyGeometry(anchor)
    local maps=work.app:view().diagnostics and work.app:view().diagnostics.scope and work.app:view().diagnostics.scope.maps
    if maps then
        result.mapSignature=result.mapSignature or maps
        for _,point in ipairs(result.geometry or {}) do point.mapId=maps end
        if result.entry then result.entry.mapId=maps end
        if result.exit then result.exit.mapId=maps end
    end
    return result
end

local function joinChoices(leg)
    local out={}
    for i,edge in ipairs(leg and leg.edges or {}) do
        out[#out+1]={label=tostring(i).." | "..clean(edge.b.x)..", "..clean(edge.b.y).." | "..label("Floor").." "..clean(edge.b.z or 0),
            value=edge.id,join={point=edge.b,incomingEdge=edge.id,suffixSignature=leg.signature}}
    end
    return out
end

function Workspace:editLeg(row)
    local leg=row.leg or row; local view=self.app:view(); local plan=view.plan or {}
    self:send({type="inspectLeg",legId=leg.id})
    local scopes={{label="Selected leg",value="selectedLeg"},{label="Approach only",value="approach"},{label="From this row onward",value="fromStop"},{label="Remaining route",value="remaining"}}
    local roads={}
    for _,road in ipairs(plan.roads or {}) do
        if road.toStopId==leg.toStopId then roads[#roads+1]=road end
    end
    local joins=joinChoices(leg)
    self:form("Route leg",{{key="scope",label="Recalculation scope",value=values(view)["route.recalculationScope"],options=scopes},
        {key="join",label="Retained join for Approach only",value=joins[1] and joins[1].value,options=joins}},
        {{label="Preview route",run=function(v)
            local join; for _,candidate in ipairs(joins) do if candidate.value==v.join then join=candidate.join end end
            local scope=v.scope=="fromStop" and {kind=v.scope,stopId=leg.fromStopId} or {kind=v.scope,legId=leg.id,stopId=leg.toStopId,retainedJoin=join}
            return self:send({type="calculate",preview=true,scope=scope})
        end},{label="Choose road",run=function() self:chooseRoad(leg); return false end},
        {label="Road choices",run=function()
            local rows={}; for _,road in ipairs(roads) do rows[#rows+1]={id=road.id,name=road.mode.." "..clean(road.anchor and road.anchor.sourceId),subtitle=road.direction.." | "..(road.binding or "matched"),road=road} end
            self:browser("This leg's road choices",rows,function(r) self:editRoad(r.road,leg) end); return false
        end},{label="Alternatives",run=function() self:showAlternatives(leg.id); return false end}},
        label("From").." "..clean(leg.fromStopId).."\n"..label("To").." "..clean(leg.toStopId).."\n"..label("Distance").." "..distance(self.app:view(),leg.distanceTiles).."\n"..
        label("Estimated driving seconds").." "..clean(leg.expectedSeconds or "Unavailable").."\n"..label("Estimated fuel").." "..clean(leg.fuel or "Unavailable").."\n"..
        label("Approach only requires a known retained join and keeps the selected section and downstream geometry."))
end

function Workspace:showAlternatives(legId)
    local plan=self.app:view().plan or {}; local calculation=plan.calculation or {}; local rows={}
    for i,alternative in ipairs(calculation.alternatives or {}) do
        rows[#rows+1]={id=alternative.id or tostring(i),name=label("Candidate").." "..tostring(i),
            subtitle=distance(self.app:view(),alternative.distanceTiles).." | "..clean(alternative.expectedSeconds or "Unknown").." "..label("seconds").." | "..clean(alternative.fuel or "Unknown").." "..label("fuel"),alternative=alternative,index=i}
    end
    if #rows==0 then self:form("Route alternatives",{},{{label="Close",run=function() end}},label("The bounded search did not produce a distinct feasible candidate for this snapshot. This does not prove that no other route exists.")); return end
    self:browser("Route alternatives",rows,function(row)
        local alt=row.alternative
        self:form(row.name,{},{{label="Preview candidate",run=function() return self:send({type="chooseAlternative",legId=legId,index=row.index}) end},
            {label="Cancel",run=function() end}},row.subtitle.."\n"..clean(alt.explanation).."\n"..label("Exactness").." "..clean(alt.exactness),400)
    end)
end

function Workspace:chooseRoad(leg,candidates,onChoose)
    local rows={}
    for _,candidate in ipairs(candidates or self.app:view().map and self.app:view().map.roads or {}) do
        local road=candidate.road or candidate; local anchor=road.anchor or {}; local first=road.geometry and road.geometry[1] or anchor.entry or {}
        rows[#rows+1]={id=road.id,name=road.label or road.name or road.id,
            subtitle=label("Floor").." "..clean(first.z==nil and label("Unknown") or first.z).." | "..clean(anchor.nativeRoadId or anchor.contextSignature or road.id),road=road}
    end
    self:browser("Choose a road section",rows,function(row) if onChoose then onChoose(row.road) else self:editRoad(row.road,leg) end end,
        label("Choose the actual road and floor. The highlighted interval is editable before preview.")..(candidates and candidates.partial and "\n"..label("Partial road coverage. Zoom in before choosing.") or ""))
end

function Workspace:changeDeparture(previewId)
    local view=self.app:view(); local preview=previewId and view.preview
    local calculation=preview and preview.calculation or view.plan and view.plan.calculation
    if not calculation then return end
    if self:send({type="clearDeparture",previewId=previewId,calculationSignature=calculation.signature}) then
        self:closeSheet()
        if previewId then self:previewActions() end
    end
end

function Workspace:departureChoice(previewId)
    local view=self.app:view(); local departure=previewId and view.previewDeparture or not previewId and view.departure
    if not departure or departure.previewId~=previewId then self.status=label("This departure choice expired. Calculate the route again."); return end
    local rows={}
    for _,candidate in ipairs(departure.candidates or {}) do
        local floor=candidate.inferredLevel and label("Unknown floor, inferred ground connection enabled") or label("Floor").." "..clean(candidate.z)
        rows[#rows+1]={id=candidate.id,name=clean(candidate.label),candidate=candidate,
            subtitle=floor.." | "..clean(candidate.sourceId or label("Unknown source")).." | "..distance(view,candidate.distance)}
    end
    rows[#rows+1]={id="cancel",name=label("Cancel departure selection"),subtitle=label("Clear the pending trip continuation"),cancel=true}
    local description=label("Choose the actual nearby road. This temporary choice does not change saved route intent or verify vehicle access.")
    if departure.reason then description=description.."\n"..label(departure.reason) end
    if departure.continuation then description=description.."\n"..label("Confirmation continues the trip you requested. Inspecting or showing a road does not start guidance.") end
    local sheet=self:browser("Choose departure road",rows,function(row)
        if row.cancel then self:send({type="cancelDeparture",requestId=departure.id}); self:closeSheet(); return end
        self:inspectDeparture(departure,row.candidate)
    end,description,previewId and function() self:previewActions(); return false end or nil)
    self.departureSheet=sheet; self.departureNotice=departure.id
end

function Workspace:inspectDeparture(departure,candidate)
    if not self:send({type="inspectDeparture",requestId=departure.id,candidateId=candidate.id}) then return end
    local point=candidate.point or {}
    local description=clean(candidate.label).."\n"..label("Road ID").." "..clean(candidate.roadId).."\n"..
        label("Source").." "..clean(candidate.sourceId or label("Unknown source")).."\n"..label("Projected point").." "..clean(point.x)..", "..clean(point.y).."\n"..
        label("Distance to departure").." "..distance(self.app:view(),candidate.distance).."\n"..
        (candidate.inferredLevel and label("Unknown floor, inferred ground connection enabled") or label("Floor").." "..clean(candidate.z)).."\n"..
        label("Directions and hard restrictions are checked after confirmation. Road geometry does not verify vehicle access.")
    if candidate.direction~=nil then description=description.."\n"..label("Source direction").." "..clean(candidate.direction) end
    if departure.reason then description=description.."\n"..label(departure.reason) end
    local confirmation=departure.continuation=="resume" and "Use and resume requested trip" or departure.continuation=="start" and "Use and start requested trip"
        or departure.continuation=="trip" and "Use and continue requested trip" or "Use for this departure"
    local sheet=self:form("Review departure road",{},{{label=confirmation,run=function()
        if not self:send({type="chooseDeparture",requestId=departure.id,candidateId=candidate.id}) then return false end
        if departure.previewId then self:previewActions(); return false end
        return true
    end},{label="Show on map",run=function()
        if not self:send({type="inspectDeparture",requestId=departure.id,candidateId=candidate.id}) then return false end
        if self.map and self.map.mapAPI then self.map.mapAPI:centerOn(point.x,point.y) end
        self:closeSheet(); return false
    end},{label="Back to candidates",run=function() self:departureChoice(departure.previewId); return false end},
        {label="Cancel departure selection",run=function() return self:send({type="cancelDeparture",requestId=departure.id}) end}},description)
    if sheet.actionButtons then sheet.actionButtons[1]:setEnable(not departure.overflow) end
    self.departureSheet=sheet; self.departureNotice=departure.id
end

function Workspace:editRoad(road,leg,context)
    local view=self.app:view(); local prefs=values(view); local plan,calculation=self:targetPlan(context)
    if not plan then self.status=label("Create a route before choosing a road section."); return end
    road=Overlay.section(road,nil,nil,prefs["route.roadSectionLength"])
    if context and context.savedRoad then
        local saved=context.savedRoad
        road.mode=saved.mode; road.direction=saved.direction; road.fromStopId=saved.fromStopId; road.toStopId=saved.toStopId
    end
    if not road.anchor and road.geometry and road.geometry[1] then road.anchor={entry=road.geometry[1],exit=road.geometry[#road.geometry],geometry=road.geometry} end
    if not road.anchor or not road.anchor.entry or not road.anchor.exit then self.status=label("This road has no usable interval."); return end
    if not road.sourceGeometry then
        for _,source in ipairs(view.map and view.map.roads or {}) do
            local a,b=source.anchor or {},road.anchor
            if a.contextSignature and a.contextSignature==b.contextSignature and a.sourceId==b.sourceId and a.mapSignature==b.mapSignature then
                road.sourceGeometry=source.geometry; break
            end
        end
        road.sourceGeometry=road.sourceGeometry or road.anchor.geometry
    end
    local hasGeometry=#(road.sourceGeometry or {})>=2
    road.intervalStart=road.intervalStart or Overlay.distanceAt(road,road.anchor.entry.x,road.anchor.entry.y)
    road.intervalEnd=road.intervalEnd or Overlay.distanceAt(road,road.anchor.exit.x,road.anchor.exit.y)
    if not context then self:send({type="inspectRoad",road=road}) end
    local legs,legById={},{}; calculation=calculation or {}
    for _,candidate in ipairs(calculation.legs or {}) do
        legs[#legs+1]={label=clean(candidate.fromStopId).." > "..clean(candidate.toStopId),value=candidate.id}; legById[candidate.id]=candidate
    end
    if #legs==0 then
        local from="origin"
        for _,stop in ipairs(plan.stops or {}) do
            local id="leg-"..from..">"..stop.id
            legs[#legs+1]={label=from.." > "..stop.id,value=id}; legById[id]={id=id,fromStopId=from,toStopId=stop.id}; from=stop.id
        end
        if plan.settings and plan.settings.returnToOrigin and #plan.stops>0 then
            local id="leg-"..from..">return-origin"
            legs[#legs+1]={label=from.." > "..label("Return to origin"),value=id}; legById[id]={id=id,fromStopId=from,toStopId="return-origin"}
        end
    end
    if leg and not legById[leg.id] then legs[#legs+1]={label=clean(leg.fromStopId).." > "..clean(leg.toStopId),value=leg.id}; legById[leg.id]=leg end
    local selectedLeg=leg and leg.id or road.mode and "leg-"..clean(road.fromStopId)..">"..clean(road.toStopId) or legs[1] and legs[1].value
    local joins=joinChoices(legById[selectedLeg] or leg)
    local function interval(v)
        if not hasGeometry then return road end
        local changed,err=Overlay.interval(road,v.entry,v.exit)
        if not changed then self.status=label(err); return nil end
        return changed
    end
    local first,last=road.anchor.entry,road.anchor.exit
    local binding=road.binding
    if road.mode and not (context and context.resolveIndex) then
        for _,choice in ipairs(calculation.choices or {}) do if choice.id==road.id then binding=choice.binding; break end end
    end
    local purpose=""
    if context then
        purpose=context.resolveIndex and label("This replaces only the saved road anchor. Direction, mode and owning relation remain explicit saved intent.") or label("Candidate changes are recalculated in full before Apply.")
        if context.savedRoad then purpose=purpose.."\n"..label(context.savedRoad.mode).." | "..label(context.savedRoad.direction).." | "..clean(context.savedRoad.fromStopId).." > "..clean(context.savedRoad.toStopId) end
    end
    local fields={{key="leg",label="Owning leg",value=selectedLeg,options=legs},
        {key="entry",label="Entry distance along source road, tiles",value=road.intervalStart,type="number"},
        {key="exit",label="Exit distance along source road, tiles",value=road.intervalEnd,type="number"},
        {key="mode",label="Road choice",value=road.editMode or road.mode or prefs["route.roadMode"],options={{label="Must use this section",value="must"},{label="Prefer this section",value="prefer"},{label="Avoid this section",value="avoid"}}},
        {key="direction",label="Traversal direction",value=road.direction or prefs["route.roadDirection"],options={{label="Either permitted direction",value="either"},{label="Entry to exit",value="forward"},{label="Exit to entry",value="reverse"}}},
        {key="scope",label="Recalculation scope",value=road.editScope or prefs["route.recalculationScope"],options={{label="Selected leg",value="selectedLeg"},{label="Approach only",value="approach"},{label="From this row onward",value="fromStop"},{label="Remaining route",value="remaining"}}},
        {key="join",label="Retained join for Approach only",value=road.editJoin or joins[1] and joins[1].value,options=joins}}
    if not hasGeometry then for _,field in ipairs(fields) do if field.key=="entry" or field.key=="exit" then field.readOnly=true end end end
    if context then
        local filtered={}
        for _,field in ipairs(fields) do
            if context.resolveIndex and (field.key=="entry" or field.key=="exit") or not context.resolveIndex and field.key~="scope" and field.key~="join" then filtered[#filtered+1]=field end
        end
        fields=filtered
    end
    local sheet=self:form("Road section",fields,
        {{label=context and context.resolveIndex and "Use current road interval" or "Preview choice",run=function(v)
            local changed=interval(v); if not changed then return false end
            if context and context.resolveIndex then return self:resolveCoordinate(context,{anchor=currentAnchor(self,changed.anchor)}) end
            local owner=legById[v.leg]; if not owner then self.status=label("Choose a route leg."); return false end
            local join; for _,candidate in ipairs(joins) do if candidate.value==v.join then join=candidate.join end end
            local scope=not context and (v.scope=="fromStop" and {kind=v.scope,stopId=owner.fromStopId} or {kind=v.scope,legId=v.leg,stopId=owner.toStopId,retainedJoin=join}) or nil
            local choice={fromStopId=owner.fromStopId,toStopId=owner.toStopId,anchor=changed.anchor,direction=v.direction,mode=v.mode}
            local edit=road.mode and {type="updateRoad",roadId=road.id,changes=choice,scope=scope} or {type="addRoad",scope=scope,choice=choice}
            return self:previewChange(edit,scope,context)
        end},{label="Adjust handles on map",run=function(v)
            if not self.map then self.status=label("Open the Atlas map to adjust handles. Numeric intervals remain available here."); return false end
            if not hasGeometry then self.status=label("Source geometry is unavailable. Choose a replacement road to edit the interval."); return false end
            local changed=interval(v); if not changed then return false end
            changed.mode=road.mode; changed.editMode=v.mode; changed.direction=v.direction; changed.editScope=v.scope
            self.roadEdit={road=changed,leg=legById[v.leg] or legById[selectedLeg] or leg,mode=v.mode,direction=v.direction or road.direction,scope=v.scope,context=context}
            self.keepRoadEdit=true; self:closeSheet(); self.keepRoadEdit=false
            self.status=label("Drag A or B along the selected road. Release to review. Keyboard and controller can edit the entry and exit distances.")
            return false
        end},{label="Remove choice",run=function()
            if not road.mode then self.status=label("This section is not a route constraint."); return false end
            return self:previewChange({type="removeRoad",roadId=context and context.savedRoad and context.savedRoad.id or road.id},nil,context)
        end},{label="Cancel",run=function() end}},
        clean(road.label or road.id).."\n"..label("Floor").." "..clean(first.z==nil and label("Unknown") or first.z).."\n"..
        label("Entry").." A "..clean(first.x)..", "..clean(first.y).."\n"..label("Exit").." B "..clean(last.x)..", "..clean(last.y).."\n"..
        label("Source road length in tiles").." "..clean(hasGeometry and Overlay.length(road) or label("Unavailable")).."\n"..
        label("A required section must be traversed in its permitted direction. Hard exclusions remain in force. This does not add an arrival stop.").."\n"..
        label("Map arrows preview the selected direction. A is entry and B is exit. Restrictions are checked by the route preview.").."\n"..
        label("Binding").." "..clean(binding or label("Not checked")).."\n"..purpose..(not hasGeometry and "\n"..label("Source geometry is unavailable. Choose a replacement road to edit the interval.") or ""))
    if sheet.actionButtons and not self.map then
        sheet.actionButtons[2]:setEnable(false); sheet.actionButtons[2].tooltip=label("Open the Atlas map to adjust handles. Numeric intervals remain available here.")
    end
    self.roadEdit=hasGeometry and {road=road,leg=legById[selectedLeg] or leg,direction=road.direction or prefs["route.roadDirection"],context=context} or nil
    if sheet.controls.direction then sheet.controls.direction.control.onChange=function(_,combo)
        if self.roadEdit then self.roadEdit.direction=sheet.controls.direction.field.options[combo.selected].value end
    end end
    if sheet.controls.leg then sheet.controls.leg.control.onChange=function(_,combo)
        local owner=legById[legs[combo.selected] and legs[combo.selected].value]
        if self.roadEdit then self.roadEdit.leg=owner end
        joins=joinChoices(owner)
        if sheet.controls.join then
            local control=sheet.controls.join.control
            control.options={}; control.selected=1; sheet.controls.join.field.options=joins
            for _,choice in ipairs(joins) do control:addOption(choice.label) end
        end
    end end
    if sheet.body and road.mode and not (context and context.resolveIndex) then
        local y=sheet.body:getScrollHeight()+8
        local width=math.min(sheet.body.width-24,math.max(180,getTextManager():MeasureStringX(UIFont.Small,label("Choose replacement road"))+24))
        local pick=button(sheet.body,"Choose replacement road",10,y,width,function()
            self:chooseRoad(leg,nil,function(source)
                local replacement=Overlay.section(source,nil,nil,prefs["route.roadSectionLength"])
                local function selected(key,fallback)
                    local item=sheet.controls[key]
                    return item and optionValue(item.field.options[item.control.selected]) or fallback
                end
                local owner=legById[selected("leg",selectedLeg)] or leg
                replacement.id=road.id; replacement.mode=selected("mode",road.mode); replacement.direction=selected("direction",road.direction)
                replacement.fromStopId=owner and owner.fromStopId or road.fromStopId; replacement.toStopId=owner and owner.toStopId or road.toStopId; replacement.order=road.order
                replacement.editScope=selected("scope",road.editScope); replacement.editJoin=selected("join",road.editJoin)
                replacement.anchor=currentAnchor(self,replacement.anchor)
                self:editRoad(replacement,owner,context)
            end)
        end)
        sheet.body:setScrollHeight(y+pick.height+10); sheet:autoGenerateJoypadButtonsLists()
    end
end

function Workspace:previewElements(preview)
    local current=self.app:view().preview
    if not current or current.id~=preview.id then self.status=label("This route preview changed. Reopen the review."); return end
    local context={previewId=preview.id}; local plan=preview.plan or {}; local rows={}
    for index,stop in ipairs(plan.stops or {}) do rows[#rows+1]={id="stop:"..stop.id,name=label("Edit stop %1",index).." | "..clean(stop.label or stop.id),subtitle=label("Candidate target and approach"),stop=stop,index=index} end
    for _,road in ipairs(plan.roads or {}) do rows[#rows+1]={id="road:"..road.id,name=label("Road choice").." | "..clean(road.label or road.id),subtitle=label(road.mode).." | "..label(road.direction),road=road} end
    rows[#rows+1]={id="preferences",name=label("Route preferences"),subtitle=label("Candidate origin, vehicle and restrictions")}
    rows[#rows+1]={id="blocks",name=label("Manual closures"),subtitle=label("Candidate no-go geometry")}
    self:browser("Edit route candidate",rows,function(row)
        if row.stop then self:editStop(row.stop,row.index,context)
        elseif row.road then self:editRoad(row.road,nil,context)
        elseif row.id=="preferences" then self:routePreferences(context)
        else self:showBlocks(context) end
    end,label("Candidate edits are recalculated before Apply. The current route and trip remain separate."),function() self:previewActions(); return false end)
end

function Workspace:reviewCoordinates(preview)
    local rows={}
    for index,issue in ipairs(preview.coordinateIssues or {}) do
        local identity=issue.roadId or issue.blockIndex
        for number,stop in ipairs(preview.plan.stops or {}) do if stop.id==issue.stopId then identity=stop.label or label("Stop %1",number); break end end
        rows[#rows+1]={id=tostring(index),name=label(coordinateNames[issue.kind] or issue.kind)..(identity and " | "..clean(identity) or ""),
            subtitle=label("Select current map coordinates before applying."),issue=issue,index=index}
    end
    self:browser("Review route coordinates",rows,function(row)
        local current=self.app:view().preview
        if not current or current.id~=preview.id then self.status=label("This route preview changed. Reopen the review."); return end
        local issue=row.issue; local context={previewId=preview.id,resolveIndex=row.index}; local plan=preview.plan
        if issue.kind=="roadAnchor" then
            for _,road in ipairs(plan.roads or {}) do if road.id==issue.roadId then context.savedRoad=road; break end end
            self:chooseRoad(nil,nil,function(road) self:editRoad(road,nil,context) end)
        elseif issue.kind=="block" then self:editBlock(plan.blocks[issue.blockIndex],issue.blockIndex,context)
        else
            local original
            if issue.kind=="origin" then original=plan.origin.point
            else for _,stop in ipairs(plan.stops or {}) do if stop.id==issue.stopId then original=issue.kind=="stopTarget" and stop.target or stop.approach; break end end end
            original=original or {}
            local actions={{label="Use these coordinates",run=function(v) return self:resolveCoordinate(context,{point={x=v.x,y=v.y,z=v.z}}) end},
                {label="Use player position",run=function()
                    local point=self.app:view().map and self.app:view().map.position
                    if not point then self.status=label("Current position is unavailable."); return false end
                    return self:resolveCoordinate(context,{point={x=point.x,y=point.y,z=point.z}})
                end},{label="Back to preview",run=function() self:previewActions(); return false end}}
            if issue.stopId then table.insert(actions,3,{label="Remove stop",run=function() return self:previewChange({type="removeStop",stopId=issue.stopId},nil,context) end}) end
            self:form("Choose current map coordinates",{{key="x",label="Current map X",value=original.x,type="number"},
                {key="y",label="Current map Y",value=original.y,type="number"},{key="z",label="Current map floor",value=original.z,type="number"}},actions,
                label(coordinateNames[issue.kind] or issue.kind).."\n"..label("Saved coordinates").." "..describe(original).."\n"..
                label("Explicitly choose tile coordinates on the current map. A saved coordinate is not automatically a valid location in this world."))
        end
    end,label("Review every incompatible target, approach, origin, road interval and closure before applying."),function() self:previewActions(); return false end)
end

function Workspace:addTripReview(sheet,plan)
    if not sheet.body then return end
    local view=self.app:view(); local execution=view.execution
    local scope=view.diagnostics and view.diagnostics.scope or plan.scope
    if not execution or execution.planId~=plan.id or scope and scope.id and execution.scopeId~=scope.id then return end
    local y=sheet.body:getScrollHeight()+8
    local width=math.min(sheet.body.width-24,math.max(180,getTextManager():MeasureStringX(UIFont.Small,label("Review changed trip"))+24))
    local review=button(sheet.body,"Review changed trip",10,y,width,function()
        if self:send({type="reviewResume"}) then self:previewActions() end
    end,label("Review changed intent and current feasibility. Apply leaves the trip paused; Resume is separate."))
    sheet.body:setScrollHeight(y+review.height+10); sheet:autoGenerateJoypadButtonsLists()
end

function Workspace:planActions()
    local plan=self.app:view().plan
    if not plan then self.status=label("Create a plan first."); return end
    self:browser("Plan actions",{
        {id="reverse",name=label("Reverse route"),subtitle=label("Preview directional constraints and dependencies")},
        {id="roads",name=label("Choose a road section"),subtitle=label("Must use, prefer, or avoid")},
        {id="metadata",name=label("Route notes and tags"),subtitle=clean(plan.name)},
        {id="settings",name=label("Route preferences"),subtitle=label("Explicit per-route overrides")},
        {id="blocks",name=label("Manual closures"),subtitle=label("Preview floor-specific no-go areas")},
        {id="travel",name=label("Travel estimates and evidence"),subtitle=label("Driving, dwell, steady motion and fuel remain separate")},
        {id="travelProposals",name=label("Travel source-review proposals"),subtitle=label("Review local evidence without changing route truth")},
        {id="alternatives",name=label("Route alternatives"),subtitle=label("Distinct feasible candidates and declared extra exclusions")},
        {id="import",name=label("Import data"),subtitle=label("Validate before applying")},
        {id="export",name=label("Export route"),subtitle=label("Review private data")},
        {id="waypoint",name=label("Add waypoint"),subtitle=label("Private floor-aware annotation")}},
        function(row)
            if row.id=="reverse" then self:send({type="previewEdit",edit={type="reverse"}}); self:closeSheet()
            elseif row.id=="roads" then self:chooseRoad()
            elseif row.id=="settings" then self:routePreferences()
            elseif row.id=="blocks" then self:showBlocks()
            elseif row.id=="travel" then self:showTravelEstimate()
            elseif row.id=="travelProposals" then self:showTravelProposals()
            elseif row.id=="alternatives" then self:showAlternatives()
            elseif row.id=="metadata" then self:form("Route details",{{key="notes",label="Notes",value=plan.notes},{key="tags",label="Tags",value=table.concat(plan.tags or {},",")}},
                {{label="Save details",run=function(v) local tags={}; for tag in v.tags:gmatch("[^,]+") do tags[#tags+1]=tag end; return self:send({type="setPlanMetadata",notes=v.notes,tags=tags}) end},{label="Cancel",run=function() end}})
            elseif row.id=="import" then self:importData()
            elseif row.id=="export" then self:exportData("plan",plan.id,"draft")
            elseif row.id=="waypoint" then self:waypoint() end
        end)
end

function Workspace:showBlocks(context)
    local plan=self:targetPlan(context)
    if not plan then self.status=label("Create a plan first."); return end
    local rows={{id="add",name=label("Add a closure"),subtitle=label("Circle or rectangle on an explicit floor")}}
    for index,block in ipairs(plan.blocks or {}) do
        rows[#rows+1]={id=tostring(index),name=block.label or label("Closure %1",index),subtitle=label("Floor").." "..clean(block.z==nil and label("Unknown") or block.z),block=block,index=index}
    end
    self:browser("Manual closures",rows,function(row) self:editBlock(row.block,row.index,context) end,
        label("Closures affect only this plan. Current runtime restrictions remain mandatory. Every change previews before Apply."))
end

function Workspace:editBlock(block,index,context)
    local plan=self:targetPlan(context); if not plan then return end
    local point=self.app:view().map and self.app:view().map.position or {}
    block=block or {x1=point.x,y1=point.y,x2=point.x and point.x+10,y2=point.y and point.y+10,z=point.z or 0}
    local function preview(replacement)
        if replacement and context and context.resolveIndex then return self:resolveCoordinate(context,{block=replacement}) end
        local blocks={}
        for position,value in ipairs(plan.blocks or {}) do
            if position~=index then blocks[#blocks+1]=value elseif replacement then blocks[#blocks+1]=replacement end
        end
        if not index and replacement then blocks[#blocks+1]=replacement end
        return self:previewChange({type="settings",settings={},blocks=blocks},nil,context)
    end
    if block.points or block.polygon then
        if context and context.resolveIndex then
            self:form("Review polygon coordinates",{},{{label="Use current map coordinates",run=function()
                local current=copyGeometry(block)
                local maps=self.app:view().diagnostics and self.app:view().diagnostics.scope and self.app:view().diagnostics.scope.maps
                current.mapId=maps
                for _,value in ipairs(current.points or current.polygon or {}) do value.mapId=maps end
                return self:resolveCoordinate(context,{block=current})
            end},{label="Remove closure",run=function() return preview(nil) end},{label="Back to preview",run=function() self:previewActions(); return false end}},
                label("Explicitly use this saved polygon on the current map, or remove it. This does not change the current route before Apply.").."\n"..label("Points").." "..tostring(#(block.points or block.polygon)).." | "..label("Floor").." "..clean(block.z==nil and label("All floors") or block.z))
            return
        end
        self:form("Imported polygon closure",{},{{label="Remove closure",run=function() return preview(nil) end},{label="Keep closure",run=function() end}},
            label("This saved polygon is retained exactly. Remove it explicitly to replace it with a circle or rectangle.")); return
    end
    self:form("Manual closure",{{key="label",label="Label",value=block.label or ""},
        {key="shape",label="Shape",value=block.radius and "circle" or "rectangle",options={"rectangle","circle"}},
        {key="x",label="Rectangle minimum X or circle center X",value=block.x1 or block.x,type="number"},
        {key="y",label="Rectangle minimum Y or circle center Y",value=block.y1 or block.y,type="number"},
        {key="x2",label="Rectangle maximum X",value=block.x2,type="number"},{key="y2",label="Rectangle maximum Y",value=block.y2,type="number"},
        {key="radius",label="Circle radius in tiles",value=block.radius or 10,type="number"},{key="z",label="Floor",value=block.z,type="number"}},
        {{label=context and context.resolveIndex and "Use current map coordinates" or "Preview closure",run=function(v)
            local function coordinate(value) return type(value)=="number" and value==value and math.abs(value)<=10000000 end
            if not coordinate(v.x) or not coordinate(v.y) or not coordinate(v.z) or v.z%1~=0 or v.z < -32 or v.z>64 or #v.label>256 then
                self.status=label("Enter finite coordinates, an integer floor, and a label within 256 bytes."); return false
            end
            local changed={label=v.label,z=v.z}
            if v.shape=="circle" then
                if not coordinate(v.radius) or v.radius<=0 then self.status=label("Enter a positive circle radius."); return false end
                changed.x=v.x; changed.y=v.y; changed.radius=v.radius
            else
                if not coordinate(v.x2) or not coordinate(v.y2) or v.x2<=v.x or v.y2<=v.y then self.status=label("Rectangle maxima must exceed their minima."); return false end
                changed.x1=v.x; changed.y1=v.y; changed.x2=v.x2; changed.y2=v.y2
            end
            return preview(changed)
        end},{label="Remove closure",run=function()
            if not index then self.status=label("This closure has not been added."); return false end
            return preview(nil)
        end},{label="Cancel",run=function() end}},label("The area is a hard no-go constraint when manual closures are enabled. Required road choices cannot bypass it."))
end

function Workspace:routePreferences(context)
    local view=self.app:view(); local plan=self:targetPlan(context); if context and not plan then return end; plan=plan or {}; local settings=plan.settings or {}; local effective=values(view)
    local fields={}; local policyKeys={}
    local initial={{"route.objective","objective","Objective"},{"route.highways","highways","Highway rule"},{"route.surface","surfaceRule","Surface rule"},{"route.allowUTurns","allowUTurns","U-turns"}}
    local function addField(spec,key,title)
        local options=spec.options
        if spec.type=="boolean" then options={{label="On",value=true},{label="Off",value=false}} end
        fields[#fields+1]={key=key,label=(title or spec.label)..(spec.units~="" and " ("..label(spec.units)..")" or ""),
            value=routeValue(settings,spec.key,effective[spec.key]),type=spec.type,options=options,description=spec.description}
        policyKeys[key]=spec.key
    end
    local included={}
    for _,entry in ipairs(initial) do addField(Settings.byKey[entry[1]],entry[2],entry[3]); included[entry[1]]=true end
    for _,spec in ipairs(Settings.schema) do
        if not included[spec.key] and (spec.group=="Route" and not ({["route.order"]=true,["route.recalculationScope"]=true,["route.roadMode"]=true,["route.roadDirection"]=true,["route.roadSectionLength"]=true,["route.maxStops"]=true})[spec.key]
            or spec.group=="Vehicle" and spec.key~="vehicle.autoDetect" or spec.group=="Navigation" and ({["navigation.arrivalRadius"]=true,["navigation.rerouteDistance"]=true,["navigation.rerouteDelay"]=true})[spec.key]) then addField(spec,spec.key) end
    end
    local regions={}
    for key,value in pairs(settings.excludedRegions or {}) do
        if type(key)=="number" then regions[#regions+1]=value elseif value then regions[#regions+1]=key end
    end
    table.sort(regions)
    fields[#fields+1]={key="excludedRegions",label="Excluded region IDs, comma separated",value=table.concat(regions,",")}
    local origin=plan.origin or {mode="current"}; local point=origin.point or view.map and view.map.position or {}
    fields[#fields+1]={key="originMode",label="Origin policy",value=origin.mode,options={{label="Current position",value="current"},{label="Fixed origin",value="fixed"}}}
    fields[#fields+1]={key="originX",label="Fixed origin X",value=point.x,type="number"}
    fields[#fields+1]={key="originY",label="Fixed origin Y",value=point.y,type="number"}
    fields[#fields+1]={key="originZ",label="Fixed origin floor",value=point.z or 0,type="number"}
    fields[#fields+1]={key="returnToOrigin",label="Return to origin",value=settings.returnToOrigin==true,options={{label="Last selected stop",value=false},{label="Return to origin",value=true}}}
    local vehiclePreference=plan.vehicleProfile and plan.vehicleProfile.preference
    if not vehiclePreference then vehiclePreference=routeValue(settings,"vehicle.autoDetect",effective["vehicle.autoDetect"])==false and "manual" or "current" end
    fields[#fields+1]={key="vehiclePreference",label="Vehicle preference",value=vehiclePreference,options={"current","manual","walking"}}
    self:form("Route preferences",fields,{{label="Preview preferences",run=function(v)
        local changes={}
        for field,key in pairs(policyKeys) do
            local valid,err=Settings.validate(key,v[field],effective)
            if not valid then self.status=label(Settings.byKey[key].label).." | "..clean(err); return false end
            changes[key]=v[field]
            if routeAliases[key] then changes[routeAliases[key]]=v[field] end
        end
        local originEdit={mode=v.originMode}
        if v.originMode=="fixed" then
            if not v.originX or not v.originY or not v.originZ then self.status=label("Enter a complete fixed origin."); return false end
            originEdit.point={x=v.originX,y=v.originY,z=v.originZ,mapId=origin.point and origin.point.mapId}
        end
        if v.vehiclePreference=="manual" then
            if not v["vehicle.manualProfile"] or v["vehicle.manualProfile"]:match("^%s*$") then self.status=label("Choose a manual vehicle script before using a manual profile."); return false end
            changes["vehicle.autoDetect"]=false
        elseif v.vehiclePreference=="current" then changes["vehicle.autoDetect"]=true
        else changes["vehicle.autoDetect"]=false end
        changes.returnToOrigin=v.returnToOrigin
        local regions={}; for region in (v.excludedRegions or ""):gmatch("[^,%s]+") do regions[#regions+1]=region end
        changes.excludedRegions=regions
        local vehicle={}; for key,value in pairs(plan.vehicleProfile or {}) do vehicle[key]=value end; vehicle.preference=v.vehiclePreference
        return self:previewChange({type="settings",settings=changes,origin=originEdit,vehicleProfile=vehicle},nil,context)
    end},{label="Cancel",run=function() end}},label("These preferences belong only to this route. Preview checks current restrictions before Apply. Origin, return, vehicle assumptions, turn penalties, evidence layers, and balanced weights remain explicit.").."\n"..
        label("A preference may be outweighed. A prohibition cannot be silently relaxed. Estimates require usable evidence."))
end

function Workspace:startTrip()
    local plan=self.app:view().plan
    if not plan then self.status=label("Create and calculate a plan first."); return end
    local options={}
    for _,stop in ipairs(plan.stops or {}) do options[#options+1]={label=stop.label or stop.id,value=stop.id} end
    local defaultMode=values(self.app:view())["library.startMode"] or "new"
    local actions={{label="Start new trip",run=function() return self:send({type="startTrip",mode="new"}) end},
        {label="Resume this trip",run=function() return self:send({type="startTrip",mode="resume"}) end}}
    if defaultMode=="resume" then actions[1],actions[2]=actions[2],actions[1] end
    actions[#actions+1]={label="From selected stop",run=function(v) return self:send({type="startTrip",mode="selected",stopId=v.stopId}) end}
    table.insert(options,1,{label="Choose a starting stop",value="choose"})
    local selectedAction=actions[#actions]
    selectedAction.run=function(v)
        if v.stopId=="choose" then self.status=label("Choose a starting stop."); return false end
        return self:send({type="startTrip",mode="selected",stopId=v.stopId})
    end
    local sheet=self:form("Start guidance",{{key="stopId",label="Selected starting stop",value="choose",options=options}},actions,
        label("New trip resets execution progress. Resume retains eligible progress and recalculates from the current position. Neither marks loot objectives complete."))
    self:addTripReview(sheet,plan)
end

function Workspace:waypoint(existing,point)
    local view=self.app:view()
    if existing then
        for _,authored in ipairs(view.waypoints or {}) do if authored.id==existing.id then existing=authored; break end end
    end
    local properties=existing and existing.properties or {}
    point=point or existing and existing.point or view.map and view.map.position or {}
    self:form(existing and "Edit waypoint" or "Add waypoint",{{key="name",label="Name",value=existing and existing.name or ""},{key="note",label="Note",value=existing and (existing.note or properties.note) or ""},
        {key="x",label="X",value=point.x,type="number"},{key="y",label="Y",value=point.y,type="number"},{key="z",label="Floor",value=point.z or 0,type="number"},
        {key="tags",label="Tags",value=existing and table.concat(existing.tags or properties.tags or {},",") or ""},
        {key="collection",label="Folder or collection",value=existing and existing.collection or ""},
        {key="visible",label="Visibility",value=not existing or existing.visible~=false,options={{label="Visible",value=true},{label="Hidden",value=false}}}},
        {{label="Save waypoint",run=function(v)
            if not v.x or not v.y or not v.z then self.status=label("Enter valid coordinates."); return false end
            local tags={}; for tag in v.tags:gmatch("[^,]+") do tags[#tags+1]=tag end
            return self:send({type=existing and "editWaypoint" or "addWaypoint",id=existing and existing.id,name=v.name,note=v.note,point={x=v.x,y=v.y,z=v.z},tags=tags,collection=v.collection,visible=v.visible})
        end},{label="Cancel",run=function() end}},label("Waypoints are private annotations. They do not change native map notes."))
end

function Workspace:inspectorActions()
    local view=self.app:view(); local item=view.inspector
    if item and item.entity then item=item.entity end
    if not item then self:waypoint(); return end
    if item.kind=="road" or item.anchor then self:editRoad(item.road or item); return end
    if item.kind=="leg" then self:editLeg(item); return end
    if item.kind=="stop" then self:editStop(item.stop or item,item.index or 1); return end
    local p=item.properties or {}
    local rows={{id="details",name=label("Full evidence and memory details"),subtitle=label("Source, applicability, age, uncertainty, and changes")},
        {id="route",name=label("Route to this result"),subtitle=label("Choose origin and objective")},
        {id="select",name=label("Select this result"),subtitle=label("Keep it in the selection tray")},
        {id="show",name=label("Show on map"),subtitle=label("Keep guidance stopped")},
        {id="waypoint",name=label("Save waypoint here"),subtitle=label("Private annotation")}}
    if p.memoryId then
        rows[#rows+1]={id="complete",name=label(p.manualComplete and "Clear manual completion" or "Mark manually complete"),subtitle=label("Does not mean empty or restocked")}
        rows[#rows+1]={id="exclude",name=label(p.excluded and "Include in memory learning" or "Exclude from memory learning"),subtitle=label("Keep observation history")}
        rows[#rows+1]={id="memoryNote",name=label("Notes, bookmark, and reminder"),subtitle=label("Private memory annotations")}
    end
    if item.kind=="waypoint" then rows[#rows+1]={id="editWaypoint",name=label("Edit waypoint"),subtitle=label("Name, note, floor, tags, visibility")}; rows[#rows+1]={id="deleteWaypoint",name=label("Delete waypoint"),subtitle=label("Requires confirmation")} end
    self:browser(item.name or item.id,rows,function(row)
        if row.id=="details" then self:form(item.name or item.id,{},{{label="Close",run=function() end}},self.inspectorText or "",600)
        elseif row.id=="route" then self:createRoute({item.id})
        elseif row.id=="select" then self:send({type="select",ids={item.id},selected=true}); self:closeSheet()
        elseif row.id=="show" then self:prepareLocations("showSelection",{item.id})
        elseif row.id=="waypoint" then self:prepareLocations("waypoint",{item.id})
        elseif row.id=="complete" then self:send({type="manualMemoryComplete",memoryId=p.memoryId,complete=not p.manualComplete}); self:closeSheet()
        elseif row.id=="exclude" then self:send({type="excludeMemory",memoryId=p.memoryId,excluded=not p.excluded}); self:closeSheet()
        elseif row.id=="memoryNote" then self:form("Memory annotations",{{key="note",label="Note",value=p.note},
            {key="bookmark",label="Bookmark",value=p.bookmark==true,options={{label="Yes",value=true},{label="No",value=false}}},
            {key="ownStorage",label="My own storage",value=p.ownStorage==true,options={{label="Yes",value=true},{label="No",value=false}}},
            {key="reminder",label="Reminder at game hours, blank for none",value=p.reminderGameHours,type="number",readOnly=p.remindersEnabled==false}},
            {{label="Save",run=function(v)
                local reminder
                if p.remindersEnabled~=false then reminder=v.reminder or false end
                return self:send({type="annotateMemory",memoryId=p.memoryId,note=v.note,bookmark=v.bookmark,ownStorage=v.ownStorage,reminderGameHours=reminder})
            end},
            {label="Cancel",run=function() end}},label("A reminder proposes a revisit. It does not confirm new contents."))
        elseif row.id=="editWaypoint" then self:waypoint(item)
        elseif row.id=="deleteWaypoint" then self:confirm("Delete waypoint",clean(item.name),function() return self:send({type="deleteWaypoint",id=item.id}) end) end
    end)
end

local travelReasons={
    route_unavailable="A feasible route is required.",whole_route_held_out_calibration_required="Whole-route held-out calibration is required.",
    comparable_held_out_routes_unavailable="Comparable held-out trips are unavailable.",
    chosen_or_stable_cruise_unavailable="No chosen or stable cruising speed is available."
}

local function travelDescription(estimate)
    estimate=estimate or {}
    local units=estimate.fuelUnits or label("Units unavailable")
    local function number(value) return type(value)=="number" and string.format("%.1f",value) or label("Unavailable") end
    local text=label("Expected driving active-wall seconds").." "..number(estimate.expectedSeconds).."\n"..
        label("Steady-motion active-wall seconds").." "..number(estimate.steadyMotion and estimate.steadyMotion.seconds).."\n"..
        label("Planned dwell seconds").." "..number(estimate.plannedDwellSeconds).."\n"..
        label("Including planned dwell seconds").." "..number(estimate.includingDwellSeconds).."\n"..
        label("Expected fuel").." "..number(estimate.expectedFuel).." "..clean(units)
    if estimate.steadyMotion and estimate.steadyMotion.assumptions then text=text.."\n"..label("Steady-motion assumptions").." "..clean(estimate.steadyMotion.assumptions) end
    for _,entry in ipairs({{estimate.uncertainty,"Historical same-context driving range","active-wall seconds"},{estimate.fuelUncertainty,"Historical same-context fuel range",units}}) do
        local interval=entry[1]
        if interval then
            text=text.."\n"..label(entry[2]).." "..number(interval.lower).." to "..number(interval.upper).." "..label(entry[3]).."\n"..
                label("Held-out observations").." "..clean(interval.count).." | "..label("Future coverage unverified")
        end
    end
    if estimate.uncertainty or estimate.fuelUncertainty then text=text.."\n"..label("These ranges summarize comparable held-out trip errors. They are not calibrated future coverage guarantees.") end
    if estimate.uncertaintyReason then text=text.."\n"..label("Uncertainty unavailable").." | "..label(travelReasons[estimate.uncertaintyReason] or estimate.uncertaintyReason) end
    return text
end

function Workspace:showTravelEstimate()
    local view=self.app:view(); local estimate=view.travelEstimate or {}
    local text=label("Current route estimate").."\n"..travelDescription(estimate)
    if view.travel and view.travel.fuelSource then text=text.."\n"..label("Fuel source").." "..clean(view.travel.fuelSource) end
    if view.travel and view.travel.fuelEvidence then text=text.."\n"..label("Fuel evidence").." "..describe(view.travel.fuelEvidence) end
    self:form("Travel estimates and evidence",{},{{label="Source-review proposals",run=function() self:showTravelProposals(); return false end},{label="Close",run=function() end}},text,600)
end

function Workspace:showTravelProposals()
    local view=self.app:view(); local rows={}; local status=view.travelProposalStatus or {}
    for _,proposal in ipairs(view.travelProposals or {}) do
        rows[#rows+1]={id=proposal.id,name=clean(proposal.summary or proposal.kind or proposal.id),
            subtitle=label(proposal.status or "Unknown").." | "..clean(proposal.observations).." "..label("observations").." | "..clean(proposal.sessionCount).." "..label("sessions"),proposal=proposal}
    end
    local description=label("Acceptance records a local source-review note. It changes no graph truth, hard constraints, risk or plans.").."\n"..
        label("Proposal history is bounded. Older unaccepted groups can be replaced. Accepted notes are preserved.")
    if (status.notRetained or 0)>0 then description=description.."\n"..label("Encounters not retained").." "..clean(status.notRetained) end
    self:browser("Travel source-review proposals",rows,function(row)
        local proposal=row.proposal; local point=proposal.point or {}
        local detail=clean(proposal.summary).."\n"..label("Status").." "..label(proposal.status).."\n"..
            label("Observations").." "..clean(proposal.observations).." | "..label("Sessions").." "..clean(proposal.sessionCount).."\n"..
            label("Road").." "..clean(proposal.roadId).." | "..label("Target road or stop").." "..clean(proposal.targetRoadId or proposal.stopId).."\n"..
            label("Coordinates").." "..clean(point.x)..", "..clean(point.y).." | "..label("Floor").." "..clean(point.z).."\n"..
            label("Acceptance records a local source-review note. It changes no graph truth, hard constraints, risk or plans.")
        for _,evidence in ipairs(proposal.evidence or {}) do detail=detail.."\n"..label("Evidence").." "..describe(evidence) end
        local function review(decision)
            if proposal.status~="proposed" then self.status=label("This proposal has already been reviewed."); return false end
            return self:send({type="resolveTravelProposal",id=proposal.id,decision=decision})
        end
        local sheet=self:form("Review travel evidence",{},{{label="Accept as local note",run=function() return review("accept") end},
            {label="Reject proposal",run=function() return review("reject") end},{label="Back",run=function() self:showTravelProposals(); return false end}},detail,600)
        if sheet.actionButtons then sheet.actionButtons[1]:setEnable(proposal.status=="proposed"); sheet.actionButtons[2]:setEnable(proposal.status=="proposed") end
    end,description)
end

function Workspace:showNavigation()
    local view=self.app:view(); local g=view.guidance or {}; local e=view.execution or {}
    local linesText=label("Trip status").." "..clean(e.status or g.status or "No active trip").."\n"..label("Remaining distance").." "..distance(view,g.remainingDistanceTiles).."\n"..
        clean(g.warning).."\n"..label("Arrival does not confirm that an inspection or acquisition objective is complete.")
    local calculation=view.plan and view.plan.calculation or {}
    for _,conflict in ipairs(calculation.conflicts or {}) do
        linesText=linesText.."\n"..clean(type(conflict)=="table" and (conflict.message or conflict.code) or conflict)
        if type(conflict)=="table" then
            for _,resolution in ipairs(conflict.resolutions or {}) do linesText=linesText.."\n"..label("Resolution").." | "..label(resolution) end
        end
    end
    local fuelUnits=g.fuelUnits or g.departureEstimate and g.departureEstimate.fuelUnits
    linesText=linesText.."\n"..travelDescription({expectedSeconds=g.expectedDrivingSeconds,expectedFuel=g.expectedFuel,fuelUnits=fuelUnits,
        plannedDwellSeconds=g.plannedDwellSeconds,includingDwellSeconds=g.includingDwellSeconds,
        steadyMotion={seconds=g.steadyMotionSeconds,assumptions=g.steadyMotionAssumptions},uncertainty=g.uncertainty,fuelUncertainty=g.fuelUncertainty,uncertaintyReason=g.uncertaintyReason})
    if g.departureEstimate then linesText=linesText.."\n\n"..label("Departure estimate, not a remaining-route interval").."\n"..travelDescription(g.departureEstimate) end
    local actions={{label="Apply view",run=function(v) self:send({type="setSetting",key="map.orientation",value=v.orientation,scope="session"}); return self:send({type="setSetting",key="navigation.follow",value=v.follow,scope="session"}) end},
        {label="Resume",run=function() return self:send({type="resumeTrip"}) end},
        {label="Skip stop",run=function() return self:send({type="skipStop",stopId=e.currentStopId}) end},
        {label="Confirm objective",run=function() return self:send({type="completeObjective",stopId=e.currentStopId}) end}}
    if view.departure or calculation.departureReceipt then actions[#actions+1]={label=view.departure and "Choose departure road" or "Change departure road",run=function()
        if view.departure then self:departureChoice() else self:changeDeparture() end
        return false
    end} end
    local sheet=self:form("Navigation",{{key="orientation",label="Display orientation",value=values(view)["map.orientation"],options={"native","north","heading","isometric"}},
        {key="follow",label="Map follow",value=values(view)["navigation.follow"],options={"follow","browse"}}},
        actions,linesText)
    if sheet.body then
        local y=sheet.body:getScrollHeight()+8
        local width=math.min(sheet.body.width-24,math.max(180,getTextManager():MeasureStringX(UIFont.Small,label("Travel estimates and evidence"))+24))
        local details=button(sheet.body,"Travel estimates and evidence",10,y,width,function() self:showTravelEstimate() end)
        sheet.body:setScrollHeight(y+details.height+10); sheet:autoGenerateJoypadButtonsLists()
    end
end

function Workspace:recenter()
    local view=self.app:view(); local point=view.map and view.map.position
    if point and self.map.mapAPI then self.map.mapAPI:centerOn(point.x,point.y) end
end

function Workspace:drawGuidance(panel)
    ISPanelJoypad.prerender(panel)
    local view=self.app:view(); local g=view.guidance or {}
    local body=panel.atlasGuidanceBody
    local target=body or panel
    local rows=body and panel.atlasGuidanceRows or guidanceContent(self,view,panel.width-104)
    if body then
        local focus=panel.joyfocus
        if focus and ownsJoypadFocus(panel,focus) and body:getScrollHeight()>body.height then
            body.joyfocus=focus; body:doRightJoystickScrolling(0,getTextManager():getFontHeight(UIFont.Small)); body.joyfocus=nil
        end
        body:setStencilRect(1,1,body.width-2,body.height-2)
    end
    for _,row in ipairs(rows) do
        local color=row.color
        target:drawText(row.text,body and 6 or 14,row.y+(body and 0 or 4),color[1],color[2],color[3],1,row.font)
    end
    if body then body:clearStencilRect() end
    local bearing=g.relativeBearingDegrees
    if bearing then
        local orientation=values(view)["map.orientation"]
        local angle=math.rad(bearing+((orientation=="north" or orientation=="isometric") and (g.headingDegrees or 0)+90 or 0))
        local dx,dy=math.sin(angle)*18,-math.cos(angle)*18
        if orientation=="isometric" then dx,dy=(dx-dy)*0.7,(dx+dy)*0.35 end
        local cx,cy=panel.width-38,48
        panel:drawLine2(cx-dx,cy-dy,cx+dx,cy+dy,1,C.accent[1],C.accent[2],C.accent[3])
        panel:drawLine2(cx+dx,cy+dy,cx+dx*0.4-dy*0.4,cy+dy*0.4+dx*0.4,1,C.accent[1],C.accent[2],C.accent[3])
        panel:drawLine2(cx+dx,cy+dy,cx+dx*0.4+dy*0.4,cy+dy*0.4-dx*0.4,1,C.accent[1],C.accent[2],C.accent[3])
    end
end

function Workspace:previewActions()
    local preview=self.app:view().preview
    if not preview then return end
    local calculation=preview.calculation or {}; local conflicts={}
    for _,conflict in ipairs(preview.conflicts or calculation.conflicts or {}) do
        conflicts[#conflicts+1]=clean(type(conflict)=="table" and (conflict.message or conflict.code) or conflict)
        if type(conflict)=="table" then
            for _,resolution in ipairs(conflict.resolutions or {}) do conflicts[#conflicts+1]=label("Resolution").." | "..label(resolution) end
        end
    end
    local old=self.app:view().plan and self.app:view().plan.calculation or {}
    local candidate=preview.plan or {}
    local description=label("Status").." "..clean(preview.status).."\n"..clean(preview.summary).."\n"..label("Route").." "..clean(candidate.name).."\n"..label("Changed legs").." "..table.concat(preview.changedLegIds or {},", ")
    for _,metric in ipairs({{"distanceTiles","Distance"},{"expectedSeconds","Estimated driving seconds"},{"fuel","Estimated fuel"}}) do
        local before,after=old[metric[1]],calculation[metric[1]]
        if metric[1]=="distanceTiles" then before=distance(self.app:view(),before);after=distance(self.app:view(),after) end
        description=description.."\n"..label(metric[2]).." "..clean(before or "Unavailable").." > "..clean(after or "Unavailable")
    end
    if preview.kind=="load" and not preview.calculation then description=description.."\n"..label("Resolve coordinate review and current feasibility before applying this candidate.") end
    if candidate.origin then description=description.."\n"..label("Origin").." "..describe(candidate.origin) end
    if calculation.departureReceipt then description=description.."\n"..label("Temporary departure road").." "..clean(calculation.departureReceipt.label or calculation.departureReceipt.roadId) end
    local scope=calculation.scope or preview.scope or {}; local boundaries=calculation.boundaries or {}
    local scopeNames={approach="Approach only",selectedLeg="Selected leg",fromStop="From this row onward",remaining="Remaining route",all="Entire route"}
    description=description.."\n"..label("Recalculation scope").." "..label(scopeNames[scope.kind] or scope.kind or "Entire route")
    local function coordinates(point)
        if not point then return label("Not calculated") end
        return clean(point.x)..", "..clean(point.y).." | "..label("Floor").." "..clean(point.z==nil and label("Unknown") or point.z)
    end
    local join=boundaries.join
    description=description.."\n"..label("Actual start").." "..coordinates(boundaries.start)
    description=description.."\n"..label("Retained join").." "..(join and coordinates(join) or calculation.feasible and not boundaries.retainedOutgoing and label("No retained suffix boundary") or label("Not calculated"))
    if not join and scope.retainedJoin then description=description.."\n"..label("Requested join").." "..coordinates(scope.retainedJoin.point) end
    if boundaries.joinIncoming or boundaries.retainedOutgoing then description=description.."\n"..label("The retained direction at the join remains required.") end
    local exactnessNames={best_within_retained_route="Best within the retained route",optimal_within_graph_for_fixed_stop_order="Optimal within the current graph and fixed stop order",heuristic_relocation="Heuristic order preview"}
    if calculation.exactness then description=description.."\n"..label("Exactness").." "..label(exactnessNames[calculation.exactness] or calculation.exactness) end
    if calculation.priorityPolicy then description=description.."\n"..label("Optimize priority policy").." "..describe(calculation.priorityPolicy).."\n"..label("Weighted stop position").." "..clean(calculation.priorityScore) end
    description=description.."\n\n"..tostring(#(candidate.stops or {})).." "..label("stops")
    for i,stop in ipairs(candidate.stops or {}) do
        local point=stop.target or {}
        description=description.."\n"..tostring(i)..". "..clean(stop.label or stop.id).." | "..clean(point.x)..", "..clean(point.y).." | "..label("Floor").." "..clean(point.z)..(stop.locked and " | "..label("Locked") or "")
    end
    description=description.."\n\n"..tostring(#(candidate.roads or {})).." "..label("road choices")
    for _,road in ipairs(candidate.roads or {}) do
        local anchor=road.anchor or {}
        description=description.."\n"..clean(road.mode).." | "..clean(road.direction).." | "..clean(road.fromStopId).." > "..clean(road.toStopId).." | "..clean(anchor.sourceId or road.id).." | "..label("Binding").." "..clean(road.binding or "not checked")
        if anchor.entry and anchor.exit then description=description.."\n"..label("Entry").." "..describe(anchor.entry).." | "..label("Exit").." "..describe(anchor.exit) end
    end
    local preferences=candidate.settings or {}
    description=description.."\n\n"..label("Route preferences")
    local current=values(self.app:view())
    for _,spec in ipairs(Settings.schema) do
        if spec.group=="Route" or spec.group=="Vehicle" or spec.group=="Navigation" then
            local value=routeValue(preferences,spec.key,current[spec.key])
            description=description.."\n"..label(spec.label).." "..clean(value)..(spec.units~="" and " "..label(spec.units) or "")
        end
    end
    description=description.."\n"..label("Return to origin").." "..clean(preferences.returnToOrigin==true).."\n"..
        label("Vehicle preference").." "..clean(candidate.vehicleProfile and candidate.vehicleProfile.preference or "current").."\n"..
        label("Manual closures").." "..tostring(#(candidate.blocks or {})).."\n"..label("Excluded regions").." "..describe(preferences.excludedRegions or {})
    if preview.kind=="load" then description=description.."\n\n"..label("Saved versus current preferences").."\n"..preferenceComparison(candidate,current) end
    for _,warning in ipairs(preview.warnings or {}) do description=description.."\n"..label("Compatibility warning").." "..(type(warning)=="table" and clean(warning.message or warning.reason or warning.code or describe(warning)) or clean(warning)) end
    if preview.edited then description=description.."\n"..label("This candidate has unsaved planning edits.") end
    local issues=preview.coordinateIssues or {}
    if #issues>0 then
        description=description.."\n\n"..label("Coordinates requiring review").." "..tostring(#issues)
        for _,issue in ipairs(issues) do description=description.."\n"..label(coordinateNames[issue.kind] or issue.kind).." | "..label("Select current map coordinates before applying.") end
    end
    local reconciliation=preview.reconciliation
    if reconciliation then
        description=description.."\n\n"..label("Trip reconciliation")
        for _,entry in ipairs({{"preservedStops","Unchanged stop intent"},{"resetStops","Changed stop intent"},{"preservedRoads","Unchanged road intent"},{"resetRoads","Changed road intent"}}) do
            description=description.."\n"..label(entry[2]).." "..tostring(#(reconciliation[entry[1]] or {}))
        end
        description=description.."\n"..label("Archived objective completions").." "..tostring(reconciliation.archivedObjectives or 0).."\n"..
            label("Intent matches do not count completed visits or traversals. Apply keeps guidance paused. Resume is a separate action.")
        if reconciliation.missingIntent then description=description.."\n"..label("Prior intent metadata is missing. Unproven progress is not transferred.") end
    end
    for _,omission in ipairs(calculation.softPreferencesOmitted or {}) do description=description.."\n"..label("Omitted preference").." "..clean(omission.message or omission.reason or omission.choiceId or omission) end
    description=description.."\n"..table.concat(conflicts,"\n")
    local recalculate=(preview.kind=="load" or preview.kind=="append") and #issues==0 and (preview.status=="waiting" or preview.status=="stale" or preview.status=="conflict")
    local actions={{label=recalculate and "Check feasibility" or "Apply",run=function()
        if recalculate then
            if self:send({type="calculate",previewId=preview.id}) then self:previewActions() end
            return false
        end
        if preview.status~="ready" or #conflicts>0 then self.status=label("Resolve conflicts or wait for calculation before applying."); return false end
        return self:send({type="applyPreview",previewId=preview.id})
    end},{label=#issues>0 and "Review coordinates" or "Show on map",run=function()
        if #issues>0 then self:reviewCoordinates(preview); return false end
        if installs[self.app] and installs[self.app].optionsHost==self then
            if not ISWorldMap.IsAllowed() then self.status=label("The native full map is unavailable. The candidate remains available for review."); return false end
            self:closeSheet(); UI.open(self.app); return false
        end
    end},{label="Cancel",run=function() return self:send({type="cancelPreview",previewId=preview.id}) end},
    {label="Edit route",run=function()
        if preview.kind=="load" or preview.kind=="append" then self:previewElements(preview) else self:planActions() end
        return false
    end}}
    if preview.kind~="load" and preview.kind~="append" and preview.kind~="resume" then table.insert(actions,4,{label="Undo",run=function() return self:send({type="undo"}) end}) end
    if self.app:view().previewDeparture or calculation.departureReceipt then actions[#actions+1]={label=self.app:view().previewDeparture and "Choose departure road" or "Change departure road",run=function()
        if self.app:view().previewDeparture then self:departureChoice(preview.id) else self:changeDeparture(preview.id) end
        return false
    end} end
    local sheet=self:form("Route revision preview",{},actions,description,450)
    self.routeReviewSheet=sheet; self.routeNotice={id=preview.id,status=preview.status,signature=calculation.signature}
    if sheet.actionButtons then sheet.actionButtons[1]:setEnable(recalculate or preview.status=="ready" and #conflicts==0) end
end

function Workspace:changePage(delta)
    local results=self.app:view().results or {}
    if results.page then
        local page=math.max(1,math.min(results.pageCount or 1,results.page+delta))
        if page~=results.page then return self:send({type="queryPage",page=page}) end
        return true
    end
    self.page=math.max(1,(self.page or 1)+delta); self.lastRevision=-1
end

function Workspace:selectResultPage()
    local results=self.app:view().results or {}
    if results.pagePending then self.status=label("Loading results page. Wait before choosing a result."); return false end
    local ids={}; for _,row in ipairs(self.list.rows) do ids[#ids+1]=row.id end
    return self:send({type="selectPage",ids=ids,page=results.page or self.page,pageSize=results.pageSize})
end

function Workspace:sync()
    local view=self.app:view(); local currentMode=lower(mode(view)); local results=view.results or {}; local plan=view.plan
    if self.savedQueryReviewSheet and self.sheet==self.savedQueryReviewSheet and not view.savedQueryPreview then self:closeSheet() end
    self:selectionDetails(view)
    local prefs=values(view)
    local submission=self.querySubmission
    local awaitingSubmission=submission and not ((view.revision or 0)>submission.revision and (results.text or results.query or "")==submission.text)
    if submission and not awaitingSubmission then self.querySubmission=nil end
    local layoutSignature=tostring(prefs["map.panelWidth"])..":"..tostring(prefs["map.inspectorWidth"])
    if self.layoutSignature~=layoutSignature then self.layoutSignature=layoutSignature; self:layout() end
    local scopeKind=view.effectiveQueryScope and view.effectiveQueryScope.kind or prefs["search.scope"] or "entity"
    local scopeTitle=scopeKind=="area" and "Area group coverage" or scopeKind=="entity" and view.effectiveQueryScope and view.effectiveQueryScope.area and "Nearby entities" or scopeKind
    self.scopeChip:setTitle(fitText(label(scopeTitle),128))
    self.scopeChip.tooltip=label(scopeTitle)
    self.tripArrived=0; self.tripTotal=#(plan and plan.stops or {})
    for _,stop in ipairs(plan and plan.stops or {}) do if (view.execution and view.execution.reached or {})[stop.id] then self.tripArrived=self.tripArrived+1 end end
    local selecting=view.selection or {}; local rows={}
    if currentMode=="memory" then
        for _,record in ipairs(array(view.memory and (view.memory.rows or view.memory))) do rows[#rows+1]=record end
        self.list.kind="memory"
    else rows=array(results.rows); self.list.kind="results" end
    local queryText=results.text or ""
    if queryText~=self.lastPageQuery then self.page=1; self.lastPageQuery=queryText end
    local pageSize=results.pageSize or prefs["search.pageSize"] or 100
    local paged=results.page~=nil
    local pages=paged and math.max(1,results.pageCount or 1) or math.max(1,math.ceil(#rows/pageSize))
    self.page=paged and results.page or math.min(self.page or 1,pages)
    local pageRows={}
    if not results.pagePending then
        if paged then pageRows=rows
        else for i=(self.page-1)*pageSize+1,math.min(self.page*pageSize,#rows) do pageRows[#pageRows+1]=rows[i] end end
    end
    self.list.emptyText=results.pagePending and "Loading results page." or results.pending and "Searching..." or nil
    self.list:setRows(pageRows); self.pagePrev:setEnable(self.page>1); self.pageNext:setEnable(self.page<pages)
    self.pageSelect:setEnable(not results.pagePending and #pageRows>0)
    local countText=clean(paged and results.total or currentMode=="memory" and #rows or results.total or #rows).." "..label(currentMode=="memory" and "memory records" or "results").." | "..tostring(self.page).."/"..tostring(pages)..(results.partial and " | "..label("Partial") or "")..((results.unknown or 0)>0 and " | "..tostring(results.unknown).." "..label("unknown") or "")..(results.error and " | "..label("Last valid results") or "")
    if results.pagePending then countText=countText.." | "..label("Loading results page.")
    elseif results.pending then countText=countText.." | "..label("Searching...") end
    self.resultCount:setName(fitText(countText,self.left.width-24)); self.resultCount.tooltip=countText
    local hiddenText=selecting.hiddenCountPending and label("Counting hidden selections") or tostring(selecting.hiddenCount or 0).." "..label("hidden by current filters")
    self.selectionLabel:setName(tostring(selecting.count or 0).." "..label("selected").." | "..hiddenText)
    if not awaitingSubmission and not self.search:isFocused() and self.pendingText==nil and type(results.text or results.query)=="string" then
        local queryText=results.text or results.query
        if self.search:getText()~=queryText then self.search:setText(queryText); self.pendingText=nil; self.searchChanged=false; self.lastObservedText=queryText end
    end
    self.rightLines={}
    local planning=currentMode=="plan"
    self.routeList:setVisible(planning)
    for _,tool in ipairs(self.routeTools) do tool:setVisible(planning) end
    self.inspectButton:setTitle(label(planning and "Review preview" or "Actions"))
    self.inspectButton:setEnable(not planning or view.preview~=nil)
    self.inspectButton.tooltip=planning and not view.preview and label("Edit a stop, road, or preferences to create a preview.") or nil
    if planning then
        self.rightLines={clean(plan and plan.name or label("No plan"))..(plan and plan.dirty and " *" or "")}
        local displayed,previewId=self:editPlan(view)
        local routeRows={}; local calculation=previewId and view.preview.calculation or not previewId and plan and plan.calculation or {}; local legs={}
        local departure=previewId and view.previewDeparture or not previewId and view.departure
        if departure or calculation.departureReceipt then
            local receipt=calculation.departureReceipt
            routeRows[#routeRows+1]={id="departure",kind="departure",previewId=previewId,selected=receipt~=nil,
                name=label(departure and "Choose departure road" or "Change departure road"),
                subtitle=receipt and clean(receipt.label or receipt.roadId).." | "..label("Temporary for this departure") or label("Review the actual nearby road before calculating")}
        end
        if previewId then self.rightLines[#self.rightLines+1]=label("Pending order preview. Apply or cancel explicitly.") end
        plan=displayed
        for _,leg in ipairs(calculation.legs or {}) do legs[leg.toStopId]=leg end
        for i,stop in ipairs(plan and plan.stops or {}) do
            local roadCount=0; for _,road in ipairs(plan.roads or {}) do if road.toStopId==stop.id then roadCount=roadCount+1 end end
            local leg=legs[stop.id]
            if leg then routeRows[#routeRows+1]={id=leg.id,kind="leg",label=label("Travel leg"),subtitle=distance(view,leg.distanceTiles).." | "..tostring(roadCount).." "..label("road choices"),leg=leg,insertIndex=i} end
            for _,road in ipairs(plan.roads or {}) do
                if road.toStopId==stop.id then routeRows[#routeRows+1]={id=road.id,kind="road",name=label(road.mode).." | "..clean(road.label or road.anchor and road.anchor.contextSignature or road.id),
                    subtitle=label(road.direction).." | "..label(road.binding or "Needs review"),road=road,leg=leg} end
            end
            routeRows[#routeRows+1]={id=stop.id,kind="stop",name=stop.label or stop.id,subtitle=(stop.locked and label("Locked").." | " or "")..(stop.optional and label("Optional") or label("Required")),stop=stop,stopIndex=i}
            local execution=view.execution or {}; local row=routeRows[#routeRows]
            if (stop.priority or 0)>0 then row.subtitle=row.subtitle.." | "..label("Priority").." "..clean(stop.priority) end
            local approachConflict=false
            for _,conflict in ipairs(calculation.conflicts or {}) do if conflict.code=="approach_required" and conflict.stopId==stop.id then approachConflict=true end end
            if approachConflict or stop.approachRequired and stop.approachReviewed~=true then row.subtitle=row.subtitle.." | "..label("Approach needs review") end
            if (execution.reached or {})[stop.id] then row.subtitle=row.subtitle.." | "..label("Arrived") end
            if (execution.skipped or {})[stop.id] then row.subtitle=row.subtitle.." | "..label("Skipped") end
            if (execution.objectives or {})[stop.id] then row.subtitle=row.subtitle.." | "..label("Objective confirmed") end
        end
        if calculation.returnStop then
            local stop=calculation.returnStop; local leg=legs[stop.id]
            routeRows[#routeRows+1]={id=leg and leg.id or stop.id,kind="return",name=label("Return to origin"),
                subtitle=label("Derived return leg. Read only.").." | "..distance(view,leg and leg.distanceTiles),returnLeg=leg,returnStop=stop}
        end
        self.routeList:setRows(routeRows)
        self.inspectButton.onclick=function() self:previewActions() end
    else
        self.inspectButton.onclick=function() self:inspectorActions() end
        local item=view.inspector; if item then item=item.entity or item.road or item.leg or item.stop or item end
        if item then
            local text=clean(item.name or item.label or item.id).."\n"..clean(item.id).."\n"..clean(item.description or item.why)
            local summary=clean(item.name or item.label or item.id).."\n"..label(item.kind or "")
            if item.description or item.why then summary=summary.."\n"..clean(item.description or item.why) end
            local matched,seen={},{}
            for _,proof in ipairs(view.inspector.matchedBy or {}) do
                local field=proof.field or proof.operator=="not" and "Excluded condition" or "Search text"
                if not seen[field] then matched[#matched+1]=label(field); seen[field]=true end
            end
            if #matched>0 then
                local matchText=label("Matched fields").." "..table.concat(matched,", ")
                text=text.."\n"..matchText; summary=summary.."\n"..matchText
            end
            local propertyCount=0
            for key,value in pairs(item.properties or {}) do
                propertyCount=propertyCount+1; if propertyCount>40 then text=text.."\n"..label("Additional properties are available in export."); break end
                if type(value)~="table" then text=text.."\n"..clean(key).." "..describe(value) end
            end
            local claims=view.inspector.evidence or item.claims or {}
            local evidenceNames={observation="Observed locally",inference="Estimated from evidence",possible_source="Possible source",definition="Definition only",placement="Mapped placement",unverified_report="Unverified report"}
            for i,claim in ipairs(claims) do
                local source=claim.sourceId; local sourceInfo
                for _,entry in ipairs(array(view.sources)) do
                    if source and (entry.id==source or entry.sourceId==source) then sourceInfo=entry; source=entry.name or source; break end
                end
                local evidenceName=evidenceNames[claim.evidence] or claim.evidence or "Unknown evidence"
                if claim.evidence=="annotation" then
                    evidenceName=claim.sourceId=="knoxatlas:private" and "Personal annotation" or sourceInfo and sourceInfo.localData==true and "Game reference" or "Reference annotation"
                end
                text=text.."\n"..label("Evidence").." "..clean(claim.evidence or label("Unknown evidence")).."\n"..label("Source").." "..clean(claim.sourceId or label("Unknown source")).."\n"..label("Applicability").." "..label(claim.applicability or "Unknown").."\n"..label("Observed game hours").." "..clean(claim.observedGameHours or "Unknown").."\n"..label("Uncertainty").." "..label(claim.certainty or "Unknown")
                if claim.observedGameHours and view.clock and view.clock.gameHours then text=text.."\n"..label("Observation age in game hours").." "..clean(math.max(0,view.clock.gameHours-claim.observedGameHours)) end
                if i<=3 then
                    summary=summary.."\n"..label(evidenceName)
                    summary=summary.." | "..clean(source or label("Unknown source"))
                    summary=summary.."\n"..label("Applicability").." "..label(claim.applicability or "Unknown")
                    if claim.observedGameHours and view.clock and view.clock.gameHours then summary=summary.." | "..label("Age in game hours").." "..clean(math.max(0,view.clock.gameHours-claim.observedGameHours)) end
                    if claim.certainty then summary=summary.."\n"..label("Uncertainty").." "..label(claim.certainty) end
                end
            end
            local locationStatus
            if view.inspector.detailsPending then locationStatus=label("Preparing inspector locations...")
            elseif view.inspector.detailsError then locationStatus=label("Inspector locations unavailable").."\n"..clean(view.inspector.detailsError)
            elseif view.inspector.locationsPrepared==false then locationStatus=label("Locations not prepared")
            elseif #claims==0 then locationStatus=label("No location evidence is available. The definition remains searchable.") end
            if locationStatus then text=text.."\n"..locationStatus;summary=summary.."\n"..locationStatus end
            local p=item.properties or {}
            if p.memoryId then
                local detailStart=#text
                local terminal=p.localInspection
                if terminal then
                    local outcome=terminal.phase=="baseline" and (terminal.baselineAdmission and "Local baseline recorded" or "Baseline not established")
                        or terminal.result=="completed" and (terminal.y and "Item-count increase observed" or "No sampled item-count increase") or "Unknown"
                    text=text.."\n"..label("Last local inspection").." "..label(outcome)
                    text=text.."\n"..label("Full inventory and cause remain unknown.")
                    if terminal.result~="completed" or terminal.phase=="baseline" and not terminal.baselineAdmission then
                        text=text.."\n"..label("Close and reopen the container to begin another deliberate inspection.") end
                    local coverage=view.memory and view.memory.summary and view.memory.summary.detection
                    if coverage then
                        text=text.."\n"..label("First revisit attempts").." "..clean(coverage.attempts).." | "..label("Completed inspection windows").." "..clean(coverage.completed)
                        text=text.."\n"..label("Unknown inspection windows").." "..clean(coverage.unknown).." | "..label("Scored held-out outcomes").." "..clean(coverage.scored)
                    end
                end
                for _,field in ipairs({"entered","inspected","observedEmpty","contentsRemembered","changedSinceObservation","manualComplete","retention","sync","identityQuality","lastGameHours","uncertainty"}) do text=text.."\n"..field.." "..clean(p[field]==nil and "Unknown" or p[field]) end
                text=text.."\n"..label("Changed contents do not establish restock cause. A timer does not confirm current contents.")
                if p.lastChange then
                    local change=p.lastChange; local interval=change.eventTime or {}
                    text=text.."\n"..label("Net additions").." "..clean(change.added).."\n"..label("Net removals").." "..clean(change.removed).."\n"..label("Observed change interval in game hours").." "..clean(interval.lower).." to "..clean(interval.upper).."\n"..clean(change.classification)
                end
                for bucket,forecast in pairs(p.forecasts or {}) do
                    text=text.."\n"..clean(bucket).." "..clean(forecast.message or forecast.status).."\n"..label("Evidence").." "..clean(forecast.evidence)
                    if prefs["respawn.display"]=="validated_percent" and type(forecast.probability)=="number" and forecast.probability>=0 and forecast.probability<=1 then text=text.."\n"..label(forecast.targetId=="local_inspection_signal_v1" and "Validated 3-second local inspection estimate" or "Validated detectable-change estimate").." "..tostring(math.floor(forecast.probability*100+0.5)).."%" end
                end
                summary=summary..text:sub(detailStart+1)
            end
            self.inspectorText=text
            self.rightLines=lines(summary.."\n"..label("Actions opens full evidence and memory details."),self.right.width-28)
        else self.rightLines=lines(label("Choose a result to inspect its evidence. A definition can be searched even when no location is known."),self.right.width-28) end
    end
    local showGuidance=currentMode=="navigate" or view.execution and view.execution.status=="active" and values(view)["navigation.compact"]~=false
    local toolActive=self.map.symbolsUI and self.map.symbolsUI.currentTool
    self.guidance:setVisible(not toolActive and showGuidance==true)
    self.left:setVisible(not toolActive and currentMode~="navigate" and not self.resultsCollapsed)
    self.right:setVisible(not toolActive and currentMode~="navigate" and (planning or view.inspector~=nil))
    self.tray:setVisible(not toolActive and (currentMode~="navigate" or (selecting.count or 0)>0))
    layoutGuidance(self,self.guidance,self.guidanceButtons,view,math.max(1,self.height-140-self.header.y-self.header.height-8))
    self.guidance:setY(self.height-140-self.guidance.height)
    self.muteButton:setEnable((view.capabilities or {}).guidanceSound==true)
    self.muteButton:setTitle(label(values(view)["navigation.sound"] and "Mute" or "Unmute"))
    if not (view.capabilities or {}).guidanceSound then self.muteButton.tooltip=label("No verified native guidance sound is available.") end
    if view.preview then
        self.inspectButton:setTitle(label("Review preview")); self.inspectButton:setEnable(true)
        self.inspectButton.onclick=function() self:previewActions() end
    end
    if not awaitingSubmission then
        if results.error then self.status=clean(type(results.error)=="table" and results.error.message or results.error) end
        if view.message or view.status then self.status=clean(view.message or view.status) end
    end
    self.lastRevision=view.revision
end

function Workspace:prerender()
    if not self.active then return end
    local view=self.app:view()
    local observed=self.search:getText()
    if observed~=self.lastObservedText then
        self.lastObservedText=observed; self.pendingText=observed; self.pendingAt=getTimestampMs(); self.querySubmission=nil
    end
    self.searchChanged=false
    local pause=nativePauseBounds(self)
    local previous=self.pauseBounds
    if self.width~=self.map.width or self.height~=self.map.height or guidanceRight(self)~=self.guidanceRight or not previous or
        pause.left~=previous.left or pause.top~=previous.top or pause.right~=previous.right or pause.bottom~=previous.bottom then
        self:setWidth(self.map.width); self:setHeight(self.map.height); self:layout()
    end
    self.diagnosticLines={}
    if values(view)["performance.diagnostics"] then
        local jobs=view.diagnostics and view.diagnostics.jobs or {}
        local text=label("Background jobs").." "..tostring(#(jobs.queued or {})).." | "..label("Completed").." "..clean(jobs.completed or 0).." | "..label("Failed").." "..clean(jobs.failed or 0)
        self.diagnosticLines=lines(text,self.header.width-24)
    end
    local height=#self.diagnosticLines*(getTextManager():getFontHeight(UIFont.Small)+4)
    local width=0
    for _,line in ipairs(self.diagnosticLines) do width=math.max(width,getTextManager():MeasureStringX(UIFont.Small,line)) end
    if (self.diagnosticsHeight or 0)~=height or (self.diagnosticsWidth or 0)~=width then
        self.diagnosticsHeight=height; self.diagnosticsWidth=width; self:layout()
    end
    if view.revision~=self.lastRevision then self:sync() end
    if self.pendingText~=nil and getTimestampMs()-self.pendingAt>=(values(view)["search.debounceMs"] or 180) then self:runSearch() end
end
function Workspace:render()
    if not self.active then return end
    if self.shownStatus~=self.status then self.shownStatus=self.status; self.statusText=fitText(self.status,280) end
    self:drawText(self.statusText or "",106,self.height-38,C.warning[1],C.warning[2],C.warning[3],1,UIFont.Small)
end
function Workspace:layout()
    local prefs=values(self.app:view()); local w,h=self.width,self.height
    self.pauseBounds=nativePauseBounds(self)
    local lw=math.min(prefs["map.panelWidth"] or 300,math.floor(w*0.36)); local rw=math.min(prefs["map.inspectorWidth"] or 330,math.floor(w*0.40))
    local toolActive=self.map.symbolsUI and self.map.symbolsUI.currentTool
    local reserve=symbolsVisible(self.map) and self.map.symbolsUI.width+20 or 0
    self.header:setVisible(not toolActive); self.left:setVisible(not toolActive); self.right:setVisible(not toolActive); self.tray:setVisible(not toolActive)
    if toolActive then self.guidance:setVisible(false) end
    self.header:setX(12); self.header:setWidth(math.min(900,w-reserve-24))
    local pause=nativePauseBounds(self.header)
    local modeStart=math.max(110,12+getTextManager():MeasureStringX(UIFont.Small,label("KnoxAtlas"))+6)
    local headerBottom=flowButtons(self.headerButtons,self.header.width-12,modeStart,4,6,12,pause)
    local searchY=clearPauseRow(pause,12,headerBottom+8,self.header.width-24,self.search.height,8)
    self.search:setWidth(self.header.width-190)
    self.search:setY(searchY); self.filterButton:setX(self.header.width-82); self.filterButton:setY(searchY)
    self.suggestButton:setX(self.header.width-174); self.suggestButton:setY(searchY)
    local facetBottom=flowButtons(self.facetButtons,self.header.width-12,12,searchY+36,6,12,pause)
    local diagnosticsY=clearPauseRow(pause,12,facetBottom+4,self.diagnosticsWidth or 0,self.diagnosticsHeight or 0,6)
    self.header:setHeight(diagnosticsY+4+(self.diagnosticsHeight or 0))
    local trayWidth=math.min(700,w-24)
    self.tray:setWidth(trayWidth); self.selectionMore:setX(trayWidth-90)
    local trayBottom=flowButtons(self.selectionButtons,trayWidth-10,10,36,6)
    self.tray:setHeight(trayBottom+8); self.tray:setY(h-64-self.tray.height)
    local sideY=self.header.y+self.header.height+10
    local sideHeight=math.max(170,self.tray.y-sideY-8)
    self.left:setY(sideY); self.left:setWidth(lw); self.left:setHeight(sideHeight); self.list:setWidth(lw-12); self.list:setHeight(self.left.height-120)
    self.pagePrev:setY(self.left.height-72); self.pagePrev:setWidth((lw-22)/2)
    self.pageNext:setX((lw-22)/2+14); self.pageNext:setY(self.left.height-72); self.pageNext:setWidth((lw-22)/2)
    self.pageSelect:setY(self.left.height-37); self.pageSelect:setWidth((lw-22)/2)
    self.allSelect:setX((lw-22)/2+14); self.allSelect:setY(self.left.height-37); self.allSelect:setWidth((lw-22)/2)
    self.right:setY(sideY); self.right:setWidth(rw); self.right:setX(w-rw-reserve-12); self.right:setHeight(sideHeight)
    local topButtons={}; local bottomButtons={}
    for i,tool in ipairs(self.routeTools) do
        if i<=4 then topButtons[#topButtons+1]=tool else bottomButtons[#bottomButtons+1]=tool end
    end
    local routeTop=flowButtons(topButtons,rw-8,8,36,6)+8
    local footerHeight=flowButtons(bottomButtons,rw-8,8,0,6)
    for _,tool in ipairs(bottomButtons) do tool:setY(tool.y+self.right.height-48-footerHeight) end
    self.routeList:setY(routeTop); self.routeList:setWidth(rw-16); self.routeList:setHeight(math.max(54,self.right.height-56-footerHeight-routeTop))
    self.guidanceRight=guidanceRight(self)
    self.guidance:setWidth(math.min(420,math.max(1,self.guidanceRight-12)))
    self.guidance:setX(math.min((w-self.guidance.width)/2,self.guidanceRight-self.guidance.width)); self.guidance:setY(h-252)
    self.inspectButton:setY(self.right.height-40)
    if self.sheet then self.sheet:refit() end
    self:autoGenerateJoypadButtonsLists()
    self.lastRevision=-1
end
function Workspace:onMouseDown() return false end
function Workspace:onMouseUp() return false end
function Workspace:onMouseMove() return false end
function Workspace:onMouseWheel() return false end
function Workspace:onRightMouseDown() return self.sheet~=nil end
function Workspace:onRightMouseUp() return self.sheet~=nil end
function Workspace:onJoypadDown(key,data)
    if key==Joypad.BButton then setJoypadFocus(data.player,self.map)
    else ISPanelJoypad.onJoypadDown(self,key,data) end
end

presentation=function(state,view)
    local map=state.map; local prefs=values(view)
    if not map.mapAPI then return end
    local on=state.enabled and (not state.workspace or state.workspace.active)
    local full=on and prefs["map.reveal"]=="full" and (view.capabilities or {}).fullAtlas~=false
    local orientation=on and prefs["map.orientation"] or "native"
    if full and state.originalHide==nil then state.originalHide={value=map.mapAPI:getBoolean("HideUnvisited"),field=map.hideUnvisitedAreas} end
    if full then map.hideUnvisitedAreas=false; map.mapAPI:setBoolean("HideUnvisited",false)
    elseif state.originalHide~=nil then
        map.hideUnvisitedAreas=state.originalHide.field
        map.mapAPI:setBoolean("HideUnvisited",state.originalHide.value); state.originalHide=nil
    end
    if orientation=="north" or orientation=="isometric" then
        if state.originalIso==nil then state.originalIso=map.mapAPI:getBoolean("Isometric") end
        map.mapAPI:setBoolean("Isometric",orientation=="isometric")
    elseif state.originalIso~=nil then map.mapAPI:setBoolean("Isometric",state.originalIso); state.originalIso=nil end
end

restorePresentation=function(state)
    local api=state.map.mapAPI
    if api and state.originalHide~=nil then
        state.map.hideUnvisitedAreas=state.originalHide.field
        api:setBoolean("HideUnvisited",state.originalHide.value); state.originalHide=nil
    end
    if api and state.originalIso~=nil then api:setBoolean("Isometric",state.originalIso); state.originalIso=nil end
    local navigation=state.navigation
    if api and navigation and navigation.zoomApplied and navigation.zoomBase then api:setZoom(navigation.zoomBase) end
    state.navigation=nil
end

local function navigationState(state)
    state.navigation=state.navigation or {}
    return state.navigation
end

local function browse(state)
    if not state.workspace or not state.workspace.active then return end
    local navigation=navigationState(state)
    navigation.browsedAt=getTimestampMs(); navigation.follow="browse"
    if values(state.app:view())["navigation.follow"]~="browse" then state.app:dispatch({type="navigateBrowse"}) end
end

local function manualZoom(state)
    local navigation=navigationState(state)
    navigation.zoomUserUntil=getTimestampMs()+10000
    navigation.zoomApplied=false; navigation.zoomBase=nil; navigation.zoomPhase=nil
end

local function updateNavigation(state,view)
    local map,work=state.map,state.workspace
    if not work or not work.active or not map:isReallyVisible() or not map.mapAPI then return end
    local navigation=navigationState(state)
    local prefs=values(view); local now=getTimestampMs()
    local active=view.execution and view.execution.status=="active"
    local nativeTool=map.symbolsUI and map.symbolsUI.currentTool
    if not active then
        if navigation.zoomApplied and navigation.zoomBase then map.mapAPI:setZoom(navigation.zoomBase) end
        navigation.zoomApplied=false; navigation.zoomPhase=nil; navigation.centerAt=nil; return
    end
    if nativeTool then return end
    local follow=prefs["navigation.follow"] or "follow"
    if follow=="browse" then
        if navigation.follow~="browse" then navigation.browsedAt=now end
        navigation.follow="browse"
        local delay=prefs["navigation.recenterSeconds"] or 0
        if delay>0 and not map.dragging and now-(navigation.browsedAt or now)>=delay*1000 then
            state.app:dispatch({type="recenter"}); navigation.follow="follow"; navigation.centerAt=nil
        else return end
    else navigation.follow="follow" end
    local position=view.map and view.map.position or view.guidance and view.guidance.position
    if position and (not navigation.centerAt or now-navigation.centerAt>=100) then
        map.mapAPI:centerOn(position.x,position.y); navigation.centerAt=now
    end
    if prefs["navigation.autoZoom"]==false then
        if navigation.zoomApplied and navigation.zoomBase then map.mapAPI:setZoom(navigation.zoomBase) end
        navigation.zoomApplied=false; navigation.zoomPhase=nil; return
    end
    if now<(navigation.zoomUserUntil or 0) then return end
    navigation.zoomBase=navigation.zoomBase or map.mapAPI:getZoomF()
    local maneuver=view.guidance and view.guidance.maneuver or {}
    local distance=maneuver.distanceTiles
    local turning=maneuver.kind=="left" or maneuver.kind=="right" or maneuver.kind=="u_turn"
    local phase=navigation.zoomPhase or "cruise"
    if turning and distance and distance<=80 then phase="junction"
    elseif not turning or not distance or distance>=140 then phase="cruise" end
    if phase~=navigation.zoomPhase then
        map.mapAPI:setZoom(navigation.zoomBase+(phase=="junction" and 1.25 or 0))
        navigation.zoomApplied=phase=="junction"; navigation.zoomPhase=phase
    end
end

local function updateGuidanceSound(state,view)
    local execution=view.execution
    if not execution then state.soundTrip=nil; state.soundCues=nil; return end
    if state.soundTrip~=execution.id then state.soundTrip=execution.id; state.soundCues={}; state.soundAt=nil end
    if execution.status~="active" or view.clock and view.clock.paused or not values(view)["navigation.sound"] or not (view.capabilities or {}).guidanceSound or state.soundFailed then return end
    local maneuver=view.guidance and view.guidance.maneuver
    if not maneuver or not maneuver.distanceTiles or maneuver.distanceTiles>80 or maneuver.distanceTiles<0 then return end
    if maneuver.kind~="left" and maneuver.kind~="right" and maneuver.kind~="u_turn" and maneuver.kind~="arrive" then return end
    local key=table.concat({clean(execution.calculationSignature),clean(maneuver.legId),clean(maneuver.edgeId),clean(maneuver.stopId),clean(maneuver.kind),clean(maneuver.distanceFromStart)},"|")
    state.soundCues=state.soundCues or {}
    local now=getTimestampMs()
    if state.soundCues[key] or state.soundAt and now-state.soundAt<2000 then return end
    local ok,handle=pcall(function() return getSoundManager():playUISound("UISelectListItem") end)
    state.soundAt=now
    if not ok then state.soundFailed=true
    elseif type(handle)=="number" and handle~=0 then state.soundCues[key]=true end
end

function UI.attach(map,app)
    if attached[map] then
        if attached[map].app==app then return attached[map].detach end
        attached[map].detach()
    end
    local owner=installs[app]
    local mapKey=map.knoxAtlasMini and "miniMap" or "fullMap"
    if owner and owner[mapKey] and owner[mapKey]~=map and attached[owner[mapKey]] then attached[owner[mapKey]].detach() end
    if owner then owner[mapKey]=map end
    local state={map=map,app=app,enabled=true,originals={},wrappers={}}
    attached[map]=state
    if app.attachMap and not map.knoxAtlasMini then app:attachMap(map) end
    if not map.knoxAtlasMini then
        local work=Workspace:new(map,app); work:initialise(); state.workspace=work; map:addChild(work)
        work:layout(); work:setWantKeyEvents(true)
        local panel=map.buttonPanel
        local toggleParent=panel or map
        local toggleX=panel and panel.width+8 or 12
        state.toggle=button(toggleParent,"Atlas",toggleX,panel and 0 or map.height-44,80,function()
            if panel and panel.joyfocus then work:setActive(true); work:focus(panel.joyfocus.player)
            else work:setActive(not work.active) end
        end,label("Toggle Atlas. Native map notes remain available."))
        if panel then
            state.togglePanel=panel; state.toggleExtra=88
            local addedRow=panel.joypadButtonsY[#panel.joypadButtonsY]
            for index=#panel.joypadButtonsY,1,-1 do
                if panel.joypadButtonsY[index]==addedRow then table.remove(panel.joypadButtonsY,index); break end
            end
            state.toggleRow=panel.joypadButtonsY[1] or {}
            if #panel.joypadButtonsY==0 then panel:insertNewListOfButtons(state.toggleRow) end
            if panel.joypadButtons==addedRow then panel.joypadButtons=state.toggleRow end
            panel.joypadIndexY=math.max(1,math.min(panel.joypadIndexY or 1,#panel.joypadButtonsY))
            table.insert(state.toggleRow,state.toggle)
            panel:setX(panel.x-state.toggleExtra); panel:setWidth(panel.width+state.toggleExtra)
        end
    end
    local function wrap(name,fn)
        state.originals[name]=rawget(map,name)
        local original=map[name]
        local wrapper=function(self,...)
            if not state.enabled then if original then return original(self,...) end; return end
            return fn(original,self,...)
        end
        state.wrappers[name]=wrapper; map[name]=wrapper
    end
    if state.workspace then
        state.controlWrappers={}
        local function wrapControl(control,action)
            if not control then return end
            local original=control.onclick
            local wrapper=function(target,...)
                if state.enabled and state.workspace.active then action() end
                if original then return original(target,...) end
            end
            control.onclick=wrapper
            state.controlWrappers[#state.controlWrappers+1]={control=control,original=original,wrapper=wrapper}
        end
        wrapControl(map.zoomInButton,function() manualZoom(state) end)
        wrapControl(map.zoomOutButton,function() manualZoom(state) end)
        wrapControl(map.centerBtn,function() app:dispatch({type="recenter"}) end)
        wrap("updateJoypad",function(original,self,...)
            local x,y=self.mapAPI:getCenterWorldX(),self.mapAPI:getCenterWorldY()
            local zooming=self.joyfocus and (isJoypadLTPressed(self.joyfocus.id) or isJoypadRTPressed(self.joyfocus.id))
            local result=original and original(self,...)
            if zooming then manualZoom(state) end
            if self.mapAPI:getCenterWorldX()~=x or self.mapAPI:getCenterWorldY()~=y then browse(state) end
            return result
        end)
        wrap("onMouseWheel",function(original,self,...)
            local work=state.workspace; local guidance=work.guidance
            if work.active and work.sheet then return true end
            if work.active and self:isReallyVisible() and not (self.symbolsUI and self.symbolsUI.currentTool)
                and guidance and guidance:isReallyVisible() and guidance:isMouseOver() then return true end
            manualZoom(state)
            if original then return original(self,...) end
        end)
    end
    wrap("prerender",function(original,self,...)
        if original then original(self,...) end
        if not state.enabled then return end
        local view=app:view()
        if state.toggle and not state.togglePanel then state.toggle:setY(self.height-44) end
        if not state.workspace or state.workspace.active then
            local ok,err=pcall(Overlay.draw,self,view)
            if state.workspace then Overlay.drawEdit(self,state.workspace.roadEdit) end
            if state.shaping and state.shaping.candidates and state.shaping.candidates[1] then Overlay.drawEdit(self,{road=state.shaping.candidates[1].road}) end
            if not ok and state.workspace then state.workspace.status=label("Atlas overlay unavailable").." "..clean(err) end
        end
    end)
    wrap("onMouseDown",function(original,self,x,y)
        local work=state.workspace; local nativeTool=self.symbolsUI and self.symbolsUI.currentTool
        if work and work.active and not nativeTool then
            local handle=Overlay.handleHit(self,x,y,work.roadEdit)
            if handle then state.handle=handle; return true end
            if values(app:view())["controls.shapeDrag"] then
                local hit=Overlay.routeHit(self,x,y,app:view())
                if hit then state.shaping={x=x,y=y,legId=hit.legId,moved=false}; return true end
            end
        end
        if original then return original(self,x,y) end
    end)
    wrap("onMouseMove",function(original,self,...)
        if (state.handle or state.shaping) and self.symbolsUI and self.symbolsUI.currentTool then state.handle=nil; state.shaping=nil end
        if state.handle then
            local draft=state.workspace.roadEdit
            local distance=Overlay.distanceAt(draft.road,self.mapAPI:uiToWorldX(self:getMouseX(),self:getMouseY()),self.mapAPI:uiToWorldY(self:getMouseX(),self:getMouseY()))
            local start,finish=draft.road.intervalStart,draft.road.intervalEnd
            if state.handle=="entry" then start=math.min(distance,finish-0.01) else finish=math.max(distance,start+0.01) end
            local changed=Overlay.interval(draft.road,start,finish)
            if changed then draft.road=changed end
            return true
        end
        if state.shaping then
            local x,y=self:getMouseX(),self:getMouseY(); local drag=state.shaping
            if (x-drag.x)^2+(y-drag.y)^2>36 then drag.moved=true; drag.candidates=Overlay.roadCandidates(self,x,y,app:view()) end
            return true
        end
        local result=original and original(self,...)
        if state.enabled and self.dragMoved and self.dragging then browse(state) end
        return result
    end)
    wrap("onMouseUp",function(original,self,x,y)
        local nativeTool=self.symbolsUI and self.symbolsUI.currentTool
        if nativeTool then state.handle=nil; state.shaping=nil end
        if state.handle then
            state.handle=nil; local draft=state.workspace.roadEdit
            state.workspace:editRoad(draft.road,draft.leg,draft.context); return true
        end
        if state.shaping then
            local drag=state.shaping; state.shaping=nil
            if drag.moved then
                local candidates=Overlay.roadCandidates(self,x,y,app:view()); local leg
                for _,candidate in ipairs(app:view().plan and app:view().plan.calculation and app:view().plan.calculation.legs or {}) do if candidate.id==drag.legId then leg=candidate; break end end
                if #candidates>0 then state.workspace:chooseRoad(leg,candidates) else state.workspace.status=label("No road section at the release position. The route is unchanged.") end
            end
            return true
        end
        local moved=self.dragMoved
        local result=original and original(self,x,y)
        if state.enabled and state.workspace and state.workspace.active and not moved and not nativeTool then
            local hit=Overlay.hitTest(self,x,y,app:view())
            if hit and hit.kind=="entity" then app:dispatch({type="inspect",id=hit.id})
            elseif hit and hit.kind=="road" then state.workspace:chooseRoad(nil,hit.candidates)
            elseif hit and hit.kind=="cluster" then MapMotion.clusterZoom(self.mapAPI,hit.point,x,y,values(app:view())["map.reducedMotion"]~=false) end
        end
        return result
    end)
    wrap("onMouseUpOutside",function(original,self,...) state.shaping=nil; state.handle=nil; if original then return original(self,...) end end)
    if not map.knoxAtlasMini then
        wrap("onRightMouseUp",function(original,self,x,y)
            local handled=original and original(self,x,y)
            if handled or not state.workspace or not state.workspace.active or self.symbolsUI and self.symbolsUI.currentTool then return handled end
            local point={x=self.mapAPI:uiToWorldX(x,y),y=self.mapAPI:uiToWorldY(x,y),z=(app:view().map or {}).floor or 0}
            local context=ISContextMenu.get(playerNumber(app),self:getAbsoluteX()+x,self:getAbsoluteY()+y)
            context:addOption(label("Add Atlas waypoint here"),state.workspace,function(work,p) work:waypoint(nil,p) end,point)
            return true
        end)
        wrap("close",function(original,self,...)
            state.workspace:releaseFocus()
            local result=original and original(self,...)
            updateSearchVisibility(app)
            return result
        end)
        wrap("saveSettings",function(original,self,...)
            local api=self.mapAPI
            local isometric
            if state.originalIso~=nil then isometric=api:getBoolean("Isometric"); api:setBoolean("Isometric",state.originalIso) end
            local navigation=state.navigation
            local zoom=navigation and navigation.zoomApplied and navigation.zoomBase and api:getZoomF()
            if zoom then api:setZoom(navigation.zoomBase) end
            local result=original and original(self,...)
            if isometric~=nil then api:setBoolean("Isometric",isometric) end
            if zoom then api:setZoom(zoom) end
            return result
        end)
        local function guidanceBody(key)
            local work=state.workspace
            if work and work.active and map:isReallyVisible() and not work.sheet and not work:hasTextFocus()
                and not (map.symbolsUI and map.symbolsUI.currentTool) then return guidanceKeyBody(work.guidance,key) end
        end
        wrap("isKeyConsumed",function(original,self,key)
            if guidanceBody(key) then return true end
            if original then return original(self,key) end
            return false
        end)
        wrap("onKeyRelease",function(original,self,key)
            local body=guidanceBody(key)
            if body then body:onKeyRelease(key); return end
            local work=state.workspace
            if work and work.active then
                if work:keyboard(key) then return end
                if work.search:isFocused() then
                    if key==Keyboard.KEY_ESCAPE then work.search:unfocus(); return end
                    if key==Keyboard.KEY_RETURN then work:runSearch(); return end
                    return
                end
                if work.sheet then
                    if key==Keyboard.KEY_ESCAPE then work:closeSheet(); return end
                    return
                end
            end
            if original then return original(self,key) end
        end)
    end
    state.detach=function()
        if not state.enabled then return end
        state.enabled=false; restorePresentation(state)
        state.shaping=nil
        if state.workspace then state.workspace.active=false end
        for _,binding in ipairs(state.controlWrappers or {}) do if binding.control.onclick==binding.wrapper then binding.control.onclick=binding.original end end
        for name,wrapper in pairs(state.wrappers) do if map[name]==wrapper then map[name]=state.originals[name] end end
        if state.workspace then state.workspace:releaseFocus(); map:removeChild(state.workspace) end
        if state.toggle then
            local parent=state.togglePanel or map
            parent:removeChild(state.toggle)
            if state.togglePanel then
                for _,list in ipairs({state.toggleRow,parent.allJoypadButtons}) do
                    for i=#list,1,-1 do if list[i]==state.toggle then table.remove(list,i) end end
                end
                parent.joypadIndex=math.min(parent.joypadIndex,#state.toggleRow)
                parent:setWidth(parent.width-state.toggleExtra); parent:setX(parent.x+state.toggleExtra)
            end
        end
        attached[map]=nil
        if owner and owner[mapKey]==map then owner[mapKey]=nil end
        updateSearchVisibility(app)
    end
    presentation(state,app:view())
    updateSearchVisibility(app)
    return state.detach
end

playerNumber=function(app) return app.playerNum or app.bridge and app.bridge.playerNum or 0 end

updateSearchVisibility=function(app)
    local installation=installs[app]
    if not installation then return end
    local visible=false
    if getSpecificPlayer(playerNumber(app)) then
        for _,state in pairs(attached) do
            if state.app==app and state.enabled and state.workspace and state.workspace.active and state.map:isReallyVisible()
                and not (state.map.symbolsUI and state.map.symbolsUI.currentTool) then visible=true; break end
        end
    end
    if installation.searchVisible~=visible then
        installation.searchVisible=visible
        app:dispatch({type="searchVisibility",visible=visible})
    end
end

local OptionsWorkspace=Workspace:derive("KnoxAtlasOptionsWorkspace")
function OptionsWorkspace:createChildren() end
function OptionsWorkspace:prerender() ISPanelJoypad.prerender(self) end
function OptionsWorkspace:render() ISPanelJoypad.render(self) end
function OptionsWorkspace:layout() end
function OptionsWorkspace:form(...)
    self.replacingSheet=true
    local sheet=Workspace.form(self,...)
    self.replacingSheet=false
    return sheet
end
function OptionsWorkspace:closeSheet()
    Workspace.closeSheet(self)
    if not self.replacingSheet then
        self.active=false; self:setVisible(false); self:removeFromUIManager()
        if self.previousFocus and self.previousFocus.isReallyVisible and self.previousFocus:isReallyVisible() then setJoypadFocus(playerNumber(self.app),self.previousFocus) end
    end
end
function OptionsWorkspace:onJoypadDown(key,data)
    if key==Joypad.BButton then self:closeSheet() else ISPanelJoypad.onJoypadDown(self,key,data) end
end
function OptionsWorkspace:onKeyRelease(key)
    if key==Keyboard.KEY_ESCAPE then self:closeSheet(); return true end
    if self.sheet then return self:keyboard(key) end
end

function UI.openSettings(app)
    local installation=installs[app]
    if not installation then return false end
    local player=playerNumber(app)
    local core=getCore and getCore()
    local width=core and core.getScreenWidth and core:getScreenWidth() or getPlayerScreenWidth(player)
    local height=core and core.getScreenHeight and core:getScreenHeight() or getPlayerScreenHeight and getPlayerScreenHeight(player) or 720
    local host=installation.optionsHost
    if host and host.active then return true end
    if not host then
        host=ISPanelJoypad.new(OptionsWorkspace,0,0,width,height)
        host.app=app; host.header={}; host.list={}; host.routeList={}; host.status=""; host.lastRevision=-1; host.exportText=app:view().exportText
        host:initialise(); paint(host)
        host.search=entry(host,host,"",0,0,1); host.search:setVisible(false)
        installation.optionsHost=host
    end
    host:setWidth(width); host:setHeight(height); host.active=true; host:setVisible(true); host:addToUIManager()
    host.previousFocus=getJoypadFocus and getJoypadFocus(player)
    host:showSettings()
    if JoypadState and JoypadState.players[player+1] then setJoypadFocus(player,host.sheet) end
    return true
end

function UI.open(app)
    local player=playerNumber(app)
    if not getSpecificPlayer(player) or not ISWorldMap.IsAllowed() then return false end
    ISWorldMap.ShowWorldMap(player)
    local map=ISWorldMap_instance
    if not map then return false end
    UI.attach(map,app)
    local work=attached[map].workspace
    work:setActive(true)
    work:opened()
    if JoypadState and JoypadState.players[player+1] then work:focus(player) end
    return true
end

function Workspace:updateDialogs(view,requested)
    if self.departureSheet and self.sheet==self.departureSheet then
        local main,preview=view.departure,view.previewDeparture
        if (not main or main.id~=self.departureNotice) and (not preview or preview.id~=self.departureNotice) then
            self:closeSheet(); self.departureSheet=nil; self.departureNotice=nil
        end
    end
    if self.routeReviewSheet and self.sheet==self.routeReviewSheet then
        local route=view.preview; local previous=self.routeNotice
        if not route then self:closeSheet(); self.routeReviewSheet=nil; self.routeNotice=nil
        elseif previous and (previous.id~=route.id or previous.status~=route.status or previous.signature~=(route.calculation and route.calculation.signature)) then self:previewActions() end
    end
    local preview=view.importPreview
    if not preview then
        if self.importReviewSheet and self.sheet==self.importReviewSheet then self:closeSheet() end
        self.importNotice=nil; self.importReviewSheet=nil
    elseif not requested or requested=="import" then
        local warnings=table.concat(preview.warnings or {},"\n")
        local notice={id=preview.id,kind=preview.kind,status=preview.status,summary=preview.summary,error=preview.error,warnings=warnings}
        local previous=self.importNotice
        local changed=not previous or previous.id~=notice.id or previous.kind~=notice.kind or previous.status~=notice.status
            or previous.summary~=notice.summary or previous.error~=notice.error or previous.warnings~=notice.warnings
        if (changed or requested=="import") and (requested=="import" or not self.sheet or self.sheet==self.importReviewSheet) then
            local ready=preview.status==nil or preview.status=="ready"
            local description=label("Status").." "..label(preview.status or "ready").."\n"..clean(preview.summary)
            if preview.error then description=description.."\n"..label("Validation error").." "..clean(preview.error) end
            description=description.."\n"..warnings
            local sheet=self:form("Import preview",{},{{label="Apply import",run=function()
                if not ready then self.status=clean(preview.error or label("Wait for import validation to finish before applying.")); return false end
                local apply=function() return self:send({type="import",kind=preview.kind,previewId=preview.id,apply=true}) end
                if preview.kind=="plan" then self:replaceDraft(apply); return false end
                return apply()
            end},{label="Cancel",run=function() return self:send({type="import",previewId=preview.id,cancel=true}) end}},description,450)
            self.importNotice=notice; self.importReviewSheet=sheet
            if sheet.actionButtons then
                sheet.actionButtons[1]:setEnable(ready)
                if not ready then sheet.actionButtons[1].tooltip=preview.error or label("Wait for import validation to finish before applying.") end
            end
        end
    end
    if (not requested or requested=="export") and view.exportText and self.exportText~=view.exportText
        and (requested=="export" or not self.sheet or self.sheet==self.exportReviewSheet) then
        self.exportText=view.exportText
        self.exportReviewSheet=self:form("Exported JSON",{{key="json",label="Reviewed JSON",value=view.exportText,multiline=true,readOnly=true}},
            {{label="Copy JSON",run=function()
                local copied=Clipboard and Clipboard.setClipboard and pcall(Clipboard.setClipboard,view.exportText)
                self.status=label(copied and "JSON copied to the clipboard." or "Could not copy JSON to the clipboard.")
                return false
            end},{label="Close",run=function() end}},label("Private coordinates may be present. Review before sharing."),450)
    end
    if (not requested or requested=="comparison") and view.comparison and (self.comparison~=view.comparison or requested=="comparison")
        and (requested=="comparison" or not self.sheet) then
        self.comparison=view.comparison
        local rows={}
        for _,item in ipairs(array(view.comparison)) do
            local detail=""
            local n=0; for key,value in pairs(item.properties or item.values or {}) do n=n+1; if n>40 then break end; detail=detail..clean(key).." "..describe(value).."\n" end
            for _,claim in ipairs(item.claims or {}) do detail=detail..label("Evidence").." "..clean(claim.evidence).." | "..clean(claim.sourceId).." | "..clean(claim.applicability).."\n" end
            rows[#rows+1]={id=item.id,name=item.name or item.id,subtitle=item.kind or "",detail=detail}
        end
        self:browser("Compare selected results",rows,function(row) self:form(row.name,{},{{label="Close",run=function() end}},row.detail,600) end)
    end
end

function UI.update(app)
    local player=playerNumber(app)
    if not getSpecificPlayer(player) then updateSearchVisibility(app); return end
    if ISWorldMap_instance and ISWorldMap_instance.playerNum==player then UI.attach(ISWorldMap_instance,app) end
    local mini=getPlayerMiniMap(player)
    if mini and mini.inner then mini.inner.knoxAtlasMini=true; UI.attach(mini.inner,app) end
    if not mini and installs[app] and installs[app].miniMap then
        local old=installs[app].miniMap
        if attached[old] then attached[old].detach() end
    end
    updateSearchVisibility(app)
    local view=app:view()
    for _,state in pairs(attached) do
        if state.app==app then
            presentation(state,view)
            local visible=state.map:isReallyVisible()
            if visible and not state.visible and state.workspace and state.workspace.active then state.workspace:opened() end
            state.visible=visible
            updateNavigation(state,view)
        end
        if state.app==app and state.workspace and state.workspace.active then
            local work=state.workspace
            local paletteVisible=symbolsVisible(state.map)
            local toolActive=state.map.symbolsUI and state.map.symbolsUI.currentTool or false
            if paletteVisible~=(state.symbolsVisible==true) or toolActive~=(state.symbolTool or false) then state.symbolsVisible=paletteVisible; state.symbolTool=toolActive; work:layout() end
            if not toolActive then work:updateDialogs(view) end
        end
    end
    local installation=installs[app]
    if installation then
        updateGuidanceSound(installation,view)
        if installation.optionsHost and installation.optionsHost.active then installation.optionsHost:updateDialogs(view) end
    end
    local compact=installation and installation.compact
    if compact then
        local execution=view.execution
        local fullMap=ISWorldMap_instance
        local visible=values(view)["navigation.compact"]~=false and execution and (execution.status=="active" or execution.status=="paused")
            and not (fullMap and fullMap.playerNum==player and fullMap:isReallyVisible())
        compact.panel:setVisible(visible==true)
        if visible then
            local plan=view.plan or {}
            compact.tripArrived=0; compact.tripTotal=#(plan.stops or {})
            for _,stop in ipairs(plan.stops or {}) do if (execution.reached or {})[stop.id] then compact.tripArrived=compact.tripArrived+1 end end
            local width=math.min(440,getPlayerScreenWidth(player)-24)
            compact.panel:setWidth(width); layoutGuidance(compact,compact.panel,compact.buttons,view,getPlayerScreenHeight(player)-24)
            compact.panel:setX(getPlayerScreenLeft(player)+(getPlayerScreenWidth(player)-width)/2)
            compact.panel:setY(getPlayerScreenTop(player)+12)
            local sound=(view.capabilities or {}).guidanceSound==true
            compact.mute:setEnable(sound)
            compact.mute:setTitle(label(values(view)["navigation.sound"] and "Mute" or "Unmute"))
            if not sound then compact.mute.tooltip=label("No verified native guidance sound is available.") end
        end
    end
end

function Workspace:hasTextFocus()
    if self.search and self.search:isFocused() then return true end
    if not self.sheet then return false end
    if self.sheet.search and self.sheet.search:isFocused() then return true end
    for _,item in pairs(self.sheet.controls or {}) do
        if item.control.isFocused and item.control:isFocused() then return true end
    end
    return false
end

local function shortcut(binding,key,setting,prefs)
    local parsed=Settings.binding(binding)
    if not parsed or parsed.key~=key then return false end
    if isCtrlKeyDown()~=parsed.ctrl or isAltKeyDown()~=parsed.alt or isShiftKeyDown()~=parsed.shift then return false end
    return Settings.validate(setting,binding,prefs)==true
end

function UI.install(app)
    if installs[app] then return installs[app].detach end
    local state={searchVisible=false}; optionsApp=app
    installs[app]=state
    local compact={app=app}
    compact.panel=ISPanelJoypad:new(12,12,440,190); compact.panel:initialise(); paint(compact.panel)
    compact.panel.prerender=function(panel) Workspace.drawGuidance(compact,panel) end
    local oldKeyRelease,oldKeyConsumed=compact.panel.onKeyRelease,compact.panel.isKeyConsumed
    local ownKeyRelease,ownKeyConsumed=rawget(compact.panel,"onKeyRelease"),rawget(compact.panel,"isKeyConsumed")
    local oldWantKeyEvents=compact.panel.wantKeyEvents
    local keyRelease=function(panel,key)
        local body=installs[app]==state and guidanceKeyBody(panel,key)
        if body then return body:onKeyRelease(key) end
        if oldKeyRelease then return oldKeyRelease(panel,key) end
    end
    local keyConsumed=function(panel,key)
        if installs[app]==state and guidanceKeyBody(panel,key) then return true end
        if oldKeyConsumed then return oldKeyConsumed(panel,key) end
        return false
    end
    compact.panel.onKeyRelease=keyRelease; compact.panel.isKeyConsumed=keyConsumed; compact.panel:setWantKeyEvents(true)
    compact.panel:setVisible(false); compact.panel:addToUIManager()
    local recenter=function()
        app:dispatch({type="recenter"})
        local map=state.fullMap
        if map and attached[map] and attached[map].workspace then attached[map].workspace:recenter() end
    end
    compact.buttons={
        button(compact.panel,"Recenter",10,154,98,recenter),
        button(compact.panel,"Pause",114,154,84,function() app:dispatch({type="pauseTrip"}) end),
        button(compact.panel,"Mute",204,154,84,function() app:dispatch({type="setSetting",key="navigation.sound",value=not values(app:view())["navigation.sound"],scope="session"}) end),
        button(compact.panel,"Atlas",294,154,110,function() if UI.open(app) then app:dispatch({type="setMode",mode="Navigate"}) end end)
    }
    compact.mute=compact.buttons[3]; state.compact=compact
    state.key=function(key)
        local player=playerNumber(app)
        if not getSpecificPlayer(player) then return end
        local prefs=values(app:view())
        local map=ISWorldMap_instance; local work=map and attached[map] and attached[map].workspace
        local core=getCore and getCore()
        if core and core.isDoingTextEntry and core:isDoingTextEntry() or work and work:hasTextFocus() or state.optionsHost and state.optionsHost.active and state.optionsHost:hasTextFocus() then return end
        local function matches(setting) return shortcut(prefs[setting],key,setting,prefs) end
        if matches("controls.open") then
            if work and map:isVisible() then work:setActive(not work.active)
            else UI.open(app) end
            return
        end
        if app:view().execution then
            if matches("controls.recenter") then recenter(); return
            elseif matches("controls.stop") then app:dispatch({type="pauseTrip"}); return end
        end
        if not work or not work.active or not map:isVisible() then return end
        if matches("controls.search") then work.search:focus()
        elseif matches("controls.recenter") then work:send({type="recenter"}); work:recenter()
        elseif matches("controls.stop") then work:send({type="pauseTrip"})
        elseif matches("controls.mark") then work:waypoint() end
    end
    Events.OnKeyPressed.Add(state.key)
    local ok=pcall(require,"PZAPI/ModOptions")
    if ok and PZAPI and PZAPI.ModOptions and not PZAPI.ModOptions:getOptions("KnoxAtlas") then
        local options=PZAPI.ModOptions:create("KnoxAtlas","KnoxAtlas")
        options:addDescription(label("Atlas preferences are searchable, resettable, and can apply globally, per world, or for this session."))
        options:addButton("settings",label("Open Atlas settings"),label("Enter a game to edit world and session settings."),function()
            if optionsApp then UI.openSettings(optionsApp) end
        end)
    end
    state.detach=function()
        if installs[app]~=state then return end
        Events.OnKeyPressed.Remove(state.key)
        compact.panel:removeFromUIManager()
        if compact.panel.onKeyRelease==keyRelease then compact.panel.onKeyRelease=ownKeyRelease end
        if compact.panel.isKeyConsumed==keyConsumed then compact.panel.isKeyConsumed=ownKeyConsumed end
        if compact.panel.wantKeyEvents==true then compact.panel:setWantKeyEvents(oldWantKeyEvents) end
        if state.optionsHost then state.optionsHost:closeSheet(); state.optionsHost=nil end
        local pending={}; for map,attachment in pairs(attached) do if attachment.app==app then pending[#pending+1]=map end end
        for _,map in ipairs(pending) do attached[map].detach() end
        installs[app]=nil
        if optionsApp==app then optionsApp=nil; for candidate in pairs(installs) do optionsApp=candidate; break end end
    end
    UI.update(app)
    return state.detach
end

return UI
