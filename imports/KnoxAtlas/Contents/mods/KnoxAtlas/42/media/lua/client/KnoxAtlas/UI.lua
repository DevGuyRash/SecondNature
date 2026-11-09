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
local UI = {}
local attached = {}
local installs = {}
local playerNumber
local optionsApp
local C={base={0.075,0.10,0.13},raised={0.13,0.17,0.21},line={0.31,0.39,0.45},text={0.94,0.94,0.91},muted={0.67,0.74,0.78},accent={0.29,0.78,0.83},warning={0.99,0.78,0.31}}

local function clean(value)
    return tostring(value==nil and "" or value):gsub("[%z\1-\8\11\12\14-\31]", " ")
end

local function label(value)
    local fallback=clean(value)
    return getTextOrNull("UI_KnoxAtlas_"..fallback:gsub("[^%w]","_")) or fallback
end

local function values(view)
    return view.settings and (view.settings.values or view.settings) or Settings.defaults()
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

local function guidanceLayout(view)
    local size=values(view)["navigation.maneuverSize"]
    local font=size=="normal" and UIFont.Small or size=="extra_large" and UIFont.Large or UIFont.Medium
    local lineHeight=getTextManager():getFontHeight(font)
    local distanceHeight=getTextManager():getFontHeight(UIFont.Large)
    return font,lineHeight,distanceHeight,lineHeight*2+distanceHeight+98
end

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

local function lines(text,width,font)
    local out={}
    for paragraph in (clean(text).."\n"):gmatch("(.-)\n") do
        local current=""
        for word in paragraph:gmatch("%S+") do
            local nextLine=current=="" and word or current.." "..word
            if current~="" and getTextManager():MeasureStringX(font or UIFont.Small,nextLine)>width then out[#out+1]=current; current=word
            else current=nextLine end
        end
        out[#out+1]=current
    end
    return out
end

local function paint(panel)
    panel.backgroundColor={r=C.base[1],g=C.base[2],b=C.base[3],a=0.96}
    panel.borderColor={r=C.line[1],g=C.line[2],b=C.line[3],a=1}
end

local function fitText(text,width)
    if getTextManager():MeasureStringX(UIFont.Small,text)<=width then return text end
    local chars={}; for character in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars+1]=character end
    while #chars>0 and getTextManager():MeasureStringX(UIFont.Small,table.concat(chars).."...")>width do table.remove(chars) end
    return table.concat(chars).."..."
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

local function flowButtons(buttons,width,x,y,gap,rowStart)
    local start=rowStart or x; local rowHeight=0
    for _,control in ipairs(buttons) do
        local w=math.min(control.atlasWidth or control.width,width-start)
        if x+w>width and x>start then x=start; y=y+rowHeight+gap; rowHeight=0 end
        control:setX(x); control:setY(y); control:setWidth(w)
        control:setTitle(fitText(control.atlasTitle or control.title,w-12))
        rowHeight=math.max(rowHeight,control.height); x=x+w+gap
    end
    return y+rowHeight
end

local function layoutGuidance(panel,buttons,view)
    local _,_,_,height=guidanceLayout(view)
    local footerHeight=flowButtons(buttons,panel.width-10,10,0,6)
    local rowHeight=buttons[1].height
    panel:setHeight(height+footerHeight-rowHeight)
    panel.atlasFooterHeight=footerHeight
    flowButtons(buttons,panel.width-10,10,panel.height-footerHeight-8,6)
end

local function entry(parent,text,x,y,w)
    local e=ISTextEntryBox:new(clean(text),x,y,w,28)
    e:initialise(); parent:addChild(e)
    e:setClearButton(true)
    if parent.insertNewLineOfButtons then parent:insertNewLineOfButtons(e) end
    if parent.atlasSheet and parent.atlasSheet.ready then parent.atlasSheet:autoGenerateJoypadButtonsLists() end
    return e
end

local function textLabel(parent,text,x,y,w)
    local e=ISLabel:new(x,y,22,label(text),C.text[1],C.text[2],C.text[3],1,UIFont.Small,true)
    e:initialise(); parent:addChild(e)
    if w then e:setWidth(w) end
    return e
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
    self.rows=rows or {}; self.cursor=math.max(1,math.min(self.cursor,#self.rows))
    self.top=math.max(1,math.min(self.top,math.max(1,#self.rows-math.floor(self.height/self.rowHeight)+1)))
end
function List:prerender()
    ISPanelJoypad.prerender(self)
    local view=self.workspace.app:view()
    local selected=view.selection and view.selection.entityIds or {}
    local last=math.min(#self.rows,self.top+math.ceil(self.height/self.rowHeight)-1)
    self:setStencilRect(1,1,self.width-2,self.height-2)
    for i=self.top,last do
        local row=self.rows[i]; local y=(i-self.top)*self.rowHeight
        if i==self.cursor then self:drawRect(1,y,self.width-2,self.rowHeight,0.8,0.15,0.23,0.28) end
        self:drawRect(6,y+self.rowHeight-1,self.width-12,1,0.6,C.line[1],C.line[2],C.line[3])
        local prefix=""
        if self.kind=="results" or self.kind=="memory" or self.kind=="facet" then
            self:drawRectBorder(8,y+12,14,14,1,C.muted[1],C.muted[2],C.muted[3])
            if self.kind=="facet" and row.checked or self.kind~="facet" and contains(selected,row.id) then self:drawText("x",10,y+8,C.accent[1],C.accent[2],C.accent[3],1,UIFont.Small) end
        elseif row.kind=="leg" then prefix="~ "
        elseif row.stopIndex then prefix=tostring(row.stopIndex)..". " end
        local x=(self.kind=="results" or self.kind=="memory" or self.kind=="facet") and 30 or 10
        self:drawText(prefix..clean(row.name or row.label or row.id):sub(1,80),x,y+6,C.text[1],C.text[2],C.text[3],1,UIFont.Small)
        local subtitle=row.subtitle or label(row.kind or "")
        if not row.subtitle and row.evidence and row.evidence[1] then subtitle=subtitle.." | "..label(row.evidence[1].evidence or "") end
        self:drawText(clean(subtitle),x,y+28,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
        if self.kind=="results" or self.kind=="memory" then self:drawText(">",self.width-20,y+12,C.accent[1],C.accent[2],C.accent[3],1,UIFont.Medium) end
        if self.dragTarget==i then self:drawRect(1,y,self.width-2,3,1,C.warning[1],C.warning[2],C.warning[3]) end
    end
    if #self.rows==0 then
        self:drawText(label(self.emptyText or "No results. Change the search or check source coverage."),10,14,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
    end
    self:clearStencilRect()
    if #self.rows>0 then
        self:drawTextRight(tostring(self.top).." / "..tostring(#self.rows),self.width-8,self.height-18,C.muted[1],C.muted[2],C.muted[3],0.8,UIFont.Small)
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
        if checkbox then local selected=w.app:view().selection; w:send({type="select",ids={row.id},selected=not contains(selected and selected.entityIds or {},row.id)})
        elseif navigate then
            if row.requiresLocationChoice then w:chooseLocation(row) else w:createRoute({row.id}) end
        else w:send({type="inspect",id=row.id,matchedBy=row.matchedBy,evidence=row.evidence}) end
    elseif self.kind=="route" then
        if row.kind=="return" then
            local p=row.returnStop.target or {}
            w:form("Return to origin",{},{{label="Close",run=function() end}},label("This is a derived return leg. It is not an additional editable destination.").."\n"..clean(p.x)..", "..clean(p.y).." | "..label("Floor").." "..clean(p.z).."\n"..label("Distance in tiles").." "..clean(row.returnLeg and row.returnLeg.distanceTiles))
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
            self.workspace:send({type="previewEdit",edit={type="moveStop",stopId=from.id,index=to.stopIndex or to.insertIndex}})
        end
    else self:activate(self.rows[self:rowAt(y)],x>self.width-28,x<28) end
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
    if row and row.stopIndex then self.workspace:send({type="previewEdit",edit={type="moveStop",stopId=row.id,index=math.max(1,row.stopIndex+delta)}}) end
end
function List:onJoypadDirLeft() if self.reorder then self:reorderBy(-1) end end
function List:onJoypadDirRight() if self.reorder then self:reorderBy(1) end end
function List:onKeyRelease(key)
    if key==Keyboard.KEY_UP then if isCtrlKeyDown() and self.kind=="route" then self:reorderBy(-1) else self:moveCursor(-1) end; return true end
    if key==Keyboard.KEY_DOWN then if isCtrlKeyDown() and self.kind=="route" then self:reorderBy(1) else self:moveCursor(1) end; return true end
    if key==Keyboard.KEY_SPACE then self:activate(self.rows[self.cursor],false,true); return true end
    if key==Keyboard.KEY_RETURN then self:activate(self.rows[self.cursor],false,false); return true end
end

local Body=ISPanelJoypad:derive("KnoxAtlasFormBody")
function Body:prerender() ISPanelJoypad.prerender(self); self:setStencilRect(1,1,self.width-2,self.height-2) end
function Body:render() self:clearStencilRect() end
function Body:onMouseWheel(delta) self:setYScroll(math.min(0,math.max(self.height-self:getScrollHeight(),self:getYScroll()-delta*36))); return true end

local Workspace=ISPanelJoypad:derive("KnoxAtlasWorkspace")
function Workspace:new(map,app)
    local o=ISPanelJoypad.new(self,0,0,map.width,map.height)
    o.map=map; o.app=app; o.background=false; o:setWantMouseEvents(false); o.active=true; o.status=""; o.lastRevision=-1
    return o
end
function Workspace:send(action)
    local ok,err=self.app:dispatch(action)
    if ok==false then self.status=clean(err or "Action could not be applied."); return false,self.status end
    if action.type=="export" then self.exportText=nil end
    if action.type=="query" then
        self.lastObservedText=action.text or ""; self.pendingText=nil; self.searchChanged=false
    end
    self.lastRevision=-1; return true
end
function Workspace:closeSheet()
    if self.keyboardControl and self.keyboardControl.unfocus then self.keyboardControl:unfocus() end
    self.keyboardControl=nil; self.tabIndex=0
    if self.sheet then
        local player=playerNumber and playerNumber(self.app) or 0
        local joypad=JoypadState and JoypadState.players[player+1]
        local focus=joypad and joypad.focus; local restore=false
        while focus do if focus==self.sheet then restore=true; break end; focus=focus.parent end
        for _,item in pairs(self.sheet.controls or {}) do if item.control.unfocus then item.control:unfocus() end end
        if self.sheet.search then self.sheet.search:unfocus() end
        self.sheet:setVisible(false); self:removeChild(self.sheet); self.sheet=nil
        self:autoGenerateJoypadButtonsLists()
        if restore then setJoypadFocus(player,self.active and self or self.map) end
    end
end
function Workspace:setActive(active)
    self.active=active; self:setVisible(active)
    if active then self:layout() else self:releaseFocus() end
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
    local focus=data and data.focus
    while focus do
        if focus==self then setJoypadFocus(player,self.map); break end
        focus=focus.parent
    end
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
        self.tabIndex=(current-1+(isShiftKeyDown() and -1 or 1))%#controls+1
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
        c.selected=(c.selected-1+(key==Keyboard.KEY_DOWN and 1 or -1))%math.max(1,#c.options)+1
        if c.onChange then c.onChange(c.target,c,(c.onChangeArgs or {})[1],(c.onChangeArgs or {})[2]) end
        return true
    end
    return false
end
function Workspace:form(title,fields,actions,description,desiredHeight)
    self:closeSheet()
    self.search:unfocus()
    local width=math.min(640,self.width-48)
    local height=math.min(self.height-100,desiredHeight or math.max(220,150+#fields*58))
    local sheet=ISPanelJoypad:new((self.width-width)/2,(self.height-height)/2,width,height)
    sheet:initialise(); paint(sheet); self:addChild(sheet); self.sheet=sheet
    textLabel(sheet,title,14,10,width-60)
    button(sheet,"Close",width-72,8,60,function() self:closeSheet() end)
    local errorLineHeight=getTextManager():getFontHeight(UIFont.Small)
    local errorHeight=errorLineHeight*2+8
    sheet.errorLines={}
    sheet.render=function(panel)
        ISPanelJoypad.render(panel)
        for i,line in ipairs(panel.errorLines) do
            panel:drawText(line,14,height-50-errorHeight+(i-1)*errorLineHeight,C.warning[1],C.warning[2],C.warning[3],1,UIFont.Small)
        end
    end
    local body=Body:new(10,44,width-20,height-100-errorHeight); body:initialise(); paint(body)
    body.atlasSheet=sheet
    body:addScrollBars(false); body:setScrollChildren(true); sheet:addChild(body)
    local y=8; local controls={}
    if description and description~="" then
        for _,line in ipairs(lines(description,width-58)) do textLabel(body,line,10,y); y=y+20 end
        y=y+8
    end
    for _,field in ipairs(fields) do
        textLabel(body,field.label or field.key,10,y,width-55); y=y+23
        local control
        if field.options then
            control=ISComboBox:new(10,y,width-60,28,body,nil); control:initialise()
            for i,option in ipairs(field.options) do
                control:addOption(label(type(option)=="table" and option.label or option))
                if optionValue(option)==field.value then control.selected=i end
            end
            body:addChild(control); body:insertNewLineOfButtons(control)
        else control=entry(body,field.value,10,y,width-60) end
        local fieldHeight=28
        if field.multiline and control.setMultipleLine then
            fieldHeight=180; control:setMultipleLine(true); control:setMaxLines(1024); control:setHeight(fieldHeight)
        end
        if field.readOnly then
            if control.setEditable then control:setEditable(false) else control.disabled=true end
            if control.setClearButton then control:setClearButton(false) end
        end
        controls[field.key]={control=control,field=field}; y=y+38
        y=y+fieldHeight-28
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
        sheet.actionButtons[i]=button(sheet,action.label,12+(i-1)*(bw+6),height-42,bw,function()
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
    sheet.onJoypadDown=function(_,key,data) if key==Joypad.BButton then self:closeSheet(); setJoypadFocus(data.player,self) else ISPanelJoypad.onJoypadDown(sheet,key,data) end end
    sheet:autoGenerateJoypadButtonsLists()
    sheet.ensureVisible=function(panel)
        if not panel.joyfocus then return end
        local children=panel:getVisibleChildren(panel.joypadIndexY)
        local control=children[panel.joypadIndex]
        if control then revealControl(control,panel.body) end
    end
    sheet.ready=true
    local player=playerNumber and playerNumber(self.app) or self.app.playerNum or 0
    if JoypadState and JoypadState.players[player+1] and (self.joyfocus or self.header.joyfocus or self.list.joyfocus or self.routeList.joyfocus) then setJoypadFocus(player,sheet) end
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
    self.search=entry(self.header,"",12,43,self.header.width-190)
    self.search:setPlaceholderText(label("Search names, IDs, places, or an expression"))
    self.lastObservedText=self.search:getText()
    self.search.onTextChange=function() self.searchChanged=true; self.pendingText=self.search:getText(); self.pendingAt=getTimestampMs() end
    self.search.onCommandEntered=function() self:runSearch() end
    self.filterButton=button(self.header,"Filters",self.header.width-82,43,70,function() self:showFilters() end)
    self.suggestButton=button(self.header,"Suggestions",self.header.width-174,43,86,function() self:showSuggestions() end)
    self.scopeChip=button(self.header,"Same entity",12,79,140,function() self:showFilters() end)
    self.facetButtons={}
    local facetLabels={kind="Entity type",evidence="Evidence",source="Source",floor="Floor",region="Region"}
    for i,field in ipairs({"kind","evidence","source","floor","region"}) do
        self.facetButtons[#self.facetButtons+1]=button(self.header,facetLabels[field],158+(i-1)*114,79,108,function() self:facetPicker(field) end)
    end
    self.left=ISPanelJoypad:new(12,130,300,math.max(200,self.height-265)); self.left:initialise(); paint(self.left); self:addChild(self.left)
    self.resultCount=textLabel(self.left,"Catalog loading",12,8)
    self.list=List:new(6,38,self.left.width-12,self.left.height-120,self,"results"); self.list:initialise(); self.left:addChild(self.list)
    self.pagePrev=button(self.left,"Previous",8,self.left.height-72,133,function() self:changePage(-1) end)
    self.pageNext=button(self.left,"Next",145,self.left.height-72,147,function() self:changePage(1) end)
    self.pageSelect=button(self.left,"Select this page",8,self.left.height-37,133,function()
        local ids={}; for _,row in ipairs(self.list.rows) do ids[#ids+1]=row.id end
        self:send({type="selectPage",ids=ids})
    end)
    self.allSelect=button(self.left,"Select all matching",145,self.left.height-37,147,function() self:send({type="selectAll"}) end)
    self.right=ISPanelJoypad:new(self.width-342,130,330,math.max(200,self.height-265)); self.right:initialise(); paint(self.right); self:addChild(self.right)
    self.rightLines={label("Choose a result to inspect its evidence.")}
    self.right.prerender=function(panel)
        ISPanelJoypad.prerender(panel)
        panel:setStencilRect(8,8,panel.width-16,panel.height-60)
        for i,line in ipairs(self.rightLines) do
            if i*20>panel.height-60 then break end
            panel:drawText(line,12,8+(i-1)*20,C.text[1],C.text[2],C.text[3],1,UIFont.Small)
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
            if spec[2]=="saveCollection" then self:prompt("Collection name","name","",function(name) return self:send({type="saveCollection",name=name}) end)
            elseif spec[2]=="createPlan" then self:createRoute()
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

function Workspace:browser(title,rows,onActivate,description)
    local sheet=self:form(title,{},{{label="Close",run=function() end}},description,600)
    local search=entry(sheet.body,"",10,8,sheet.body.width-40)
    sheet.search=search
    search:setPlaceholderText(label("Search this list"))
    local list=List:new(8,46,sheet.body.width-36,sheet.body.height-55,self,"browser")
    list:initialise(); sheet.body:addChild(list); list.onActivate=onActivate; list:setRows(rows)
    list.joypadParent=sheet; sheet:autoGenerateJoypadButtonsLists()
    sheet.body:setScrollHeight(sheet.body.height)
    search.onTextChange=function()
        local query=lower(search:getText()); local filtered={}
        for _,row in ipairs(rows) do if (lower(row.name or row.label or row.id).." "..lower(row.subtitle)):find(query,1,true) then filtered[#filtered+1]=row end end
        list:setRows(filtered)
    end
    return sheet,list,search
end

function Workspace:runSearch()
    local text=self.search:getText()
    self.pendingText=nil; self.searchChanged=false; self.lastObservedText=text
    self:send({type="query",text=text,scope={kind=values(self.app:view())["search.scope"] or "entity"}})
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
    local sheet,list=self:browser(label(field),rows,function(row) row.checked=not row.checked end)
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
        {key="field",label="Field",value="kind",options={"kind","name","category","source","map","mod","region","floor","evidence","observed.age","memory.state","access","route.detour"}},
        {key="operator",label="Comparison",value="IN",options=operators},
        {key="value",label="Values or regular expression",value=""},
        {key="scope",label="Match within",value=values(view)["search.scope"],options={"entity","container","room","building","area","route"}}}
    local description="Expressions preserve parentheses and unknown values. IN uses a comma-separated list. MATCHES uses /expression/flags. A definition is not a confirmed location."
    self:form("Search and filters",fields,{
        {label="Run expression",run=function(v) return self:send({type="query",text=v.text,scope={kind=v.scope}}) end},
        {label="Add filter",run=function(v)
            local clause=v.field.." "..v.operator
            if v.operator=="IN" or v.operator=="NOT IN" then clause=clause.." ("..v.value..")"
            elseif v.operator~="IS UNKNOWN" then clause=clause.." "..v.value end
            local text=v.text
            if v.join=="NOT" then clause="NOT ("..clause..")" end
            text=text=="" and clause or "("..text..") "..(v.join=="OR" and "OR" or "AND").." ("..clause..")"
            self.search:setText(text); return self:send({type="query",text=text,scope={kind=v.scope}})
        end},
        {label="Facet values",run=function() self:showFacets(facets); return false end},
        {label="Save query",run=function(v) self:prompt("Saved search name","name","",function(name) return self:send({type="saveQuery",name=name,text=v.text,scope={kind=v.scope}}) end); return false end}
    },description)
end

function Workspace:showFacets(facets)
    local rows={{id="builder",name=label("Edit nested query groups"),subtitle=label("ANY, ALL, NOT, and same-location scope"),builder=true},
        {id="help",name=label("Query and regex help"),subtitle=label("Grammar, units, unknown values, and supported expressions"),help=true}}
    for field,options in pairs(facets) do
        for key,option in pairs(type(options)=="table" and (options.values or options) or {}) do
            local value=type(option)=="table" and (option.value or option.id or option.name) or key
            local count=type(option)=="table" and option.count or option
            rows[#rows+1]={id=field..":"..clean(value),name=field.." = "..clean(value),subtitle=clean(count).." matches",field=field,value=value}
        end
    end
    table.sort(rows,function(a,b) return a.name<b.name end)
    self:browser("Indexed filter values",rows,function(row)
        if row.builder then self:showQueryBuilder(); return end
        if row.help then self:showQueryHelp(); return end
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
    local rows={}
    local function visit(node,parent,key,depth)
        if #rows>=256 then return end
        rows[#rows+1]={id=tostring(#rows+1),name=string.rep("  ",depth)..clean(node.type)..(node.within and " "..node.within or ""),subtitle=Query.format(node),node=node,parent=parent,key=key}
        for i,child in ipairs(node.children or {}) do visit(child,node.children,i,depth+1) end
        if node.child then visit(node.child,node,"child",depth+1) end
    end
    visit(draft,nil,nil,0)
    local sheet,list=self:browser("Nested query builder",rows,function(row)
        self:form("Edit query group",{{key="expression",label="This group's expression",value=Query.format(row.node),multiline=true},
            {key="mode",label="New group operator",value="and",options={{label="ALL, same entity",value="and"},{label="ANY",value="or"},{label="ALL within one location",value="all_location"}}},
            {key="within",label="Location group scope",value="building",options={"container","room","building","area","route"}}},
            {{label="Replace group",run=function(v)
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
                elseif row.parent then row.parent[row.key]={type="text",value=""}
                else draft={type="text",value=""} end
                self:showQueryBuilder(draft); return false
            end}},label("Each row is part of one typed query. Applying preserves its grouping and unknown-value semantics."),600)
    end)
    list:setHeight(list.height-38)
    button(sheet.body,"Apply query",10,sheet.body.height-36,160,function()
        if self:send({type="setQueryAst",ast=draft}) then self.search:setText(Query.format(draft)); self.pendingText=nil; self:closeSheet() end
    end)
end

function Workspace:showSettings()
    local view=self.app:view(); local effective=values(view); local rows={}
    for _,spec in ipairs(Settings.schema) do
        rows[#rows+1]={id=spec.key,name=label(spec.label),subtitle=spec.group.." | "..(spec.advanced and label("Advanced") or label("Basic")).." | "..clean(effective[spec.key]),spec=spec}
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
            if (advanced or not row.spec or not row.spec.advanced) and (lower(row.name.." "..row.subtitle.." "..row.id)):find(q,1,true) then filtered[#filtered+1]=row end
        end
        list:setRows(filtered)
    end
    button(sheet.body,"Advanced",sheet.body.width-128,8,100,function() advanced=not advanced; filter() end)
    search.onTextChange=filter; filter()
end

function Workspace:dataActions()
    self:browser("Data and privacy",{{id="import",name=label("Import data"),subtitle=label("Validate a route, waypoints, or settings preset")},
        {id="export",name=label("Export settings preset"),subtitle=label("Keep preferences separate from observations")},
        {id="waypoints",name=label("Export private waypoints"),subtitle=label("Review coordinates and private names")},
        {id="purge",name=label("Purge public cache"),subtitle=label("Keep private routes, waypoints, and observations")},
        {id="learning",name=label("Reset private learning"),subtitle=label("Keep authored routes and observation records")},
        {id="forget",name=label("Forget this Atlas profile"),subtitle=label("Delete this profile's private Atlas records after confirmation")}},function(row)
        if row.id=="import" then self:importData()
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
    self:browser("Coverage and diagnostics",rows,function(row) self:form(row.name,{},{{label="Close",run=function() end}},row.subtitle,280) end)
end

function Workspace:editSetting(spec)
    local view=self.app:view(); local value=values(view)[spec.key]
    local options=spec.options
    if spec.type=="boolean" then options={{label="On",value=true},{label="Off",value=false}} end
    local reason=spec.capability and not (view.capabilities or {})[spec.capability] and spec.unsupported or nil
    local origin=view.settings and view.settings.origins and view.settings.origins[spec.key] or "default"
    local description=label(spec.description).." "..label("Default").." "..clean(spec.default)..(spec.units~="" and " "..spec.units or "").." "..label("Effective scope").." "..label(origin)
    if reason then description=description.." "..label(reason) end
    local sheet=self:form(spec.label,{{key="value",label=spec.label..(spec.units~="" and " ("..spec.units..")" or ""),value=value,options=options,type=spec.type,readOnly=reason~=nil},
        {key="scope",label="Apply to",value="world",options={"global","world","session"}}},
        {{label="Apply",run=function(v)
            if reason then self.status=reason; return false end
            local valid,err=Settings.validate(spec.key,v.value)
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

function Workspace:editSource(source)
    local id=source.id or source.sourceId
    local coverage={}
    for key,value in pairs(source.coverage or {}) do coverage[#coverage+1]=key.." "..clean(value) end
    local description=clean(source.description).."\n"..label("Lineage").." "..clean(source.lineageId).."\n"..label("License").." "..clean(source.license or source.attribution).."\n"..label("Data revision").." "..clean(source.datasetVersion or source.revision or source.version).."\n"..label("Dataset date").." "..clean(source.datasetDate).."\n"..label("Coverage").." "..table.concat(coverage,", ").."\n"..clean(source.error or source.reason).."\n"..label("Pack checks reread installed files. Steam Workshop delivers updates.")
    if source.checkedAtMs then description=description.."\n"..label("Hours since successful check").." "..string.format("%.1f",math.max(0,getTimestampMs()-source.checkedAtMs)/3600000) end
    if source.localData then description=description.."\n"..label("Bundled game facts load with the mod. They describe possible vanilla sources; server changes and current contents remain unknown.") end
    self:form(source.name or id,{{key="enabled",label="Use this source",value=source.enabled==true,options={{label="Enabled",value=true},{label="Disabled",value=false}}},
        {key="domains",label="Allowed domains, comma separated; blank permits all",value=table.concat(source.enabledDomains or source.domains or source.availableDomains or source.manifest and source.manifest.domains or {},",")},
        {key="policy",label="Installed pack check policy",value=source.policy or "manual",options={"manual","on_load","interval","combined"}},
        {key="hours",label="Check interval in hours",value=source.intervalHours or 24,type="number"},
        {key="precedence",label="Contribution",value=source.precedence or "supplementary",options={"fallback","supplementary"}}},
        {{label="Apply",run=function(v)
            local domains={}; for d in v.domains:gmatch("[^,%s]+") do domains[#domains+1]=d end
            return self:send({type="setSource",sourceId=id,enabled=v.enabled,domains=domains,allDomains=#domains==0,policy=v.policy,intervalHours=v.hours,precedence=v.precedence})
        end},{label="Check installed",run=function() return self:send({type="refreshSources",sourceIds={id},revalidate=true}) end},
        {label="Purge cache",run=function() self:confirm("Purge this source cache",label("Private routes, notes, and observations are retained."),function() return self:send({type="purgePublic",sourceId=id}) end); return false end}},description)
end

function Workspace:chooseLocation(row)
    local rows,locations={},{}
    for _,point in ipairs(row.locations or {}) do locations[#locations+1]=point end
    if #locations==0 then for _,claim in ipairs(row.claims or {}) do if claim.point then locations[#locations+1]=claim.point end end end
    for i,p in ipairs(locations) do rows[#rows+1]={id=tostring(i),name=clean(row.name).." "..tostring(i),subtitle=clean(p.x)..", "..clean(p.y).." | "..label("Floor").." "..clean(p.z or 0),point=p} end
    self:browser("Choose a location candidate",rows,function(candidate) self:createRoute({row.id},{{id=row.id,target=candidate.point,label=row.name}}) end)
end

function Workspace:createRoute(ids,targets)
    local view=self.app:view()
    self:form("Create route",{{key="origin",label="Origin",value="current",options={"current","fixed"}},
        {key="x",label="Fixed origin X",value="",type="number"},{key="y",label="Fixed origin Y",value="",type="number"},{key="z",label="Fixed origin floor",value=0,type="number"},
        {key="returnToOrigin",label="Endpoint",value=false,options={{label="Last selected stop",value=false},{label="Return to origin",value=true}}},
        {key="objective",label="Objective",value=values(view)["route.objective"],options={"shortest","fastest","fuel","exposure","balanced"}},
        {key="vehicle",label="Vehicle preference",value="current",options={"current","manual","walking"}}},
        {{label="Create plan",run=function(v)
            if v.origin=="fixed" and (not v.x or not v.y or not v.z) then self.status=label("Enter a complete fixed origin."); return false end
            return self:send({type="createPlan",ids=ids,targets=targets,selectionId=view.selection and view.selection.id,
                origin={mode=v.origin,point=v.origin=="fixed" and {x=v.x,y=v.y,z=v.z} or nil},
                returnToOrigin=v.returnToOrigin,objective=v.objective,vehicle=v.vehicle})
        end},{label="Cancel",run=function() end}},label("Selection order is retained. Locations without usable coordinates require a location candidate before routing."))
end

function Workspace:selectionActions()
    self:browser("Selection and saved searches",{{id="pin",name=label("Pin selected results"),subtitle=label("Retain visual pins independently of filtering")},
        {id="tag",name=label("Tag selected results"),subtitle=label("Private annotations")},
        {id="compare",name=label("Compare selected results"),subtitle=label("Properties, evidence, and unknown values")},
        {id="collections",name=label("My collections"),subtitle=label("Restore a stable set of selected identities")},
        {id="searches",name=label("Saved searches"),subtitle=label("Restore an expression and its scope")},
        {id="waypoint",name=label("Add waypoint"),subtitle=label("Private floor-aware annotation")}},function(row)
        if row.id=="pin" then self:send({type="pinSelection",pinned=true}); self:closeSheet()
        elseif row.id=="tag" then self:prompt("Tags, comma separated","tags","",function(text) local tags={}; for tag in text:gmatch("[^,]+") do tags[#tags+1]=tag end; return self:send({type="batchTag",tags=tags}) end)
        elseif row.id=="compare" then self:send({type="compareSelection"}); self:closeSheet()
        elseif row.id=="waypoint" then self:waypoint()
        elseif row.id=="searches" then
            local rows={}; for _,saved in pairs(self.app:view().searches or {}) do rows[#rows+1]={id=saved.id,name=saved.name,subtitle=saved.text or saved.expression,saved=saved} end
            self:browser("Saved searches",rows,function(r) self:send({type="query",text=r.saved.text or r.saved.expression,scope=r.saved.scope}); self:closeSheet() end)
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

function Workspace:showLibrary()
    local rows={}
    for _,plan in ipairs(array(self.app:view().library)) do
        rows[#rows+1]={id=plan.id,name=(plan.favorite and "* " or "")..clean(plan.name),
            subtitle=tostring(#(plan.stops or {})).." "..label("stops").." | "..table.concat(plan.tags or {},", ").." | "..label("Modified").." "..clean(plan.modified).." | "..clean(plan.compatibility or "Compatibility checked on load"),plan=plan}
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

function Workspace:libraryActions(plan)
    local warnings={}
    for _,warning in ipairs(plan.warnings or {}) do warnings[#warnings+1]=clean(type(warning)=="table" and warning.message or warning) end
    local preference=values(self.app:view())["library.loadSettings"] or "saved"
    local fields={{key="name",label="Name",value=plan.name},{key="tags",label="Tags, comma separated",value=table.concat(plan.tags or {},",")},
        {key="favorite",label="Favorite",value=plan.favorite==true,options={{label="Yes",value=true},{label="No",value=false}}},
        {key="notes",label="Notes",value=plan.notes or ""}}
    if preference=="ask" then table.insert(fields,1,{key="settings",label="Route preferences",value="choose",options={{label="Choose saved or current preferences",value="choose"},{label="Saved route preferences",value="saved"},{label="Current preferences",value="current"}}}) end
    self:form(plan.name or "Saved route",fields,{
        {label="Load preview",run=function(v)
            local selected=preference=="ask" and v.settings or preference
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
        {label="More",run=function() self:form("Saved route actions",{},{{label="Duplicate",run=function() return self:send({type="duplicatePlan",planId=plan.id}) end},
            {label="Export",run=function() self:exportData("plan",plan.id,"saved"); return false end},
            {label="Delete",run=function()
                local remove=function() return self:send({type="deletePlan",planId=plan.id}) end
                if values(self.app:view())["library.confirmDelete"]~=false then self:confirm("Delete saved route",clean(plan.name),remove); return false end
                return remove()
            end}},label("Deleting a template does not mark objectives complete.")); return false end},
        {label="Back",run=function() self:showLibrary(); return false end}
    },label("Load previews planning intent and compatibility. It does not start guidance.").."\n"..table.concat(warnings,"\n"))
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

function Workspace:editStop(stop,index)
    if not stop then return end
    self:send({type="inspectStop",stopId=stop.id})
    local p=stop.target or {}; local a=stop.approach or {}
    self:form("Edit stop "..tostring(index),{
        {key="label",label="Label",value=stop.label},{key="note",label="Note",value=stop.note},
        {key="x",label="Target X",value=p.x,type="number"},{key="y",label="Target Y",value=p.y,type="number"},{key="z",label="Target floor",value=p.z or 0,type="number"},
        {key="ax",label="Approach X, blank for target",value=a.x,type="number"},{key="ay",label="Approach Y",value=a.y,type="number"},{key="az",label="Approach floor",value=a.z or 0,type="number"},
        {key="duration",label="Planned stop seconds",value=stop.durationSeconds or 0,type="number"},
        {key="optional",label="Visit",value=stop.optional==true,options={{label="Required",value=false},{label="Optional",value=true}}},
        {key="locked",label="Order lock",value=stop.locked==true,options={{label="Unlocked",value=false},{label="Keep position",value=true}}},
        {key="depends",label="Required preceding stop IDs, comma separated",value=table.concat(stop.dependsOn or {},",")}},
        {{label="Preview changes",run=function(v)
            if not v.x or not v.y or not v.z or not v.duration or v.duration<0 then self.status=label("Enter valid coordinates and a nonnegative duration."); return false end
            if (v.ax and not v.ay) or (v.ay and not v.ax) then self.status=label("Enter both approach coordinates."); return false end
            local deps={}; for id in v.depends:gmatch("[^,%s]+") do deps[#deps+1]=id end
            return self:send({type="previewEdit",edit={type="updateStop",stopId=stop.id,changes={label=v.label,note=v.note,target={x=v.x,y=v.y,z=v.z},
                approach=v.ax and {x=v.ax,y=v.ay,z=v.az or 0} or {x=v.x,y=v.y,z=v.z},durationSeconds=v.duration,optional=v.optional,locked=v.locked,dependsOn=deps}}})
        end},{label="Move",run=function() self:form("Move stop",{{key="index",label="Requested position",value=index,type="number"}},
            {{label="Preview order",run=function(v) return self:send({type="previewEdit",edit={type="moveStop",stopId=stop.id,index=v.index}}) end},
            {label="Cancel",run=function() end}},label("Locked positions and dependencies remain enforced.")); return false end},
        {label="More",run=function() self:form("Stop actions",{},{{label="Skip this trip",run=function() return self:send({type="skipStop",stopId=stop.id}) end},
            {label="Confirm objective",run=function() return self:send({type="completeObjective",stopId=stop.id}) end},
            {label="Remove",run=function() return self:send({type="previewEdit",edit={type="removeStop",stopId=stop.id}}) end}},label("Arrival and completing an inspection or acquisition objective are separate.")); return false end},
        {label="Cancel",run=function() end}},label("Target and parking approach remain separate. A vehicle route ends at the approach."))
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
        label("From").." "..clean(leg.fromStopId).."\n"..label("To").." "..clean(leg.toStopId).."\n"..label("Distance").." "..clean(leg.distanceTiles).." tiles\n"..
        label("Estimated driving seconds").." "..clean(leg.expectedSeconds or "Unavailable").."\n"..label("Estimated fuel").." "..clean(leg.fuel or "Unavailable").."\n"..
        label("Approach only requires a known retained join and keeps the selected section and downstream geometry."))
end

function Workspace:showAlternatives(legId)
    local plan=self.app:view().plan or {}; local calculation=plan.calculation or {}; local rows={}
    for i,alternative in ipairs(calculation.alternatives or {}) do
        rows[#rows+1]={id=alternative.id or tostring(i),name=label("Candidate").." "..tostring(i),
            subtitle=clean(alternative.distanceTiles).." tiles | "..clean(alternative.expectedSeconds or "Unknown").." "..label("seconds").." | "..clean(alternative.fuel or "Unknown").." "..label("fuel"),alternative=alternative,index=i}
    end
    if #rows==0 then self:form("Route alternatives",{},{{label="Close",run=function() end}},label("The bounded search did not produce a distinct feasible candidate for this snapshot. This does not prove that no other route exists.")); return end
    self:browser("Route alternatives",rows,function(row)
        local alt=row.alternative
        self:form(row.name,{},{{label="Preview candidate",run=function() return self:send({type="chooseAlternative",legId=legId,index=row.index}) end},
            {label="Cancel",run=function() end}},row.subtitle.."\n"..clean(alt.explanation).."\n"..label("Exactness").." "..clean(alt.exactness),400)
    end)
end

function Workspace:chooseRoad(leg)
    local rows={}
    for _,road in ipairs(self.app:view().map and self.app:view().map.roads or {}) do
        rows[#rows+1]={id=road.id,name=road.label or road.name or road.id,subtitle=label("Road section").." | "..clean(road.anchor and road.anchor.z or road.geometry and road.geometry[1] and road.geometry[1].z),road=road}
    end
    self:browser("Choose a road section",rows,function(row) self:editRoad(row.road,leg) end)
end

function Workspace:editRoad(road,leg)
    local view=self.app:view(); local prefs=values(view); local plan=view.plan
    if not plan then self.status=label("Create a route before choosing a road section."); return end
    road=Overlay.section(road,nil,nil,values(self.app:view())["route.roadSectionLength"])
    self:send({type="inspectRoad",road=road})
    local legs,legById={},{}; local calculation=plan.calculation or {}
    for _,candidate in ipairs(calculation.legs or {}) do legs[#legs+1]={label=clean(candidate.fromStopId).." > "..clean(candidate.toStopId),value=candidate.id}; legById[candidate.id]=candidate end
    if #legs==0 then
        local from="origin"
        for _,stop in ipairs(plan.stops or {}) do legs[#legs+1]={label=from.." > "..stop.id,value="leg-"..from..">"..stop.id}; from=stop.id end
    end
    local anchor=road.anchor or {}; local first=anchor.entry or road.geometry and road.geometry[1] or {}
    local last=anchor.exit or road.geometry and road.geometry[#road.geometry] or {}
    local joins=joinChoices(leg or legById[legs[1] and legs[1].value])
    local sheet=self:form("Road section",{{key="leg",label="Owning leg",value=leg and leg.id or legs[1] and legs[1].value,options=legs},
        {key="mode",label="Road choice",value=road.mode or prefs["route.roadMode"],options={{label="Must use this section",value="must"},{label="Prefer this section",value="prefer"},{label="Avoid this section",value="avoid"}}},
        {key="direction",label="Traversal direction",value=road.direction or prefs["route.roadDirection"],options={{label="Either permitted direction",value="either"},{label="Entry to exit",value="forward"},{label="Exit to entry",value="reverse"}}},
        {key="scope",label="Recalculation scope",value=prefs["route.recalculationScope"],options={{label="Selected leg",value="selectedLeg"},{label="Approach only",value="approach"},{label="From this row onward",value="fromStop"},{label="Remaining route",value="remaining"}}},
        {key="join",label="Retained join for Approach only",value=joins[1] and joins[1].value,options=joins}},
        {{label="Preview choice",run=function(v)
            local from,to
            if v.leg then from,to=v.leg:match("^leg%-(.-)>(.+)$") end
            if not to then self.status=label("Choose a route leg."); return false end
            local join; for _,candidate in ipairs(joins) do if candidate.value==v.join then join=candidate.join end end
            local scope=v.scope=="fromStop" and {kind=v.scope,stopId=from} or {kind=v.scope,legId=v.leg,stopId=to,retainedJoin=join}
            return self:send({type="previewEdit",scope=scope,edit={type="addRoad",scope=scope,choice={id=road.mode and road.id or nil,fromStopId=from,toStopId=to,anchor=anchor,direction=v.direction,mode=v.mode}}})
        end},{label="Remove choice",run=function()
            if not road.mode then self.status=label("This section is not a route constraint."); return false end
            return self:send({type="previewEdit",edit={type="removeRoad",roadId=road.id}})
        end},{label="Cancel",run=function() end}},
        clean(road.label or road.id).."\n"..label("Entry").." "..clean(first.x)..", "..clean(first.y).."\n"..label("Exit").." "..clean(last.x)..", "..clean(last.y).."\n"..
        label("A required section must be traversed in its permitted direction. Hard exclusions remain in force. This does not add an arrival stop.").."\n"..label("Binding").." "..clean(road.binding or "matched"))
    sheet.controls.leg.control.onChange=function(_,combo)
        joins=joinChoices(legById[legs[combo.selected] and legs[combo.selected].value])
        local control=sheet.controls.join.control
        control.options={}; control.selected=1; sheet.controls.join.field.options=joins
        for _,choice in ipairs(joins) do control:addOption(choice.label) end
    end
end

function Workspace:planActions()
    local plan=self.app:view().plan
    if not plan then self.status=label("Create a plan first."); return end
    self:browser("Plan actions",{
        {id="reverse",name=label("Reverse route"),subtitle=label("Preview directional constraints and dependencies")},
        {id="roads",name=label("Choose a road section"),subtitle=label("Must use, prefer, or avoid")},
        {id="metadata",name=label("Route notes and tags"),subtitle=clean(plan.name)},
        {id="settings",name=label("Route preferences"),subtitle=label("Explicit per-route overrides")},
        {id="alternatives",name=label("Route alternatives"),subtitle=label("Distinct feasible candidates and declared extra exclusions")},
        {id="import",name=label("Import data"),subtitle=label("Validate before applying")},
        {id="export",name=label("Export route"),subtitle=label("Review private data")},
        {id="waypoint",name=label("Add waypoint"),subtitle=label("Private floor-aware annotation")}},
        function(row)
            if row.id=="reverse" then self:send({type="previewEdit",edit={type="reverse"}}); self:closeSheet()
            elseif row.id=="roads" then self:chooseRoad()
            elseif row.id=="settings" then self:routePreferences()
            elseif row.id=="alternatives" then self:showAlternatives()
            elseif row.id=="metadata" then self:form("Route details",{{key="notes",label="Notes",value=plan.notes},{key="tags",label="Tags",value=table.concat(plan.tags or {},",")}},
                {{label="Save details",run=function(v) local tags={}; for tag in v.tags:gmatch("[^,]+") do tags[#tags+1]=tag end; return self:send({type="setPlanMetadata",notes=v.notes,tags=tags}) end},{label="Cancel",run=function() end}})
            elseif row.id=="import" then self:importData()
            elseif row.id=="export" then self:exportData("plan",plan.id,"draft")
            elseif row.id=="waypoint" then self:waypoint() end
        end)
end

function Workspace:routePreferences()
    local plan=self.app:view().plan or {}; local s=plan.settings or {}; local global=values(self.app:view())
    local objective=s.objective or s["route.objective"] or global["route.objective"]
    objective=({distance="shortest",time="fastest",risk="exposure"})[objective] or objective
    local highways=s.avoidHighways or s["route.highways"] or global["route.highways"]
    if highways=="prefer" then highways="prefer_avoid" end
    local allowUTurns=s.allowUTurns
    if allowUTurns==nil then allowUTurns=s["route.allowUTurns"] end
    if allowUTurns==nil then allowUTurns=global["route.allowUTurns"] end
    self:form("Route preferences",{{key="objective",label="Objective",value=objective,options={"shortest","fastest","fuel","exposure","balanced"}},
        {key="highways",label="Highway rule",value=highways,options={"off","prefer_avoid","exclude"}},
        {key="surfaceRule",label="Surface rule",value=s.surfaceRule or s["route.surface"] or global["route.surface"],options={"any","prefer_paved","paved_only"}},
        {key="allowUTurns",label="U-turns",value=allowUTurns~=false,options={{label="Allowed",value=true},{label="Prohibited",value=false}}}},
        {{label="Preview preferences",run=function(v)
            return self:send({type="previewEdit",edit={type="settings",settings={objective=v.objective,avoidHighways=v.highways,surfaceRule=v.surfaceRule,allowUTurns=v.allowUTurns}}})
        end},{label="Cancel",run=function() end}},label("A preference may be outweighed. A prohibition cannot be silently relaxed. Estimates require usable evidence."))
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
    self:form("Start guidance",{{key="stopId",label="Selected starting stop",value="choose",options=options}},actions,
        label("New trip resets execution progress. Resume retains eligible progress and recalculates from the current position. Neither marks loot objectives complete."))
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
        elseif row.id=="route" then
            local locations={}; local seen={}
            for _,candidate in ipairs(item.locationCandidates or {}) do if candidate.point then locations[#locations+1]=candidate.point end end
            for _,claim in ipairs(item.claims or {}) do if claim.point then local k=clean(claim.point.x)..":"..clean(claim.point.y)..":"..clean(claim.point.z); if not seen[k] then locations[#locations+1]=claim.point; seen[k]=true end end end
            if #locations>1 or item.requiresLocationChoice then self:chooseLocation({id=item.id,name=item.name,locations=locations}) else self:createRoute({item.id}) end
        elseif row.id=="select" then self:send({type="select",ids={item.id},selected=true}); self:closeSheet()
        elseif row.id=="show" then self:send({type="showSelection",ids={item.id}}); self:closeSheet()
        elseif row.id=="waypoint" then self:waypoint(nil,item.point or item.claims and item.claims[1] and item.claims[1].point)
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

function Workspace:showNavigation()
    local view=self.app:view(); local g=view.guidance or {}; local e=view.execution or {}
    local linesText=label("Trip status").." "..clean(e.status or g.status or "No active trip").."\n"..label("Remaining distance").." "..clean(g.remainingDistanceTiles or "Unknown").." tiles\n"..
        label("Estimated driving seconds").." "..clean(g.expectedDrivingSeconds or "Unavailable").."\n"..label("Estimated fuel").." "..clean(g.expectedFuel or "Unavailable").."\n"..
        clean(g.warning).."\n"..label("Arrival does not confirm that an inspection or acquisition objective is complete.")
    self:form("Navigation",{{key="orientation",label="Display orientation",value=values(view)["map.orientation"],options={"native","north","heading","isometric"}},
        {key="follow",label="Map follow",value=values(view)["navigation.follow"],options={"follow","browse"}}},
        {{label="Apply view",run=function(v) self:send({type="setSetting",key="map.orientation",value=v.orientation,scope="session"}); return self:send({type="setSetting",key="navigation.follow",value=v.follow,scope="session"}) end},
        {label="Resume",run=function() return self:send({type="resumeTrip"}) end},
        {label="Skip stop",run=function() return self:send({type="skipStop",stopId=e.currentStopId}) end},
        {label="Confirm objective",run=function() return self:send({type="completeObjective",stopId=e.currentStopId}) end}},linesText)
end

function Workspace:recenter()
    local view=self.app:view(); local point=view.map and view.map.position
    if point and self.map.mapAPI then self.map.mapAPI:centerOn(point.x,point.y) end
end

function Workspace:drawGuidance(panel)
    ISPanelJoypad.prerender(panel)
    local view=self.app:view(); local g=view.guidance or {}; local maneuver=g.maneuver or {}
    local instructions={left="Turn left",right="Turn right",u_turn="Make a U-turn",arrive="Approach the destination",continue="Continue along the route"}
    local text=maneuver.instruction or maneuver.text or instructions[maneuver.kind] and label(instructions[maneuver.kind]) or maneuver.kind or g.warning or label("No active guidance")
    if maneuver.roadName and maneuver.roadName~="" then text=text.." | "..clean(maneuver.roadName) end
    if g.reversing then text=label("Reversing").." | "..text end
    if g.finalGuidance then text=label("Final approach bearing. No drivable road is confirmed.") end
    local font,lineHeight,distanceHeight=guidanceLayout(view)
    local textHeight=lineHeight*2
    panel:setStencilRect(8,4,panel.width-76,panel.height-(panel.atlasFooterHeight or 28)-16)
    local instructionLines=lines(text,panel.width-90,font)
    for i=1,math.min(2,#instructionLines) do panel:drawText(instructionLines[i],14,6+(i-1)*lineHeight,C.text[1],C.text[2],C.text[3],1,font) end
    local d=maneuver.distanceTiles or g.finalGuidance and g.finalGuidance.distanceTiles
    local distance=d and tostring(math.floor(d+0.5)).." tiles" or label("Distance unavailable")
    panel:drawText(distance,14,textHeight+12,C.accent[1],C.accent[2],C.accent[3],1,UIFont.Large)
    panel:drawText((values(view)["navigation.follow"]=="browse" and label("Browse. Recenter to follow.") or label("Follow")).." | "..tostring(self.tripArrived or 0).."/"..tostring(self.tripTotal or 0).." "..label("arrived"),14,textHeight+distanceHeight+20,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
    local estimates=g.expectedDrivingSeconds and tostring(math.floor(g.expectedDrivingSeconds+0.5)).." "..label("estimated driving seconds") or label("Driving time unavailable")
    panel:drawText(estimates,14,textHeight+distanceHeight+40,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
    panel:clearStencilRect()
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
    for _,conflict in ipairs(preview.conflicts or calculation.conflicts or {}) do conflicts[#conflicts+1]=clean(type(conflict)=="table" and (conflict.message or conflict.code) or conflict) end
    local old=self.app:view().plan and self.app:view().plan.calculation or {}
    local candidate=preview.plan or {}
    local description=label("Status").." "..clean(preview.status).."\n"..clean(preview.summary).."\n"..label("Route").." "..clean(candidate.name).."\n"..label("Changed legs").." "..table.concat(preview.changedLegIds or {},", ")
    for _,metric in ipairs({{"distanceTiles","Distance in tiles"},{"expectedSeconds","Estimated driving seconds"},{"fuel","Estimated fuel"}}) do
        local before,after=old[metric[1]],calculation[metric[1]]
        description=description.."\n"..label(metric[2]).." "..clean(before or "Unavailable").." > "..clean(after or "Unavailable")
    end
    if preview.kind=="load" and not preview.calculation then description=description.."\n"..label("Planning intent preview. Road distance, time, and fuel will be recalculated after loading.") end
    if candidate.origin then description=description.."\n"..label("Origin").." "..describe(candidate.origin) end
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
    for _,preference in ipairs({{"Objective","objective","route.objective"},{"Highway rule","avoidHighways","route.highways"},{"Surface rule","surfaceRule","route.surface"},{"U-turns","allowUTurns","route.allowUTurns"}}) do
        local value=preferences[preference[2]]
        if value==nil then value=preferences[preference[3]] end
        description=description.."\n"..label(preference[1]).." "..clean(value==nil and label("Inherited from current preferences") or value)
    end
    description=description.."\n"..describe(preferences)
    for _,warning in ipairs(preview.warnings or {}) do description=description.."\n"..label("Compatibility warning").." "..(type(warning)=="table" and clean(warning.message or warning.reason or warning.code or describe(warning)) or clean(warning)) end
    description=description.."\n"..table.concat(conflicts,"\n")
    self:form("Route revision preview",{},{{label="Apply",run=function()
        if preview.status~="ready" or #conflicts>0 then self.status=label("Resolve conflicts or wait for calculation before applying."); return false end
        return self:send({type="applyPreview",previewId=preview.id})
    end},{label="Show on map",run=function() end},{label="Cancel",run=function() return self:send({type="cancelPreview",previewId=preview.id}) end},
    {label="Undo",run=function() return self:send({type="undo"}) end}},description,450)
end

function Workspace:changePage(delta)
    self.page=math.max(1,(self.page or 1)+delta); self.lastRevision=-1
end

function Workspace:sync()
    local view=self.app:view(); local currentMode=lower(mode(view)); local results=view.results or {}; local plan=view.plan
    local prefs=values(view)
    local layoutSignature=tostring(prefs["map.panelWidth"])..":"..tostring(prefs["map.inspectorWidth"])
    if self.layoutSignature~=layoutSignature then self.layoutSignature=layoutSignature; self:layout() end
    self.scopeChip:setTitle(fitText(label(values(view)["search.scope"] or "entity"),128))
    self.tripArrived=0; self.tripTotal=#(plan and plan.stops or {})
    for _,stop in ipairs(plan and plan.stops or {}) do if (view.execution and view.execution.reached or {})[stop.id] then self.tripArrived=self.tripArrived+1 end end
    local selecting=view.selection or {}; local rows={}
    if currentMode=="memory" then
        for _,record in ipairs(array(view.memory and (view.memory.rows or view.memory))) do rows[#rows+1]=record end
        self.list.kind="memory"
    else rows=array(results.rows); self.list.kind="results" end
    local queryText=results.text or ""
    if queryText~=self.lastPageQuery then self.page=1; self.lastPageQuery=queryText end
    local pageSize=values(view)["search.pageSize"] or 100; local pages=math.max(1,math.ceil(#rows/pageSize))
    self.page=math.min(self.page or 1,pages)
    local pageRows={}; for i=(self.page-1)*pageSize+1,math.min(self.page*pageSize,#rows) do pageRows[#pageRows+1]=rows[i] end
    self.list:setRows(pageRows); self.pagePrev:setEnable(self.page>1); self.pageNext:setEnable(self.page<pages)
    local countText=clean(currentMode=="memory" and #rows or results.total or #rows).." "..label(currentMode=="memory" and "memory records" or "results").." | "..tostring(self.page).."/"..tostring(pages)..(results.partial and " | "..label("Partial") or "")..((results.unknown or 0)>0 and " | "..tostring(results.unknown).." "..label("unknown") or "")..(results.error and " | "..label("Last valid results") or "")
    self.resultCount:setName(fitText(countText,self.left.width-24)); self.resultCount.tooltip=countText
    self.selectionLabel:setName(tostring(selecting.count or #(selecting.entityIds or {})).." "..label("selected").." | "..tostring(selecting.hiddenCount or 0).." "..label("hidden by current filters"))
    if not self.search:isFocused() and self.pendingText==nil and type(results.text or results.query)=="string" then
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
        local routeRows={}; local calculation=plan and plan.calculation or {}; local legs={}
        for _,leg in ipairs(calculation.legs or {}) do legs[leg.toStopId]=leg end
        for i,stop in ipairs(plan and plan.stops or {}) do
            local roadCount=0; for _,road in ipairs(plan.roads or {}) do if road.toStopId==stop.id then roadCount=roadCount+1 end end
            local leg=legs[stop.id]
            if leg then routeRows[#routeRows+1]={id=leg.id,kind="leg",label=label("Travel leg"),subtitle=clean(leg.distanceTiles).." tiles | "..tostring(roadCount).." "..label("road choices"),leg=leg,insertIndex=i} end
            routeRows[#routeRows+1]={id=stop.id,kind="stop",name=stop.label or stop.id,subtitle=(stop.locked and label("Locked").." | " or "")..(stop.optional and label("Optional") or label("Required")),stop=stop,stopIndex=i}
            local execution=view.execution or {}; local row=routeRows[#routeRows]
            if (execution.reached or {})[stop.id] then row.subtitle=row.subtitle.." | "..label("Arrived") end
            if (execution.skipped or {})[stop.id] then row.subtitle=row.subtitle.." | "..label("Skipped") end
            if (execution.objectives or {})[stop.id] then row.subtitle=row.subtitle.." | "..label("Objective confirmed") end
        end
        if calculation.returnStop then
            local stop=calculation.returnStop; local leg=legs[stop.id]
            routeRows[#routeRows+1]={id=leg and leg.id or stop.id,kind="return",name=label("Return to origin"),
                subtitle=label("Derived return leg. Read only.").." | "..clean(leg and leg.distanceTiles).." tiles",returnLeg=leg,returnStop=stop}
        end
        self.routeList:setRows(routeRows)
        self.inspectButton.onclick=function() self:previewActions() end
    else
        self.inspectButton.onclick=function() self:inspectorActions() end
        local item=view.inspector; if item then item=item.entity or item.road or item.leg or item.stop or item end
        if item then
            local text=clean(item.name or item.label or item.id).."\n"..clean(item.id).."\n"..clean(item.description or item.why)
            if view.inspector.matchedBy then text=text.."\n"..label("Matched by").." "..describe(view.inspector.matchedBy) end
            local propertyCount=0
            for key,value in pairs(item.properties or {}) do
                propertyCount=propertyCount+1; if propertyCount>40 then text=text.."\n"..label("Additional properties are available in export."); break end
                if type(value)~="table" then text=text.."\n"..clean(key).." "..describe(value) end
            end
            for _,claim in ipairs(item.claims or {}) do
                text=text.."\n"..label("Evidence").." "..clean(claim.evidence).."\n"..label("Source").." "..clean(claim.sourceId).."\n"..label("Applicability").." "..clean(claim.applicability).."\n"..label("Observed game hours").." "..clean(claim.observedGameHours or "Unknown").."\n"..label("Uncertainty").." "..clean(claim.certainty)
                if claim.observedGameHours and view.clock and view.clock.gameHours then text=text.."\n"..label("Observation age in game hours").." "..clean(math.max(0,view.clock.gameHours-claim.observedGameHours)) end
            end
            local p=item.properties or {}
            if p.memoryId then
                for _,field in ipairs({"entered","inspected","observedEmpty","contentsRemembered","changedSinceObservation","manualComplete","retention","sync","identityQuality","lastGameHours","uncertainty"}) do text=text.."\n"..field.." "..clean(p[field]==nil and "Unknown" or p[field]) end
                text=text.."\n"..label("Changed contents do not establish restock cause. A timer does not confirm current contents.")
                if p.lastChange then
                    local change=p.lastChange; local interval=change.eventTime or {}
                    text=text.."\n"..label("Net additions").." "..clean(change.added).."\n"..label("Net removals").." "..clean(change.removed).."\n"..label("Observed change interval in game hours").." "..clean(interval.lower).." to "..clean(interval.upper).."\n"..clean(change.classification)
                end
                for bucket,forecast in pairs(p.forecasts or {}) do
                    text=text.."\n"..clean(bucket).." "..clean(forecast.message or forecast.status).."\n"..label("Evidence").." "..clean(forecast.evidence)
                    if prefs["respawn.display"]=="validated_percent" and forecast.probability and forecast.status=="calibrated" then text=text.."\n"..label("Validated detectable-change estimate").." "..tostring(math.floor(forecast.probability*100+0.5)).."%" end
                end
            end
            self.inspectorText=text
            self.rightLines=lines(text,self.right.width-28)
        else self.rightLines=lines(label("Choose a result to inspect its evidence. A definition can be searched even when no location is known."),self.right.width-28) end
    end
    local showGuidance=currentMode=="navigate" or view.execution and view.execution.status=="active" and values(view)["navigation.compact"]~=false
    self.guidance:setVisible(not (self.map.symbolsUI and self.map.symbolsUI.currentTool) and showGuidance==true)
    local symbolsVisible=self.map.symbolsUI and self.map.symbolsUI.currentTool
    self.left:setVisible(not symbolsVisible and currentMode~="navigate" and not self.resultsCollapsed)
    self.right:setVisible(not symbolsVisible and currentMode~="navigate" and (planning or view.inspector~=nil))
    self.tray:setVisible(not symbolsVisible and (currentMode~="navigate" or (selecting.count or 0)>0))
    layoutGuidance(self.guidance,self.guidanceButtons,view)
    self.guidance:setY(self.height-140-self.guidance.height)
    self.muteButton:setEnable((view.capabilities or {}).guidanceSound==true)
    self.muteButton:setTitle(label(values(view)["navigation.sound"] and "Mute" or "Unmute"))
    if not (view.capabilities or {}).guidanceSound then self.muteButton.tooltip=label("No verified native guidance sound is available.") end
    if results.error then self.status=clean(type(results.error)=="table" and results.error.message or results.error) end
    if view.message or view.status then self.status=clean(view.message or view.status) end
    self.lastRevision=view.revision
end

function Workspace:prerender()
    if not self.active then return end
    local view=self.app:view()
    local observed=self.search:getText()
    if self.searchChanged or observed~=self.lastObservedText then
        self.lastObservedText=observed; self.pendingText=observed; self.pendingAt=getTimestampMs(); self.searchChanged=false
    end
    if self.width~=self.map.width or self.height~=self.map.height then
        self:setWidth(self.map.width); self:setHeight(self.map.height); self:layout()
    end
    if view.revision~=self.lastRevision then self:sync() end
    if self.pendingText~=nil and getTimestampMs()-self.pendingAt>=(values(view)["search.debounceMs"] or 180) then self:runSearch() end
end
function Workspace:render()
    if not self.active then return end
    if self.shownStatus~=self.status then self.shownStatus=self.status; self.statusText=fitText(self.status,280) end
    self:drawText(self.statusText or "",106,self.height-38,C.warning[1],C.warning[2],C.warning[3],1,UIFont.Small)
    local view=self.app:view()
    if values(view)["performance.diagnostics"] then
        local jobs=view.diagnostics and view.diagnostics.jobs or {}
        local text=label("Background jobs").." "..tostring(#(jobs.queued or {})).." | "..label("Completed").." "..clean(jobs.completed or 0).." | "..label("Failed").." "..clean(jobs.failed or 0)
        self:drawText(fitText(text,320),self.width-336,self.height-38,C.muted[1],C.muted[2],C.muted[3],1,UIFont.Small)
    end
end
function Workspace:layout()
    local prefs=values(self.app:view()); local w,h=self.width,self.height
    local lw=math.min(prefs["map.panelWidth"] or 300,math.floor(w*0.36)); local rw=math.min(prefs["map.inspectorWidth"] or 330,math.floor(w*0.40))
    local symbolsVisible=self.map.symbolsUI and self.map.symbolsUI.currentTool
    local reserve=symbolsVisible and self.map.symbolsUI.width+20 or 0
    self.header:setVisible(not symbolsVisible); self.left:setVisible(not symbolsVisible); self.right:setVisible(not symbolsVisible); self.tray:setVisible(not symbolsVisible)
    if symbolsVisible then self.guidance:setVisible(false) end
    self.header:setX(12); self.header:setWidth(math.min(900,w-reserve-24))
    local headerBottom=flowButtons(self.headerButtons,self.header.width-12,110,4,6,12)
    local searchY=headerBottom+8
    self.search:setWidth(self.header.width-190)
    self.search:setY(searchY); self.filterButton:setX(self.header.width-82); self.filterButton:setY(searchY)
    self.suggestButton:setX(self.header.width-174); self.suggestButton:setY(searchY)
    self.scopeChip:setY(searchY+36)
    local facetBottom=flowButtons(self.facetButtons,self.header.width-12,158,searchY+36,6,12)
    self.header:setHeight(facetBottom+8)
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
    self.guidance:setWidth(math.min(420,w-24)); self.guidance:setX((w-self.guidance.width)/2); self.guidance:setY(h-252)
    self.inspectButton:setY(self.right.height-40)
    self:autoGenerateJoypadButtonsLists()
    self.lastRevision=-1
end
function Workspace:onMouseDown() return false end
function Workspace:onMouseUp() return false end
function Workspace:onMouseMove() return false end
function Workspace:onMouseWheel() return false end
function Workspace:onJoypadDown(key,data)
    if key==Joypad.BButton then setJoypadFocus(data.player,self.map)
    else ISPanelJoypad.onJoypadDown(self,key,data) end
end

local function presentation(state,view)
    local map=state.map; local prefs=values(view)
    if not map.mapAPI then return end
    local on=state.enabled and (not state.workspace or state.workspace.active)
    local full=on and prefs["map.reveal"]=="full" and (view.capabilities or {}).fullAtlas~=false
    local orientation=on and prefs["map.orientation"] or "native"
    if full and state.originalHide==nil then state.originalHide=map.mapAPI:getBoolean("HideUnvisited") end
    if full then map.mapAPI:setBoolean("HideUnvisited",false)
    elseif state.originalHide~=nil then map.mapAPI:setBoolean("HideUnvisited",state.originalHide); state.originalHide=nil end
    if orientation=="north" or orientation=="isometric" then
        if state.originalIso==nil then state.originalIso=map.mapAPI:getBoolean("Isometric") end
        map.mapAPI:setBoolean("Isometric",orientation=="isometric")
    elseif state.originalIso~=nil then map.mapAPI:setBoolean("Isometric",state.originalIso); state.originalIso=nil end
end

local function restorePresentation(state)
    local api=state.map.mapAPI
    if api and state.originalHide~=nil then api:setBoolean("HideUnvisited",state.originalHide); state.originalHide=nil end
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
    local ok=pcall(function() getSoundManager():playUISound("UISelectListItem") end)
    if ok then state.soundCues[key]=true; state.soundAt=now else state.soundFailed=true end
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
            if not work.active then restorePresentation(state) end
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
            manualZoom(state)
            if original then return original(self,...) end
        end)
    end
    wrap("render",function(original,self,...)
        if original then original(self,...) end
        if not state.enabled then return end
        local view=app:view(); presentation(state,view)
        if state.toggle and not state.togglePanel then state.toggle:setY(self.height-44) end
        if not state.workspace or state.workspace.active then
            local ok,err=pcall(Overlay.draw,self,view)
            if not ok and state.workspace then state.workspace.status=label("Atlas overlay unavailable").." "..clean(err) end
        end
    end)
    wrap("onMouseDown",function(original,self,x,y)
        if state.workspace and state.workspace.active and values(app:view())["controls.shapeDrag"] and not (self.symbolsUI and self.symbolsUI.currentTool) then
            local hit=Overlay.hitTest(self,x,y,app:view())
            if hit and hit.kind=="road" then state.shaping=hit.road; return true end
        end
        if original then return original(self,x,y) end
    end)
    wrap("onMouseMove",function(original,self,...)
        if state.shaping then return true end
        local result=original and original(self,...)
        if state.enabled and self.dragMoved and self.dragging then browse(state) end
        return result
    end)
    wrap("onMouseUp",function(original,self,x,y)
        if state.shaping then local road=state.shaping; state.shaping=nil; state.workspace:editRoad(road); return true end
        local moved=self.dragMoved
        local nativeTool=self.symbolsUI and self.symbolsUI.currentTool
        local result=original and original(self,x,y)
        if state.enabled and state.workspace and state.workspace.active and not moved and not nativeTool then
            local hit=Overlay.hitTest(self,x,y,app:view())
            if hit and hit.kind=="entity" then app:dispatch({type="inspect",id=hit.id})
            elseif hit and hit.kind=="road" then app:dispatch({type="inspectRoad",road=hit.road}); state.workspace:editRoad(hit.road)
            elseif hit and hit.kind=="cluster" then self.mapAPI:centerOn(hit.point.x,hit.point.y); self.mapAPI:zoomAt(x,y,-1) end
        end
        return result
    end)
    wrap("onMouseUpOutside",function(original,self,...) state.shaping=nil; if original then return original(self,...) end end)
    if not map.knoxAtlasMini then
        wrap("onRightMouseUp",function(original,self,x,y)
            local handled=original and original(self,x,y)
            if handled or not state.workspace or not state.workspace.active or self.symbolsUI and self.symbolsUI.currentTool then return handled end
            local point={x=self.mapAPI:uiToWorldX(x,y),y=self.mapAPI:uiToWorldY(x,y),z=(app:view().map or {}).floor or 0}
            local context=ISContextMenu.get(playerNumber(app),self:getAbsoluteX()+x,self:getAbsoluteY()+y)
            context:addOption(label("Add Atlas waypoint here"),state.workspace,function(work,p) work:waypoint(nil,p) end,point)
            return true
        end)
        wrap("close",function(original,self,...) state.workspace:releaseFocus(); restorePresentation(state); if original then return original(self,...) end end)
        wrap("saveSettings",function(original,self,...)
            restorePresentation(state); local result=original and original(self,...); return result
        end)
        wrap("onKeyRelease",function(original,self,key)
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
    end
    return state.detach
end

playerNumber=function(app) return app.playerNum or app.bridge and app.bridge.playerNum or 0 end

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

function UI.update(app)
    local player=playerNumber(app)
    if not getSpecificPlayer(player) then return end
    if ISWorldMap_instance and ISWorldMap_instance.playerNum==player then UI.attach(ISWorldMap_instance,app) end
    local mini=getPlayerMiniMap(player)
    if mini and mini.inner then mini.inner.knoxAtlasMini=true; UI.attach(mini.inner,app) end
    if not mini and installs[app] and installs[app].miniMap then
        local old=installs[app].miniMap
        if attached[old] then attached[old].detach() end
    end
    local view=app:view()
    for _,state in pairs(attached) do
        if state.app==app then
            local visible=state.map:isReallyVisible()
            if visible and not state.visible and state.workspace and state.workspace.active then state.workspace:opened() end
            state.visible=visible
            updateNavigation(state,view)
        end
        if state.app==app and state.workspace and state.workspace.active then
            local work=state.workspace
            local symbolsVisible=state.map.symbolsUI and state.map.symbolsUI.currentTool
            if symbolsVisible~=state.symbolsVisible then state.symbolsVisible=symbolsVisible; work:layout() end
            if view.importPreview and work.importPreviewId~=view.importPreview then
                work.importPreviewId=view.importPreview
                work:form("Import preview",{},{{label="Apply import",run=function() return work:send({type="import",kind=view.importPreview.kind,apply=true}) end},
                    {label="Cancel",run=function() return work:send({type="import",cancel=true}) end}},clean(view.importPreview.summary).."\n"..table.concat(view.importPreview.warnings or {},"\n"),450)
            end
            if view.exportText and work.exportText~=view.exportText then
                work.exportText=view.exportText
                work:form("Exported JSON",{{key="json",label="Reviewed JSON",value=view.exportText,multiline=true,readOnly=true}},
                    {{label="Copy JSON",run=function()
                        local copied=Clipboard and Clipboard.setClipboard and pcall(Clipboard.setClipboard,view.exportText)
                        work.status=label(copied and "JSON copied to the clipboard." or "Could not copy JSON to the clipboard.")
                        return false
                    end},{label="Close",run=function() end}},label("Private coordinates may be present. Review before sharing."),450)
            end
            if view.comparison and work.comparison~=view.comparison then
                work.comparison=view.comparison
                local rows={}
                for _,item in ipairs(array(view.comparison)) do
                    local detail=""
                    local n=0; for key,value in pairs(item.properties or item.values or {}) do n=n+1; if n>40 then break end; detail=detail..clean(key).." "..describe(value).."\n" end
                    for _,claim in ipairs(item.claims or {}) do detail=detail..label("Evidence").." "..clean(claim.evidence).." | "..clean(claim.sourceId).." | "..clean(claim.applicability).."\n" end
                    rows[#rows+1]={id=item.id,name=item.name or item.id,subtitle=item.kind or "",detail=detail}
                end
                work:browser("Compare selected results",rows,function(row) work:form(row.name,{},{{label="Close",run=function() end}},row.detail,600) end)
            end
        end
    end
    local installation=installs[app]
    if installation then updateGuidanceSound(installation,view) end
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
            compact.panel:setWidth(width); layoutGuidance(compact.panel,compact.buttons,view)
            compact.panel:setX(getPlayerScreenLeft(player)+(getPlayerScreenWidth(player)-width)/2)
            compact.panel:setY(getPlayerScreenTop(player)+12)
            local sound=(view.capabilities or {}).guidanceSound==true
            compact.mute:setEnable(sound)
            compact.mute:setTitle(label(values(view)["navigation.sound"] and "Mute" or "Unmute"))
            if not sound then compact.mute.tooltip=label("No verified native guidance sound is available.") end
        end
    end
end

local function shortcut(binding,key)
    if type(binding)~="string" or binding=="" then return false end
    local name=binding:match("([^+]+)$")
    local target=Keyboard["KEY_"..string.upper(name or "")]
    if target~=key then return false end
    local ctrl=binding:find("Ctrl+",1,true)~=nil
    local alt=binding:find("Alt+",1,true)~=nil
    local shift=binding:find("Shift+",1,true)~=nil
    return isCtrlKeyDown()==ctrl and isAltKeyDown()==alt and isShiftKeyDown()==shift
end

function UI.install(app)
    if installs[app] then return installs[app].detach end
    local state={}; optionsApp=app
    installs[app]=state
    local compact={app=app}
    compact.panel=ISPanelJoypad:new(12,12,440,190); compact.panel:initialise(); paint(compact.panel)
    compact.panel.prerender=function(panel) Workspace.drawGuidance(compact,panel) end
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
        if shortcut(prefs["controls.open"],key) then
            if work and map:isVisible() then work:setActive(not work.active); if not work.active then restorePresentation(attached[map]) end
            else UI.open(app) end
            return
        end
        if app:view().execution and not (work and work.search:isFocused()) then
            if shortcut(prefs["controls.recenter"],key) then recenter(); return
            elseif shortcut(prefs["controls.stop"],key) then app:dispatch({type="pauseTrip"}); return end
        end
        if not work or not work.active or not map:isVisible() or work.search:isFocused() then return end
        if shortcut(prefs["controls.search"],key) then work.search:focus()
        elseif shortcut(prefs["controls.recenter"],key) then work:send({type="recenter"}); work:recenter()
        elseif shortcut(prefs["controls.stop"],key) then work:send({type="pauseTrip"})
        elseif shortcut(prefs["controls.mark"],key) then work:waypoint() end
    end
    Events.OnKeyPressed.Add(state.key)
    local ok=pcall(require,"PZAPI/ModOptions")
    if ok and PZAPI and PZAPI.ModOptions and not PZAPI.ModOptions:getOptions("KnoxAtlas") then
        local options=PZAPI.ModOptions:create("KnoxAtlas","KnoxAtlas")
        options:addDescription(label("Atlas preferences are searchable, resettable, and can apply globally, per world, or for this session."))
        options:addButton("settings",label("Open Atlas settings"),label("Enter a game to edit world and session settings."),function()
            if optionsApp and UI.open(optionsApp) then attached[ISWorldMap_instance].workspace:showSettings() end
        end)
    end
    state.detach=function()
        Events.OnKeyPressed.Remove(state.key)
        compact.panel:removeFromUIManager()
        local pending={}; for map,attachment in pairs(attached) do if attachment.app==app then pending[#pending+1]=map end end
        for _,map in ipairs(pending) do attached[map].detach() end
        installs[app]=nil
        if optionsApp==app then optionsApp=nil; for candidate in pairs(installs) do optionsApp=candidate; break end end
    end
    UI.update(app)
    return state.detach
end

return UI
