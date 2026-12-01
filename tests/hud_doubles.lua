-- The game as the HUD's tests see it: widgets that record what they draw, a
-- mouse, files, the stat registry, moodles and one survivor. Shared by
-- tests/hud.lua and tests/hud_studio.lua; returns the state they steer.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
package.loaded["ISUI/ISPanel"], package.loaded["ISUI/ISToolTip"] = true, true
-- The figure's wound and treatment rules have their own tests; stand-ins here.
package.loaded["AutoMindful/Wounds"] = {read = function() return {} end}
package.loaded["AutoMindful/FirstAid"] = {partName = function(part) return part.name end, danger = function() return 0 end}
package.loaded["AutoMindful/Treat"] = {plan = function() return {count = 0, steps = {}, missing = {}, items = {}} end,
    cost = function() return nil end, tip = function() return "" end}

local D = {now = 1000, mouseX = 0, mouseY = 0, button = false, drawn = {}, drawnAt = {}, recording = true, files = {}, menus = {}}
function getTimestampMs() return D.now end
function getTimestamp() return math.floor(D.now / 1000) end
UIFont = {Small = 1, Medium = 2, Large = 3}
-- Every font 16 px high, 7 px a letter. (One object each, as the game's are.)
local textManager = {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, t) return #t * 7 end}
function getTextManager() return textManager end
local core = {getOptionDisplayAsCelsius = function() return true end, isDoingTextEntry = function() return false end,
    getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end}
function getCore() return core end
function getTexture() return nil end
function getMouseX() return D.mouseX end
function getMouseY() return D.mouseY end
function isMouseButtonDown() return D.button end
function getFileReader(name)
    local text = D.files[name]
    if not text then return nil end
    local lines, i = {}, 0
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    return {readLine = function() i = i + 1; return lines[i] end, close = function() end}
end
function getFileWriter(name)
    local parts = {}
    return {write = function(_, t) parts[#parts + 1] = t end, close = function() D.files[name] = table.concat(parts) end}
end

local function record(text, x, y)
    if D.recording then D.drawn[#D.drawn + 1] = text; D.drawnAt[#D.drawnAt + 1] = {text, x, y} end
end
ISPanel = {}
ISPanel.__index = ISPanel
function ISPanel:derive(name) local cls = setmetatable({Type = name}, {__index = self}); cls.__index = cls; return cls end
function ISPanel.new(cls, x, y, w, h) return setmetatable({x = x, y = y, width = w, height = h, visible = true}, cls) end
function ISPanel:initialise() end
function ISPanel:update() end
function ISPanel:addToUIManager() self.added = true end
function ISPanel:removeFromUIManager() self.added = false end
function ISPanel:setVisible(v) self.visible = v end
function ISPanel:getIsVisible() return self.visible end
function ISPanel:getMouseX() return self.mouseX or 0 end
function ISPanel:getMouseY() return self.mouseY or 0 end
function ISPanel:isMouseOver() return self.mouseOver == true end
function ISPanel:setWidth(w) self.width = w end
function ISPanel:setHeight(h) self.height = h end
function ISPanel:getX() return self.x end
function ISPanel:getY() return self.y end
function ISPanel:setX(x) self.x = x end
function ISPanel:setY(y) self.y = y end
function ISPanel:getAbsoluteX() return self.x end
function ISPanel:getAbsoluteY() return self.y end
function ISPanel:bringToTop() self.top = true end
function ISPanel:setStencilRect() end
function ISPanel:clearStencilRect() end
for _, name in ipairs({"drawRect", "drawRectBorder", "drawTextureScaled", "drawTextureScaledAspect", "drawSubTexture", "drawTextureAllPoint", "drawLine"}) do
    ISPanel[name] = function() end
end
function ISPanel:drawText(text, x, y) record(text, x, y) end
function ISPanel:drawTextRight(text, x, y) record(text, x, y) end
function ISPanel:drawTextCentre(text, x, y) record(text, x, y) end
ISToolTip = {new = function() return {initialise = function() end, addToUIManager = function() end, removeFromUIManager = function() end,
    setOwner = function() end, setAlwaysOnTop = function() end, setVisible = function(t, v) t.shown = v end, setDesiredPosition = function() end} end}
function D.newMenu()
    local m = {options = {}}
    function m:addOption(name, target, fn) local o = {name = name, fn = fn}; self.options[#self.options + 1] = o; return o end
    function m:setOptionChecked(o) o.checked = true end
    function m:addSubMenu(o, sub) o.sub = sub end
    function m:getIsVisible() return self.shown == true end
    D.menus[#D.menus + 1] = m
    return m
end
ISContextMenu = {get = function() return D.newMenu() end, getNew = function() return D.newMenu() end}
Events = {}
for _, name in ipairs({"OnCreatePlayer", "OnPlayerDeath", "OnGameStart", "OnKeyPressed", "EveryOneMinute"}) do
    Events[name] = {Add = function() end, Remove = function() end}
end

-- The game's stats: a Java map of CharacterStat, each with an id and a range.
-- As in the game: the ids are CamelCase, the Lua fields UPPER_CASE, and the
-- registry's values() is not callable from Lua, only copied into an ArrayList.
local function characterStat(id, min, max) return {id = id, getId = function(s) return s.id end,
    getMinimumValue = function() return min end, getMaximumValue = function() return max end} end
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
-- The moodles this game has (a few, as fields of MoodleType), and their tiers now.
MoodleType = {HUNGRY = "HUNGRY", ENDURANCE = "ENDURANCE", STRESS = "STRESS", BLEEDING = "BLEEDING", HYPOTHERMIA = "HYPOTHERMIA", FOOD_EATEN = "FOOD_EATEN"}
D.moodleLevels = {}

D.values = {Hunger = 0.3, Endurance = 0.9, Morale = 0.8, Temperature = 37.2, OthermodHomesick = 10}
D.stress, D.health, D.carried, D.maxWeight, D.weight, D.cold, D.heat, D.infection = 0.1, 100, 6, 12, 80, 0, 0.5, 0
D.dead, D.aiming = false, false
local player = {
    getPlayerNum = function() return 0 end, isLocalPlayer = function() return true end, isDead = function() return D.dead end,
    isAiming = function() return D.aiming end,
    getStats = function() return {get = function(_, stat) return D.values[stat.id] end, getNicotineStress = function() return D.stress end} end,
    getBodyDamage = function() return {getHealth = function() return D.health end, getApparentInfectionLevel = function() return D.infection end,
        getColdStrength = function() return D.cold end,
        getThermoregulator = function() return {getHeatGenerationUI = function() return D.heat end} end} end,
    getInventory = function() return {getCapacityWeight = function() return D.carried end} end,
    getMaxWeight = function() return D.maxWeight end,
    getNutrition = function() return {getWeight = function() return D.weight end} end,
    getMoodles = function() return {getMoodleLevel = function(_, kind) return D.moodleLevels[kind] or 0 end} end,
}
D.player = player
function getSpecificPlayer(n) return n == 0 and player or nil end

function D.byId(list) local out = {} for _, m in ipairs(list) do out[m.id] = m end return out end
function D.close(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end
return D
