-- Second Nature in the game's Health tab: one button after Fitness, one
-- weight line beside the game's hint, however often the methods are wrapped.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
package.loaded["PZAPI/ModOptions"] = true
for _, name in ipairs({"ISFluidContainer", "ISFluidUtil", "ISFluidTransferAction"}) do package.loaded["Fluids/" .. name] = true end -- Autopilot/Fluids needs the game's fluid classes
for _, name in ipairs({"ISApplyBandage", "ISRemoveGlass", "ISRemoveBullet", "ISDisinfect", "ISStitch", "ISSplint",
        "ISCleanBurn", "ISComfreyCataplasm", "ISGarlicCataplasm", "ISPlantainCataplasm"}) do
    package.loaded["TimedActions/" .. name] = true
end
local function near(a, b, tolerance) return math.abs(a - b) <= (tolerance or 1e-6) end

local now, minutesPerDay, timeOfDay = 1000, 90, 9.5
function getTimestampMs() return now end
function getGameTime()
    return {getMinutesPerDay = function() return minutesPerDay end, getTimeOfDay = function() return timeOfDay end,
        getWorldAgeHours = function() return 100 end}
end
function instanceof(value, kind) return type(value) == "table" and value.kind == kind end
CharacterTrait = {WEIGHT_GAIN = "slow", WEIGHT_LOSS = "fast", DISCIPLINED = "disciplined", NUTRITIONIST = "nutritionist",
    NUTRITIONIST2 = "nutritionist2", ILLITERATE = "illiterate"}
UIFont = {Small = 1, Medium = 2, Large = 3}
function getTextManager()
    return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, text) return #tostring(text) * 7 end}
end

local Nutrition = require "SecondNature/Autopilot/Nutrition"
local Clock = require "SecondNature/Autopilot/Clock"

-- ------------------------------------------------------------ health panel
do
    package.loaded["ISUI/ISButton"], package.loaded["ISUI/ISToolTip"], package.loaded["ISUI/ISContextMenu"] = true, true, true
    local Theme = require "SecondNature/Core/UI/Theme"
    local function widget(x, y, w, h)
        local b = {x = x, y = y, width = w, height = h, visible = true, Type = "ISButton"}
        function b:initialise() end
        function b:instantiate() end
        function b:setVisible(v) self.visible = v end
        function b:setEnable(v) self.enable = v end
        function b:getIsVisible() return self.visible end
        function b:setX(v) self.x = v end
        function b:setY(v) self.y = v end
        function b:getX() return self.x end
        function b:getY() return self.y end
        function b:getHeight() return self.height end
        function b:getRight() return self.x + self.width end
        return b
    end
    ISButton = {new = function(_, x, y, w, h, title, target, onclick)
        local b = widget(x, y, w, h); b.title, b.target, b.onclick = title, target, onclick; return b
    end}
    ISToolTip = {new = function() return {initialise = function() end, setVisible = function() end} end}
    -- The game's English text for the keys this reads (Translate/EN/UI.json).
    function getText(key)
        if key == "UI_trait_underweight" then return "Low Weight" end
        if key == "UI_trait_underweightdesc" then return "Low strength, low endurance and prone to injury." end
        return "Right click to show Treatment menu"
    end
    function getCore() return {getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end} end
    local lines = 0
    ISHealthPanel = {}
    function ISHealthPanel.createChildren(self)
        self.fitness = widget(140, 8, 100, 22)
        self.children = {self.fitness}
    end
    function ISHealthPanel.render(self) self.rendered = (self.rendered or 0) + 1 end
    function ISHealthPanel.update(self) self.width = 380 end
    function ISHealthPanel.doBodyPartContextMenu() end
    -- The figure inside the tab: a child that takes right-clicks itself and does nothing with them.
    ISNewHealthPanel = {}
    function ISNewHealthPanel.onRightMouseUp() end
    -- The treatment side is Treat's (and the Controller's); the panel only asks it.
    -- Here it is a double: a plan of two steps for each wound, and every request kept.
    local requests, allowedNow, why = {}, true, "Waits: zombies are close."
    package.loaded["SecondNature/Autopilot/Treat"] = {
        allowed = function() return allowedNow, why end,
        plan = function() return {count = 2, steps = {}, missing = {}, items = {}} end,
        cost = function() return "2 steps, uses Bandage" end,
        request = function(player, part, choice) requests[#requests + 1] = {player = player, part = part, choice = choice} end,
    }
    local wounds = {}
    require("SecondNature/Autopilot/Wounds").read = function() return wounds end
    local Panel = require "SecondNature/Autopilot/HealthPanel"
    Panel.install()
    -- Another mod wraps render after us; ours is wrapped again at game start.
    local theirs = ISHealthPanel.render
    ISHealthPanel.render = function(self) theirs(self); self.theirs = (self.theirs or 0) + 1 end
    Panel.install()
    local nutritionBody = {getWeight = function() return 72 end, getCalories = function() return -400 end, getCarbohydrates = function() return 0 end,
        getLipids = function() return 0 end, getProteins = function() return 0 end, isIncWeight = function() return false end,
        isIncWeightLot = function() return false end, isDecWeight = function() return true end, canAddFitnessXp = function() return true end}
    local panel = {width = 380, height = 420, character = {isLocalPlayer = function() return true end, getNutrition = function() return nutritionBody end,
        hasTrait = function() return false end, isAsleep = function() return false end, isPlayerMoving = function() return false end,
        getBodyDamage = function() return {getThermoregulator = function() return {getEnergyMultiplier = function() return 1 end} end} end}}
    function panel:addChild(child) self.children[#self.children + 1] = child end
    function panel:getChildren() return self.children end
    -- The line is drawn a word at a time, each in its colour: put it back together.
    function panel:drawText(text)
        if not self.drawn then self.drawn = {}; lines = lines + 1 end
        self.drawn[#self.drawn + 1] = text
        self.line = (table.concat(self.drawn, " "):gsub(" ,", ","))
    end
    local render = ISHealthPanel.render
    local function draw() panel.drawn = nil; render(panel) end
    function panel:setWidthAndParentWidth(w) self.width = w end
    ISHealthPanel.createChildren(panel)
    draw()
    assert(panel.rendered == 1 and panel.theirs == 1 and lines == 1, "the game's render once, the other mod's once, ours once")
    assert(panel.secondNature and panel.secondNature.x == 246, "right after Fitness, whatever other buttons do")
    -- 72 kg is underweight (65 to 75); -400 kcal is below the loss line (72 - 70) x 30 = 60 -> 0.
    -- 110 px beside the game's hint: whole phrases only.
    assert(panel.line == "72.0 kg", panel.line)
    panel.width = 600; lines = 0; draw()
    -- Losing at -400 kcal: 8.5e-6 x (400 / 2500) x 86400 = 0.1175 kg a day.
    -- The band named as the game names the trait.
    assert(panel.line == "72.0 kg, low weight, -0.12 kg/day", panel.line)
    ISHealthPanel.update(panel)
    assert(panel.width >= panel.secondNature:getRight() + 8, "the tab widens to show it")
    -- Treat all: no button while nothing is treatable.
    assert(panel.treatAll and panel.treatAll.title == "Treat all" and not panel.treatAll.visible, "no wound, no button")
    -- Two wounds with something to do (a third without danger, which the Wounds card skips too):
    -- the button after ours, enabled, its tooltip the Wounds card's Treat all words.
    wounds = {{name = "Left Hand", part = "hand", danger = 5}, {name = "Head", part = "head", danger = 2}, {name = "Foot", part = "foot", danger = 0}}
    now = now + 1100; draw()
    assert(panel.treatAll.visible and panel.treatAll.enable == true and panel.treatAll.x == panel.secondNature:getRight() + 6)
    assert(panel.treatAll.y == panel.secondNature:getY(), "on the same row")
    assert(panel.treatAll.tooltip == "Every wound in turn, most dangerous first: <LINE> Left Hand: 2 steps, uses Bandage <LINE> Head: 2 steps, uses Bandage", panel.treatAll.tooltip)
    -- A click asks Treat for every wound (a nil part), as the Wounds card's Treat all does.
    panel.treatAll.onclick(panel.treatAll.target)
    assert(#requests == 1 and requests[1].player == panel.character and requests[1].part == nil and requests[1].choice == nil)
    -- The tab widens for it.
    panel.width = 300; ISHealthPanel.update(panel)
    assert(panel.width >= panel.treatAll:getRight() + 8, "the tab widens to show it")
    -- Not allowed: shown, disabled, and the reason leads the tooltip.
    allowedNow = false; now = now + 1100; draw()
    assert(panel.treatAll.visible and panel.treatAll.enable == false and panel.treatAll.tooltip:find("^Waits: zombies are close%. <LINE> Every wound"), panel.treatAll.tooltip)
    allowedNow = true; now = now + 1100; draw()
    -- Healed: gone again.
    wounds = {}; now = now + 1100; draw()
    assert(not panel.treatAll.visible, "nothing to treat, no button")
    wounds = {{name = "Head", part = "head", danger = 2}}; now = now + 1100; draw()
    assert(panel.treatAll.visible)
    panel.otherPlayer = {}; lines = 0
    draw()
    assert(not panel.secondNature.visible and not panel.treatAll.visible and lines == 0, "nothing of ours on someone else's panel")
    wounds = {}
    -- The right-click: the game's menu first, then Second Nature's shared care
    -- entries; a menu the game left empty is shown once ours is in it; nothing
    -- of ours on someone else's panel.
    local CareMenu = require "SecondNature/Autopilot/CareMenu"
    local filled, visible = 0, false
    local context = {isEmpty = function() return filled == 0 end, getIsVisible = function() return visible end,
        setVisible = function(_, v) visible = v end}
    function getPlayerContextMenu() return context end
    panel.character.getPlayerNum = function() return 0 end
    local fill = CareMenu.fill
    CareMenu.fill = function(menu, player, part) filled = filled + 1; assert(menu == context and player == panel.character and part == "arm") end
    panel.otherPlayer = nil
    ISHealthPanel.doBodyPartContextMenu(panel, "arm", 10, 10)
    assert(filled == 1 and visible, "our entries, and the menu shown")
    panel.otherPlayer = {}
    ISHealthPanel.doBodyPartContextMenu(panel, "arm", 10, 10)
    assert(filled == 1, "not on someone else's panel")
    CareMenu.fill = fill
    -- A right-click on the tab's empty space: Treat all, when there is something to treat.
    local menus = {}
    local function newMenu()
        local m = {options = {}, shown = false}
        function m:addOption(name, target, fn) local o = {name = name, fn = fn}; self.options[#self.options + 1] = o; return o end
        function m:getIsVisible() return self.shown end
        menus[#menus + 1] = m
        return m
    end
    ISContextMenu = {get = newMenu}
    getMouseX, getMouseY = function() return 50 end, function() return 60 end
    local function blank() ISHealthPanel.onRightMouseUp(panel, 5, 5) end
    wounds = {{name = "Left Hand", part = "hand", danger = 5}, {name = "Head", part = "head", danger = 2}}
    visible = false
    panel.otherPlayer = nil
    blank()
    assert(#menus == 1 and #menus[1].options == 1 and menus[1].options[1].name == Theme.brand .. ": treat all 2 wounds", "Treat all offered")
    assert(not menus[1].options[1].notAvailable)
    menus[1].options[1].fn()
    assert(#requests == 2 and requests[2].player == panel.character and requests[2].part == nil and requests[2].choice == nil, "the same request as the button")
    -- On the figure's empty space too: the figure hands the click to the tab (wrapped twice, still once).
    Panel.install()
    ISNewHealthPanel.onRightMouseUp({parent = panel}, 5, 5)
    assert(#menus == 2 and #menus[2].options == 1 and menus[2].options[1].name == Theme.brand .. ": treat all 2 wounds", "from the figure")
    ISNewHealthPanel.onRightMouseUp({parent = {}}, 5, 5)
    assert(#menus == 2, "a figure in some other window: nothing")
    -- Not allowed: greyed out, with the reason in its tooltip.
    allowedNow = false
    blank()
    assert(menus[3].options[1].notAvailable and menus[3].options[1].toolTip.description:find("^Waits: zombies are close%."))
    allowedNow = true
    -- Nothing to treat, someone else's panel, a menu already up, or paused: no menu.
    local before = #menus
    wounds = {}; blank()
    wounds = {{name = "Head", part = "head", danger = 2}}
    panel.otherPlayer = {}; blank(); panel.otherPlayer = nil
    context.getIsVisible = function() return true end; blank(); context.getIsVisible = function() return visible end
    UIManager = {getSpeedControls = function() return {getCurrentGameSpeed = function() return 0 end} end}
    blank(); UIManager = nil
    assert(#menus == before, "no menu in those cases")
    -- The part's own menu gains it too, for a lone wound (CareMenu.fill adds it only from two).
    wounds = {{name = "Head", part = "head", danger = 2}}
    context.options = {}
    context.addOption = function(self, name, target, fn) local o = {name = name, fn = fn}; self.options[#self.options + 1] = o; return o end
    filled = 0; CareMenu.fill = function() end
    ISHealthPanel.doBodyPartContextMenu(panel, "arm", 10, 10)
    assert(#context.options == 1 and context.options[1].name == Theme.brand .. ": treat all 1 wound", "on a part's menu")
    CareMenu.fill = fill
end
print("PASS the Health tab: one button after Fitness, a Treat all button, one weight line, however often it is wrapped")
print("PASS the Health tab's right-click adds the shared care entries and shows the menu")
print("Health panel PASS")
