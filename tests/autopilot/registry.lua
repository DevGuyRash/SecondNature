-- One registry, every surface: a stub activity declared here (nothing else
-- names it) appears in the Start list, the world menu, the Now skill bars, the
-- strip, the completion card and the Log tab's wording, and a bad declaration
-- is logged and skipped without ever throwing. The Controller is the real one
-- over the contract doubles; the widgets and settings are the ui test's.
SecondNatureContractHarnessOnly = true
if loadTest then loadTest("autopilot/contracts.lua") else assert(loadfile("tests/autopilot/contracts.lua"))() end
SecondNatureContractHarnessOnly = nil
local T, C = SecondNatureTest, SecondNatureTest.controller
for _, name in ipairs({"ISCollapsableWindow", "ISPanel", "ISPanelJoypad", "ISButton", "ISContextMenu", "ISToolTip", "ISToolTipInv", "ISLabel", "ISRichTextPanel", "ISTextEntryBox"}) do package.loaded["ISUI/" .. name] = true end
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
function Widget:instantiate() if not self.created and self.createChildren then self.created = true; self:createChildren() end end
function Widget:noBackground() self.background = false end
function Widget:isReallyVisible() return self.visible and (not self.parent or self.parent:isReallyVisible()) end
function Widget:isMouseOver() return false end
function Widget:drawTextCentre() end
local drawn
function Widget:drawText(text, x, y, _, _, _, _, font)
    if drawn then drawn[#drawn + 1] = {text=text, left=x, right=x + getTextManager():MeasureStringX(font, text), y=y, width=self.width} end
end
function Widget:drawTextRight(text, x, y, _, _, _, _, font)
    if drawn then drawn[#drawn + 1] = {text=text, left=x - getTextManager():MeasureStringX(font, text), right=x, width=self.width} end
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
function ISContextMenu:bringToTop() end
function ISContextMenu:hideAndChildren() self.hidden = true end

-- What the screen drew: rectangles with the colour they used.
local rects
function Widget:drawRect(x, y, w, h, a, r, g, b)
    if rects then rects[#rects + 1] = {x=x, y=y, w=w, h=h, r=r, g=g, b=b} end
end

package.loaded["SecondNature/Autopilot/Options"] = nil -- the window reads the real settings; the Controller keeps the contract stub
local Registry = require "SecondNature/Autopilot/Registry"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Decisions = require "SecondNature/Autopilot/DecisionHistory"
local Jobs = require "SecondNature/Autopilot/Jobs"
local Window = require "SecondNature/Autopilot/Window"
local WorldMenu = require "SecondNature/Autopilot/WorldMenu"
local Options = require "SecondNature/Autopilot/Options"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Views = require "SecondNature/Autopilot/Views"

-- What the screen drew: rectangles with the colour they used (set by each check).
local function same(c, r, g, b, a) return c and c.r == r and c.g == g and c.b == b and (a == nil or c.a == a) end
-- The values Theme and Jobs held before the registry (commit 1dffe72), as fixed expectations.
local oldColors = {meditation={0.45, 0.76, 0.68}, yoga={0.93, 0.70, 0.36}, both={0.76, 0.76, 0.52}, recovery={0.46, 0.68, 0.90},
    treat={0.92, 0.52, 0.56}, meditateTo={0.45, 0.76, 0.68}, yogaTo={0.93, 0.70, 0.36}}
local oldIcons = {meditation="Meditate", yoga="Yoga", both="Mindful", recovery="Endurance", treat="Bandage", meditateTo="Meditate", yogaTo="Yoga"}
local oldStock = {Yoga="Item_Dumbbell", Meditate="Item_Candle", Endurance="Moodle_Icon_Endurance", Mindful="FavoriteStar", Bandage="Item_Bandage"}
local oldTitles = {meditation="Meditation", yoga="Yoga", both="Yoga and Meditation", recovery="Autopilot", treat="First aid"}
local oldCardTitles = {both="Training", meditation="Meditation", yoga="Yoga", recovery="Autopilot", meditateTo="Meditation", yogaTo="Yoga", treat="First aid"}

local function logged(sink, fragment)
    for _, line in ipairs(sink) do if line:find(fragment, 1, true) then return true end end
    return false
end

-- The declarations that ship ---------------------------------------------------
do
    local ids = {}
    for _, entry in ipairs(Registry.all()) do ids[#ids + 1] = entry.id end
    assert(table.concat(ids, ",") == "yoga,meditation,both,meditateTo,yogaTo,recovery,treat,cooking,reloading,fitness,strength,sprinting,nimble,aimwalk,bodymind,tailoring,carving,knapping,masonry,carpentry,maintenance,electrical,butchering,metalworking,smithing,glassmaking,pottery,mechanics,firstaid,inventing,mend,rip,open,repack,sterilise,fill-magazines,read-magazines,generator,haul,nets,traps,crops,animals,wash,media,mining", table.concat(ids, ","))
    for id, rgb in pairs(oldColors) do
        assert(same(Registry.color(id), rgb[1], rgb[2], rgb[3], 1), "colour of " .. id)
        assert(Registry.icon(id) == oldIcons[id], "icon of " .. id)
    end
    for name, texture in pairs(oldStock) do assert(Theme.stock[name] == texture, "fallback texture of " .. name) end
    assert(Look.defaultIcon == "Mindful" and Theme.stock.Mindful == "FavoriteStar")
    for id, title in pairs(oldTitles) do assert(Registry.title(id) == title, id) end
    for id, title in pairs(oldCardTitles) do assert(Registry.sessionTitle(id) == title, id) end
    assert(Registry.title("meditateTo") == "Meditation" and Registry.title("yogaTo") == "Yoga", "a tier goal is named by its practice")
    assert(Registry.skillsOf("yogaTo")[1].id == "yoga" and Registry.get("yogaTo").needs == "lifestyle")
    assert(Registry.isMode("recovery") and Registry.isMode("treat") and Registry.isMode("both") and Registry.isMode("meditateTo")
        and Registry.isMode("cooking") and not Registry.isMode("nothing"), "Cooking starts as Autopilot asked to cook")
    assert(Registry.practiceClass("yoga") == "LSYogaAction" and Registry.practiceClass("meditation") == "LSMeditateAction"
        and Registry.practiceClass("both") == nil)
    assert(Registry.isWorkPhase("yoga") and Registry.isWorkPhase("meditation") and not Registry.isWorkPhase("both")
        and not Registry.isWorkPhase("sleeping") and not Registry.isWorkPhase(nil))
    assert(Registry.tierKind("meditateTo") == "meditation" and Registry.tierMode("yoga").id == "yogaTo" and Registry.tierKind("yoga") == nil
        and Registry.tierMode("nothing") == nil)
    local trained = {}
    for _, skill in ipairs(Registry.skillsOf("both")) do trained[#trained + 1] = skill.id end
    assert(table.concat(trained, ",") == "meditation,yoga" and #Registry.skillsOf("recovery") == 0 and #Registry.skillsOf("nothing") == 0)
    assert(Registry.forPerk("Yoga").id == "yoga" and Registry.forPerk("Meditation").id == "meditation" and Registry.forPerk("Cooking").id == "cooking")
    assert(Registry.phaseLabel("yoga") == "Practicing Yoga" and Registry.phaseLabel("meditation-gate") == "Lifestyle is blocking Meditation"
        and Registry.phaseLabel("sleeping") == nil)
    assert(Registry.keepsNativeReason("yoga-gate") and Registry.keepsNativeReason("meditation-gate") and not Registry.keepsNativeReason("yoga"))
    passed("the shipped declarations hold what the old tables did")
end

-- Adapters call the Controller's existing paths, unchanged ----------------------
do
    local expected = {yoga={"train", "yoga"}, meditation={"train", "meditation"}, both={"advanceTraining"}, meditateTo={"advanceTierGoal"},
        yogaTo={"advanceTierGoal"}, recovery={"advanceRecovery", 5}, treat={"advanceTreat", 5}, cooking={"advanceRecovery", 5}}
    for id, call in pairs(expected) do
        local seen = {}
        local ctx = {player="p", state="s", now=5}
        for _, name in ipairs({"train", "advanceTraining", "advanceTierGoal", "advanceRecovery", "advanceTreat"}) do
            ctx[name] = function(...) seen[#seen + 1] = {name, ...} end
        end
        Registry.get(id).run(ctx)
        assert(#seen == 1 and seen[1][1] == call[1] and seen[1][2] == "p" and seen[1][3] == "s", id)
        assert(seen[1][4] == call[2], id)
    end
    passed("every shipped adapter calls its own existing path with the survivor and state")
end

-- Declaring ---------------------------------------------------------------------
do
    local before = #Registry.all()
    local realPrint, realOs, printed = print, os, {}
    print = function(...) printed[#printed + 1] = table.concat({...}, " ") end
    os = nil -- diagnostics need no clock
    local hostile = setmetatable({id="hostile", kind="job", title="x"}, {__index=function() error("never read") end})
    local bad = {
        {nil, "not a table"}, {"text", "not a table"}, {hostile, "has a metatable"},
        {{kind="job", title="x"}, "missing id"}, {{id="", kind="job", title="x"}, "missing id"},
        {{id="tier", kind="job", title="x"}, "id tier is reserved"}, {{id="yoga", kind="job", title="Again"}, "already defined"},
        {{id="a", title="x"}, "missing kind"}, {{id="a", kind="hobby", title="x"}, "bad value for kind"},
        {{id="a", kind="job"}, "needs a title or skills"}, {{id="a", kind="job", title="x", bogus=1}, "unknown field bogus"},
        {{id="a", kind="job", title="x", [1]="loose"}, "unknown field (not a name)"},
        {{id="a", kind="job", title=7}, "bad value for title"},
        {{id="a", kind="job", title="x", exposure="sideways"}, "bad value for exposure"},
        {{id="a", kind="job", title="x", unattended="yes"}, "bad value for unattended"},
        {{id="a", kind="job", title="x", minTurnMs=0}, "bad value for minTurnMs"},
        {{id="a", kind="job", title="x", methods={}}, "bad value for methods"},
        {{id="a", kind="job", title="x", methods={"fill"}}, "bad value for methods"},
        {{id="a", kind="job", title="x", run="go"}, "bad value for run"},
        {{id="a", kind="job", title="x", skills={}}, "bad value for skills"},
        {{id="a", kind="job", title="x", skills={"Cooking", 3}}, "bad value for skills"},
        {{id="a", kind="job", title="x", skills={[1]="Cooking", [3]="Yoga"}}, "bad value for skills"},
        {{id="a", kind="job", title="x", skills={[1]="Cooking", [3]=false}}, "bad value for skills"},
        {{id="a", kind="job", title="x", color={r=1, g=1, b=1}}, "bad value for color"},
        {{id="a", kind="job", title="x", phases={a=1}}, "bad value for phases"},
        {{id="a", kind="job", title="x", describe="no"}, "bad value for describe"},
        {{id="a", kind="job", title="x", idle="yes"}, "bad value for idle"},
        {{id="a", kind="job", title="x", listed=true, idle=true}, "listed and idle together"},
        {{id="a", kind="job", title="x", tierKind="yoga"}, "tierKind needs family"},
        {{id="a", kind="job", title="x", family="Zen"}, "family needs tierKind"},
        {{id="a", kind="job", title="x", work=true}, "work needs practiceClass"},
        {{id="a", kind="job", title="x", parent="nowhere"}, "unknown parent nowhere"},
        {{id="a", kind="job", title="x", phases={sleeping="Napping"}}, "phase code sleeping is already worded"},
        {{id="a", kind="job", title="x", phases={["yoga-gate"]="Again"}}, "phase code yoga-gate is already worded"},
        {{id="sleeping", kind="job", title="x", work=true, practiceClass="X"}, "work phase sleeping is already worded"},
        {{id="a", kind="job", title="x", gatePhase="a-gate"}, "gatePhase is not one of its phases"},
        {{id="a", kind="job", title="x", icon="Yoga", iconStock="Other"}, "iconStock would replace the texture of icon Yoga"},
        {{id="a", kind="job", title="x", iconStock="Other"}, "iconStock would replace the texture of icon Mindful"},
        {{id="a", kind="job", title="x", color={r=math.huge, g=0, b=0, a=1}}, "bad value for color"},
        {{id="a", kind="job", title="x", color={r=0/0, g=0, b=0, a=1}}, "bad value for color"},
        {{id="a", kind="job", title="x", color={r=-0.1, g=0, b=0, a=1}}, "bad value for color"},
        {{id="a", kind="job", title="x", color={r=0, g=1.5, b=0, a=1}}, "bad value for color"},
        {{id="a", kind="job", title="x", gatePhase="gone", phases=setmetatable({}, {__index=function() error("never read") end})},
            "gatePhase is not one of its phases"},
    }
    for index, case in ipairs(bad) do
        local ok, accepted = pcall(Registry.define, case[1])
        assert(ok, "define must never throw: case " .. index .. " " .. tostring(accepted))
        assert(accepted == false, "a bad entry is refused: case " .. index)
        local last = Registry.rejected[#Registry.rejected]
        assert(last.problem == case[2], "case " .. index .. " said " .. last.problem .. ", not " .. case[2])
        assert(logged(printed, "[SecondNature] registry: refused") and printed[#printed]:find(case[2], 1, true), "the refusal is printed: " .. case[2])
    end
    print, os = realPrint, realOs
    -- Nested tables are read raw and stored as plain copies, so a trap in one fires never.
    local trap = setmetatable({["trap-code"]="Trapped"}, {__index=function() error("never read") end})
    assert(Registry.define({id="trapped", kind="job", title="Trapped", listed=false, phases=trap, gatePhase="trap-code"}))
    assert(Registry.phaseLabel("trap-code") == "Trapped" and Registry.phaseLabel("not-there") == nil and Registry.keepsNativeReason("trap-code"))
    assert(#Registry.all() == before + 1 and Registry.get("a") == nil and Registry.get("hostile") == nil, "nothing half-declared stays")
    assert(Theme.stock.Yoga == "Item_Dumbbell" and Theme.stock.Mindful == "FavoriteStar", "a refused icon changed no shared texture")
    assert(Registry.get(nil) == nil and Registry.get(7) == nil and Registry.title("nothing") == nil and Registry.color("nothing") == nil)
    assert(Registry.sessionTitle("nothing") == nil and Registry.icon("nothing") == nil and Registry.phaseLabel(nil) == nil)
    passed("every bad declaration is refused, recorded and printed without logging, os or a throw")
end

-- A refused tier goal leaves the Start list and the menus standing ------------------
do
    assert(Jobs.tiers(p0 or T.playerNew(), {}, "nothing")[1] == nil, "no goal job for a skill: no tiers, no error")
    assert(#Jobs.tierEntries({}) == 0)
    passed("a missing tier goal job is skipped, not thrown over")
end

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

-- One stub that declares how it runs, and one that does not ----------------------
local gained = 20
local stubColor = {r=0.2, g=0.4, b=0.6, a=1}
assert(Registry.define({id="norun", kind="training", title="Declared only", skills={"Idling"}}))
assert(Registry.define({id="stub", kind="training", title="Stub practice", skills={"Stubbing"}, color=stubColor, icon="Stub",
    iconStock="Item_Stub", phases={["stub-step"]="Practicing the stub", ["stub-wait"]="Waiting on the stub"},
    run=function() end,
    progress=function() return {level=2, current=gained, required=100, fraction=gained / 100, total=200 + gained, capped=false} end}))

-- Admission: only an entry that declares how it runs can start ----------------------
do
    local ok, reason = C.check(p, "norun")
    assert(ok == false and reason == "This activity cannot be started yet.", tostring(reason))
    assert(C.start(p, "norun", false) == false and not C.status(p).active, "refused, nothing runs as Train Both")
    local _, unknown = C.check(p, "nothing")
    assert(Registry.define({id="idler", kind="training", title="Idler", idle=true}))
    local _, idle = C.check(p, "idler")
    assert(unknown == "Unknown training mode." and idle == "This activity cannot be started yet.", "an idle step is not a mode")
    -- A run of its own is not enough: the Controller must dispatch it, and it does not yet.
    local ran = 0
    assert(Registry.define({id="counted", kind="training", title="Counted", skills={"Counting"}, run=function() ran = ran + 1 end}))
    local counted, why = C.check(p, "counted")
    assert(counted == false and why == "This activity cannot be started yet.", tostring(why))
    assert(C.start(p, "counted", false) == false and not C.status(p).active)
    assert(C.check(p, "stub") == false and C.check(p, "yoga") ~= nil)
    for _ = 1, 6 do T.tick(p, false) end
    assert(ran == 0 and not ISTimedActionQueue.getTimedActionQueue(p).queue[1], "nothing runs, nothing is queued for a refused entry")
    assert(job(Jobs.list(p, C.status(p)), "counted").disabled, "the Start list shows it unavailable")
    assert(Registry.define({id="sneaky", kind="training", title="Sneaky", dispatch="controller", run=function() end}) == false
        and Registry.rejected[#Registry.rejected].problem == "dispatch is reserved to the built-in entries",
        "a later declaration cannot claim the Controller dispatches it")
    passed("an entry without run, or with a run nothing dispatches, is refused by admission, start and the Start list")
end

-- The Start list and the world menu ---------------------------------------------
do
    local seen = {}
    for _, row in ipairs(Registry.startable(p)) do seen[#seen + 1] = row.entry.id end
    assert(table.concat(seen, ",") == "yoga,meditation,both,recovery,cooking,reloading,fitness,strength,sprinting,bodymind,tailoring,carving,knapping,masonry,carpentry,maintenance,electrical,butchering,metalworking,smithing,glassmaking,pottery,mechanics,firstaid,inventing,mend,rip,open,repack,sterilise,fill-magazines,read-magazines,generator,haul,nets,traps,crops,animals,wash,media,mining,norun,stub,counted", "declaration order: " .. table.concat(seen, ","))
    local list = Jobs.list(p, C.status(p))
    local order = {}
    for _, row in ipairs(list) do order[#order + 1] = row.id end
    local position = {}
    for index, id in ipairs(order) do position[id] = index end
    -- The sixteen chores follow Autopilot, under their own heading.
    assert(position.both < position.norun and position.norun < position.stub and position.stub < position.recovery
        and position.recovery == #order - 16 and position.mend == #order - 15 and position.media == #order - 1 and position.mining == #order and position.traps == #order - 5 and position.generator == #order - 8 and position["read-magazines"] == #order - 9, table.concat(order, ","))
    local row = job(list, "stub")
    assert(row.title == "Stub practice" and row.mode == "stub" and same(row.color, 0.2, 0.4, 0.6, 1) and row.icon == "Stub"
        and row.sub == "Level 2, 20 of 100 XP" and row.fraction == 0.2,
        "the Start row takes its words, colour and icon from the entry")
    local blocked = job(list, "norun")
    assert(blocked.disabled and blocked.reason == "This activity cannot be started yet.", "listed, but unavailable, and says why")
    passed("the Start list offers them, between the practices and Autopilot, one of them unavailable")

    Options.set("generalContextMenu", true)
    local context = ISContextMenu.get()
    WorldMenu.fill(0, context, {}, false)
    local menu = context:getSubMenu(context.options[1].subOption)
    local names, option, other = {}, nil, nil
    for _, entry in ipairs(menu.options) do
        names[#names + 1] = entry.name
        if entry.name == "Stub practice" then option = entry end
        if entry.name == "Declared only" then other = entry end
    end
    assert(option and option.iconTexture and option.iconTexture.path:find("Stub.png", 1, true), table.concat(names, "|"))
    assert(other and other.notAvailable, "the menu shows the unavailable one as unavailable")
    assert(table.concat(names, "|"):find("Yoga and Meditation|Cooking|Reloading|Fitness|Strength|Sprinting|Body and mind|Tailoring|Carving|Knapping|Masonry|Carpentry|Maintenance|Electrical|Butchering|Metalworking|Smithing|Glassmaking|Pottery|Mechanics|First Aid|Declared only|Stub practice|Counted|Autopilot|Chores", 1, true), table.concat(names, "|"))
    passed("the right-click menu offers them with their icons")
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
    local gate = {}
    Decisions.transition(gate, "resting", "yoga-gate", "Lifestyle says <b>rest</b>")
    assert(Decisions.snapshot(gate)[1].reason == "Lifestyle says rest" and Decisions.snapshot(gate)[1].label == "Lifestyle is blocking Yoga",
        "a Lifestyle gate keeps the native words")
    local plain = {}
    Decisions.transition(plain, "resting", "sleeping", "ignored text")
    assert(Decisions.snapshot(plain)[1].reason == nil, "any other code drops native text")
    passed("the Log tab words a declared phase and keeps native text only for a declared gate")
end

-- The Now tab, the strip and the card, while a plan that trains it runs ---------------
local window
do
    -- A declaration with methods is run by the plan (Autopilot with chosen activities): it starts and
    -- stops, and nothing it can do here is ready, which is all these surfaces need.
    Perks.Stubbing = {}
    assert(Registry.define({id="stubplan", kind="training", title="Stub practice", skills={"Stubbing"}, color=stubColor, icon="Stub",
        iconStock="Item_Stub", listed=false, methods={{id="noop", choose=function() return nil, "nothing to practise" end}}}))
    assert(C.start(p, "stubplan", false), "the Controller starts a planned activity")
    local status = C.status(p)
    assert(status.mode == "recovery" and status.plan.ids[1] == "stubplan" and status.progress.stub.level == 2
        and status.progress.stub.current == 20, "the snapshot reads the entry's progress")
    window = Window.open(p)
    window:invalidate()
    local title = rows(window, "title")[1]
    assert(title.text == "Stub practice" and same(title.color, 0.2, 0.4, 0.6, 1) and title.icon.path:find("Stub.png", 1, true), "the Now title")
    local bars = rows(window, "bar")
    assert(#bars == 1 and bars[1].label == "Stubbing 2" and same(bars[1].color, 0.2, 0.4, 0.6, 1), "one skill bar, in the entry's colour")
    assert(not bars[1].gain, "nothing gained yet")
    gained = 45
    window:invalidate()
    bars = rows(window, "bar")
    assert(bars[1].gain == "+25 XP", tostring(bars[1].gain))
    window:toggleMini()
    C.stop(p, "That is enough.", "player")
    local card = p.cards[1]
    assert(#p.cards == 1 and card.title == "Stub practice session stopped" and card.detail:find("+25 Stub practice XP", 1, true), card and card.detail)
    passed("the Now bar and title and the completion card follow the entry")
end

-- The strip, for every mode ------------------------------------------------------
do
    local progress = {meditation={level=1, current=3, required=10, fraction=0.3, capped=false},
        yoga={level=1, current=6, required=10, fraction=0.6, capped=false}}
    -- mode, cycle, the bar it fills (old code: yoga and yogaTo yoga; both its cycle's, else meditation; the rest meditation),
    -- and the colour. First aid and Autopilot have no skill to show; First aid once showed Meditation's bar by accident.
    local cases = {
        {"meditation", nil, "meditation", oldColors.meditation}, {"meditateTo", nil, "meditation", oldColors.meditateTo},
        {"yoga", nil, "yoga", oldColors.yoga}, {"yogaTo", nil, "yoga", oldColors.yogaTo},
        {"both", {nextKind="yoga"}, "yoga", oldColors.both}, {"both", {due="meditation"}, "meditation", oldColors.both},
        {"both", {nextKind="meditation", due="yoga"}, "meditation", oldColors.both}, {"both", nil, "meditation", oldColors.both},
        {"recovery", nil, nil, oldColors.recovery}, {"treat", nil, nil, oldColors.treat},
    }
    for _, case in ipairs(cases) do
        window.status = {active=true, mode=case[1], cycle=case[2], progress=progress}
        local drawn = {}
        function window.window.strip:drawRect(x, y, w, h, a, r, g, b) drawn[#drawn + 1] = {x=x, y=y, w=w, h=h, r=r, g=g, b=b} end
        window.window.strip:prerender()
        local colour, expected = case[4], case[3]
        assert(drawn[1].w == 3 and drawn[1].h == window.window.strip.height and same(drawn[1], colour[1], colour[2], colour[3]), case[1] .. " stripe")
        local fill
        for _, rect in ipairs(drawn) do if rect.y == window.window.strip.height - 3 and rect.h == 3 then fill = rect end end
        if expected then
            assert(fill and fill.w == (window.window.strip.width - 3) * progress[expected].fraction and same(fill, colour[1], colour[2], colour[3]),
                case[1] .. " fills " .. expected)
        else
            assert(fill == nil, case[1] .. " has no skill bar")
        end
    end
    window.status = nil
    passed("the strip colours and fills every mode as before; First aid shows no skill bar")
end

-- The Moodles card and the Guide tab ------------------------------------------------
do
    local Card = require "SecondNature/Autopilot/Cards/Moodles"
    local list = {}
    Card.rows(window, {{label="Mindfulness", timer={held=true, left=60, next=1}}}, list)
    assert(same(list[1].color, 0.45, 0.76, 0.68) and same(list[1].rightSpans[1][2], 0.45, 0.76, 0.68), "the held bar is Meditation's colour")
    local drawn = {}
    window:toggleMini() -- the body again, not the strip
    window.body:setRows(list)
    function window.body:drawRect(x, y, w, h, a, r, g, b) drawn[#drawn + 1] = {r=r, g=g, b=b} end
    window.body:prerender()
    local painted = false
    for _, rect in ipairs(drawn) do if same(rect, 0.45, 0.76, 0.68) then painted = true end end
    assert(painted, "the card draws with a held tier")

    local Wellness = require "SecondNature/Autopilot/WellnessInfo"
    local guide = Wellness.guide
    local titles = {"Meditation", "Mindfulness", "Yoga", "Zen", "Lessons"}
    local sections = {}
    for _, title in ipairs(titles) do sections[#sections + 1] = {title=title, subtitle="About " .. title, lines={"Note: " .. title}} end
    Wellness.guide = function() return sections end
    local accents = {Meditation=oldColors.meditation, Mindfulness=oldColors.meditation, Yoga=oldColors.yoga, Zen=oldColors.yoga, Lessons=oldColors.recovery}
    local faint = {0.50, 0.51, 0.51}
    for _, chosen in ipairs(titles) do
        local view = {player=p, status={}, topic=chosen, invalidate=function() end}
        local out = Views.guide(view)
        local expected, buttons, subtitle = accents[chosen], {}, nil
        for _, row in ipairs(out) do
            if row.kind == "buttons" then for _, button in ipairs(row.buttons) do buttons[button.text] = button end end
            if row.kind == "text" and row.text == "About " .. chosen then subtitle = row end
        end
        assert(same(subtitle.color, expected[1], expected[2], expected[3]), chosen .. " heading")
        for _, title in ipairs(titles) do
            local want = title == chosen and expected or faint
            assert(same(buttons[title].color, want[1], want[2], want[3]), chosen .. " selected, button " .. title)
        end
    end
    Wellness.guide = guide
    passed("the Moodles card draws a held tier and the Guide takes its accents from the entries")
end

-- The Kitchen tab's cooking bar reads the entry's reader -----------------------------
do
    local entry = Registry.get("cooking")
    local reads = 0
    local kept = entry.progress
    entry.progress = function() reads = reads + 1; return {level=4, current=5, required=50, fraction=0.1, capped=false} end
    local view = {player=p, status={}, kitchen=nil}
    local out = Views.kitchen(view)
    entry.progress = kept
    local bar = out[1]
    assert(reads >= 1 and bar.kind == "bar" and bar.label:find("4", 1, true) and same(bar.color, 0.95, 0.72, 0.36), "same reader as the Now bar")
    passed("the Kitchen tab's cooking bar uses the cooking entry's reader")
end

-- The Log tab's own codes are reserved even when its module has not loaded yet -----------
do
    local registry, history = package.loaded["SecondNature/Autopilot/Registry"], package.loaded["SecondNature/Autopilot/DecisionHistory"]
    package.loaded["SecondNature/Autopilot/Registry"], package.loaded["SecondNature/Autopilot/DecisionHistory"] = nil, nil
    log:setLevel(1) -- logging Off
    local fresh = require "SecondNature/Autopilot/Registry"
    assert(package.loaded["SecondNature/Autopilot/DecisionHistory"] == nil, "the Log tab's module is not loaded yet")
    local refused = fresh.define({id="late", kind="job", title="Late", phases={sleeping="Napping"}})
    local problem = fresh.rejected[#fresh.rejected].problem
    local worked = fresh.define({id="later", kind="job", title="Later", phases={["later-step"]="Later"}})
    log:setLevel(3)
    package.loaded["SecondNature/Autopilot/Registry"], package.loaded["SecondNature/Autopilot/DecisionHistory"] = registry, history
    assert(refused == false and problem == "phase code sleeping is already worded" and worked, tostring(problem))
    passed("define knows the Log tab's codes without the Log tab loaded first, with logging Off")
end

-- A gate's code has one source: the entry ---------------------------------------------
do
    assert(Registry.keepsNativeReason(nil) == false and Registry.keepsNativeReason("unheard-of") == false and Registry.keepsNativeReason(7) == false)
    local state = {}
    Decisions.transition(state, "resting", nil, "private reason")
    assert(Decisions.snapshot(state)[1].reason == nil, "no cause: native text is dropped")
    local yoga = Registry.get("yoga")
    local was = yoga.gatePhase
    yoga.gatePhase, yoga.phases["yoga-held"] = "yoga-held", "Held for Yoga"
    local q = T.playerNew()
    q.yogaBlocked = getText("ContextMenu_Embarrassed")
    assert(C.start(q, "yoga", false))
    T.tick(q, false); T.tick(q, false)
    local code = C.status(q).decisionCode
    C.stop(q)
    yoga.gatePhase, yoga.phases["yoga-held"] = was, nil
    assert(code == "yoga-held", "the Controller records the code the entry declares: " .. tostring(code))
    passed("a nil cause keeps no native text, and the Controller emits the entry's gate code")
end

-- Defaults, parents and the plan's fields -----------------------------------------------
do
    assert(Registry.define({id="plain", kind="chore", title="Plain chore"}))
    local entry = Registry.get("plain")
    assert(entry.icon == Look.defaultIcon and entry.listed == true and entry.run == nil and #Registry.skillsOf("plain") == 0)
    assert(Registry.define({id="named", kind="training", skills={"Stubbing"}, run=function() end}))
    assert(Registry.title("named") == "Stubbing" and Registry.icon("named") == "Stubbing", "title and icon come from the first skill")
    assert(Registry.define({id="planned", kind="training", title="Planned", skills={"Planning"}, exposure="still", unattended=true,
        restful=true, idleAtMax=false, minTurnMs=300000, wants=function() end, ready=function() end, capture=function() end,
        restore=function() end, menu=function() end, run=function() end, methods={{id="fill", label="Fill"}}, settings={}}),
        "the plan's own fields are accepted")
    assert(Registry.define({id="parent", kind="training", title="Parent", skills={"Parenting"}, needs="lifestyle",
        color={r=1, g=0, b=0, a=1}, icon="Par", run=function() end}))
    assert(Registry.define({id="child", kind="training", parent="parent", listed=false, run=function() end}))
    local child = Registry.get("child")
    assert(child.title == "Parent" and child.skills[1] == "Parenting" and child.needs == "lifestyle" and child.color.r == 1 and child.icon == "Par",
        "a variant takes its parent's name, skill, colour and icon")
    assert(Registry.define({id="titled", kind="training", parent="parent", title="Own", listed=false}) and Registry.title("titled") == "Own")
    passed("defaults, parents and the plan's fields behave")
end
-- Hardening left from the first release's review ----------------------------------------------------
do
    -- A table that contains itself is refused, not walked until the stack overflows.
    local loop = {}
    loop.again = loop
    local ok, accepted = pcall(Registry.define, {id="loopy", kind="job", title="Loopy", settings=loop})
    assert(ok and accepted == false and Registry.rejected[#Registry.rejected].problem:find("contains itself", 1, true)
        and Registry.get("loopy") == nil, "a self-referencing declaration is refused")
    local shared = {1}
    assert(Registry.define({id="diamond", kind="job", title="Diamond", listed=false, settings={a=shared, b=shared}}), "a table shared by two fields is not a loop")
    -- What a stored entry says about dispatch decides nothing.
    assert(Registry.define({id="forged", kind="training", title="Forged", skills={"Forging"}, listed=false, run=function() end}))
    Registry.get("forged").dispatch = "controller"
    assert(not Registry.isMode("forged"), "editing a stored entry cannot make it a mode the Controller dispatches")
    assert(Registry.isMode("recovery") and Registry.isMode("yoga"), "the built-in ones still are")
    passed("define refuses a loop, and a stored entry cannot be edited into a dispatched mode")
end

do
    -- The registry loaded again on its own: the Log tab's codes are still reserved, for the built-in
    -- declarations too, and what reads the registry follows the new one.
    local keep = {}
    for _, name in ipairs({"SecondNature/Autopilot/Registry", "SecondNature/Autopilot/Activities/Yoga"}) do keep[name] = package.loaded[name] end
    package.loaded["SecondNature/Autopilot/Registry"] = nil
    package.loaded["SecondNature/Autopilot/Activities/Yoga"] = nil
    package.preload["SecondNature/Autopilot/Activities/Yoga"] = function()
        return {id="yoga", kind="training", title="Yoga", skills={"Yoga"}, phases={sleeping="Napping"}}
    end
    local printed = print
    print = function() end
    local fresh = require "SecondNature/Autopilot/Registry"
    print = printed
    package.preload["SecondNature/Autopilot/Activities/Yoga"] = nil
    local problem
    for _, refusal in ipairs(fresh.rejected) do if refusal.id == "yoga" then problem = refusal.problem end end
    assert(fresh.get("yoga") == nil and problem == "phase code sleeping is already worded", "a built-in declaration is held to the Log tab's codes: " .. tostring(problem))
    assert(fresh.get("recovery") and fresh.isMode("recovery"), "the rest still load")
    assert(fresh.color("yoga") == nil, "the refused declaration has no colour")
    package.loaded["SecondNature/Autopilot/Registry"] = keep["SecondNature/Autopilot/Registry"]
    package.loaded["SecondNature/Autopilot/Activities/Yoga"] = keep["SecondNature/Autopilot/Activities/Yoga"]
    passed("a Registry-only reload keeps the reserved codes for built-ins")
end
do
    -- What the plan runs is decided when the entry is defined: methods added to the stored table afterwards run nothing.
    assert(Registry.define({id="hollow", kind="training", title="Hollow", skills={"Hollowing"}, listed=false}))
    Registry.get("hollow").methods = {{id="x", choose=function() end}}
    assert(not Registry.isPlanned("hollow") and select(1, C.check(p, "hollow")) == false, "an entry given methods after the fact is not a plan")
    passed("the plan's entries cannot be made by editing a stored table")
end
print("REGISTRY PASS")
