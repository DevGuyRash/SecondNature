-- The window and right-click menu as a player meets them, over explicit doubles
-- for the game's widgets. Rows are measured, drawn and clicked by the real code.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
for _, name in ipairs({"ISCollapsableWindow", "ISPanel", "ISPanelJoypad", "ISButton", "ISContextMenu", "ISToolTip", "ISLabel", "ISRichTextPanel", "ISTextEntryBox"}) do package.loaded["ISUI/" .. name] = true end
package.loaded["PZAPI/ModOptions"] = true
for _, name in ipairs({"ISFluidContainer", "ISFluidUtil", "ISFluidTransferAction"}) do package.loaded["Fluids/" .. name] = true end -- Autopilot/Fluids needs the game's fluid classes
package.loaded["ISMeditation/ZenWellnessContextMenu"] = true
package.loaded["TimedActions/WalkToTimedAction"] = true
package.loaded["XpSystem/ISUI/ISCharacterInfo"] = true
package.loaded["XpSystem/ISUI/ISHealthPanel"] = true
package.loaded["ISUI/ISToolTipInv"] = true
for _, name in ipairs({"ISApplyBandage", "ISRemoveGlass", "ISRemoveBullet", "ISDisinfect", "ISStitch", "ISSplint", "ISCleanBurn",
        "ISComfreyCataplasm", "ISGarlicCataplasm", "ISPlantainCataplasm"}) do package.loaded["TimedActions/" .. name] = true end
local function passed(text) print("PASS " .. text) end

UIFont = {Small=1, Medium=2}
local charWidth, lineHeight = 7, 16
function getTextManager()
    return {getFontHeight=function(_, font) return font == UIFont.Medium and lineHeight + 4 or lineHeight end,
        MeasureStringX=function(_, font, text) return #tostring(text) * (font == UIFont.Medium and charWidth + 1 or charWidth) end}
end
local mouseX, mouseY, now = 0, 0, 1000
function getMouseX() return mouseX end
function getMouseY() return mouseY end
function getTimestampMs() return now end
local screenW, screenH = 1920, 1036

local Widget = {}
function Widget:derive(name) return setmetatable({Type=name, __index=self}, {__index=self}) end
function Widget:new(x, y, width, height)
    return setmetatable({x=x or 0, y=y or 0, width=width or 0, height=height or 0, children={}, visible=true,
        borderColor={a=1}, backgroundColor={a=1}}, {__index=self})
end
function Widget:initialise() end
function Widget:addChild(child)
    self.children[#self.children + 1] = child
    child.parent = self
    if child.createChildren and not child.created then child.created = true; child:createChildren() end
end
function Widget:addToUIManager()
    if not self.created and self.createChildren then self.created = true; self:createChildren() end
end
function Widget:removeFromUIManager() self.removed = true end
function Widget:setVisible(value) self.visible = value end
function Widget:getIsVisible() return self.visible end
function Widget:getX() return self.x end
function Widget:getY() return self.y end
function Widget:getAbsoluteX() return self.x + (self.parent and self.parent:getAbsoluteX() or 0) end
function Widget:getAbsoluteY() return self.y + (self.parent and self.parent:getAbsoluteY() or 0) end
function Widget:setAnchorRight(v) self.anchorRight = v end
function Widget:setAnchorBottom(v) self.anchorBottom = v end
function Widget:setCapture(v) self.captured = v end
function Widget:setX(v) self.x = v end
function Widget:setY(v) self.y = v end
function Widget:setWidth(v) self.width = v end
function Widget:setHeight(v) self.height = v end
function Widget:bringToTop() end
function Widget:setScrollChildren() end
function Widget:addScrollBars() self.vscroll = Widget:new() end
function Widget:setScrollHeight(v) self.scrollHeight = v end
function Widget:getYScroll() return self.scrollY or 0 end
function Widget:setYScroll(v) self.scrollY = v end
function Widget:getMouseX() return mouseX - self:getAbsoluteX() end
function Widget:getMouseY() return mouseY - self:getAbsoluteY() - self:getYScroll() end
function Widget:setStencilRect() end
function Widget:clearStencilRect() end
function Widget:drawRect() end
function Widget:drawRectBorder() end
function Widget:drawTextureScaledAspect() end
function Widget:setWantKeyEvents(v) self.wantsKeys = v end
function Widget:instantiate() if not self.created and self.createChildren then self.created = true; self:createChildren() end end
function Widget:noBackground() self.background = false end
function Widget:isReallyVisible() return self.visible and (not self.parent or self.parent:isReallyVisible()) end
function Widget:isMouseOver()
    local x, y = mouseX - self:getAbsoluteX(), mouseY - self:getAbsoluteY()
    return x >= 0 and y >= 0 and x < self.width and y < self.height
end
local drawn
function Widget:drawText(text, x, y, _, _, _, _, font)
    if drawn then drawn[#drawn + 1] = {text=text, left=x, right=x + getTextManager():MeasureStringX(font, text), y=y, width=self.width} end
end
function Widget:drawTextRight(text, x, y, _, _, _, _, font)
    if drawn then drawn[#drawn + 1] = {text=text, left=x - getTextManager():MeasureStringX(font, text), right=x, width=self.width} end
end
function Widget:drawTextCentre(text, x, y, _, _, _, _, font)
    local w = getTextManager():MeasureStringX(font, text)
    if drawn then drawn[#drawn + 1] = {text=text, left=x - w / 2, right=x + w / 2, width=self.width} end
end
ISPanel = Widget:derive("ISPanel")
ISPanelJoypad = ISPanel:derive("ISPanelJoypad")
ISButton = Widget:derive("ISButton")
function ISButton:new(x, y, w, h, title, target, callback)
    local o = Widget.new(self, x, y, w, h)
    o.title, o.target, o.callback = title, target, callback
    return o
end
ISToolTip = Widget:derive("ISToolTip")
function ISToolTip:new() return Widget.new(self) end
function ISToolTip:setOwner() end
function ISToolTip:setAlwaysOnTop() end
function ISToolTip:setDesiredPosition() end
function ISToolTip:setName(name) self.name = name end
function ISToolTip:setContextMenu(menu) self.menu = menu end
ISCollapsableWindow = ISPanel:derive("ISCollapsableWindow")
function ISCollapsableWindow:createChildren()
    local function widget() local w = Widget:new(); w.target, w.onMouseUp, w.onMouseUpOutside = self, function() end, function() end; return w end
    self.resizeWidget, self.resizeWidget2 = widget(), widget()
    self.collapseButton, self.pinButton = Widget:new(), Widget:new()
end
function ISCollapsableWindow:titleBarHeight() return lineHeight + 1 end
function ISCollapsableWindow:resizeWidgetHeight() return 12 end
function ISCollapsableWindow:update() end
function ISCollapsableWindow:onResize() end
function ISCollapsableWindow:onMouseDown() self.moving = true end
function ISCollapsableWindow:onMouseUp() self.moving = false end
function ISCollapsableWindow:onMouseUpOutside() self.moving = false end

Keyboard = {KEY_ESCAPE=1, KEY_0=11}
local boundKeys = {}
keyBinding = {}
function getCore()
    return {getScreenWidth=function() return screenW end, getScreenHeight=function() return screenH end,
        isDoingTextEntry=function() return false end, getKey=function() return 0 end, getAltKey=function() return 0 end}
end
function getKeyName(code) return code == 11 and "0" or "Key " .. code end
function getTexture(path) return {path=path, getName=function() return path end} end
function fileExists() return true end
function instanceof() return false end
local function square(x, y, objects)
    local s = {x=x, y=y}
    function s:getX() return self.x end
    function s:getY() return self.y end
    function s:getZ() return 0 end
    -- Ground to stand on (Roam.standable).
    function s:getFloor() return {hasProperty=function() return false end} end
    function s:getObjects() return {size=function() return #(objects or {}) end, get=function(_, i) return objects[i + 1] end} end
    return s
end
MoodleType = {THIRST="THIRST", HUNGRY="HUNGRY", BORED="BORED", TIRED="TIRED", ENDURANCE="ENDURANCE", PAIN="PAIN", STRESS="STRESS", UNHAPPY="UNHAPPY", PANIC="PANIC"}
local function survivor(index)
    local p = {data={}, moodles={}, index=index, square=square(10, 10)}
    function p:getModData() return self.data end
    function p:getPlayerNum() return self.index end
    function p:isDead() return self.dead == true end
    function p:getSquare() return self.square end
    function p:hasTimedActions() return self.busy == true end
    function p:getMoodles()
        return {getMoodleLevel=function(_, kind) return p.moodles[kind] or 0 end,
            getMoodleDisplayString=function(_, kind) return ({THIRST="Thirsty", HUNGRY="Peckish", BORED="Bored", PAIN="Pain"})[kind] or kind end,
            -- As a mod like AllInfo writes it: what the moodle does, a line each.
            getMoodleDescriptionString=function(_, kind) return kind == "THIRST" and "Could do with a drink.<br>Endurance regen -20%" or "" end,
            getGoodBadNeutral=function() return 2 end}
    end
    return p
end
local player, player2 = survivor(0), survivor(1)
function getSpecificPlayer(index) return ({[0]=player, [1]=player2})[index] end
function getNumActivePlayers() return 2 end

PZAPI = {ModOptions={settings={}, Data={}, saves=0}}
function PZAPI.ModOptions:getOptions(id) return self.settings[id] end
function PZAPI.ModOptions:save() self.saves = self.saves + 1 end
function PZAPI.ModOptions:create(id)
    local object = {options={}, data={}}
    function object:addDescription() end
    function object:apply() end
    function object:getOption(key) return self.options[key] end
    local function add(self, key, kind, value)
        local option = {id=key, type=kind, value=value}
        function option:getValue() return self.value end
        function option:setValue(v) self.value = v end
        self.options[key] = option
        self.data[#self.data + 1] = option
        return option
    end
    function object:addTickBox(key, _, value) return add(self, key, "tickbox", value) end
    function object:addSlider(key, _, low, high, step, value)
        local o = add(self, key, "slider", value); o.min, o.max, o.step = low, high, step; return o
    end
    function object:addComboBox(key)
        local o = add(self, key, "combobox", 1); o.values = {}
        function o:addItem(name) self.values[#self.values + 1] = name end
        return o
    end
    function object:addKeyBind(key, _, value) return add(self, key, "keybind", value) end
    self.settings[id] = object
    self.Data[#self.Data + 1] = object
    return object
end
local other = PZAPI.ModOptions:create("OtherMod"); other:addKeyBind("busy", "", 33)

local Controller = {}
local state = {active=false, phase="idle", message="Choose a training mode to begin.", meditation=3, yoga=5,
    progress={meditation={level=3, current=25, required=200, fraction=0.125}, yoga={level=5, current=40, required=100, fraction=0.4}}}
local gates = {meditation={ready=true, kind="ready"}, yoga={ready=true, kind="ready"}}
local launches, stops, prepares, loans, refuse = {}, {}, 0, {}, {}
function Controller.install() end
function Controller.status() return state end
function Controller.gates() return gates end
function Controller.check(_, mode) return refuse[mode] == nil, refuse[mode] end
function Controller.launch(p, mode, collect, tier)
    launches[#launches + 1] = {player=p, mode=mode, collect=collect, tier=tier}
    if refuse.launch then return false, refuse.launch end
    state.active, state.mode = true, mode
    return true
end
function Controller.stop(p, reason) stops[#stops + 1] = reason; state.active = false; state.phase = "stopped"; state.message = reason end
function Controller.prepare(_, collect, _, force)
    prepares = prepares + 1
    Controller.lastPrepare = {collect=collect, force=force}
    return {food=1, water=0, literature=2, pain=0, nearbyFood=3, nearbyWater=4, nearbyLiterature=0, nearbyPain=0, radius=10,
        unknownContainers=6, warnings={"It is too dark to read here."}}
end
function Controller.setCollectNearby(_, v) Controller.collect = v end
function Controller.loans() return loans end
local outlook, awayCalls = nil, {}
function Controller.outlook() return outlook end
function Controller.setAway(_, away) awayCalls[#awayCalls + 1] = away; state.away = away end
local decisions = {}
function Controller.recentDecisions() return decisions end
-- The roaming origin the world menu sets and puts back (the Controller's own, through Roam.lua).
local roamCalls = {}
function Controller.setRoamOrigin(_, square) roamCalls[#roamCalls + 1] = {set = square}; state.roamChosen = true end
function Controller.resetRoamOrigin() roamCalls[#roamCalls + 1] = {reset = true}; state.roamChosen = false end
function Controller.roamChosen() return state.roamChosen == true end
package.loaded["SecondNature/Autopilot/Controller"] = Controller
Controller.realTiers = require "SecondNature/Autopilot/TierTargets"
local tierNow = {meditation=0, yoga=0}
Controller.realTiers.current = function(_, kind) return tierNow[kind] end

local Store = require "SecondNature/Core/Data/Store"
local files = {}
function getFileReader(name)
    if not files[name] then return nil end
    local lines = {}
    for line in files[name]:gmatch("[^\n]+") do lines[#lines + 1] = line end
    local at = 0
    return {readLine=function() at = at + 1; return lines[at] end, close=function() end}
end
function getFileWriter(name, _, append)
    if not append then files[name] = "" end
    return {write=function(_, text) files[name] = (files[name] or "") .. text end, close=function() end}
end

local menus, lastMenu = {}, nil
ISContextMenu = {}
function ISContextMenu:new() return setmetatable({options={}}, {__index=self}) end
function ISContextMenu:addOption(name, target, callback, ...)
    local option = {name=name, target=target, onSelect=callback}
    for index = 1, select("#", ...) do option["param" .. index] = (select(index, ...)) end
    self.options[#self.options + 1] = option
    return option
end
function ISContextMenu:getNew(parent) local m = self:new(); menus[#menus + 1] = m; m.id, m.parent = #menus, parent; return m end
-- The game's single-menu mode (a controller, or the option): a submenu gets one option per ancestor to go back to it, on top,
-- added when the game first needs them (ISContextMenu:addDefaultOptions, as the installed ISContextMenu.lua has it).
local singleMenu = false
function ISContextMenu:isOptionSingleMenu() return singleMenu end
function ISContextMenu:addOptionOnTop(name, target, callback, ...)
    local option = self:addOption(name, target, callback, ...)
    table.remove(self.options)
    table.insert(self.options, 1, option)
    return option
end
function ISContextMenu:getIndexForSubMenu(sub)
    for index, option in ipairs(self.options) do if option.subOption and menus[option.subOption] == sub then return index end end
    return -1
end
function ISContextMenu:addDefaultOptions()
    if self.addedDefaultOptions then return end
    self.addedDefaultOptions = true
    if not self:isOptionSingleMenu() then return end
    local ancestor, child = self.parent, self
    while ancestor do
        local index = ancestor:getIndexForSubMenu(child)
        if index ~= -1 then self:addOptionOnTop(ancestor.options[index].name, self, function() end, ancestor).isDefaultOption = true end
        child, ancestor = ancestor, ancestor.parent
    end
end
function ISContextMenu.get() lastMenu = ISContextMenu:new(); return lastMenu end
function ISContextMenu:addSubMenu(option, menu) option.subOption = menu.id end
function ISContextMenu:getSubMenu(id) return menus[id] end
function ISContextMenu:setOptionChecked(option, value) option.checkMark = value end
function ISContextMenu:bringToTop() end
function ISContextMenu:hideAndChildren() self.hidden = true end
local function choose(option) return option.onSelect(option.target, option.param1, option.param2, option.param3) end
local function named(menu, name) for _, o in ipairs(menu.options) do if o.name == name then return o end end end
local function names(menu) local out = {}; for _, o in ipairs(menu.options) do out[#out + 1] = o.name end; return table.concat(out, "|") end

ISTimedActionQueue = {queued={}, add=function(a) ISTimedActionQueue.queued[#ISTimedActionQueue.queued + 1] = a end}
ISWalkToTimedAction = {new=function(_, p, s) return {player=p, square=s, setOnComplete=function(self, f) self.done = f end} end}
local nativeYoga = {onAction=function() end}
local nativeMeditation = {onAction=function() end}
ZenWellnessContextMenu = {Options={Yoga=nativeYoga, Meditation=nativeMeditation}}
function ZenWellnessContextMenu.doBuildMenu(index, context)
    local p = getSpecificPlayer(index)
    if p.busy then return end
    local wellness = context:addOption("Wellness")
    local menu = ISContextMenu:getNew(context)
    context:addSubMenu(wellness, menu)
    local option = menu:addOption("Yoga", {}, nativeYoga.onAction, nativeYoga, p)
    option.toolTip = "native tip"
    return "native", 3
end
local function event()
    local e = {handlers={}}
    function e.Add(f) e.handlers[#e.handlers + 1] = f end
    function e.Remove(f) for i = #e.handlers, 1, -1 do if e.handlers[i] == f then table.remove(e.handlers, i) end end end
    return e
end
Events = {OnFillWorldObjectContextMenu=event(), OnKeyPressed=event(), OnMouseWheel=event(), OnGameStart=event(), OnCreatePlayer=event(), OnSave=event(), EveryOneMinute=event()}
package.loaded["SecondNature/Autopilot/SkillsPane"] = {install=function() end}
local zenWatched = false
package.loaded["SecondNature/Autopilot/ZenMoodle"] = {install=function() end, watch=function() zenWatched = true end, onPlayerReady=function() end}
Clipboard = {setClipboard=function(text) Clipboard.text = text end}

local summaries = 0
local kitchenSummary = {radius=10, soonDays=3, crafts={"Prepare Omelette"},
    dishes={{name="Soup", base="Cooking Pot", count=3, heat="stove"}, {name="Salad", base="Bowl", count=1}}, raw=3, ready=1, frozen=2, soon=1, fridges=1, freezers=0, wood=4, tinder=1, starters=0,
    heats={{name="stove", state="No power", tone="bad", tiles=2}, {name="fireplace", state="Not lit: needs a lighter or matches", tone="warn", tiles=5, fueled=true}}}
package.loaded["SecondNature/Autopilot/Kitchen"] = {install=function() end, summary=function() summaries = summaries + 1; return kitchenSummary end, lookAgain=function() end}
require("SecondNature/Autopilot/Feature").install()
assert(zenWatched, "The Zen hover watch starts when the module installs, not only when a player is created")
if not SecondNature.autopilot.UI then error("window did not load") end
local Window, WorldMenu, Options = SecondNature.autopilot.UI, SecondNature.autopilot.WorldMenu, require "SecondNature/Autopilot/Options"
local Preferences = require "SecondNature/Autopilot/Preferences"

do
    local Presence, body = require "SecondNature/Core/Body/Presence", require("SecondNature/Core/Body/Body").of(player)
    local at = now
    now = at - 15000; Presence.observe(body, "key"); now = at
    assert(Presence.level(body) == "away","the normal away delay elapsed")
    for _,handle in ipairs(Events.OnMouseWheel.handlers) do handle(1) end
    assert(Presence.level(body) ~= "away","scrolling an open panel hands control back")
end

local function rows(window, kind)
    local out = {}
    for _, row in ipairs(window.body.rows) do if row.kind == kind then out[#out + 1] = row end end
    return out
end
local function job(window, title) for _, row in ipairs(rows(window, "job")) do if row.title == title then return row end end end
local function setting(window, label) for _, row in ipairs(rows(window, "setting")) do if row.label == label then return row end end end
local function text(window)
    local out = {}
    for _, row in ipairs(window.body.rows) do out[#out + 1] = tostring(row.text or row.title or row.label or "") .. " " .. tostring(row.sub or "") end
    return table.concat(out, "\n")
end
-- Real hit testing: move the pointer over a row (or one of its buttons), press and release.
local function click(window, wanted)
    local body = window.body
    body:prerender()
    -- A row below the fold is scrolled to first, as a player would.
    local function reach(x, y)
        if y - body.scroll < 0 or y - body.scroll + 10 > body.height then
            body.scroll = math.max(0, math.min(y - 10, (body.contentHeight or 0) - body.height))
        end
        mouseX, mouseY = body:getAbsoluteX() + x, body:getAbsoluteY() + y - body.scroll
    end
    for _, entry in ipairs(body.layout) do
        if entry.row == wanted then reach(entry.x + 5, entry.y + 5) end
        for _, zone in ipairs(entry.zones or {}) do
            if zone.target == wanted then reach(zone.x + 4, zone.y + 4) end
        end
    end
    body:onMouseMove()
    assert(body:onMouseDown(body:getMouseX(), body:getMouseY()), "nothing to press")
    window:refresh() -- the half-second refresh can land while the button is down
    body:onMouseUp(body:getMouseX(), body:getMouseY())
end
local function button(window, label)
    for _, row in ipairs(rows(window, "buttons")) do for _, b in ipairs(row.buttons) do if b.text == label then return b end end end
end

-- Idle -----------------------------------------------------------------------
Store.save("autopilot/window-0", {x = 62, y = 25}) -- a window with a place and no size
local before
local window = Window.open(player)
assert(window.window:getX() == 62 and window.window:getY() == 25 and window.window.width < 500 and window.window.height ~= 828, "The old position carries over, the old size does not")
assert(job(window, "Yoga") and job(window, "Meditation") and job(window, "Yoga and Meditation") and job(window, "Autopilot"))
assert(job(window, "Yoga").sub == "Level 5, 40 of 100 XP" and #rows(window, "title") == 0 and not button(window, "Stop"))
assert(job(window, "Autopilot").sub:find("while you play or are away", 1, true) and #rows(window, "chips") == 0, "No need, no chips")
player.moodles.THIRST, player.moodles.BORED = 2, 1
window:invalidate()
assert(rows(window, "chips")[1].chips[1].text == "Thirsty" and job(window, "Autopilot").sub == "Looks after: thirsty, bored")
-- Each chip has its own hover: the game's (or a mod's) words for this level,
-- each line kept, how strong it is, and the stat behind it as a share of its range.
CharacterStat = {THIRST = {getMaximumValue = function() return 1 end}}
player.getStats = function() return {get = function(_, stat) return stat == CharacterStat.THIRST and 0.42 or 0 end} end
window:invalidate()
local thirstTip = rows(window, "chips")[1].chips[1].tipRich
local plainChip = require("SecondNature/Autopilot/Look").plain(thirstTip)
assert(plainChip:find("Thirsty level 2 of 4", 1, true) and plainChip:find("Could do with a drink.", 1, true)
    and plainChip:find("Endurance regen -20%", 1, true) and plainChip:find("Thirst 42%", 1, true), plainChip)
assert(thirstTip:find("Could do with a drink. <LINE>", 1, true), "the description's own line break is kept")
local chipRows = window.body.layout
local zones
for _, entry in ipairs(chipRows) do if entry.row.kind == "chips" then zones = entry.zones end end
assert(zones and #zones == 2 and zones[1].target.tipRich == thirstTip, "every chip is its own hover target")
CharacterStat, player.getStats = nil, nil
passed("idle shows the jobs that apply, live needs, and nothing else")

assert(job(window, "Reach a moodle tier").sub == "Practise, then stop. Up to Mindfulness or Zen III", job(window, "Reach a moodle tier").sub)
tierNow.meditation, tierNow.yoga = 1, 3
window:invalidate()
assert(not job(window, "Reach a moodle tier"), "Nothing left to reach")
tierNow.meditation, tierNow.yoga = 0, 0
state.yoga = 10; state.progress.yoga = {level=10, capped=true, fraction=1}
window:invalidate()
assert(not job(window, "Yoga and Meditation") and job(window, "Yoga").sub:find("Level 10", 1, true) and not job(window, "Yoga").fraction,
    "Training both means nothing once one is finished")
state.yoga = 5; state.progress.yoga = {level=5, current=40, required=100, fraction=0.4}
gates.yoga = {ready=false, kind="endurance", temporary=true, reason=" <RED>Too exhausted"}
window:invalidate()
assert(job(window, "Yoga").sub:find("Rests first: Too exhausted", 1, true) and not job(window, "Yoga").disabled, "A passing blocker is information, not a refusal")
gates.yoga = {ready=true, kind="ready"}
refuse.yoga = "Not while zombies are nearby."
window:invalidate()
assert(job(window, "Yoga").disabled and job(window, "Yoga").sub == "Not while zombies are nearby.")
click(window, job(window, "Yoga"))
assert(#launches == 0, "A refused job cannot be started")
refuse.yoga = nil
gates, refuse.recovery = nil, "Enable Lifestyle: Hobbies with yoga support before starting Second Nature."
window:invalidate()
assert(#rows(window, "job") == 36 and job(window, "Reloading") and job(window, "Cooking") and job(window, "Fitness") and job(window, "Strength")
    and job(window, "Body and mind") and job(window, "Tailoring") and text(window):find("Enable Lifestyle", 1, true),
    "One clear sentence instead of a wall of dead buttons; Reloading, Cooking, Fitness, Strength and Body and mind need no Lifestyle, so they stay")
refuse.recovery, refuse.both = nil, "Lifestyle Wellness is disabled in this world."
window:invalidate()
assert(#rows(window, "job") == 37 and job(window, "Autopilot") and job(window, "Reloading") and job(window, "Cooking") and job(window, "Fitness") and job(window, "Strength")
    and job(window, "Body and mind") and text(window):find("Wellness is disabled", 1, true), "Autopilot, Reloading, Cooking, Fitness, Strength and Body and mind need no Wellness")
gates, refuse.both = {meditation={ready=true}, yoga={ready=true}}, nil
window:invalidate()
passed("blocked, finished and unreachable jobs explain themselves or disappear")

-- Start, run, switch, stop ----------------------------------------------------
click(window, job(window, "Yoga"))
assert(#launches == 1 and launches[1].mode == "yoga" and launches[1].collect == true and launches[1].player == player)
state.decisionLabel, state.decisionDetail, state.phase = "Practicing Yoga", nil, "yoga"
state.message, state.elapsed = "Practicing yoga. Poses may fail normally.", 754000
state.startProgress = {yoga={level=5, current=10, required=100, fraction=0.1}}
window:invalidate()
assert(#rows(window, "job") == 0 and rows(window, "title")[1].text == "Yoga" and rows(window, "title")[1].right == "12m 34s")
local bar = rows(window, "bar")
assert(#bar == 1 and bar[1].label == "Yoga 5" and bar[1].gain == "+30 XP", "Only the trained skill, with what this session earned")
assert(text(window):find("26m real to level 6 at this pace.", 1, true), "At this session's pace, the real time to the next level")
click(window, button(window, "Switch"))
assert(not named(lastMenu, "Yoga") and named(lastMenu, "Meditation") and named(lastMenu, "Autopilot"), "Every other job")
choose(named(lastMenu, "Autopilot"))
assert(launches[2].mode == "recovery")
state.mode = "yoga"
window:invalidate()
click(window, button(window, "Stop"))
assert(#stops == 1 and not state.active and job(window, "Yoga") and text(window):find("You stopped Second Nature", 1, true))
refuse.launch = "Stop moving before training."
click(window, job(window, "Meditation"))
assert(text(window):find("Stop moving before training", 1, true), "A refusal is shown where it was clicked")
refuse.launch = nil
state.active, state.mode = true, "yoga"; window:invalidate(); before = prepares
for _ = 1, 40 do now = now + 500; window:update() end
assert(prepares == before, "A running job scans nothing the window does not show")
state.active, state.mode = false, nil; window:invalidate()
passed("start, switch and stop by clicking, with the result visible")

state.active, state.mode = true, "recovery"
click(window, job(window, "Autopilot") or window.body.rows[1])
state.active, state.mode, state.phase = false, nil, "idle"
window:show("now"); window:invalidate()
click(window, job(window, "Reach a moodle tier"))
assert(named(lastMenu, "Mindfulness") and named(lastMenu, "Zen"), names(lastMenu))
local zen = lastMenu:getSubMenu(named(lastMenu, "Zen").subOption)
assert(names(zen) == "Zen I|Zen II|Zen III", names(zen))
choose(zen.options[1])
assert(launches[#launches].mode == "yogaTo" and launches[#launches].tier == 1)
state.active, state.mode = false, nil
passed("tiers open as submenus holding only what can be reached")

-- Recovery shows who it thinks is there, how long things last, what would go wrong.
outlook = {food="4 h", carriedFood="30 min", water="2 h", carriedWater="1 h", foodHours=50, carriedFoodHours=6, waterHours=22,
    carriedWaterHours=11, endlessWater=true, issues={{id="bleeding", severity=3, text="Bleeding. It will be bandaged."}}}
state.active, state.mode, state.phase = true, "recovery", "recovery-idle"
window:show("now"); window:invalidate(true)
local cells = {}
for _, row in ipairs(rows(window, "columns")) do cells[row.label] = row.cells[1].text .. "/" .. row.cells[2].text end
assert(cells.Food == "30 min/4 h" and cells.Drink == "1 h/Running tap", cells.Drink)
assert(text(window):find("It will be bandaged", 1, true))
assert(setting(window, "Helping while you play").tipRich:find("after 15 seconds without input; moving or a key ends it.", 1, true))
Options.set("recoveryAway", 1)
window:invalidate(true)
assert(setting(window, "Helping while you play").tipRich:find("after 1 minute without input", 1, true))
Options.set("recoveryAway", 2)
click(window, setting(window, "Helping while you play"))
assert(awayCalls[1] == true and setting(window, "Looking after everything"))
click(window, setting(window, "Looking after everything")); assert(awayCalls[2] == false)
state.alerts = {{text="Very hungry, and there is nothing to eat within reach."}}
window:invalidate(true); assert(text(window):find("nothing to eat within reach", 1, true))
state.alerts, state.active, state.mode, state.phase = nil, false, nil, "idle"
window:invalidate(true)
assert(not setting(window, "Helping while you play"), "Nothing about being away while no Autopilot runs")
passed("Autopilot says who it thinks is there, how long supplies last, and what would go wrong first")

-- Other tabs -------------------------------------------------------------------
window:show("supplies")
local columns = rows(window, "columns")
assert(columns[2].label == "Food" and columns[2].cells[1].text == "1" and columns[2].cells[2].text == "3")
assert(text(window):find("6 containers have not been looked into", 1, true) and text(window):find("too dark to read", 1, true))
before = prepares
window:show("log"); now = now + 20000; window:update(); now = now + 20000; window:update()
assert(prepares == before, "Tabs that do not show supplies never scan for them")
window:show("now"); local base = prepares
for _ = 1, 8 do now = now + 500; window:update() end
assert(prepares - base <= 1, "The idle view does not rescan twice a second: " .. (prepares - base))
decisions = {{clock="08:41", code="drinking", label="Drinking", message="Using Water Bottle."}, {clock="08:40", code="stopped", label="Second Nature stopped"}}
window:show("log")
assert(rows(window, "entry")[1].clock == "08:41" and rows(window, "entry")[1].detail == "Using Water Bottle.")
-- Coloured by level, with a stripe: an ordinary step in text colour, a stop as a
-- warning, a placed bag as a success, an error in red, waiting faded.
do
    local Theme = require "SecondNature/Core/UI/Theme"
    local c = Theme.colors
    decisions = {{clock="08:45", code="error", label="Stopped after an internal error"}, {clock="08:44", code="bags-placed", label="Bag set down"},
        {clock="08:43", code="between", label="Leaving an opening for other actions"}, {clock="08:41", code="drinking", label="Drinking"},
        {clock="08:40", code="stopped", label="Second Nature stopped"}}
    window:invalidate(true)
    local entries = rows(window, "entry")
    assert(entries[1].color == c.bad and entries[1].stripe == c.bad, "error in red")
    assert(entries[2].color == c.good, "success in green")
    assert(entries[3].color == c.dim and entries[3].quiet and not entries[3].stripe, "waiting quieter, no stripe")
    assert(entries[4].stripe == nil, "an ordinary step has no stripe")
    assert(entries[4].color == c.text, "an ordinary step in text colour")
    assert(entries[5].color == c.warn, "a stop is a warning")
    decisions = {{clock="08:41", code="drinking", label="Drinking", message="Using Water Bottle."}, {clock="08:40", code="stopped", label="Second Nature stopped"}}
    window:invalidate(true)
end
click(window, button(window, "Copy report"))
assert(Clipboard.text:find("Second Nature report", 1, true) and Clipboard.text:find("08:41 Drinking", 1, true))
passed("supplies, log and report show live facts and scan only when looked at")

do
    -- The HUD tab: the HUD settings window, and the few settings worth having
    -- at hand, from their one declaration; a click changes the setting at once.
    local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
    window:show("hud")
    local toggle = setting(window, "Only show problems")
    assert(toggle and toggle.toggle == false and setting(window, "Show the Vitals panel") and setting(window, "Body figure").value == "When hurt")
    click(window, toggle)
    assert(HudSettings.get(window.player:getPlayerNum(), "onlyProblems") == true and setting(window, "Only show problems").toggle == true)
    click(window, setting(window, "Only show problems"))
    assert(HudSettings.store(window.player:getPlayerNum()).onlyProblems == nil, "back off: the default, stored as nothing")
    local open = setting(window, "HUD settings")
    assert(open and open.value == "Open", "the settings window, a click away")
end
passed("the HUD tab opens the HUD settings and keeps the main switches at hand, changed at once")

window:show("kitchen")
local kitchen = text(window)
assert(kitchen:find("Stove, 2 tiles: No power", 1, true) and kitchen:find("Fireplace, 5 tiles: Not lit: needs a lighter or matches", 1, true), kitchen)
for _, row in ipairs(rows(window, "columns")) do
    if row.label == "Raw, to cook" then assert(row.cells[2].text == "3") end
    if row.label == "Powered freezers" then assert(row.cells[2].text == "0") end
end
assert(kitchen:find("Lighters and matches", 1, true), "What a fire needs, when there is a fire")
assert(setting(window, Options.windowText.recoveryCook[1]) and setting(window, Options.windowText.cookTraining[1]), "Its settings are here too")
local looked = summaries
for _ = 1, 8 do now = now + 500; window:update() end
assert(summaries - looked <= 2, "Looked over every two seconds, not twice a second: " .. (summaries - looked))
window:show("log"); looked = summaries
for _ = 1, 8 do now = now + 500; window:update() end
assert(summaries == looked, "Not at all while another tab is open")
assert(kitchen:find("Soup in Cooking Pot, 3 ingredients, on the stove", 1, true) and kitchen:find("Salad in Bowl, 1 ingredient, no cooking", 1, true),
    "What it could make, and how")
assert(kitchen:find("Crafts it could do: Prepare Omelette.", 1, true))
kitchenSummary.dishes, kitchenSummary.reason = {}, "no pot, pan, bowl, bread or crust nearby"
window:show("log"); window:show("kitchen")
assert(text(window):find("No dish yet: no pot, pan, bowl, bread or crust nearby.", 1, true), "Says why there is no dish")
kitchenSummary.dishes, kitchenSummary.crafts = nil, nil
window:show("log"); window:show("kitchen")
assert(text(window):find("Dishes are off: turn on ", 1, true) and not text(window):find("Crafts it could do", 1, true))
kitchenSummary.heats = {}
window:show("log"); window:show("kitchen")
assert(text(window):find("No stove, microwave, grill, fireplace or campfire nearby.", 1, true) and not text(window):find("Lighters", 1, true))
passed("the Kitchen tab shows each heat source and what it needs, the food and the cold, and looks only while open")

window:show("supplies")
click(window, setting(window, "Look for supplies"))
assert(#lastMenu.options == 3 and named(lastMenu, "Walk to nearby supplies").checkMark)
choose(named(lastMenu, "Only what you carry"))
assert(Preferences.range(player) == "carried" and not Options.searchNearby() and Controller.collect == false
    and not setting(window, "Search radius"), "One choice sets both stored switches; the radius only matters when walking")
click(window, setting(window, "Look for supplies")); choose(named(lastMenu, "Only what is within reach"))
assert(Preferences.range(player) == "reach" and Controller.collect == true)
click(window, setting(window, "Look for supplies")); choose(named(lastMenu, "Walk to nearby supplies"))
click(window, setting(window, "Search radius")); choose(named(lastMenu, "20 tiles"))
assert(Options.searchRadius() == 20 and PZAPI.ModOptions.saves > 0)
window:show("settings")
local relief = setting(window, "Practise for relief"); assert(relief.toggle == true)
click(window, relief); assert(Options.practiceCare() == false and setting(window, "Practise for relief").toggle == false)
click(window, setting(window, "Training both")); choose(named(lastMenu, "Lowest progress first")); assert(Options.cyclePolicy() == "lowest")
-- The saved takeover switch still controls the Settings row.
local takeover = setting(window, "Interrupt work for needs while away")
assert(takeover and takeover.toggle == true and Options.takeOver() == true, "on by default")
click(window, takeover); assert(Options.takeOver() == false and setting(window, "Interrupt work for needs while away").toggle == false)
click(window, setting(window, "Interrupt work for needs while away")); assert(Options.takeOver() == true)
click(window, setting(window, "Relief tier"))
local mind = lastMenu:getSubMenu(lastMenu.options[1].subOption)
choose(mind.options[1]); assert(Options.minimumTier("recovery", "meditation") == 0)
click(window, setting(window, "Log detail")); choose(named(lastMenu, "Decisions")); assert(Options.logLevel() == 2)
Options.set("logLevel", 3)
local shown = 0
local addTip = ISToolTip.addToUIManager
ISToolTip.addToUIManager = function(self) shown = shown + 1; return addTip(self) end
window.body:prerender()
for _, entry in ipairs(window.body.layout) do
    if entry.row.label == "Practise for relief" then
        window.body.scroll = 0
        mouseX, mouseY = window.body:getAbsoluteX() + entry.x + 5, window.body:getAbsoluteY() + entry.y + 5
    end
end
window.body:onMouseMove(); window.body:prerender()
assert(shown == 1 and window.body.tipUI.description:find("ease a need", 1, true), "Hovering explains a setting")
window.body:onMouseMoveOutside(); window.body:prerender()
assert(not window.body.tipUI:getIsVisible())
passed("every setting is changed in place and saved at once, and explains itself on hover")

-- Where a walking search looks: each row only when the rows above leave it something to decide.
window:show("settings")
assert(Preferences.range(player) == "walk")
assert(setting(window, "Indoors, search").value == "Building" and setting(window, "Floors up") and setting(window, "Floors down"),
    "a whole-building search offers its floor caps")
assert(setting(window, "Search area").value == "Whole rooms" and setting(window, "Outdoor trips").value == "When quiet")
assert(setting(window, "Vehicles outside").value == "10 tiles" and setting(window, "Also search nearby buildings").toggle == false
    and not setting(window, "Nearby buildings within"), "the plan's defaults: cars within 10 tiles, other buildings off")
assert(setting(window, "Move quietly near zombies").toggle == true)
click(window, setting(window, "Indoors, search")); choose(named(lastMenu, "This floor"))
assert(Options.searchScope() == "floor" and not setting(window, "Floors up"), "no floor caps for a one-floor search")
click(window, setting(window, "Also search nearby buildings"))
assert(Options.searchBuildings() == true and setting(window, "Nearby buildings within").value == "15 tiles")
click(window, setting(window, "Nearby buildings within")); choose(named(lastMenu, "30 tiles"))
assert(Options.buildingDistance() == 30)
click(window, setting(window, "Vehicles outside")); choose(named(lastMenu, "Off"))
assert(Options.vehicleDistance() == 0 and setting(window, "Vehicles outside").value == "Off")
click(window, setting(window, "Outdoor trips")); choose(named(lastMenu, "Never"))
assert(not setting(window, "Vehicles outside") and not setting(window, "Also search nearby buildings")
    and not setting(window, "Nearby buildings within"), "staying inside leaves nothing outdoors to set")
assert(setting(window, "Move quietly near zombies"), "moving quietly applies indoors too")
click(window, setting(window, "Look for supplies")); choose(named(lastMenu, "Only what is within reach"))
assert(not setting(window, "Indoors, search") and not setting(window, "Outdoor trips"), "no search rows when nothing is walked to")
click(window, setting(window, "Look for supplies")); choose(named(lastMenu, "Walk to nearby supplies"))
for id, value in pairs({searchScope = 1, outdoorTrips = 1, vehicleDistance = 10, searchBuildings = false, buildingDistance = 15}) do Options.set(id, value) end
window:invalidate(true)
passed("the search rows follow what is left to decide: floor caps for a building, cars and buildings only when going out")

-- Mechanics: the lowest chance of success is a slider of whole percents from 25 to 100 (#163), in Options > Mods and in the window.
-- Expectations are worked out by hand: the range, the step and the default are what the issue asks (a slider, from 25, never failing
-- at 100), a menu step is the percent it names, and a stored 1 to 5 is the old five-step list's position, never a percent.
do
    local Settings = require "SecondNature/Core/Data/Settings"
    local CHANCE, label = "autopilot.mechanicsMinChancePercent", "Mechanics: lowest chance"
    local function slider() return Settings.option(CHANCE) end
    local function declared(id) for _, entry in ipairs(Options.schema) do if entry.id == id then return entry end end end
    -- The page: one slider, 25 to 100 in steps of one, 100 by default; the game formats Mod Options texts, so no percent sign.
    local entry = declared("mechanicsMinChancePercent")
    assert(entry and entry.kind == "slider" and entry.range[1] == 25 and entry.range[2] == 100 and entry.range[3] == 1 and entry.default == 100)
    assert(not entry.label:find("%", 1, true) and not entry.tooltip:find("%", 1, true), "no percent sign in the Mod Options text")
    local option = slider()
    assert(option and option.type == "slider" and option.min == 25 and option.max == 100 and option.step == 1 and option:getValue() == 100,
        "the slider the game shows")
    assert(not declared("mechanicsMinChance") and not Settings.option("autopilot.mechanicsMinChance"), "the five-step list is gone")
    assert(Options.minChance() == 100 and setting(window, label).value == "100%", "nothing fails by default")

    -- Every whole percent from 25 to 100 reads back as itself, from the slider and from the window's menu alike.
    for percent = 25, 100 do
        option:setValue(percent)
        assert(Options.minChance() == percent, "slider at " .. percent .. " read " .. tostring(Options.minChance()))
    end
    -- What a player cannot have set: past the ends, or a value that is no number, is the nearest end or the safe default.
    option:setValue(24); assert(Options.minChance() == 25)
    option:setValue(101); assert(Options.minChance() == 100)
    option:setValue("abc"); assert(Options.minChance() == 100, "text is not a chance")
    option:setValue(nil); assert(Options.minChance() == 100, "nothing is not a chance")
    option:setValue(0 / 0); assert(Options.minChance() == 100, "NaN is not a chance")

    -- A position kept from the five-step list (1 to 5, under the old id) is not read as a percent: 1 would be 25 on the slider.
    for position = 1, 5 do
        local old = {getValue = function() return position end}
        PZAPI.ModOptions.settings.SecondNature.options["autopilot.mechanicsMinChance"] = old
        option:setValue(nil)
        assert(Options.minChance() == 100, "an old position " .. position .. " left the default")
    end
    PZAPI.ModOptions.settings.SecondNature.options["autopilot.mechanicsMinChance"] = nil
    option:setValue(100)

    -- The window: the row shows the value in force; its menu names ten steps from sure to bold and sets the same value.
    window:invalidate(true)
    click(window, setting(window, label))
    assert(names(lastMenu) == "100%: never fails|90%|80%|75%|70%|60%|50%|40%|30%|25%", names(lastMenu))
    assert(named(lastMenu, "100%: never fails").checkMark and not named(lastMenu, "50%").checkMark)
    choose(named(lastMenu, "50%"))
    assert(Options.minChance() == 50 and option:getValue() == 50 and setting(window, label).value == "50%", "the menu sets the slider's value")
    -- A value picked on the slider between the steps shows in the row, and is listed and ticked in its place in the menu.
    option:setValue(62); window:invalidate(true)
    assert(setting(window, label).value == "62%")
    click(window, setting(window, label))
    assert(names(lastMenu) == "100%: never fails|90%|80%|75%|70%|62%|60%|50%|40%|30%|25%", names(lastMenu))
    assert(named(lastMenu, "62%").checkMark and not named(lastMenu, "60%").checkMark)
    option:setValue(26); window:invalidate(true); click(window, setting(window, label))
    assert(names(lastMenu) == "100%: never fails|90%|80%|75%|70%|60%|50%|40%|30%|26%|25%", names(lastMenu))
    choose(named(lastMenu, "100%: never fails"))
    assert(Options.minChance() == 100 and option:getValue() == 100 and setting(window, label).value == "100%")
    passed("Mechanics' lowest chance is a 25 to 100 slider: every whole percent, shown and set alike in the window, the old positions never read")
end

click(window, setting(window, "Open and close key"))
assert(window.capturing and window.window.wantsKeys and window.window:isKeyConsumed(50))
window.window:onKeyRelease(33); assert(window.capturing and setting(window, "Open and close key").value:find("in use", 1, true), "A key another mod uses is refused, visibly")
window.window:onKeyRelease(50); assert(not window.capturing and Options.windowKey() == 50)
assert(window.window:isKeyConsumed(50) and not window.window:isKeyConsumed(50))
click(window, setting(window, "Open and close key")); window.window:onKeyRelease(Keyboard.KEY_ESCAPE)
assert(not window.capturing and Options.windowKey() == 50)
local function press(key) for _, f in ipairs(Events.OnKeyPressed.handlers) do f(key) end end
press(50); assert(not window:isVisible()); press(50); assert(window:isVisible(), "The same key opens and closes")
press(Keyboard.KEY_ESCAPE); assert(window:isVisible(), "Escape belongs to the game")
passed("the shortcut can be bound, refuses taken keys, and toggles the window")

-- Size and place ---------------------------------------------------------------
-- The shell is the core's window (Core/UI/Kit/Window, its own suite): here, what Autopilot keeps of it.
local frame = window.window
window:show("now")
local fitted = frame.height
window:show("supplies"); assert(frame.height < fitted, "Fits its contents")
window:show("now"); assert(frame.height == fitted, "And back")
-- The Now tab fills the window's tallest height once the chores are listed, so there is no room to drag it taller there: a shorter tab.
window:show("supplies")
frame:setX(300); frame:setY(200); frame:update()
local saved = Store.load("autopilot/window-0")
assert(saved.x == 300 and saved.y == 200 and saved.width == nil and saved.height == nil and saved.mini == false, "saved when let go")
frame.moving = true; frame:setX(420); window:invalidate(); assert(frame:getX() == 420, "A refresh does not snatch it back mid-drag")
frame:setX(300); frame.moving = false; frame:update()
assert(frame.resizeWidget.x == frame.width - 12 and frame.resizeWidget.y == frame.height - 12
    and frame.resizeWidget2.y == frame.height - 12 and frame.resizeWidget2.width == frame.width - 12, "The handles are where they are drawn")
do
    local startW, startH = frame.width, frame.height
    frame.resizeWidget.resizeFunction(frame, startW + 60, startH + 50); frame:update()
    local g = Store.load("autopilot/window-0")
    assert(frame.width == startW + 60 and frame.height == startH + 50 and g.width == startW + 60 and g.height == startH + 50, "A size the player chose is kept")
    window:invalidate(true); assert(frame.height == startH + 50, "and the rows no longer size the window")
    frame.resizeWidget2.onMouseDoubleClick(); frame:update()
    g = Store.load("autopilot/window-0")
    assert(frame.width == startW + 60 and g.height == nil and g.width == startW + 60, "Double click the edge: height fits, the width stays")
    frame.resizeWidget.onMouseDoubleClick(); frame:update()
    g = Store.load("autopilot/window-0")
    assert(g.width == nil and g.height == nil and g.mini == false and frame.width == startW, "Double click the corner: both fit")
    assert(frame.height == startH, "and the height is the content's again: " .. frame.height .. " not " .. startH)
    passed("a size the player chose is kept, and a double click fits the contents")
end
window:show("now")
frame.resizeWidget.resizeFunction(frame, 500, 250); frame:update()
assert(frame.width == 500 and frame.height == 250)
window:show("settings"); assert(frame.height == 250 and window.body.contentHeight > window.body.height)
window.body:onMouseWheel(1); assert(window.body.scroll > 0, "Scrolls when the player chose a smaller size")
window:resetSize(); assert(frame.height > 250)
screenW, screenH = 800, 500
window:invalidate(true)
assert(frame.x + frame.width <= 800 and frame.y + frame.height <= 500, "Always on screen")
screenW, screenH = 1920, 1036
window:show("now")
state.active, state.mode, state.phase = true, "yoga", "yoga"
window:invalidate()
window:toggleMini(); assert(window.mini and frame.height < 60 and frame.strip.visible and not frame.body.visible)
drawn = {}; frame.strip:prerender(); assert(drawn[1].text == "Stop" and drawn[2].text == "Practicing Yoga"); drawn = nil
frame.strip:onRightMouseUp(); assert(named(lastMenu, "Stop"), "Right-click reaches the window through its parts")
frame.strip.pointer = true
mouseX = frame.strip:getAbsoluteX() + 5; frame.strip:onMouseDown(); assert(state.active)
mouseX = frame.strip:getAbsoluteX() + frame.strip.width - 12; frame.strip:onMouseDown(); assert(not state.active, "Stop stays in reach")
state.active, state.phase = true, "yoga"; window:invalidate()
state.active = false; window:invalidate()
assert(not window.mini and frame.body.visible, "Nothing to shrink while idle")
before = prepares; window:show("supplies"); click(window, button(window, "Look again"))
assert(prepares > before, "A remembered strip never hides supplies while idle")
window:show("now")
window:toggleMini()
passed("it fits its contents, remembers what the player chose, and shrinks to one line")

-- Nothing is drawn outside the window, at any font size, in any tab.
for _, font in ipairs({{5, 13}, {7, 16}, {10, 22}, {14, 30}}) do
    charWidth, lineHeight = font[1], font[2]; require("SecondNature/Core/UI/Theme").forget()
    for _, mode in ipairs({"none", "both", "recovery"}) do
        local active = mode ~= "none"
        state.active, state.mode = active, active and mode or nil
        for _, view in ipairs({"now", "supplies", "kitchen", "log", "guide", "settings"}) do
            window.view = view; window:invalidate(true)
            drawn = {}
            window.body.pointer = nil
            window.body:prerender()
            for _, item in ipairs(drawn) do
                assert(item.left >= -1 and item.right <= item.width + 1, view .. " at font " .. font[2] .. ": " .. item.text .. " " .. item.left .. ".." .. item.right .. " of " .. item.width)
            end
            assert(#drawn > 0)
            drawn = nil
            local tabs = window.window.tabs
            local last = tabs.slots[#tabs.slots]
            assert(last.id == "settings" and last.x + last.w <= window.window.width, "Every tab fits at font " .. font[2] .. ": " .. (last.x + last.w) .. " of " .. window.window.width)
        end
    end
end
charWidth, lineHeight, window.view, state.active, state.mode = 7, 16, "now", false, nil
window:invalidate(true)
passed("text stays inside the window at every font size, in every tab, idle and running")

-- The Body tab: real card rows over survivor models, at every font size --------
do
    local Treat = require "SecondNature/Autopilot/Treat"
    -- Paused, nothing is treated: every Treat all (the card's, the Health tab's,
    -- the HUD's) asks Treat.allowed and is greyed out with this reason.
    local speedWas = UIManager
    UIManager = {getSpeedControls = function() return {getCurrentGameSpeed = function() return 0 end} end}
    local ok, why = Treat.allowed({isDead = function() return false end, isAsleep = function() return false end})
    assert(not ok and why == "The game is paused.", tostring(why))
    UIManager = speedWas
    local asked = {}
    Treat.request = function(_, part, choice) asked[#asked + 1] = {part=part, choice=choice}; return true end
    Treat.bleedingElsewhere = function() return nil end
    Treat.dressings = function() return {{item={}, name="Bandage (Sterilized)", where="carried"}} end
    local function bodyPart(bleeding, covered)
        return {bleeding=function() return bleeding end, bandaged=function() return covered end, isBandageDirty=function() return covered end}
    end
    local plan = {steps={"Take the old dressing off", "Pull the glass out with Tweezers", "Disinfect with Bottle of Disinfectant",
        "Stitch with Suture Needle", "Put on a fresh dressing: Bandage (Sterilized) (walks for it)"}, missing={}, items={"Tweezers", "Disinfectant",
        "Suture Needle", "Bandage (Sterilized)"}, walk=true, count=4, danger=120}
    local wounds = {player=player, care=2, worst="bad", allowed=true, health=41, bleeding=1, list={
        {part=bodyPart(true, false), name="Right Lower Leg", danger=120, tone="bad", covered=false, plan=plan,
            tags={{text="Bleeding", tone="bad"}, {text="Glass in it", tone="bad"}, {text="Deep wound", tone="bad"}, {text="Infected", tone="bad"}}},
        {part=bodyPart(false, true), name="Left Hand", danger=20, tone="warn", covered=true, dirtyIn=200, heal=1500,
            plan={steps={}, missing={"a suture needle, or a needle and thread"}, items={}, count=0, danger=20},
            tags={{text="Dirty dressing", tone="warn"}, {text="Laceration", tone="warn"}}},
        {part=bodyPart(false, true), name="Upper Torso", danger=0, tone="good", covered=true, heal=3000,
            tags={{text="Stitched", tone="good"}, {text="Dressed", tone="good"}}},
        -- An undressed cut, as the game has one: in need of a dressing (danger 30),
        -- healing 50 times slower than it would dressed (Wounds' healDressed).
        {part=bodyPart(false, false), name="Left Forearm", danger=30, tone="warn", covered=false, heal=50000, healDressed=1000, bone=40000, boneSplinted=8000,
            plan={steps={"Dress it with Rag"}, missing={}, items={"Rag"}, count=1, danger=30},
            tags={{text="Laceration", tone="warn"}, {text="Not dressed", tone="warn"}}},
        -- A break with nothing else, no step to take now: the row counts down the bone.
        {part=bodyPart(false, false), name="Right Forearm", danger=40, tone="bad", covered=false, bone=40000, boneSplinted=2000,
            plan={steps={}, missing={}, items={}, count=0, danger=40}, tags={{text="Broken bone", tone="bad", glyph="/"}}},
    }}
    require("SecondNature/Autopilot/Cards/Wounds").read = function() return wounds end
    local Nutrition = require "SecondNature/Autopilot/Nutrition"
    local colors = require("SecondNature/Core/UI/Theme").colors
    local band = Nutrition.band(76.4)
    local nutrition = {weight=76.4, calories=-640, carbs=-120, fat=410, protein=30, lossLine=-30, gainLine=880, perDay=-0.4,
        band=band, bandIndex=4, goal="balanced", setGoal="auto", restHour=55, burnHour=55, activity="resting", warmth=1.2,
        slow=true, fast=false, fitnessBlocked=true, proteinEffect=nil,
        hover={food={calories=720, carbs=72, fat=45, protein=5}},
        events={{id="band3", text="Underweight", minutes=2900, tone="warn"}, {id="penaltyStarts", text="Low protein starts slowing Strength XP", minutes=7000, tone="bad"},
            {id="band2", text="Very underweight", minutes=25000, tone="bad"}}}
    require("SecondNature/Autopilot/Cards/Nutrition").read = function() return nutrition end
    -- Strength going untrained speaks only in Coming up, with no card of its own.
    require("SecondNature/Autopilot/SkillDecay").card.read = function() return {{text="Strength loses XP (untrained)", minutes=30, tone="muted"}} end
    require("SecondNature/Autopilot/Cards/Moodles").read = function()
        return {{name="Zen", label="Zen III", timer={tier=3, left=40, gone=200, span=100, next=2}},
            {name="MindfulState", label="Strong Mindfulness", timer={tier=2, left=12, gone=42, span=31, next=1, name="Strong Mindfulness"}},
            {name="HUNGRY", label="Very Hungry", level=3, severity=0.6, clock=true, measured=true, worse=1250},
            {name="ENDURANCE", label="Moderate Exertion", level=1, severity=0.1, clock=true, measured=true, ease=20, gone=20},
            {name="HEAVY_LOAD", label="Extremely Heavy Load", level=3, severity=0.75}}
    end
    window.cardDetail = {nutrition=true}
    for _, font in ipairs({{5, 13}, {7, 16}, {10, 22}, {14, 30}}) do
        charWidth, lineHeight = font[1], font[2]; require("SecondNature/Core/UI/Theme").forget()
        window:show("body"); window:invalidate(true)
        drawn = {}
        window.body.pointer = nil
        -- Tall enough that every row is drawn, not only the ones in view.
        local height = window.body.height
        window.body.height = window.body.contentHeight + 100
        window.body:prerender()
        window.body.height = height
        local texts = {}
        for _, item in ipairs(drawn) do
            texts[item.text] = true
            assert(item.left >= -1 and item.right <= item.width + 1, "body at font " .. font[2] .. ": " .. item.text .. " " .. item.left .. ".." .. item.right .. " of " .. item.width)
        end
        drawn = nil
        assert(texts["Wounds"], "the card in danger is drawn first")
    end
    charWidth, lineHeight = 7, 16; require("SecondNature/Core/UI/Theme").forget()
    window:invalidate(true)
    -- What a survivor would read: the plan, the cost, the forecast with real time.
    local kinds = {}
    for _, row in ipairs(window.body.rows) do kinds[row.kind] = (kinds[row.kind] or 0) + 1 end
    assert(kinds.card == 3 and kinds.wound == 5 and kinds.headline == 1 and kinds.meter == 5 and not kinds.gauges, "three cards, five parts, the meters")
    -- Bleeding comes before the timeline; the calm cards after it.
    local order = {}
    for _, row in ipairs(window.body.rows) do
        if row.kind == "card" then order[#order + 1] = row.title elseif row.kind == "head" then order[#order + 1] = row.text end
    end
    assert(table.concat(order, ",") == "Wounds,Coming up,Nutrition,Moodles", table.concat(order, ","))
    local decayEvent
    for _, row in ipairs(window.body.rows) do if row.kind == "event" and row.text == "Strength loses XP (untrained)" then decayEvent = row end end
    assert(decayEvent, "a timeline-only card's event reaches Coming up")
    assert(rows(window, "text")[1].text == "Health 41%, bleeding from 1 part.", "the whole body first")
    local leg = rows(window, "wound")[1]
    assert(leg.sub == "Next: Take the old dressing off, then 4 more" and leg.buttons[1].text == "Treat")
    local plainTip = require("SecondNature/Autopilot/Look").plain
    assert(plainTip(leg.buttons[1].tipRich):find("1. Take the old dressing off", 1, true) and plainTip(leg.tipRich):find("4 steps, uses Tweezers", 1, true))
    local hand = rows(window, "wound")[2]
    assert(hand.sub == "Needs a suture needle, or a needle and thread, none nearby." and hand.buttons[1].text == "Dressing")
    -- The undressed cut: its next step on the row; on hover, the time a
    -- dressing would give first, then as it is. Coming up keeps to what
    -- happens as things stand (35 days: past its 24 hours).
    local forearm
    for _, row in ipairs(rows(window, "wound")) do if (row.title or row.text or ""):find("Left Forearm", 1, true) then forearm = row end end
    assert(forearm and forearm.sub == "Next: Dress it with Rag", forearm and forearm.sub)
    -- (Its bone has its own time, so the heal time is its wounds'.)
    assert(plainTip(forearm.tipRich):find("Wounds heal in about %S+ %S+ %(.+ real%) once dressed; %S+ %S+ undressed%."), plainTip(forearm.tipRich))
    -- Its broken bone too: the time a splint would give, then as it is, and its own entry in Coming up.
    assert(plainTip(forearm.tipRich):find("Bone mends in about %S+ %S+ %(.+ real%) once splinted; %S+ %S+ unsplinted%."), plainTip(forearm.tipRich))
    local boneEvent
    for _, event in ipairs(require("SecondNature/Autopilot/Cards/Wounds").events(wounds)) do
        if event.text == "Bone in the left forearm mends" then boneEvent = event end
    end
    assert(boneEvent and boneEvent.minutes == 40000)
    local brokenOnly
    for _, row in ipairs(rows(window, "wound")) do if (row.title or row.text or ""):find("Right Forearm", 1, true) then brokenOnly = row end end
    assert(brokenOnly and brokenOnly.sub:find("^Bone mends in about %S+ %S+ once splinted %(.+ real%)%.$"), brokenOnly and brokenOnly.sub)
    local woundsEvent
    for _, event in ipairs(require("SecondNature/Autopilot/Cards/Wounds").events(wounds)) do
        if event.text == "Wounds on the left forearm heal" then woundsEvent = event end
    end
    assert(woundsEvent and woundsEvent.minutes == 50000, "as things stand, named as the wounds'")
    -- Coloured spans read as one line of text.
    local function joined(spans) local out = {} for _, span in ipairs(spans or {}) do out[#out + 1] = span[1] end return table.concat(out) end
    -- 2900 in-game minutes is 48 h 20 min, so 2d; at the default hour-long day, 120.8 real minutes, so 2h 1m.
    local timeline = rows(window, "event")
    assert(timeline[1].text == "Strong Mindfulness fades a tier" and joined(timeline[1].rightSpans) == "12m (30s real)", "soonest first, from every card")
    local under
    for _, event in ipairs(timeline) do if event.text == "Underweight" then under = under or event end end
    assert(joined(under.rightSpans) == "2d (2h 1m real)", joined(under.rightSpans))
    local headline = rows(window, "headline")[1]
    assert(headline.big == "76.4 kg" and headline.right == "-0.40 kg/day"
        and joined(headline.subSpans) == "Underweight in 2d (2h 1m real) if you rest and eat nothing.", joined(headline.subSpans))
    -- The weight on every one of the game's bands and nothing else: one marker,
    -- with an arrow for the way it moves (-0.40 kg/day: down). The scale shows
    -- 15 kg either side: 76.4 - 15 = 61.4 down to 61, 76.4 + 15 = 91.4 up to 92,
    -- so the band lines at 65, 75 and 85 are numbered.
    local function marks(row) local out = {} for _, m in ipairs(row.marks) do out[#out + 1] = m.text end return table.concat(out, ",") end
    local function legend(row) local out = {} for _, item in ipairs(row.legend) do out[#out + 1] = (item.ghost and "hollow " or "solid ") .. joined(item.spans) end return table.concat(out, "; ") end
    local scale = rows(window, "meter")[1]
    assert(scale.label == "Weight band" and #scale.zones == #Nutrition.bands and scale.ghost == nil and scale.low == 61 and scale.high == 92)
    assert(scale.trend == -1 and scale.tipRich:find("-0.40 kg/day", 1, true), "the arrow points down and the tip says how fast")
    assert(marks(scale) == "65,75,85", marks(scale))
    assert(legend(scale) == "solid now 76.4 kg", legend(scale))
    -- The survivor's own lines (-30 and 880) are numbered; the hovered food lifts -640 to 80.
    local calories = rows(window, "meter")[2]
    assert(calories.ghost == 80 and legend(calories) == "solid -640 kcal; hollow after eating 80 kcal", legend(calories))
    assert(marks(calories) == "-30,880", marks(calories))
    -- Carbs, fat and protein: three aligned scales with the game's lines numbered
    -- and the multiplier named in each zone. The label column fits "Protein"
    -- (7 x 7 = 49) and the value column "-120 g" (6 x 7 = 42).
    local carbs, fat, protein = rows(window, "meter")[3], rows(window, "meter")[4], rows(window, "meter")[5]
    assert(carbs.label == "Carbs" and fat.label == "Fat" and protein.label == "Protein" and carbs.compact and protein.compact)
    assert(carbs.labelWidth == 49 and fat.valueWidth == 42, carbs.labelWidth .. " " .. fat.valueWidth)
    -- Fat at 410 g is past the 400 g line, but at -640 kcal nothing is being gained,
    -- so the x2 zone stays quiet and no effect is written by the value.
    assert(marks(fat) == "400,700" and fat.zones[2].label == "x2" and fat.zones[2].quiet and joined(fat.rightSpans) == "410 g", joined(fat.rightSpans))
    -- Every stretch of every macro bar names its multiplier, x1 where nothing
    -- changes: the zones run end to end from -500 to 1,000 without a gap.
    for _, bar in ipairs({carbs, fat, protein}) do
        local at, labels = bar.low, {}
        for _, zone in ipairs(bar.zones) do assert(zone.from == at, bar.label .. " gap at " .. at); at = zone.to; labels[#labels + 1] = zone.label end
        assert(at == bar.high, bar.label .. " ends at " .. at)
        assert(table.concat(labels, ",") == (bar == protein and "x0.7,x1,x1.5,x1" or "x1,x2,x3"), table.concat(labels, ","))
    end
    -- Protein at 30 g sits between the penalty (-300) and the bonus (50): no effect, drawn plain.
    assert(marks(protein) == "-300,50,300" and protein.zones[3].color == colors.good and protein.zones[3].label == "x1.5"
        and protein.color == colors.text and joined(protein.rightSpans) == "30 g" and protein.tipRich:find("x1.5", 1, true), marks(protein))
    -- The hovered food adds 5 g protein: a hollow marker at 35. A food adding none leaves none.
    assert(protein.ghost == 35)
    local function render()
        window:invalidate(true)
        drawn = {}
        local height = window.body.height
        window.body.height = window.body.contentHeight + 100
        window.body:prerender()
        window.body.height = height
        local out = drawn
        drawn = nil
        return out
    end
    local function find(list, text) local out = {} for _, item in ipairs(list) do if item.text == text then out[#out + 1] = item end end return out end
    nutrition.hover.food.protein, nutrition.hover.food.calories = 0, 0
    render(); assert(rows(window, "meter")[5].ghost == nil, "no hollow marker for a food without protein")
    assert(rows(window, "meter")[2].ghost == nil and #rows(window, "meter")[2].legend == 1, "nor for one without calories")
    nutrition.hover.food.calories = 720
    -- Gaining (1,000 kcal is above the 880 line) with fat past 400 g: weight goes on
    -- twice as fast, against a balanced goal, and the bar says so by the value.
    -- Protein at 175 g is in the bonus (x1.5), right in the middle of its zone.
    nutrition.calories, nutrition.protein, nutrition.proteinEffect = 1000, 175, "bonus"
    local list = render()
    fat, protein = rows(window, "meter")[4], rows(window, "meter")[5]
    assert(joined(fat.rightSpans) == "410 g x2" and fat.color == colors.warn and not fat.zones[2].quiet, joined(fat.rightSpans))
    -- Carbs at -120 g set nothing: only fat's boost applies, so only fat shows it.
    assert(joined(rows(window, "meter")[3].rightSpans) == "-120 g", joined(rows(window, "meter")[3].rightSpans))
    assert(joined(protein.rightSpans) == "175 g x1.5" and protein.color == colors.good, joined(protein.rightSpans))
    -- Carbs at 500 g are past 400, but fat at 820 g is past 700: the boost is fat's
    -- x3 alone, so carbs show no multiplier.
    nutrition.carbs, nutrition.fat = 500, 820
    render()
    assert(joined(rows(window, "meter")[3].rightSpans) == "500 g" and joined(rows(window, "meter")[4].rightSpans) == "820 g x3")
    assert(rows(window, "meter")[3].zones[2].quiet and not rows(window, "meter")[4].zones[3].quiet, "the bars agree with the values")
    nutrition.carbs, nutrition.fat = -120, 410
    list = render()
    -- The marker sits at the middle of the 50 to 300 zone, so an "x1.5" inside the
    -- bar is never drawn across it; the effect is also written by the value.
    local fifty, threeHundred = find(list, "50")[1], find(list, "300")[1]
    local middle = ((fifty.left + fifty.right) / 2 + (threeHundred.left + threeHundred.right) / 2) / 2
    local byValue = 0
    for _, named in ipairs(find(list, "x1.5")) do
        if named.left > threeHundred.right then byValue = byValue + 1
        else assert(named.right < middle - 4 or named.left > middle + 4, "the marker never covers its zone's name") end
    end
    -- By the value, and in the open Details as the Strength XP fact.
    assert(byValue == 2, "the effect by the value")
    -- Two lines a few pixels apart both keep their numbers: the second drops a line.
    nutrition.lossLine, nutrition.gainLine = -600, -560
    list = render()
    local low, high = find(list, "-600")[1], find(list, "-560")[1]
    assert(low and high and high.y > low.y, "close lines stack their numbers instead of losing one")
    nutrition.calories, nutrition.protein, nutrition.proteinEffect, nutrition.lossLine, nutrition.gainLine = -640, 30, nil, -30, 880
    nutrition.hover.food.protein = 5
    window:invalidate(true)
    leg = rows(window, "wound")[1]
    -- One click treats the part; Treat all treats everything.
    click(window, leg.buttons[1]); assert(asked[#asked].part == wounds.list[1].part and not asked[#asked].choice)
    -- Folding a card hides its rows; a card in danger opens itself again.
    local head = rows(window, "card")[2]
    assert(head.title == "Nutrition"); click(window, head)
    assert(#rows(window, "headline") == 0 and rows(window, "card")[2].collapsed)
    click(window, rows(window, "card")[2]); assert(#rows(window, "headline") == 1)
    click(window, rows(window, "card")[1]); assert(#rows(window, "wound") == 5, "bleeding never folds away")
    window.cardDetail = nil
    window:show("now")
end
passed("the Body tab: every card's rows fit at every font size and say what to do")

do
    -- Coloured spans read like the sentence they make: spaces where the text has
    -- them, punctuation on its word, and a word never split from what sticks to it.
    local Theme = require "SecondNature/Core/UI/Theme"
    charWidth = 7; require("SecondNature/Core/UI/Theme").forget()
    local function line(spans, width)
        local out = {}
        for _, words in ipairs(Theme.wrapSpans(spans, width or 10000)) do
            local text, at = "", 0
            for _, word in ipairs(words) do text = text .. string.rep(" ", (word.x - at) / charWidth) .. word.text; at = word.x + #word.text * charWidth end
            out[#out + 1] = text
        end
        return table.concat(out, "|")
    end
    assert(line({{"Healthy weight"}, {" in "}, {"8d 4h"}, {" (12h real)"}, {" if you rest."}}) == "Healthy weight in 8d 4h (12h real) if you rest.")
    assert(line({{"in 7 days: "}, {"85.8 kg"}}) == "in 7 days: 85.8 kg" and line({{"1h real"}, {"."}}) == "1h real.")
    assert(line({{"abc de"}, {"."}}, 6 * charWidth) == "abc|de.", "a word and its full stop wrap together")
    assert(Theme.spansWidth({{"in "}, {"8d"}}) == 5 * charWidth)
    local Look = require "SecondNature/Autopilot/Look"
    assert(Look.number(2200) == "2,200" and Look.number(-2176.4) == "-2,176" and Look.number(-0.4) == "0" and Look.number(1234567) == "1,234,567")
    -- The game's tooltip parser trims text between tags: a space at a colour change gets <SPACE>.
    local rich = Theme.rich({{{"Protein: "}, {"-500 g", Theme.colors.bad}, {"."}}, false, "plain"})
    assert(select(2, rich:gsub("<SPACE>", "")) == 1 and rich:find("<LINE>", 1, true) and rich:find("plain", 1, true), rich)
end
passed("coloured text keeps its spaces, punctuation and wrapping")

-- Right-click menu ---------------------------------------------------------------
local function worldMenu(objects, p)
    local context = ISContextMenu:new()
    ZenWellnessContextMenu.doBuildMenu((p or player).index, context, objects)
    for _, f in ipairs(Events.OnFillWorldObjectContextMenu.handlers) do f((p or player).index, context, objects, false) end
    return context
end
local function at(x, y, sprite, partner)
    local o = {getSpriteName=function() return sprite end}
    local s = square(x, y, {o})
    if partner then s.getE = function() return square(x + 1, y, {{getSpriteName=function() return partner end}}) end end
    function o:getSquare() return s end
    return o
end
local here, far = at(10, 11), at(40, 40)
local context = worldMenu({far})
assert(names(context) == "Wellness", "Idle adds nothing at the top level: " .. names(context))
local wellness = context:getSubMenu(context.options[1].subOption)
assert(names(wellness) == "Yoga|Second Nature", names(wellness))
local native = wellness.options[1]
assert(native.onSelect == nativeYoga.onAction and native.param1 == nativeYoga and native.toolTip == "native tip" and not native.subOption,
    "Lifestyle's own action is untouched and still one click")
local ours = wellness:getSubMenu(wellness.options[2].subOption)
assert(names(ours) == "Yoga|Meditation|Yoga and Meditation|Cooking|Reloading|Fitness|Strength|Sprinting|Body and mind|Tailoring|Carving|Knapping|Masonry|Carpentry|Maintenance|Electrical|Butchering|Metalworking|Smithing|Glassmaking|Pottery|Mechanics|First Aid|Reach a moodle tier|Autopilot|Chores|Set roaming origin here|Show window", names(ours))
local idleOrder = names(ours)
assert(named(ours, "Yoga").toolTip.description == "Level 5, 40 of 100 XP" and not named(ours, "Yoga").notAvailable)
refuse.meditation = "Not while zombies are nearby."
context = worldMenu({far}); wellness = context:getSubMenu(context.options[1].subOption); ours = wellness:getSubMenu(wellness.options[2].subOption)
-- Greyed, with why as its tooltip (UI/Menu's disabled entry).
assert(named(ours, "Meditation").notAvailable and named(ours, "Meditation").toolTip.description == "Not while zombies are nearby."
    and not named(ours, "Meditation").onSelect, "a job that cannot start is shown, greyed, and does nothing when chosen")
refuse.meditation = nil
-- The two switching controls, the running world menu's "Switch to" and the window's Switch, group the jobs; the idle menu above
-- does not. The categories here are an illustrative double of the game's perk tree (a parent per skill, with names to read), not
-- its exact tree: what is checked is that skills sharing a parent are grouped under it and the rest are placed by what each
-- declaration says (Activities/*.lua), not what the menu printed. The jobs come first, then the skills by category (a category
-- with one job left is that job), then Chores, whose outdoor chores are a submenu of their own at the end.
do
    local none = {id = "None", name = "None"}
    local P = {None = none}
    local function perk(id, name, parent)
        P[id] = {id = id, name = name, parent = parent and P[parent] or none, getId = function(s) return s.id end,
            getName = function(s) return s.name end, getParent = function(s) return s.parent end}
    end
    for id, name in pairs({Passiv = "Physical", Agility = "Agility", Crafting = "Crafting", Firearm = "Firearm", Combat = "Combat",
            Survivalist = "Survival", Lifestyle = "Lifestyle"}) do perk(id, name) end
    local tree = {Passiv = {"Fitness", "Strength"}, Agility = {"Sprinting", "Nimble"}, Firearm = {"Reloading"}, Combat = {"Maintenance"},
        Survivalist = {"Butchering"}, Lifestyle = {"Yoga", "Meditation"},
        Crafting = {"Cooking", "Doctor", "Woodwork", "Electricity", "MetalWelding", "Mechanics", "Tailoring", "Carving", "FlintKnapping",
            "Masonry", "Blacksmith", "Pottery", "Glassmaking"}}
    for category, skills in pairs(tree) do for _, skill in ipairs(skills) do perk(skill, skill, category) end end
    Perks = P
    PerkFactory = {getPerk = function(p) return p end, getPerkName = function(p) return p.name end}
    local function open()
        context = worldMenu({far}); wellness = context:getSubMenu(context.options[1].subOption)
        return wellness:getSubMenu(wellness.options[2].subOption)
    end
    local function into(menu, name) return assert(menu:getSubMenu(assert(named(menu, name), name .. " is in " .. names(menu)).subOption), name) end
    -- Idle is not switching: with the categories readable it is the same flat list in the registry's order, Chores one submenu
    -- at the end (Outdoors is a group of the switching controls only).
    local idle = open()
    assert(names(idle) == idleOrder, names(idle))
    assert(named(into(idle, "Chores"), "Haul logs") and not named(into(idle, "Chores"), "Outdoors") and named(idle, "Mechanics") and not named(idle, "Crafting"), names(idle))
    -- The window's Switch button (opened here with nothing running, so every job is on offer).
    local window = Window.open(player)
    local function windowSwitch() ISContextMenu.get(); window:openSwitchMenu(); return lastMenu end
    local grouped = windowSwitch()
    assert(names(grouped) == "Reach a moodle tier|Autopilot|Body and mind|Lifestyle|Crafting|Reloading|Physical|Sprinting|Maintenance|Butchering|Chores", names(grouped))
    assert(names(into(grouped, "Lifestyle")) == "Yoga|Meditation|Yoga and Meditation")
    assert(names(into(grouped, "Physical")) == "Fitness|Strength")
    assert(names(into(grouped, "Crafting")) == "Cooking|Tailoring|Carving|Knapping|Masonry|Carpentry|Electrical|Metalworking|Smithing|Glassmaking|Pottery|Mechanics|First Aid")
    local chores = into(grouped, "Chores")
    assert(names(chores) == "Mend holes|Rip clothes|Open ammo boxes|Pack ammo into boxes|Sterilise dressings|Fill magazines|Read recipe magazines|Wash clothes|Watch and listen|Outdoors", names(chores))
    assert(names(into(chores, "Outdoors")) == "Fix generators|Haul logs|Fishing nets|Trap rounds|Tend crops|Animal care|Mine deposits")
    -- Every job is still there, once, whatever its group: the 24 the registry lists besides chores (counting Autopilot, and not
    -- the choices under "Reach a moodle tier", which are tiers) and its 16 chores.
    local seen, count = {}, 0
    local function collect(menu)
        for _, option in ipairs(menu.options) do
            if option.name == "Reach a moodle tier" then
                assert(option.subOption)
            elseif option.subOption then collect(menu:getSubMenu(option.subOption))
            elseif option.onSelect and option.name ~= "Set roaming origin here" and option.name ~= "Show window" then
                assert(not seen[option.name], option.name .. " is offered twice"); seen[option.name] = true; count = count + 1
            end
        end
    end
    collect(grouped)
    assert(count == 24 + 16, "jobs offered: " .. count)
    -- Choosing in a group, or a job left alone in its category, starts that job; a refusal greys it where it sits.
    choose(named(into(grouped, "Crafting"), "Mechanics")); assert(launches[#launches].mode == "mechanics")
    choose(named(into(chores, "Outdoors"), "Haul logs")); assert(launches[#launches].mode == "haul")
    choose(named(grouped, "Reloading")); assert(launches[#launches].mode == "reloading")
    choose(named(grouped, "Sprinting")); assert(launches[#launches].mode == "sprinting")
    state.active, state.mode = false, nil
    refuse.reloading, refuse.mechanics, refuse.haul = "No gun.", "No car.", "No logs."
    grouped = windowSwitch()
    assert(named(grouped, "Reloading").notAvailable and named(grouped, "Reloading").toolTip.description == "No gun." and not named(grouped, "Reloading").onSelect)
    assert(named(into(grouped, "Crafting"), "Mechanics").notAvailable and named(into(grouped, "Crafting"), "Mechanics").toolTip.description == "No car.")
    assert(named(into(into(grouped, "Chores"), "Outdoors"), "Haul logs").notAvailable)
    refuse.reloading, refuse.mechanics, refuse.haul = nil, nil, nil
    grouped = windowSwitch()
    -- The running world menu's "Switch to" is the same list without the job that runs, and a category left with one job shows it
    -- by itself (Fitness runs, so Physical is just Strength).
    player.busy, state.active, state.mode = true, true, "fitness"
    local function runningSwitch()
        local menu = worldMenu({here})
        return into(menu:getSubMenu(menu.options[1].subOption), "Switch to")
    end
    local others = runningSwitch()
    assert(names(others) == "Reach a moodle tier|Autopilot|Body and mind|Lifestyle|Crafting|Reloading|Strength|Sprinting|Maintenance|Butchering|Chores", names(others))
    assert(names(into(others, "Crafting")) == names(into(grouped, "Crafting")) and names(into(into(others, "Chores"), "Outdoors")) == names(into(chores, "Outdoors")))
    choose(named(into(others, "Crafting"), "Mechanics")); assert(launches[#launches].mode == "mechanics")
    choose(named(into(into(others, "Chores"), "Outdoors"), "Haul logs")); assert(launches[#launches].mode == "haul")
    refuse.reloading, refuse.mechanics = "No gun.", "No car."
    local refused = runningSwitch()
    assert(named(refused, "Reloading").notAvailable and not named(refused, "Reloading").onSelect and named(into(refused, "Crafting"), "Mechanics").notAvailable)
    refuse.reloading, refuse.mechanics = nil, nil
    others = runningSwitch()
    player.busy, state.active, state.mode = false, false, nil
    -- Icons: one to a menu or submenu, each as the job or group asked for it (none is a step of the ladder Menu.give falls back
    -- to when a picture is taken), the group in its first job's picture and Chores in its own.
    local ladder = {}
    for _, step in ipairs(require("SecondNature/Core/UI/Menu").ladder) do ladder[step] = true end
    local deliberate = {["Reach a moodle tier"] = true, Chores = true, ["Set roaming origin here"] = true, ["Show window"] = true}
    local function icons(menu, where)
        local used = {}
        for _, option in ipairs(menu.options) do
            local icon = option.iconTexture and option.iconTexture.getName()
            assert(icon, where .. ": " .. option.name .. " has no icon")
            assert(not used[icon], where .. ": " .. option.name .. " repeats the icon of " .. tostring(used[icon]))
            -- (The moodle tier's star, the Chores hammer and the menu's own place entries are ladder steps on purpose, Look.icons.)
            assert(not ladder[icon] or deliberate[option.name], where .. ": " .. option.name .. " had to take a spare icon, " .. icon)
            used[icon] = option.name
            -- (The tiers' own menu, one picture in a tint each, is walked with every other menu below.)
            if option.subOption and option.name ~= "Reach a moodle tier" then icons(menu:getSubMenu(option.subOption), where .. " > " .. option.name) end
        end
    end
    icons(grouped, "window"); icons(others, "running Switch to")
    assert(into(grouped, "Crafting").options[1].iconTexture == named(grouped, "Crafting").iconTexture, "a group wears the picture of its first job")
    Perks, PerkFactory = nil, nil
    -- Without readable categories the skills are flat again, and nothing is lost.
    local flat = windowSwitch()
    assert(not named(flat, "Crafting") and named(flat, "Mechanics") and named(into(flat, "Chores"), "Outdoors"), names(flat))
end
passed("the running Switch to and the window's Switch group the jobs by skill category and the chores by where they take the survivor; idle keeps its order")
WorldMenu.attach(context, player); WorldMenu.attach(context, player)
assert(#wellness.options == 2, "Never twice")
choose(named(ours, "Yoga")); assert(launches[#launches].mode == "yoga")
passed("idle: one entry beside Lifestyle's own actions, listing what can be done now")

context = worldMenu({far})
assert(names(context) == "Wellness" and #context:getSubMenu(context.options[1].subOption).options == 1, "An idle Autopilot adds no second entry")
player.busy = true
context = worldMenu({far})
assert(#context.options == 0, "Running, and you clicked somewhere else: nothing in the way")
context = worldMenu({here})
assert(names(context) == "Second Nature: Yoga", names(context))
ours = context:getSubMenu(context.options[1].subOption)
assert(names(ours) == "Stop|Switch to|Set roaming origin here|Show window", names(ours))
-- The roaming origin: set on the clicked square, then offered back to where the plan starts; every option has its own icon.
choose(named(ours, "Set roaming origin here"))
assert(roamCalls[#roamCalls].set == here:getSquare(), "the origin is the square that was clicked")
ours = worldMenu({here}); ours = ours:getSubMenu(ours.options[1].subOption)
assert(names(ours) == "Stop|Switch to|Set roaming origin here|Roam from where the plan starts|Show window", names(ours))
do
    local icons = {}
    for _, option in ipairs(ours.options) do
        assert(option.iconTexture, option.name .. " has an icon")
        assert(not icons[option.iconTexture], option.name .. " shares its icon")
        icons[option.iconTexture] = true
    end
end
-- The glass loop's broken glass: offered on glass only while the loop is on, chosen on the clicked square, then forgotten again;
-- each option with an icon of its own in this menu.
do
    local Options, GlassLoop = require "SecondNature/Autopilot/Options", require "SecondNature/Autopilot/GlassLoop"
    local glassOn = Options.glassLoop
    local glass = here:getSquare()
    glass.getBrokenGlass = function() return {} end
    ours = worldMenu({here}); ours = ours:getSubMenu(ours.options[1].subOption)
    assert(not named(ours, "Use this broken glass for First Aid"), "not offered while the glass loop is off: " .. names(ours))
    Options.glassLoop = function() return true end
    ours = worldMenu({here}); ours = ours:getSubMenu(ours.options[1].subOption)
    choose(assert(named(ours, "Use this broken glass for First Aid"), names(ours)))
    local spot = GlassLoop.chosen(player)
    assert(spot and spot.x == glass:getX() and spot.y == glass:getY() and spot.z == glass:getZ(), "the clicked square is the chosen glass")
    ours = worldMenu({here}); ours = ours:getSubMenu(ours.options[1].subOption)
    local icons = {}
    for _, option in ipairs(ours.options) do
        assert(option.iconTexture and not icons[option.iconTexture], option.name .. " has an icon of its own")
        icons[option.iconTexture] = true
    end
    choose(assert(named(ours, "Forget the chosen broken glass"), names(ours)))
    assert(GlassLoop.chosen(player) == nil, "forgotten")
    Options.glassLoop, glass.getBrokenGlass = glassOn, nil
end
choose(named(ours, "Roam from where the plan starts"))
assert(roamCalls[#roamCalls].reset and not state.roamChosen)
state.mode = "recovery"
local helping = worldMenu({here}); helping = helping:getSubMenu(helping.options[1].subOption)
assert(names(helping) == "Stop|I am going AFK|Switch to|Set roaming origin here|Show window", names(helping))
choose(named(helping, "I am going AFK")); assert(awayCalls[#awayCalls] == true)
state.away, state.mode = nil, "yoga"
local switch = ours:getSubMenu(named(ours, "Switch to").subOption)
assert(not named(switch, "Yoga") and named(switch, "Autopilot"))
choose(named(ours, "Stop")); assert(stops[#stops] == "You stopped Second Nature." and not state.active)
player.busy = false
context = worldMenu({at(30, 30, "floors_rugs_01_52")}); assert(names(context) == "Wellness", "Half a mat is no place to train")
context = worldMenu({at(30, 30, "floors_rugs_01_52", "floors_rugs_01_53")})
ours = context:getSubMenu(named(context, "Second Nature").subOption)
assert(names(ours) == "Train Yoga here|Set roaming origin here|Show window", names(ours))
choose(ours.options[1])
local walk = ISTimedActionQueue.queued[1]
assert(walk and walk.square:getX() == 30, "Walk onto that mat first")
local count = #launches; walk.done(); assert(#launches == count + 1 and launches[#launches].mode == "yoga")
state.active, state.mode = false, nil
context = worldMenu({at(30, 30, "floors_rugs_01_10")}); assert(names(context) == "Wellness", "Other rugs are just rugs")
-- Lifestyle lays the 48/49 mat east to west (getMat: 48 -> 49 on getE), as it
-- does 52/53: read from Lifestyle, not copied, so that mat counts too.
context = worldMenu({at(31, 30, "floors_rugs_01_48", "floors_rugs_01_49")})
assert(named(context, "Second Nature") and names(context:getSubMenu(named(context, "Second Nature").subOption)) == "Train Yoga here|Set roaming origin here|Show window",
    "the 48/49 mat is a whole mat")
state.active, state.mode = false, nil
Options.set("generalContextMenu", true)
context = worldMenu({far}); assert(names(context) == "Wellness|Second Nature")
Options.set("generalContextMenu", false)
player.dead = true; context = worldMenu({here}); assert(names(context) == "Wellness" and #context:getSubMenu(context.options[1].subOption).options == 1)
player.dead = false
passed("running: on your survivor only; on a mat: train here; elsewhere: nothing")

-- Plans: the editor and the idle training list ---------------------------------------------------------------
do
    state.active, state.mode, state.plan, state.phase = false, nil, nil, "idle"
    window:show("now"); window:invalidate()
    local function planRow(prefix)
        for _, row in ipairs(rows(window, "setting")) do if row.label:sub(1, #prefix) == prefix then return row end end
    end
    assert(setting(window, "Plan several activities").icon, "the row has an icon like the other Start rows")
    click(window, setting(window, "Plan several activities"))
    assert(#rows(window, "job") == 0 and button(window, "Start plan") and button(window, "Cancel"), "the editor replaces the Start list")
    assert(planRow("Reloading") and planRow("Meditation") and planRow("Yoga") and not planRow("Reloading").toggle, "every activity, none ticked")
    assert(planRow("Reloading").icon and planRow("Meditation").icon, "each activity shows its icon, like the Start rows")
    assert(not planRow("Choose the next by"), "no choice of order for one entry or none")
    assert(setting(window, "Plan several activities") == nil, "inside the editor")
    click(window, button(window, "Start plan"))
    assert(window.planDraft and text(window):find("Tick at least one activity", 1, true), "Start plan with nothing ticked says why")
    click(window, planRow("Meditation"))
    click(window, planRow("Reloading"))
    assert(planRow("Meditation  (1)").toggle and planRow("Reloading  (2)").toggle, "ticked in the order chosen")
    click(window, planRow("Choose the next by"))
    assert(planRow("Choose the next by").value == "Behind first", "a click goes to the next way of choosing")
    click(window, planRow("Choose the next by")); click(window, planRow("Choose the next by"))
    assert(planRow("Choose the next by").value == "One after another")
    for _ = 1, 7 do click(window, setting(window, "    Train to level")) end
    assert(setting(window, "    Train to level").value == "7", "each click is one level up from 10, which wraps to 1")
    local before = #launches
    click(window, button(window, "Start plan"))
    assert(#launches == before + 1 and launches[#launches].mode == "plan" and launches[#launches].tier == "meditation=7,reloading|sequential",
        tostring(launches[#launches].tier))
    assert(window.planDraft == nil, "the editor closes once it has started")
    state.active, state.mode = false, nil
    window:invalidate()
    click(window, setting(window, "Plan several activities"))
    click(window, button(window, "Cancel"))
    assert(window.planDraft == nil and job(window, "Yoga"), "Cancel goes back to the Start list")
    -- Nothing in the editor pauses anything: it holds no state the Controller reads.
    passed("the plan editor builds a plan in the order ticked, with goals and a policy, and starts it")

    window:show("settings")
    local idleRow = setting(window, "Reloading")
    assert(idleRow and idleRow.value == "Off", "nothing is on until it is chosen")
    for _ = 1, 6 do click(window, setting(window, "Reloading")) end
    assert(Store.load("autopilot/idle-training").reloading == 6 and setting(window, "Reloading").value == "To level 6")
    for _ = 1, 5 do click(window, setting(window, "Reloading")) end
    assert(Store.load("autopilot/idle-training").reloading == nil and setting(window, "Reloading").value == "Off", "after level 10 it is off again")
    refuse.plan = "Needs Lifestyle."
    window:invalidate()
    assert(not setting(window, "Meditation") and not setting(window, "Reloading"), "no row for what cannot start here")
    refuse.plan = nil
    window:show("now")
    passed("the Idle training list in Settings turns a skill on to a level and off again, saved in a client file")
end

-- Two local players never see each other's window, menu or job.
-- Split screen: player 2 has the right half, 450 pixels wide; the keyboard and mouse are player 1's (no controller).
function getPlayerScreenLeft(index) return index == 1 and 450 or 0 end
function getPlayerScreenTop() return 0 end
function getPlayerScreenWidth() return 450 end
function getPlayerScreenHeight() return screenH end
local second = Window.open(player2)
assert(second ~= window and second.player == player2 and Window.windows[1] == second)
local sw = second.window
assert(sw.x >= 450 and sw.x + sw.width <= 900 and sw.y >= 0 and sw.y + sw.height <= screenH,
    "player 2's window is sized and placed in player 2's half: x " .. sw.x .. ", width " .. sw.width)
sw:setX(800); second:invalidate(true)
assert(sw.x + sw.width <= 900, "and kept inside it: x " .. sw.x .. ", width " .. sw.width)
-- Waiting for a key is the keyboard owner's: player 2's window does not start, nor takes player 1's Escape.
second:beginCapture()
assert(not second.capturing, "player 2's window does not wait for player 1's keys")
second.capturing = true
sw:onKeyPress(Keyboard.KEY_ESCAPE)
assert(not sw:isKeyConsumed(Keyboard.KEY_ESCAPE), "player 1's Escape is not consumed by player 2's window")
sw:onKeyRelease(Keyboard.KEY_ESCAPE)
assert(second.capturing and not sw:isKeyConsumed(Keyboard.KEY_ESCAPE), "nor taken as the binding's answer")
second.capturing = nil
getPlayerScreenLeft, getPlayerScreenTop, getPlayerScreenWidth, getPlayerScreenHeight = nil, nil, nil, nil
local replacement = survivor(0)
player = replacement
assert(Window.open(replacement) ~= window and not window:isVisible(), "A new survivor gets a new window")
replacement.dead = true; now = now + 5000; Window.windows[0].window:update()
assert(not Window.windows[0]:isVisible())
passed("windows belong to one local survivor")
-- Every menu Second Nature builds carries an icon on every option, none twice in one menu -----
do
    local checked, optionsChecked = 0, 0
    local function walk(menu, where)
        local used = {}
        -- (What the game adds when it draws the menu: the way back in single-menu mode.)
        if menu.addDefaultOptions then menu:addDefaultOptions() end
        for _, option in ipairs(menu.options) do
            assert(option.iconTexture, where .. ": '" .. tostring(option.name) .. "' has no icon")
            -- A tier's picture is one moodle in a tint per tier: the tint is what differs.
            local tint = option.color and (option.color.r .. "," .. option.color.g .. "," .. option.color.b) or ""
            local icon = option.iconTexture.getName() .. tint
            assert(not used[icon], where .. ": '" .. tostring(option.name) .. "' repeats the icon of '" .. tostring(used[icon]) .. "'")
            used[icon] = option.name
            optionsChecked = optionsChecked + 1
            if option.subOption then walk(menus[option.subOption], where .. " > " .. option.name) end
        end
        checked = checked + 1
    end
    -- The game's own entries (Lifestyle's Wellness, the object menu) are not ours to give icons.
    local function only(menu, where)
        for _, option in ipairs(menu.options) do
            if option.name == "Second Nature" or tostring(option.name):find("^Second Nature:") then
                assert(option.iconTexture, where .. ": " .. option.name .. " has no icon")
                if option.subOption then walk(menus[option.subOption], where .. " > " .. option.name) end
            elseif option.subOption then only(menus[option.subOption], where .. " > " .. option.name) end
        end
    end
    state.mode, state.away = "yoga", nil
    -- (The survivor of the test before died: a live one has the menus.)
    player.dead = false
    local here, far = at(10, 11), at(40, 40)
    local before = checked
    -- Idle (beside Lifestyle's Wellness, and always at the bottom), running, Autopilot, cooking, on a mat.
    state.active = false
    Options.set("generalContextMenu", true)
    only(worldMenu({far}), "idle")
    Options.set("generalContextMenu", false)
    player.busy, state.active = true, true
    for _, mode in ipairs({"yoga", "recovery"}) do state.mode = mode; only(worldMenu({here}), "running " .. mode) end
    state.cooking = true; only(worldMenu({here}), "running cooking"); state.cooking = nil
    player.busy, state.active = false, false
    only(worldMenu({at(30, 30, "floors_rugs_01_52", "floors_rugs_01_53")}), "mat")
    -- The same menus in the game's single-menu mode: the ways back the game adds carry icons too, none twice in a menu.
    singleMenu = true
    Options.set("generalContextMenu", true)
    only(worldMenu({far}), "single idle")
    Options.set("generalContextMenu", false)
    player.busy, state.active = true, true
    for _, mode in ipairs({"yoga", "recovery"}) do state.mode = mode; only(worldMenu({here}), "single running " .. mode) end
    player.busy, state.active = false, false
    only(worldMenu({at(30, 30, "floors_rugs_01_52", "floors_rugs_01_53")}), "single mat")
    singleMenu = false
    assert(checked - before >= 14, "the world menus were walked: " .. (checked - before))
    -- The window's own menus.
    state.active, state.mode = true, "recovery"
    local w = Window.open(player)
    w:invalidate()
    local function opened(open, where) ISContextMenu.get(); open(); walk(lastMenu, where) end
    opened(function() w.window.strip:onRightMouseUp() end, "window")
    w.window.userSized = true
    opened(function() w.window.strip:onRightMouseUp() end, "window resized")
    w.window.userSized = false
    state.active = false
    opened(function() w:openSwitchMenu() end, "switch")
    opened(function() w:openRangeMenu() end, "range")
    opened(function() w:openRadiusMenu() end, "radius")
    opened(function() w:openTilesMenu("vehicleDistance", {0, 5, 10, 15, 20, 30}) end, "tiles")
    for _, id in ipairs({"searchScope", "searchArea", "outdoorTrips", "recoveryAway", "dangerAway", "cookTraining", "dietGoal",
            "foodHover", "foodTooltip", "rejoinDelay", "rejoinInterval", "rejoinFor", "cyclePolicy", "logLevel"}) do
        opened(function() w:openChoiceMenu(id) end, "choice " .. id)
    end
    for _, group in ipairs({"rotation", "capped", "recovery"}) do opened(function() w:openMinimumMenu(group) end, "minimum " .. group) end
    -- Mechanics' lowest chance, at the default and at a value between the steps (it is listed too).
    for _, percent in ipairs({100, 62}) do
        Options.set("mechanicsMinChancePercent", percent)
        w:show("settings")
        opened(function() setting(w, "Mechanics: lowest chance").run() end, "chance " .. percent)
    end
    Options.set("mechanicsMinChancePercent", 100)
    -- The care entries and the HUD's right-click.
    local CareMenu, Hud = require "SecondNature/Autopilot/CareMenu", require "SecondNature/Autopilot/Hud/Hud"
    local part = {bandaged=function() return true end, getBandageType=function() return "Base.Bandage" end, isBandageDirty=function() return true end}
    local function dressing(name, tex) return {name=name, where="carried", item={getTex=function() return tex end}} end
    local sameTex = {getName=function() return "Item_Rag" end}
    opened(function()
        CareMenu.dressings(lastMenu, player, part, {dressing("Rag", sameTex), dressing("Sheet", sameTex), dressing("Bandage", nil)})
    end, "dressings")
    opened(function() CareMenu.dressings(lastMenu, player, part, {}) end, "no dressings")
    -- The HUD's right-click: the Vitals panel's entries, as the core's menu puts them (the frame's own are the core suite's).
    opened(function() require("SecondNature/Core/UI/Menu").fill(lastMenu, Hud.entries(player, "vitals"), {module = "autopilot", playerIndex = 0}) end, "hud")
    assert(checked > 25 and optionsChecked > 100, "walked " .. checked .. " menus, " .. optionsChecked .. " options")
    passed("every menu Second Nature builds gives each option an icon, none twice in one menu (" .. checked .. " menus)")
end
print("UI PASS")
