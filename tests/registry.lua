-- One registry, every surface: a stub activity declared here (nothing else
-- names it) appears in the Start list, the world menu, the Now skill bars, the
-- strip, the completion card and the Log tab's wording, and a bad declaration
-- is logged and skipped without ever throwing. The Controller is the real one
-- over the contract doubles; the widgets and settings are the ui test's.
AutoMindfulContractHarnessOnly = true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly = nil
local T, C = AutoMindfulTest, AutoMindfulTest.controller
for _, name in ipairs({"ISCollapsableWindow", "ISPanel", "ISButton", "ISContextMenu", "ISToolTip", "ISToolTipInv"}) do package.loaded["ISUI/" .. name] = true end
package.loaded["PZAPI/ModOptions"] = true
package.loaded["ISMeditation/ZenWellnessContextMenu"] = true
package.loaded["XpSystem/ISUI/ISCharacterInfo"] = true
package.loaded["XpSystem/ISUI/ISHealthPanel"] = true
local function passed(text) print("PASS " .. text) end

UIFont = {Small=1, Medium=2}
local charWidth, lineHeight = 7, 16
function getTextManager()
    return {getFontHeight=function(_, font) return font == UIFont.Medium and lineHeight + 4 or lineHeight end,
        MeasureStringX=function(_, font, text) return #tostring(text) * (font == UIFont.Medium and charWidth + 1 or charWidth) end}
end
function getMouseX() return mouseX end
function getMouseY() return mouseY end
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
local drawn
function Widget:drawText(text, x, y, _, _, _, _, font)
    if drawn then drawn[#drawn + 1] = {text=text, left=x, right=x + getTextManager():MeasureStringX(font, text), y=y, width=self.width} end
end
function Widget:drawTextRight(text, x, y, _, _, _, _, font)
    if drawn then drawn[#drawn + 1] = {text=text, left=x - getTextManager():MeasureStringX(font, text), right=x, width=self.width} end
end
ISPanel = Widget:derive("ISPanel")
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
local menus, lastMenu = {}, nil
ISContextMenu = {}
function ISContextMenu:new() return setmetatable({options={}}, {__index=self}) end
function ISContextMenu:addOption(name, target, callback, ...)
    local option = {name=name, target=target, onSelect=callback}
    for index = 1, select("#", ...) do option["param" .. index] = (select(index, ...)) end
    self.options[#self.options + 1] = option
    return option
end
function ISContextMenu:getNew() local m = self:new(); menus[#menus + 1] = m; m.id = #menus; return m end
function ISContextMenu.get() lastMenu = ISContextMenu:new(); return lastMenu end
function ISContextMenu:addSubMenu(option, menu) option.subOption = menu.id end
function ISContextMenu:getSubMenu(id) return menus[id] end
function ISContextMenu:setOptionChecked(option, value) option.checkMark = value end

-- What the screen drew: rectangles with the colour they used.
local rects
function Widget:drawRect(x, y, w, h, a, r, g, b)
    if rects then rects[#rects + 1] = {x=x, y=y, w=w, h=h, r=r, g=g, b=b} end
end

package.loaded["AutoMindful/Options"] = nil -- the window reads the real settings; the Controller keeps the contract stub
local Registry = require "AutoMindful/Registry"
local Log = require "AutoMindful/Log"
local Decisions = require "AutoMindful/DecisionHistory"
local Jobs = require "AutoMindful/Jobs"
local Window = require "AutoMindful/Window"
local WorldMenu = require "AutoMindful/WorldMenu"
local Options = require "AutoMindful/Options"

local function logged(fragment)
    for _, line in ipairs(Log.recent(nil, 200)) do if line:find(fragment, 1, true) then return true end end
    return false
end

-- The declarations that ship ---------------------------------------------------
do
    local ids = {}
    for _, entry in ipairs(Registry.all()) do ids[#ids + 1] = entry.id end
    assert(table.concat(ids, ",") == "yoga,meditation,both,meditateTo,yogaTo,recovery,treat,cooking", table.concat(ids, ","))
    local titles = {yoga="Yoga", meditation="Meditation", both="Training", meditateTo="Meditation", yogaTo="Yoga", recovery="Autopilot",
        treat="First aid", cooking="Cooking practice"}
    for id, title in pairs(titles) do assert(Registry.sessionTitle(id) == title, id) end
    assert(Registry.title("both") == "Yoga and Meditation", "The list names Train Both in full; the card says Training")
    assert(Registry.isMode("recovery") and Registry.isMode("meditateTo") and not Registry.isMode("cooking") and not Registry.isMode("nothing"),
        "Cooking practice is an idle step, never a mode to start")
    assert(Registry.practiceClass("yoga") == "LSYogaAction" and Registry.practiceClass("meditation") == "LSMeditateAction"
        and Registry.practiceClass("both") == nil)
    assert(Registry.isWorkPhase("yoga") and Registry.isWorkPhase("meditation") and not Registry.isWorkPhase("both")
        and not Registry.isWorkPhase("sleeping") and not Registry.isWorkPhase(nil))
    assert(Registry.tierKind("meditateTo") == "meditation" and Registry.tierMode("yoga").id == "yogaTo" and Registry.tierKind("yoga") == nil)
    local trained = {}
    for _, skill in ipairs(Registry.skillsOf("both")) do trained[#trained + 1] = skill.id end
    assert(table.concat(trained, ",") == "meditation,yoga" and #Registry.skillsOf("recovery") == 0 and #Registry.skillsOf("nothing") == 0)
    assert(Registry.forPerk("Yoga").id == "yoga" and Registry.forPerk("Meditation").id == "meditation" and Registry.forPerk("Cooking").id == "cooking")
    assert(Registry.phaseLabel("yoga") == "Practicing Yoga" and Registry.phaseLabel("meditation-gate") == "Lifestyle is blocking Meditation"
        and Registry.phaseLabel("sleeping") == nil)
    passed("the shipped declarations hold what the old tables did")
end

-- Declaring ---------------------------------------------------------------------
do
    local before = #Registry.all()
    local bad = {
        {nil, "not a table"}, {{kind="job", title="x"}, "missing id"}, {{id="", kind="job", title="x"}, "missing id"},
        {{id="a", title="x"}, "missing kind"}, {{id="a", kind="hobby", title="x"}, "bad value for kind"},
        {{id="a", kind="job"}, "needs a title or skills"}, {{id="a", kind="job", title="x", exposure="still"}, "unknown field exposure"},
        {{id="a", kind="job", title=7}, "bad value for title"}, {{id="a", kind="job", title="x", skills={}}, "bad value for skills"},
        {{id="a", kind="job", title="x", skills={"Cooking", 3}}, "bad value for skills"},
        {{id="a", kind="job", title="x", color={r=1}}, "bad value for color"}, {{id="a", kind="job", title="x", phases={a=1}}, "bad value for phases"},
        {{id="a", kind="job", title="x", describe="no"}, "bad value for describe"}, {{id="a", kind="job", title="x", idle="yes"}, "bad value for idle"},
        {{id="a", kind="job", title="x", [1]="loose"}, "unknown field 1"}, {{id="yoga", kind="job", title="Again"}, "already defined"},
    }
    for index, case in ipairs(bad) do
        local ok, accepted = pcall(Registry.define, case[1])
        assert(ok, "define must never throw: case " .. index)
        assert(accepted == false, "a bad entry is refused: case " .. index)
        assert(logged("problem=\"" .. case[2] .. "\"") or logged("problem=" .. case[2]), "the refusal is logged with its reason: " .. case[2])
    end
    assert(#Registry.all() == before and Registry.get("a") == nil, "nothing half-declared stays")
    assert(Registry.get(nil) == nil and Registry.get(7) == nil and Registry.title("nothing") == nil and Registry.color("nothing") == nil)
    assert(Registry.sessionTitle("nothing") == nil and Registry.icon("nothing") == nil and Registry.phaseLabel(nil) == nil)
    passed("a bad declaration is logged and skipped, and nothing throws")
end

-- One stub, every surface -------------------------------------------------------
local gained = 20
local stubColor = {r=0.2, g=0.4, b=0.6, a=1}
assert(Registry.define({id="stub", kind="training", title="Stub practice", skills={"Stubbing"}, color=stubColor, icon="Stub",
    iconStock="Item_Stub", phases={["stub-step"]="Practicing the stub", ["stub-wait"]="Waiting on the stub"},
    progress=function() return {level=2, current=gained, required=100, fraction=gained / 100, total=200 + gained, capped=false} end}))

local p = T.playerNew()
function p:getPlayerNum() return 0 end
function p:isLocalPlayer() return true end
function p:getMoodles() return {getMoodleLevel=function() return 0 end} end

local function job(list, id) for _, row in ipairs(list) do if row.id == id then return row end end end
local function rows(window, kind)
    local out = {}
    for _, row in ipairs(window.body.rows) do if row.kind == kind then out[#out + 1] = row end end
    return out
end

-- The Start list and the world menu ---------------------------------------------
do
    local seen = {}
    for _, row in ipairs(Registry.startable(p)) do seen[#seen + 1] = row.entry.id end
    assert(table.concat(seen, ",") == "yoga,meditation,both,recovery,stub", "declaration order: " .. table.concat(seen, ","))
    local list = Jobs.list(p, C.status(p))
    local order = {}
    for _, row in ipairs(list) do order[#order + 1] = row.id end
    local position = {}
    for index, id in ipairs(order) do position[id] = index end
    assert(position.both < position.stub and position.stub < position.recovery and position.recovery == #order, table.concat(order, ","))
    local row = job(list, "stub")
    assert(row.title == "Stub practice" and row.mode == "stub" and row.color == stubColor and row.icon == "Stub" and row.sub == "Level 2, 20 of 100 XP" and row.fraction == 0.2,
        "the Start row takes its words, colour and icon from the entry")
    passed("the Start list offers it, between the practices and Autopilot, in its own colour and icon")

    Options.set("generalContextMenu", true)
    local context = ISContextMenu.get()
    WorldMenu.fill(0, context, {}, false)
    local menu = context:getSubMenu(context.options[1].subOption)
    local names, option = {}, nil
    for _, entry in ipairs(menu.options) do
        names[#names + 1] = entry.name
        if entry.name == "Stub practice" then option = entry end
    end
    assert(option and option.iconTexture and option.iconTexture.path:find("Stub.png", 1, true), table.concat(names, "|"))
    assert(table.concat(names, "|"):find("Yoga and Meditation|Stub practice|Autopilot", 1, true), table.concat(names, "|"))
    passed("the right-click menu offers it with its icon")
end

-- The Log tab's wording ---------------------------------------------------------
do
    local state = {}
    Decisions.transition(state, "stub-step")
    Decisions.transition(state, "stub-step", "stub-wait")
    local entries = Decisions.snapshot(state)
    assert(#entries == 2 and entries[1].label == "Waiting on the stub" and entries[2].label == "Practicing the stub")
    local code, label = Decisions.current(state)
    assert(code == "stub-wait" and label == "Waiting on the stub")
    local yoga = {}
    Decisions.transition(yoga, "yoga")
    assert(Decisions.snapshot(yoga)[1].label == "Practicing Yoga", "a shipped job's wording comes from its entry too")
    Decisions.transition(yoga, "unheard-of")
    assert(#Decisions.snapshot(yoga) == 1, "a code nobody declared stays out of the log tab")
    passed("the Log tab words a declared phase and still ignores an undeclared one")
end

-- The Now tab, the strip and the card, while a job that trains it runs --------------
do
    assert(C.start(p, "stub", false), "the Controller starts any declared mode")
    local status = C.status(p)
    assert(status.mode == "stub" and status.progress.stub.level == 2 and status.progress.stub.current == 20,
        "the snapshot reads the entry's progress")
    local window = Window.open(p)
    window:invalidate()
    local title = rows(window, "title")[1]
    assert(title.text == "Stub practice" and title.color == stubColor and title.icon.path:find("Stub.png", 1, true), "the Now title")
    local bars = rows(window, "bar")
    assert(#bars == 1 and bars[1].label == "Stubbing 2" and bars[1].color == stubColor, "one skill bar, in the entry's colour")
    assert(not bars[1].gain, "nothing gained yet")
    gained = 45
    window:invalidate()
    bars = rows(window, "bar")
    assert(bars[1].gain == "+25 XP", tostring(bars[1].gain))

    window:toggleMini()
    rects = {}
    window.strip:prerender()
    local fill
    for _, rect in ipairs(rects) do if rect.h == 3 and rect.y == window.strip.height - 3 and rect.r == stubColor.r then fill = rect end end
    rects = nil
    assert(fill and fill.w == (window.strip.width - 3) * 0.45 and fill.g == stubColor.g and fill.b == stubColor.b,
        "the strip draws the entry's progress in the entry's colour")

    C.stop(p, "That is enough.", "player")
    local card = p.cards[1]
    assert(#p.cards == 1 and card.title == "Stub practice session stopped" and card.detail:find("+25 Stub practice XP", 1, true), card and card.detail)
    passed("the Now bar and title, the strip and the completion card follow the entry")
end

-- Defaults ----------------------------------------------------------------------
do
    local read = Registry.define({id="plain", kind="chore", title="Plain chore"})
    local entry = Registry.get("plain")
    assert(read and entry.icon == Registry.defaultIcon and entry.listed == true and Registry.isMode("plain") and #Registry.skillsOf("plain") == 0)
    local named = Registry.define({id="named", kind="training", skills={"Stubbing"}})
    assert(named and Registry.title("named") == "Stubbing", "A title comes from the skill when none is given")
    passed("an entry gets its defaults: the generic icon, listed, and a title from its skill")
end
print("REGISTRY PASS")
