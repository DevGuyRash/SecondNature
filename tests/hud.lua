-- The HUD's Vitals and Body panels: the metric registry built from the game's own stat list,
-- warning lines from the moodles' tier lines, what counts as a problem, the
-- panel's rows, its settings saved and read back, and the panel made and
-- removed with the survivor; the body figure's showing, hit test, badges,
-- clicks and docking. Expected values are worked out by hand from the game's
-- tier lines (Build 42 MoodleStat), the stats' ranges and BodyRegions' boxes.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
package.loaded["ISUI/ISPanel"], package.loaded["ISUI/ISToolTip"] = true, true
-- The figure's wound and treatment rules have their own tests; stand-ins here.
package.loaded["AutoMindful/Wounds"] = {read = function() return {} end}
package.loaded["AutoMindful/FirstAid"] = {partName = function(part) return part.name end, danger = function() return 0 end}
package.loaded["AutoMindful/Treat"] = {plan = function() return {count = 0, steps = {}, missing = {}, items = {}} end,
    cost = function() return nil end, tip = function() return "" end}

-- ---------------------------------------------------------------- doubles
local now = 1000
function getTimestampMs() return now end
UIFont = {Small = 1, Medium = 2}
function getTextManager() return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, t) return #tostring(t) * 7 end} end
function getCore() return {getOptionDisplayAsCelsius = function() return true end, isDoingTextEntry = function() return false end} end
function getTexture() return nil end
function getMouseX() return 0 end
function getMouseY() return 0 end
local files = {}
function getFileReader(name)
    local text = files[name]
    if not text then return nil end
    local lines, i = {}, 0
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    return {readLine = function() i = i + 1; return lines[i] end, close = function() end}
end
function getFileWriter(name)
    local parts = {}
    return {write = function(_, t) parts[#parts + 1] = t end, close = function() files[name] = table.concat(parts) end}
end
local drawn, recording, drawnAt = {}, true, {}
ISPanel = {}
ISPanel.__index = ISPanel
function ISPanel:derive(name) local cls = setmetatable({Type = name}, {__index = self}); cls.__index = cls; return cls end
function ISPanel.new(cls, x, y, w, h) return setmetatable({x = x, y = y, width = w, height = h, visible = true}, cls) end
function ISPanel:initialise() end
function ISPanel:update() end
-- Dragging as the game's ISPanel does: pressed with moveWithMouse, it follows the mouse until released.
function ISPanel:onMouseDown() if self.moveWithMouse then self.moving = true end return true end
function ISPanel:onMouseMove(dx, dy) if self.moving then self.x, self.y = self.x + dx, self.y + dy end end
function ISPanel:onMouseMoveOutside(dx, dy) if self.moving then self.x, self.y = self.x + dx, self.y + dy end end
function ISPanel:onMouseUp() self.moving = false end
function ISPanel:onMouseUpOutside() self.moving = false end
function ISPanel:addToUIManager() self.added = true end
function ISPanel:removeFromUIManager() self.added = false end
function ISPanel:setVisible(v) self.visible = v end
function ISPanel:getIsVisible() return self.visible end
function ISPanel:getMouseX() return self.mouseX or 0 end
function ISPanel:drawTextureScaled() end
function ISPanel:drawTextCentre(text, x, y) if recording then drawn[#drawn + 1] = text; drawnAt[#drawnAt + 1] = {text, x, y} end end
function ISPanel:setWidth(w) self.width = w end
function ISPanel:setHeight(h) self.height = h end
function ISPanel:getX() return self.x end
function ISPanel:getY() return self.y end
function ISPanel:setX(x) self.x = x end
function ISPanel:setY(y) self.y = y end
function ISPanel:isMouseOver() return self.mouseOver == true end
function ISPanel:getMouseY() return self.mouseY or 0 end
function ISPanel:drawRect() end
function ISPanel:drawTextureScaledAspect() end
function ISPanel:drawText(text) if recording then drawn[#drawn + 1] = text end end
function ISPanel:drawTextRight(text, x, y) if recording then drawn[#drawn + 1] = text; drawnAt[#drawnAt + 1] = {text, x, y} end end
ISToolTip = {new = function() return {initialise = function() end, addToUIManager = function() end, setOwner = function() end,
    setAlwaysOnTop = function() end, setVisible = function() end, setDesiredPosition = function() end} end}
local menus = {}
local function newMenu()
    local m = {options = {}}
    function m:addOption(name, target, fn) local o = {name = name, fn = fn}; self.options[#self.options + 1] = o; return o end
    function m:setOptionChecked(o) o.checked = true end
    function m:addSubMenu(o, sub) o.sub = sub end
    function m:getIsVisible() return self.shown == true end
    menus[#menus + 1] = m
    return m
end
ISContextMenu = {get = function() return newMenu() end, getNew = function() return newMenu() end}
Events = {}
for _, name in ipairs({"OnCreatePlayer", "OnPlayerDeath", "OnGameStart", "OnKeyPressed", "EveryOneMinute"}) do
    Events[name] = {list = {}, Add = function(fn) end, Remove = function() end}
end

-- The game's stats: a Java map of CharacterStat, each with an id and a range.
local function characterStat(id, min, max) return {id = id, getId = function(s) return s.id end,
    getMinimumValue = function() return min end, getMaximumValue = function() return max end} end
-- As in the game: the ids are CamelCase, the Lua fields UPPER_CASE, and the
-- registry's values() is not callable from Lua, only copied into an ArrayList.
local registered = {characterStat("Hunger", 0, 1), characterStat("Endurance", 0, 1), characterStat("Stress", 0, 1),
    characterStat("Morale", 0, 1), characterStat("Temperature", 20, 40), characterStat("ZombieInfection", 0, 100),
    characterStat("OthermodHomesick", 0, 100)}
CharacterStat = {REGISTRY = {values = function() return {opaque = registered} end},
    HUNGER = registered[1], ENDURANCE = registered[2], STRESS = registered[3], MORALE = registered[4], TEMPERATURE = registered[5],
    ZOMBIE_INFECTION = registered[6]}
ArrayList = {new = function(view)
    local items = view.opaque
    return {size = function() return #items end, get = function(_, i) return items[i + 1] end}
end}
MoodleType = {HUNGRY = "HUNGRY", ENDURANCE = "ENDURANCE", STRESS = "STRESS"}

local values = {Hunger = 0.3, Endurance = 0.9, Morale = 0.8, Temperature = 37.2, OthermodHomesick = 10}
local stress, health, carried, maxWeight, weight = 0.1, 100, 6, 12, 80
local dead = false
local player = {
    getPlayerNum = function() return 0 end, isLocalPlayer = function() return true end, isDead = function() return dead end,
    getStats = function() return {get = function(_, stat) return values[stat.id] end, getNicotineStress = function() return stress end} end,
    getBodyDamage = function() return {getHealth = function() return health end, getApparentInfectionLevel = function() return 0 end} end,
    getInventory = function() return {getCapacityWeight = function() return carried end} end,
    getMaxWeight = function() return maxWeight end,
    getNutrition = function() return {getWeight = function() return weight end} end,
    getMoodles = function() return {getMoodleLevel = function() return 0 end} end,
}
function getSpecificPlayer(n) return n == 0 and player or nil end

local Metrics = require "AutoMindful/Hud/Metrics"
local HudSettings = require "AutoMindful/Hud/HudSettings"
local Hud = require "AutoMindful/Hud/Hud"

local function byId(list) local out = {} for _, m in ipairs(list) do out[m.id] = m end return out end

do
    -- Every stat the game registers is a metric, another mod's too (in Other,
    -- named from its id); zombie infection is not, the survivor cannot know it.
    local all = byId(Metrics.all())
    assert(all.HUNGER and all.ENDURANCE and all.STRESS and all.MORALE and all.TEMPERATURE and all.health and all.carry and all.weight)
    assert(not all.ZOMBIE_INFECTION and not all.ZombieInfection, "nothing the survivor could not know")
    assert(all.OthermodHomesick.group == "Other" and all.OthermodHomesick.label == "Othermod homesick" and all.OthermodHomesick.good == nil)
    -- A stat a moodle shows takes the moodle's lines, and its first tier as the warning line:
    -- Hungry from 0.15, Endurance (falling) from 0.75.
    assert(all.HUNGER.moodle == "HUNGRY" and all.HUNGER.warn == 0.15 and all.HUNGER.good == "low")
    assert(all.ENDURANCE.falling and all.ENDURANCE.warn == 0.75 and all.ENDURANCE.good == "high")
    -- Stress reads through the moodle's own value (with the craving for a smoke).
    assert(Metrics.value(all.STRESS, player) == 0.1)
    -- Groups in order: Survival, Mental, Body, Nutrition, Other.
    local order, rank = {}, {Survival = 1, Mental = 2, Body = 3, Nutrition = 4, Other = 5}
    for _, m in ipairs(Metrics.all()) do order[#order + 1] = rank[m.group] end
    for i = 2, #order do assert(order[i] >= order[i - 1], "grouped") end
    print("hud: every game stat (another mod's too), moodle lines as warning lines, nothing the survivor cannot know")
end

do
    local all = byId(Metrics.all())
    -- Hunger 0.3 is past Hungry's second line (0.25): tier 2, a problem, amber.
    assert(Metrics.tier(all.HUNGER, 0.3) == 2 and Metrics.problem(all.HUNGER, 0.3) and Metrics.tone(all.HUNGER, 0.3) == "warn")
    -- 0.5 is past 0.45 (tier 3): red. 0.1 is below 0.15: fine, green.
    assert(Metrics.tone(all.HUNGER, 0.5) == "bad" and Metrics.tone(all.HUNGER, 0.1) == "good" and not Metrics.problem(all.HUNGER, 0.1))
    -- Endurance falls: 0.9 fine, 0.6 at or under 0.75 (tier 1), 0.2 under 0.25 (tier 3).
    assert(Metrics.tier(all.ENDURANCE, 0.9) == 0 and Metrics.tier(all.ENDURANCE, 0.6) == 1 and Metrics.tier(all.ENDURANCE, 0.2) == 3)
    -- Health: good high, a problem under 75.
    assert(not Metrics.problem(all.health, 80) and Metrics.problem(all.health, 70))
    -- Body temperature: a problem more than a degree from 37 either way.
    assert(not Metrics.problem(all.TEMPERATURE, 37.8) and Metrics.problem(all.TEMPERATURE, 38.2) and Metrics.problem(all.TEMPERATURE, 35.9))
    assert(all.TEMPERATURE.format(37.25) == "37.2 C" or all.TEMPERATURE.format(37.25) == "37.3 C")
    -- Carried: 6 of 12 is half, no problem; past what can be carried (the Heavy Load line, 1) it is.
    assert(not Metrics.problem(all.carry, 0.5) and Metrics.problem(all.carry, 1.1) and all.carry.format(0.5, player) == "6.0 / 12")
    -- A player's own warning line for Hunger: the third tier (0.45); then 0.3 is fine.
    assert(not Metrics.problem(all.HUNGER, 0.3, 0.45) and Metrics.tone(all.HUNGER, 0.3, 0.45) == "good")
    print("hud: problems and colours from the moodle tiers or the warning line")
end

do
    -- Settings: the schema's defaults, then the player's, saved and read back.
    assert(HudSettings.get(0, "vitals") == true and HudSettings.get(0, "onlyProblems") == false and HudSettings.get(0, "width") == 200)
    HudSettings.set(0, "width", 260)
    HudSettings.set(0, "show.MORALE", true)
    HudSettings.set(0, "warn.HUNGER", 0.45)
    HudSettings.forget()
    assert(HudSettings.get(0, "width") == 260 and HudSettings.store(0)["show.MORALE"] == true, files["AutoMindful/hud-0.txt"])
    local all = byId(Metrics.all())
    assert(HudSettings.warn(0, all.HUNGER) == 0.45 and HudSettings.shown(0, all.MORALE) and HudSettings.shown(0, all.HUNGER))
    assert(not HudSettings.shown(0, all.OthermodHomesick), "another mod's stat is offered, not shown by default")
    -- Warning-line choices: the moodle's tiers for Hunger, quarters for Morale.
    local choices = HudSettings.warnChoices(all.HUNGER)
    assert(#choices == 4 and choices[3][1] == 0.45 and choices[3][2] == "From moodle tier 3")
    assert(HudSettings.warnChoices(all.MORALE)[1][2] == "Below 25%")
    HudSettings.set(0, "warn.HUNGER", nil)
    HudSettings.set(0, "width", nil)
    print("hud: settings default, change, and come back after a reload")
end

do
    -- The panel is made with the survivor, follows the settings, and goes when they die.
    Hud.sync(player)
    local vitals = Hud.panels[0].vitals
    assert(vitals and vitals.added)
    vitals:update()
    local labels = {}
    for _, row in ipairs(vitals.rows) do labels[#labels + 1] = row.heading or row.metric.label end
    -- Defaults shown, in groups: Survival (health, hunger, endurance), Mental (stress, morale),
    -- Body (temperature), Nutrition (carried, weight).
    assert(table.concat(labels, ",") == "Survival,Health,Hunger,Endurance,Mental,Stress,Morale,Body,Body temperature,Nutrition,Carried,Body weight",
        table.concat(labels, ","))
    drawn = {}
    vitals:render()
    local text = table.concat(drawn, "|")
    assert(text:find("Hunger", 1, true) and text:find("30%", 1, true) and text:find("6.0 / 12", 1, true), text)
    -- Only problems: Hunger (tier 2) shows; the rest is fine and hides, unless pinned.
    Hud.set(player, "onlyProblems", true)
    vitals:update()
    labels = {}
    for _, row in ipairs(vitals.rows) do if row.metric then labels[#labels + 1] = row.metric.id end end
    assert(table.concat(labels, ",") == "HUNGER", table.concat(labels, ","))
    Hud.set(player, "pin.MORALE", true)
    vitals:update()
    labels = {}
    for _, row in ipairs(vitals.rows) do if row.metric then labels[#labels + 1] = row.metric.id end end
    assert(table.concat(labels, ",") == "HUNGER,MORALE", table.concat(labels, ","))
    -- Nothing wrong at all: the panel says so instead of showing an empty box.
    values.Hunger = 0.05
    Hud.set(player, "pin.MORALE", false)
    vitals:update()
    drawn = {}
    vitals:render()
    assert(#vitals.rows == 0 and drawn[1] == "All well")
    values.Hunger = 0.3
    Hud.set(player, "onlyProblems", false)
    -- The quick menu: only problems, lock, hide, and the HUD tab.
    menus = {}
    Hud.quickMenu(player, vitals)
    local names = {}
    for _, o in ipairs(menus[1].options) do names[#names + 1] = o.name end
    assert(table.concat(names, ",") == "Hide this panel,Only show problems,Lock in place,Separate the panels,Reset position,HUD settings...", table.concat(names, ","))
    menus[1].options[1].fn()
    assert(Hud.panels[0].vitals == nil and not vitals.added and HudSettings.get(0, "vitals") == false, "hidden from its own menu")
    Hud.set(player, "vitals", true)
    assert(Hud.panels[0].vitals and Hud.panels[0].vitals.added, "turned back on")
    -- The HUD key hides every panel and brings them back, each panel's own choice untouched.
    Hud.toggle(player)
    assert(Hud.panels[0].vitals == nil and Hud.panels[0].body == nil and HudSettings.get(0, "vitals") == true)
    Hud.toggle(player)
    assert(Hud.panels[0].vitals and Hud.panels[0].body, "the HUD key brings them back")
    -- Hidden with the key: choosing a panel's mode again (it was on) keeps
    -- everything hidden; turning on a panel that was off brings the HUD back.
    Hud.set(player, "body", "off")
    Hud.toggle(player)
    Hud.set(player, "vitals", true)
    assert(Hud.panels[0].vitals == nil and HudSettings.store(0).hidden == true, "still hidden")
    Hud.set(player, "body", "always")
    assert(Hud.panels[0].vitals and Hud.panels[0].body and HudSettings.store(0).hidden == nil)
    Hud.set(player, "body", nil)
    -- The survivor dies: the panel goes.
    dead = true
    Hud.sync(player)
    assert(Hud.panels[0].vitals == nil)
    dead = false
    HudSettings.set(0, "show.MORALE", nil)
    print("hud: the panel follows the settings, shows only problems, and goes with the survivor")
end
do
    local all = byId(Metrics.all())
    -- Endurance exactly on its first line (0.75) is in its first tier, as the
    -- game counts it, and so a problem too.
    assert(Metrics.tier(all.ENDURANCE, 0.75) == 1 and Metrics.problem(all.ENDURANCE, 0.75))
    -- Body weight takes its band's colour: 45 kg is in a red band, 80 in the healthy one.
    local Nutrition = require "AutoMindful/Nutrition"
    assert(Metrics.tone(all.weight, 45) == Nutrition.band(45).tone and Metrics.tone(all.weight, 80) == "good")
    -- Calories: no problem between the game's lines for the survivor's weight.
    local gain, loss = Nutrition.lines(80, false, false)
    assert(not Metrics.problem(all.calories, (gain + loss) / 2, nil, player) and Metrics.problem(all.calories, loss - 100, nil, player))
    -- Protein past the line where it slows Strength XP (-300).
    assert(Metrics.problem(all.proteins, -350) and not Metrics.problem(all.proteins, 0))
    -- A setting for another mod's stat id with a colon comes back after a reload.
    HudSettings.set(0, "show.OtherMod:Need", true)
    HudSettings.forget()
    assert(HudSettings.store(0)["show.OtherMod:Need"] == true)
    HudSettings.set(0, "show.OtherMod:Need", nil)
    -- The player's order: Endurance moved above Hunger, within Survival only.
    assert(HudSettings.move(0, all.ENDURANCE, -1))
    local ids = {}
    for _, m in ipairs(Metrics.all(HudSettings.rank(0))) do if m.group == "Survival" then ids[#ids + 1] = m.id end end
    assert(table.concat(ids, ",") == "health,ENDURANCE,HUNGER", table.concat(ids, ","))
    assert(not HudSettings.move(0, all.health, -1), "already first")
    HudSettings.set(0, "order", nil)
    -- Nutrition off in the sandbox: no weight or food rows.
    SandboxVars = {Nutrition = false}
    local off = byId(Metrics.all())
    assert(not off.weight and not off.calories and not off.proteins and off.carry)
    SandboxVars = nil
    -- No registry to read: the stats known by name still come, and never zombie infection.
    local registry = CharacterStat.REGISTRY
    CharacterStat.REGISTRY = nil
    local fallback = byId(Metrics.all())
    assert(fallback.HUNGER and fallback.STRESS and not fallback.ZOMBIE_INFECTION)
    CharacterStat.REGISTRY = registry
    print("hud: tiers as the game counts them, weight bands, calories and macros, any setting key, order")
end

do
    -- The panel stays on the survivor's part of the screen: placed past the edge
    -- it comes back inside; too many rows for the room left are counted, not drawn.
    function getPlayerScreenLeft() return 0 end
    function getPlayerScreenTop() return 0 end
    function getPlayerScreenWidth() return 800 end
    function getPlayerScreenHeight() return 300 end
    HudSettings.set(0, "vitals.x", 5000); HudSettings.set(0, "vitals.y", 5000)
    HudSettings.set(0, "body", "off") -- the Vitals panel alone here; the pair is tested below
    Hud.sync(player)
    local vitals = Hud.panels[0].vitals
    vitals:update()
    assert(vitals.x + vitals.width <= 800 and vitals.y + vitals.height <= 300, vitals.x .. "," .. vitals.y)
    -- Taller than the screen share: moved to the top, the rest counted.
    function getPlayerScreenHeight() return 120 end
    vitals.nextRefresh = 0; vitals:update()
    assert(vitals.y == 0 and vitals.more > 0 and vitals.height <= 120, "rows that do not fit are counted")
    drawn = {}
    vitals:render()
    assert(table.concat(drawn, "|"):find("more %(screen edge%)"))
    -- Reset position: back to the default corner, the saved place forgotten.
    vitals:resetPosition()
    assert(vitals.x == 70 and vitals.y == 120 and HudSettings.store(0)["vitals.x"] == nil)
    -- A plain click saves nothing; a drag is kept, even one that ends outside the panel.
    vitals:onMouseDown(1, 1); vitals:onMouseUp(1, 1)
    assert(HudSettings.store(0)["vitals.x"] == nil, "a click leaves the default place free")
    vitals:onMouseDown(1, 1)
    vitals.x, vitals.y = 200, 40
    vitals:onMouseUpOutside(0, 0)
    assert(HudSettings.store(0)["vitals.x"] == 200 and HudSettings.store(0)["vitals.y"] == 40)
    -- The survivor leaves the slot: the panel goes with them.
    local real = getSpecificPlayer
    getSpecificPlayer = function() return nil end
    vitals:update()
    assert(Hud.panels[0] == nil and not vitals.added)
    getSpecificPlayer = real
    getPlayerScreenLeft, getPlayerScreenTop, getPlayerScreenWidth, getPlayerScreenHeight = nil, nil, nil, nil
    HudSettings.set(0, "vitals.x", nil); HudSettings.set(0, "vitals.y", nil); HudSettings.set(0, "body", nil)
    print("hud: kept on screen, overflow counted, position reset or kept, gone with its survivor")
end
do
    -- The body figure. Wounds come from Wounds.read (its own tests cover the
    -- rules); here a list stands in for it.
    local Wounds = require "AutoMindful/Wounds"
    local CareMenu = require "AutoMindful/CareMenu"
    local wounds = {}
    local realOpen = CareMenu.openGameMenu
    Wounds.read = function() return wounds end
    local function part(name) return {name = name, bleeding = function() return name == "Hand_L" end} end
    local hand = part("Hand_L")
    local function wound(type, tone, tags, extra)
        local w = {type = type, name = type:gsub("_", " "), part = part(type), tone = tone, danger = 0, tags = tags}
        for k, v in pairs(extra or {}) do w[k] = v end
        return w
    end
    female = false
    player.isFemale = function() return female end
    HudSettings.set(0, "vitals", true)
    Hud.sync(player)
    local body = Hud.panels[0].body
    assert(body and body.added and body.key == "body")
    -- When hurt (the default): nothing needs care, so hidden.
    now = 100000
    body:update()
    assert(not body.visible, "no wound, no figure")
    -- A bleeding hand: shown, its badge "!" drawn on the figure.
    wounds = {wound("Hand_L", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}}, {part = hand, danger = 1})}
    now = now + 1000
    body:update()
    assert(body.visible and body.byType.Hand_L and body.byType.Hand_L.glyph == "!" and body.byType.Hand_L.bleeding)
    -- Size 170 at the normal font: the figure is 170 high, 400/900 of that wide (76), padded 6 each side.
    assert(body.height == 182 and body.width == 88, body.width .. "x" .. body.height)
    drawn = {}
    body:render()
    assert(table.concat(drawn, "|"):find("!", 1, true), "the badge")
    -- Healed: still up for the linger (20 s), then gone.
    wounds = {}
    now = now + 1000
    body:update()
    assert(body.visible, "lingers")
    now = now + 20001
    body:update()
    assert(not body.visible, "gone after the linger")
    -- Never hidden from under the pointer.
    body:setVisible(true); body.mouseOver = true
    now = now + 1000
    body:update()
    assert(body.visible, "not while pointed at")
    body.mouseOver = false
    -- Always: up with no wound. (Hidden, the panel goes: below, from its quick menu.)
    Hud.set(player, "body", "always")
    now = now + 1000
    body:update()
    assert(body.visible)
    -- The hit test, in BodyRegions' male boxes scaled by 170/900 and padded 6:
    -- the left hand's middle (358, 480) is the hand; where the forearm's box
    -- (y to 443) overlaps the hand's (from 442), the smaller box, the hand, wins;
    -- between the thighs (199, 500) is no part.
    local s = 170 / 900
    assert(body:partAt(6 + 358 * s, 6 + 480 * s) == "Hand_L")
    assert(body:partAt(6 + 340 * s, 6 + 442.5 * s) == "Hand_L")
    assert(body:partAt(6 + 340 * s, 6 + 400 * s) == "ForeArm_L")
    assert(body:partAt(6 + 199 * s, 6 + 500 * s) == nil)
    -- A female survivor gets the female figure: her head's box starts at 10, not 17.
    female = true
    now = now + 1000
    body:update()
    assert(body.figure == "female" and body:partAt(6 + 200 * s, 6 + 12 * s) == "Head")
    female = false
    now = now + 1000
    body:update()
    assert(body.figure == "male" and body:partAt(6 + 200 * s, 6 + 12 * s) == nil, "above the male head")
    -- Another mod's body part has no place on the figure: a line under it (16 + 2 high).
    wounds = {wound("Tail", "warn", {{text = "Scratch", tone = "warn"}})}
    now = now + 1000
    body:update()
    assert(#body.others == 1 and body.height == 182 + 18 and body:partAt(10, 6 + 170 + 5) == "Tail")
    -- Hover text: the wounds in words, when it heals, how to act.
    wounds = {wound("Hand_L", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}, {text = "Laceration", tone = "warn"}}, {part = hand, danger = 1, heal = 600})}
    now = now + 1000
    body:update()
    local tip = body:tipFor("Hand_L")
    assert(tip:find("Bleeding", 1, true) and tip:find("Laceration", 1, true) and tip:find("Heals in about", 1, true) and tip:find("Right-click to treat", 1, true), tip)
    -- Undressed and healing slowly: the dressed time first, then as it is.
    wounds = {wound("Hand_L", "warn", {{text = "Laceration", tone = "warn"}, {text = "Not dressed", tone = "warn"}}, {part = hand, heal = 100000, healDressed = 2000})}
    now = now + 1000
    body:update()
    tip = body:tipFor("Hand_L")
    assert(tip:find("once dressed", 1, true) and tip:find("Undressed it takes", 1, true), tip)
    -- An unsplinted break: what a splint would make of it, then as it is.
    wounds = {wound("Hand_L", "bad", {{text = "Broken bone", tone = "bad", glyph = "/"}}, {part = hand, bone = 40000, boneSplinted = 8000})}
    now = now + 1000
    body:update()
    tip = body:tipFor("Hand_L")
    assert(tip:find("Bone mends in about", 1, true) and tip:find("once splinted", 1, true) and tip:find("Unsplinted it takes", 1, true), tip)
    -- Right-click on the hand: the game's own menu for that part, the panel as
    -- the joypad's way back, and the HUD's settings in a submenu at its end.
    local context = newMenu()
    context.shown = true
    function getPlayerContextMenu() return context end
    local asked
    -- As CareMenu.openGameMenu does: the player's menu, its origin the panel.
    CareMenu.openGameMenu = function(p, bodyPart, origin) asked = {p, bodyPart, origin}; context.origin = origin; return true end
    body:onRightMouseUp(6 + 358 * s, 6 + 480 * s)
    assert(asked[1] == player and asked[2] == hand and asked[3] == body)
    local last = context.options[#context.options]
    assert(last.name == "Second Nature HUD" and last.sub and last.sub.options[1].name == "Hide this panel")
    -- While that menu is open the figure stays, even with nothing to show.
    Hud.set(player, "body", "hurt")
    wounds = {}
    now = now + 30000
    body:update()
    assert(body.visible, "kept while its menu is open")
    context.shown = false
    now = now + 1000
    body:update()
    assert(not body.visible, "hidden once the menu closes")
    getPlayerContextMenu = nil
    -- A click on a part: the game's Health tab, as its Health button opens it.
    Hud.set(player, "body", "always")
    now = now + 1000
    body:update()
    local toggled
    xpSystemText = {health = "Health"}
    function getPlayerInfoPanel() return {toggleView = function(_, name) toggled = name end} end
    body:onMouseDown(6 + 358 * s, 6 + 480 * s); body:onMouseUp(6 + 358 * s, 6 + 480 * s)
    assert(toggled == "Health")
    toggled = nil
    body:onMouseDown(1, 1); body:onMouseUp(1, 1)
    assert(toggled == nil, "not off the figure")
    -- Right-click off the figure: the quick menu, whose Hide puts the figure away.
    menus = {}
    body:onRightMouseUp(1, 1)
    assert(menus[1].options[1].name == "Hide this panel")
    menus[1].options[1].fn()
    assert(Hud.panels[0].body == nil and HudSettings.get(0, "body") == "off" and not body.added)
    print("hud: body figure shows when hurt and lingers, badges, hit test, both figures, hover, menus, Health tab")

    -- Docking, on an 800 x 600 screen. By default the figure sits flush
    -- against the Vitals panel's right side, level with it.
    function getPlayerScreenLeft() return 0 end
    function getPlayerScreenTop() return 0 end
    function getPlayerScreenWidth() return 800 end
    function getPlayerScreenHeight() return 600 end
    Hud.set(player, "body", "always")
    local vitals = Hud.panels[0].vitals
    body = Hud.panels[0].body
    local function tick()
        now = now + 1000
        vitals.nextRefresh = 0; vitals:update()
        if body then body.nextRefresh = 0; body:update() end
    end
    local function drag(panel, dx, dy) panel:onMouseDown(1, 1); panel:onMouseMove(dx, dy); panel:onMouseUp(1, 1) end
    local function flush() return body.x == vitals.x + vitals.width and body.y == vitals.y end
    tick()
    assert(vitals.x == 70 and vitals.y == 120 and vitals.width == 200 and flush(), body.x .. "," .. body.y)
    -- Dragging the Vitals panel brings the figure; both places are kept.
    drag(vitals, 15, 5)
    assert(vitals.x == 85 and vitals.y == 125 and flush() and HudSettings.store(0)["body.x"] == 285)
    -- Dragged far right: the pair stops at the screen's edge as one box (200 + 88 wide).
    drag(vitals, 1000, 0)
    assert(vitals.x == 800 - 288 and flush(), vitals.x .. " " .. body.x)
    -- Vitals made wider (320): the figure moves out with it, the pair still on screen.
    HudSettings.set(0, "width", 320)
    tick()
    assert(vitals.width == 320 and flush() and body.x + body.width == 800, vitals.x .. " " .. body.x)
    HudSettings.set(0, "width", nil)
    tick()
    -- Dragging the figure leads: the Vitals panel follows, on its left.
    local before = body.x
    drag(body, -300, 40)
    assert(flush() and body.x == before - 300 and body.y == 165, body.x .. "," .. body.y)
    -- Separated from the quick menu: each on its own.
    menus = {}
    Hud.quickMenu(player, vitals)
    local separate
    for _, o in ipairs(menus[1].options) do if o.name == "Separate the panels" then separate = o end end
    separate.fn()
    assert(HudSettings.get(0, "dock") == false)
    local bx = body.x
    drag(vitals, -100, 0)
    assert(body.x == bx, "no longer moves the figure")
    -- Dropped 10 px from the Vitals panel's right side, overlapping it: docked again.
    vitals.x, vitals.y = 70, 120
    body:onMouseDown(1, 1); body.x, body.y = 70 + 200 + 10, 130; body:onMouseUp(1, 1)
    assert(HudSettings.get(0, "dock") ~= false and flush(), body.x .. "," .. body.y)
    -- 20 px away does not dock; dropped 10 px off its left side docks there.
    HudSettings.set(0, "dock", false)
    body:onMouseDown(1, 1); body.x = 70 + 200 + 20; body:onMouseUp(1, 1)
    assert(HudSettings.get(0, "dock") == false)
    vitals.x = 300
    body:onMouseDown(1, 1); body.x, body.y = 300 - 88 - 10, 120; body:onMouseUp(1, 1)
    assert(HudSettings.get(0, "dockSide") == "left" and body.x + body.width == vitals.x and body.y == vitals.y, body.x)
    tick()
    assert(body.x + body.width == vitals.x, "stays on the left")
    -- Reset position: docked on the right again, at the default corner.
    vitals:resetPosition()
    tick()
    assert(vitals.x == 70 and flush() and HudSettings.get(0, "dockSide") ~= "left")
    print("hud: panels dock on either side, move, resize and stay on screen together, and separate")

    -- A shaky click (2 px) on a part is still a click: the Health tab, nothing moved or saved.
    local toggledNow
    function getPlayerInfoPanel() return {toggleView = function(_, name) toggledNow = name end} end
    HudSettings.set(0, "body.x", nil)
    local x0 = body.x
    body:onMouseDown(6 + 358 * s, 6 + 480 * s); body:onMouseMove(2, 0); body:onMouseUp(6 + 358 * s, 6 + 480 * s)
    assert(toggledNow == "Health" and body.x == x0 and HudSettings.store(0)["body.x"] == nil, tostring(toggledNow) .. " " .. body.x .. " " .. x0)
    -- Its quick menu: when the figure shows, no Vitals-only options.
    menus = {}
    body:onRightMouseUp(1, 1)
    local names = {}
    for _, o in ipairs(menus[1].options) do names[#names + 1] = o.name end
    assert(table.concat(names, ",") == "Hide this panel,Show when hurt,Show always,Lock in place,Separate the panels,Reset position,HUD settings...", table.concat(names, ","))
    assert(menus[1].origin == body)
    -- Paused, a right-click on a part opens the quick menu (the game treats nothing then).
    local asked = false
    CareMenu.openGameMenu = function() asked = true; return true end
    UIManager = {getSpeedControls = function() return {getCurrentGameSpeed = function() return 0 end} end}
    menus = {}
    body:onRightMouseUp(6 + 358 * s, 6 + 480 * s)
    assert(not asked and menus[1].options[1].name == "Hide this panel")
    UIManager = nil
    -- When hurt: stitches only waiting to come out (danger 5, muted) do not
    -- bring the figure up; a bleeding, broken shin does, with both badges.
    Hud.set(player, "body", "hurt")
    body.hurtUntil = 0
    wounds = {wound("LowerLeg_R", "muted", {{text = "Stitches can come out", tone = "muted"}}, {danger = 5})}
    tick()
    assert(not body.visible, "nothing to do now")
    wounds = {wound("LowerLeg_R", "bad", {{text = "Bleeding", tone = "bad", glyph = "!"}, {text = "Broken bone", tone = "bad", glyph = "/"},
        {text = "Laceration", tone = "warn"}}, {danger = 100})}
    tick()
    assert(body.visible and body.byType.LowerLeg_R.glyph == "!/")
    -- The hover boxes are the current rows': a heading is no stat (no tooltip),
    -- the row under it is. (Rows: Survival, Health, ... at 4, 22, ...; 18 a heading, 20 a stat.)
    HudSettings.set(0, "body", "off")
    tick()
    assert(vitals.rows[1].heading == "Survival" and vitals:rowAt(10, 10) == nil and vitals:rowAt(10, 30) == vitals.rows[2])
    assert(pcall(vitals.render, vitals))

    -- The layout options, worked out by hand for the stats shown here: Survival
    -- (Health, Hunger, Endurance), Mental (Stress), Body (Body temperature),
    -- Nutrition (Carried, Body weight): 4 headings of 18 px, 7 stats of 20 px.
    local labels = {}
    for _, row in ipairs(vitals.rows) do labels[#labels + 1] = row.heading or row.metric.label end
    assert(table.concat(labels, ",") == "Survival,Health,Hunger,Endurance,Mental,Stress,Body,Body temperature,Nutrition,Carried,Body weight", table.concat(labels, ","))
    assert(vitals.height == 4 * 18 + 7 * 20 + 8 and vitals.width == 200)
    -- Two columns: the second starts at the heading nearest half of 212 px
    -- (Mental at 78, Body at 116, Nutrition at 154): Body; twice as wide, 116 + 8 high.
    HudSettings.set(0, "columns", 2)
    tick()
    local bodyHeading = vitals.rows[7]
    assert(vitals.width == 400 and vitals.height == 124 and bodyHeading.heading == "Body" and bodyHeading.x0 == 200 and bodyHeading.y == 4,
        vitals.width .. "x" .. vitals.height)
    assert(vitals:rowAt(210, 30) == vitals.rows[8], "Body temperature, top of the second column")
    -- No room for two side by side (a 300 px screen): one column.
    function getPlayerScreenWidth() return 300 end
    tick()
    assert(vitals.width == 200)
    function getPlayerScreenWidth() return 800 end
    -- Without headings: the 7 stats of 20 px split once the first holds half (70): after 4 rows.
    HudSettings.set(0, "grouped", false)
    tick()
    assert(vitals.width == 400 and vitals.rows[5].x0 == 200 and vitals.rows[4].x0 == 0 and vitals.height == 88, vitals.height)
    HudSettings.set(0, "grouped", nil)
    HudSettings.set(0, "columns", nil)
    -- Compact: headings 16, stats 17: 64 + 119 + 8.
    HudSettings.set(0, "compact", true)
    tick()
    assert(vitals.height == 191, vitals.height)
    HudSettings.set(0, "compact", nil)
    -- Cut at the screen's edge, one column, 102 px high: room 94, less a line
    -- for "+N more" leaves 76: Survival (18), Health (38), Hunger (58) fit,
    -- Endurance (78) does not, and nothing after it shows, no later heading
    -- either. Five stats counted; 58 + 8 + 18 high.
    function getPlayerScreenHeight() return 102 end
    tick()
    local shown = {}
    for _, row in ipairs(vitals.rows) do if row.shown then shown[#shown + 1] = row.heading or row.metric.label end end
    assert(table.concat(shown, ",") == "Survival,Health,Hunger" and vitals.more == 5 and vitals.height == 84, table.concat(shown, ",") .. " " .. vitals.height)
    -- 130 px: room 122, 104 for rows: Mental (96) fits but Stress (116) does
    -- not, and a heading with nothing under it goes too.
    function getPlayerScreenHeight() return 130 end
    tick()
    assert(vitals.rows[4].shown and not vitals.rows[5].shown and vitals.more == 4 and vitals.height == 104, vitals.height)
    -- Two columns, 103 px: 77 for rows. First column Survival, Health, Hunger;
    -- second Body, Body temperature, Nutrition, Carried (76); Endurance, Stress
    -- and Body weight counted.
    HudSettings.set(0, "columns", 2)
    tick()
    function getPlayerScreenHeight() return 103 end
    tick()
    shown = {}
    for _, row in ipairs(vitals.rows) do if row.shown then shown[#shown + 1] = row.heading or row.metric.label end end
    assert(table.concat(shown, ",") == "Survival,Health,Hunger,Body,Body temperature,Nutrition,Carried" and vitals.more == 3 and vitals.height == 102,
        table.concat(shown, ",") .. " " .. vitals.more .. " " .. vitals.height)
    function getPlayerScreenHeight() return 600 end
    -- One group only (only problems: Survival, Hunger): nothing for a second column, one wide.
    Hud.set(player, "onlyProblems", true)
    tick()
    assert(#vitals.rows == 2 and vitals.width == 200, vitals.width)
    Hud.set(player, "onlyProblems", false)
    -- A 450 px screen holds two columns (400) but not the docked figure beside them (88): one column.
    function getPlayerScreenWidth() return 450 end
    Hud.set(player, "body", "always")
    body = Hud.panels[0].body
    tick(); tick()
    assert(vitals.width == 200 and body.x + body.width <= 450, vitals.width .. " " .. body.x)
    function getPlayerScreenWidth() return 800 end
    HudSettings.set(0, "columns", nil)
    Hud.set(player, "body", "off")
    body = nil
    tick()
    -- Values in the bar: no room taken beside it, a bar as tall as the text, the value on
    -- its middle (dark outline first, then the value), the tier marks along its bottom edge.
    HudSettings.set(0, "values", "bar")
    tick()
    local health = vitals.rows[2]
    assert(health.valueWidth == 0 and health.barH == 16 and health.barY == health.y and health.valueInBar)
    drawn, drawnAt = {}, {}
    vitals:render()
    local at
    for _, d in ipairs(drawnAt) do if d[1] == health.text and d[3] == health.y then at = d end end
    assert(at and at[2] == health.barX + health.barW / 2, "the value on its own bar's middle")
    local hunger = vitals.rows[3]
    assert(hunger.ticks and hunger.tickY == hunger.barY + 13 and hunger.tickH == 4)
    -- A value too wide for its bar (a larger font, 14 px a letter) goes beside it.
    local realText = getTextManager
    getTextManager = function() return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, t) return #tostring(t) * 14 end} end
    tick()
    local carried = vitals.rows[10]
    assert(carried.metric.id == "carry" and not carried.valueInBar and carried.valueBeside and carried.barH == 5, tostring(carried.valueInBar))
    getTextManager = realText
    HudSettings.set(0, "values", nil)
    -- Colour-blind palette: both panels take its colours.
    HudSettings.set(0, "palette", "colourblind")
    Hud.set(player, "body", "always")
    body = Hud.panels[0].body
    tick()
    assert(vitals.style.tones == HudSettings.palettes.colourblind and body.tones == HudSettings.palettes.colourblind)
    assert(body.tinted[1].color == HudSettings.palettes.colourblind.bad, "the bleeding shin")
    HudSettings.set(0, "palette", nil)
    tick()
    print("hud: two columns, compact rows, values in the bar, colour-blind colours")

    -- The horizontal strip, worked out by hand: cells 70 wide from x 4 (140
    -- for a stat with no moodle picture, Body weight), wider where the picture
    -- (16), the value (7 a letter) and padding (12) need it: Carried's
    -- "6.0 / 12" needs 84. A gap of 6 between groups, 16 + 8 high.
    -- Health 4, Hunger 74, Endurance 144; Stress 220; Body temperature 296;
    -- Carried 372, Body weight 456 to 596: 600 wide.
    local stripArt = {getName = function() return "art" end}
    local realGetTexture = getTexture
    getTexture = function() return stripArt end
    local Vitals = require "AutoMindful/Hud/Vitals"
    for path in pairs(Vitals.textures) do Vitals.textures[path] = nil end
    HudSettings.set(0, "columns", "strip")
    tick()
    local at = {}
    for _, row in ipairs(vitals.rows) do if row.metric then at[#at + 1] = row.x0 .. "," .. row.y end end
    assert(table.concat(at, " ") == "4,4 74,4 144,4 220,4 296,4 372,4 456,4" and vitals.width == 600 and vitals.height == 32,
        table.concat(at, " ") .. " " .. vitals.width .. "x" .. vitals.height)
    -- A picture and the value at the cell's right; Body weight, with none, its name in full.
    drawn, drawnAt = {}, {}
    vitals:render()
    local healthRow, weightRow = vitals.rows[2], vitals.rows[11]
    assert(healthRow.iconTex and not healthRow.name and healthRow.valueRight == 4 + 70 - 3 and vitals:rowAt(10, 10) == healthRow)
    assert(weightRow.metric.id == "weight" and weightRow.name == "Body weight" and weightRow.right == 596)
    local valueAt
    for _, d in ipairs(drawnAt) do if d[1] == healthRow.text then valueAt = d end end
    assert(valueAt and valueAt[2] == 71, "the value right-aligned in its cell")
    -- A 400 px screen with the figure docked (88) leaves 312: Body temperature
    -- wraps to a second line at 4, 28; Carried 80, Body weight 164 to 304; 308 wide, 56 high.
    function getPlayerScreenWidth() return 400 end
    tick(); tick()
    at = {}
    for _, row in ipairs(vitals.rows) do if row.metric then at[#at + 1] = row.x0 .. "," .. row.y end end
    assert(table.concat(at, " ") == "4,4 74,4 144,4 220,4 4,28 80,28 164,28" and vitals.width == 308 and vitals.height == 56,
        table.concat(at, " ") .. " " .. vitals.width .. "x" .. vitals.height)
    assert(body.x == vitals.x + vitals.width and body.x + body.width <= 400, "the docked figure still fits")
    -- 50 px high: only the first line fits once a line is kept for "+N more".
    function getPlayerScreenHeight() return 50 end
    tick()
    assert(vitals.more == 3 and vitals.moreText and not vitals.rows[8].shown and vitals.rows[2].shown, vitals.more)
    function getPlayerScreenHeight() return 600 end
    function getPlayerScreenWidth() return 800 end
    tick(); tick()
    -- The "+N more" line fits inside the panel: 4 + 21 letters of 7 + 4 at least.
    function getPlayerScreenHeight() return 50 end
    function getPlayerScreenWidth() return 170 end
    tick(); tick()
    -- 82 px beside the figure: the short form, "+5 more" (49 + 8), inside the panel.
    local Theme = require "AutoMindful/Theme"
    assert(vitals.moreText == "+" .. vitals.more .. " more" and vitals.width >= Theme.width(vitals.moreText) + 8 and vitals.width <= 82,
        tostring(vitals.moreText) .. " " .. vitals.width)
    function getPlayerScreenHeight() return 600 end
    function getPlayerScreenWidth() return 800 end
    -- Placed at 500 by the player, the 600-wide strip is pushed in to 200; once
    -- it shrinks (only problems: Hunger alone, 70 + 8) it goes back to 500.
    -- The figure, hidden with nothing to show (When hurt), still has its room.
    Hud.set(player, "body", "hurt")
    body = Hud.panels[0].body
    wounds = {}
    body.hurtUntil = 0
    HudSettings.set(0, "vitals.x", 500)
    HudSettings.set(0, "dock", false)
    tick(); tick()
    assert(vitals.x == 200 and vitals.width == 600 and not body.visible, vitals.x)
    Hud.set(player, "onlyProblems", true)
    tick()
    assert(vitals.width == 78 and vitals.x == 500, vitals.width .. " " .. vitals.x)
    Hud.set(player, "onlyProblems", false)
    HudSettings.set(0, "dock", nil); HudSettings.set(0, "vitals.x", nil)
    tick(); tick()
    assert(vitals:figureRoom() == body.width and not body.visible, "the hidden figure keeps its room")
    -- Values off: no value drawn, the cell no wider for it. A rising stat: its arrow left of the value.
    HudSettings.set(0, "values", "off")
    tick()
    drawn = {}
    vitals:render()
    assert(vitals.rows[2].valueWidth == 0 and not table.concat(drawn, "|"):find("100%", 1, true))
    HudSettings.set(0, "values", nil)
    local realTrend = Metrics.trend
    Metrics.trend = function() return 1 end
    tick()
    drawn, drawnAt = {}, {}
    vitals:render()
    local rising = vitals.rows[2]
    assert(rising.trend == 1 and rising.trendX == rising.valueRight - rising.valueWidth - rising.trendWidth and table.concat(drawn, "|"):find("^", 1, true))
    Metrics.trend = realTrend
    -- Icons off: every cell twice as wide (140). A 200 px screen beside the
    -- docked figure (88) leaves 112: each cell shrinks to 104, one a line, the
    -- pair inside the screen.
    HudSettings.set(0, "icons", false)
    tick()
    assert(vitals.rows[2].cellW == 140 and vitals.rows[3].x0 == 144)
    function getPlayerScreenWidth() return 200 end
    tick(); tick()
    assert(vitals.rows[2].cellW == 104 and vitals.rows[3].x0 == 4 and vitals.width <= 112 and body.x + body.width <= 200, vitals.width .. " " .. body.x)
    function getPlayerScreenWidth() return 800 end
    HudSettings.set(0, "icons", nil)
    -- Nothing wrong with only problems on: the note fits the panel.
    values.Hunger = 0.05
    Hud.set(player, "onlyProblems", true)
    tick()
    assert(#vitals.rows == 0 and vitals.width >= Theme.width("All well") + 8, vitals.width)
    Hud.set(player, "onlyProblems", false)
    values.Hunger = 0.3
    HudSettings.set(0, "columns", nil)
    getTexture = realGetTexture
    for path in pairs(Vitals.textures) do Vitals.textures[path] = nil end
    tick(); tick()
    print("hud: the horizontal strip, wrapping short of the docked figure, cut at the bottom")

    -- A frame draws without making garbage: a thousand frames of both panels,
    -- with the figure's art loaded, leave under 1 KB.
    local realExists, realTexture = fileExists, getTexture
    local art = {getName = function() return "art" end}
    fileExists = function() return true end
    getTexture = function() return art end
    recording = false
    -- The busiest frames: two columns, values in the bar, cut at the edge
    -- ("+N more"), the pointer on a stat and on a body part, the player's
    -- (hidden) context menu present as it always is in the game.
    HudSettings.set(0, "columns", 2); HudSettings.set(0, "values", "bar")
    function getPlayerScreenHeight() return 103 end
    tick()
    local playerMenu = {getIsVisible = function() return false end}
    getPlayerContextMenu = function() return playerMenu end
    vitals.mouseOver, vitals.mouseX, vitals.mouseY = true, 10, 30
    body.mouseOver, body.mouseX, body.mouseY = true, 6 + 358 * s, 6 + 480 * s
    assert(vitals.moreText and vitals:rowAt(10, 30))
    vitals:render(); body:render()
    -- The game's Lua (Kahlua) cannot pause its collector: measured in standard Lua only.
    if pcall(collectgarbage, "stop") then
        collectgarbage("restart"); collectgarbage("collect"); collectgarbage("stop")
        local before = collectgarbage("count")
        for _ = 1, 1000 do vitals:render(); body:render() end
        local grown = collectgarbage("count") - before
        collectgarbage("restart")
        assert(grown < 1, string.format("%.1f KB of garbage in 1000 frames", grown))
        -- The strip too, the pointer on its first cell.
        collectgarbage("restart")
        HudSettings.set(0, "columns", "strip"); tick()
        vitals.mouseX, vitals.mouseY = 10, 10
        assert(vitals:rowAt(10, 10), "pointing at a cell")
        vitals:render()
        collectgarbage("collect"); collectgarbage("stop")
        before = collectgarbage("count")
        for _ = 1, 1000 do vitals:render() end
        local strip = collectgarbage("count") - before
        collectgarbage("restart")
        assert(strip < 1, string.format("%.1f KB of garbage in 1000 strip frames", strip))
        print(string.format("hud: 1000 frames of both panels leave %.2f KB", grown))
    else
        for _ = 1, 1000 do vitals:render(); body:render() end
        print("hud: 1000 frames of both panels drawn (garbage is measured in standard Lua)")
    end
    recording, fileExists, getTexture = true, realExists, realTexture
    getPlayerContextMenu, vitals.mouseOver, body.mouseOver = nil, nil, nil
    HudSettings.set(0, "columns", nil); HudSettings.set(0, "values", nil)
    function getPlayerScreenHeight() return 600 end
    tick()
    getPlayerScreenLeft, getPlayerScreenTop, getPlayerScreenWidth, getPlayerScreenHeight = nil, nil, nil, nil
    for _, key in ipairs({"vitals.x", "vitals.y", "body.x", "body.y", "body", "dock", "dockSide"}) do HudSettings.set(0, key, nil) end
    CareMenu.openGameMenu = realOpen
    print("hud: shaky clicks, the figure's quick menu, paused right-click, when hurt ignores housekeeping, two badges")
end
print("HUD PASS")
