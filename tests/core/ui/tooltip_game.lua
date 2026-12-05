-- The item card end to end, used the way the game uses it: Tooltip.install over a double of ISToolTipInv.render that follows
-- the game's own (media/lua/client/ISUI/ISToolTipInv.lua: it measures its tooltip object, sizes itself, draws its background
-- and then the item's DoTooltip), the real Theme over the UI doubles' font (7 wide, 16 high), a plain item, and a module's
-- section. What is checked is what the player sees: the game's own tooltip is not drawn where the card stands in for it, the
-- card has the item's own row and the module's section, drawn in the card's place, and the same tooltip falls back to the
-- game's when the player turns the card off.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local eq, check = S.eq, S.check
next = nil -- Kahlua has none
local clock = S.clock(900000)
local events = S.events({ "OnGameStart", "OnTick" })
S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/UI/Theme"

function getSpecificPlayer(index) if index == 0 then return D.chr end end
function instanceof(object, class) return type(object) == "table" and object.class == class end
function getItemNameFromFullType(fullType) return (fullType:gsub("^Base%.", "")) end
function getSandboxOptions() return { getOptionByName = function() return nil end } end
Perks = setmetatable({}, { __index = function(_, name) return name end })
CharacterTrait = setmetatable({}, { __index = function(_, name) return name end })
ItemTag = setmetatable({}, { __index = function(_, name) return name end })
ItemType = { WEAPON = "weapon", WEAPON_PART = "weaponpart" }
BloodBodyPartType = setmetatable({}, { __index = function(_, name) return name end })
Keyboard.KEY_LSHIFT, Keyboard.KEY_RSHIFT = 42, 54
function isKeyDown() return false end

-- The survivor: only what the card's reads ask of a character who holds and wears nothing.
local function list(values)
    return { size = function() return #values end, get = function(_, index) return values[index + 1] end }
end
D.chr = { getPlayerNum = function() return 0 end, getPerkLevel = function() return 0 end, hasTrait = function() return false end,
    getPrimaryHandItem = function() return nil end, getSecondaryHandItem = function() return nil end, isEquipped = function() return false end,
    getModData = function() return {} end, getWornItems = function() return list({}) end, getHittingMod = function() return 1 end,
    getFatigueMod = function() return 1 end, getAlreadyReadPages = function() return 0 end, isRecipeKnown = function() return false end,
    getBodyLocationGroup = function() return { isMultiItem = function() return false end, isExclusive = function() return false end } end }

-- Stock Screws: a name and a weight, as in the game's item script.
local screws = { class = "InventoryItem", getName = function() return "Screws" end, getFullType = function() return "Base.Screws" end,
    getDisplayCategory = function() return "Material" end, getActualWeight = function() return 0.05 end,
    getDisplayName = function() return "Screws" end }

-- The game's tooltip object (ObjectTooltip): the item draws on it in Java, through methods Lua can see on its class.
local drawnByGame = {}
local nativeMethods = {}
function nativeMethods.setMeasureOnly(self, value) self.measuring = value end
function nativeMethods.isMeasureOnly(self) return self.measuring end
function nativeMethods.DrawText(self, font, text) if not self.measuring then drawnByGame[#drawnByGame + 1] = text end end
function nativeMethods.setX(self, v) self.x = v end
function nativeMethods.setY(self, v) self.y = v end
function nativeMethods.setWidth(self, v) self.width = v end
function nativeMethods.getWidth(self) return self.measuredW or self.width end
function nativeMethods.getHeight(self) return self.measuredH or 20 end
function nativeMethods.getX(self) return self.x end
function nativeMethods.getY(self) return self.y end
function nativeMethods.getWeightOfStack() return nil end
function nativeMethods.getCharacter() return D.chr end
function nativeMethods.beginLayout() return { addItem = function() return {} end } end
function nativeMethods.endLayout() end
screws.DoTooltip = function(self, tooltip)
    if tooltip.measuring then tooltip.measuredW, tooltip.measuredH = 120, 20 end
    tooltip:DrawText("font", "Screws", 5, 5, 1, 1, 1, 1)
end

-- ISToolTipInv.render as the game has it, down to what it draws (the doubles' ISPanel records the draws).
require "ISUI/ISPanel"
package.loaded["ISUI/ISToolTipInv"] = true
ISToolTipInv = ISPanel:derive("ISToolTipInv")
function ISToolTipInv:render()
    if not ISContextMenu.instance or not ISContextMenu.instance.visibleCheck then
        local mx, my = getMouseX() + 24, getMouseY() + 24
        self.tooltip:setX(mx)
        self.tooltip:setY(my)
        self.tooltip:setWidth(50)
        self.tooltip:setMeasureOnly(true)
        if self.item then self.item:DoTooltip(self.tooltip) end
        self.tooltip:setMeasureOnly(false)
        local tw, th = self.tooltip:getWidth(), self.tooltip:getHeight()
        self:setX(mx)
        self:setY(my)
        self:setWidth(tw)
        self:setHeight(th)
        self:drawRect(0, 0, self.width, self.height, self.backgroundColor.a, self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b)
        self:drawRectBorder(0, 0, self.width, self.height, self.borderColor.a, self.borderColor.r, self.borderColor.g, self.borderColor.b)
        if self.item then self.item:DoTooltip(self.tooltip) end
    end
end
local function newTip()
    local tip = ISToolTipInv:new(0, 0, 50, 50)
    tip:initialise()
    tip:instantiate()
    tip.item, tip.owner = screws, { player = 0 }
    tip.followMouse = true
    tip.backgroundColor, tip.borderColor = { r = 0, g = 0, b = 0, a = 0.8 }, { r = 1, g = 1, b = 1, a = 1 }
    tip.tooltip = setmetatable({ measuring = false }, { __index = nativeMethods })
    return tip
end

local Tooltip = S.fresh "SecondNature/Core/UI/Tooltip"
local enabled, only = true, true
Tooltip.install({ enabled = function(character) check(character == D.chr, "the choices are asked about the survivor"); return enabled end,
    only = function() return only end })
Tooltip.section("mod", "food", function(item, character)
    return { title = "Second Nature", rows = {
        { spans = { { text = "Eating it all: ", tone = "dim" }, { text = "+600 kcal", tone = "good" } } },
        { segments = { { share = 0.5, tone = { r = 0, g = 0, b = 1 } }, { share = 0.5, tone = { r = 1, g = 0, b = 0 } } } },
        { label = "Mood", text = "+2", tone = "good" },
    } }
end)
events.fire("OnGameStart")
events.fire("OnTick")

local function texts(tip)
    local out = {}
    for _, e in ipairs(D.drawn) do if e.kind == "text" and e.owner == tip then out[#out + 1] = e.text end end
    return out
end
local function has(list, text) for _, t in ipairs(list) do if t == text then return true end end return false end

D.screen.width, D.screen.height = 1920, 1036
D.mouse.x, D.mouse.y = 400, 300

local tip = newTip()
D.reset()
tip:render()
local drawn = texts(tip)
check(#drawnByGame == 0, "the game's own tooltip is not drawn where the card stands in for it: " .. table.concat(drawnByGame, ","))
check(has(drawn, "Screws"), "the card has the item's name")
check(has(drawn, "Weight") and has(drawn, "0.05"), "and its own row: what it weighs")
check(has(drawn, "Second Nature"), "and the module's section under its title")
check(has(drawn, "Eating") and has(drawn, "+600") and has(drawn, "kcal"), "and the section's words, one at a time")
check(has(drawn, "Mood") and has(drawn, "+2"), "and its label row")
-- The section's bar: the track the card's width wide, and two halves of it in the colours given.
local card
for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.owner == tip and e.h == 6 and e.color.b == 1 and e.color.r == 0 then card = e end end
check(card, "the first half of the bar in its colour")
local other
for _, e in ipairs(D.drawn) do if e.kind == "rect" and e.owner == tip and e.h == 6 and e.color.r == 1 and e.color.b == 0 then other = e end end
check(other and other.x == card.x + card.w and other.w == card.w, "the second half after it, as wide")
-- The card stands where the game's tooltip would have: 24 past the pointer, which it keeps clear.
eq(tip.width, 0, "the stand-in has no size")
check(tip.x == 424 and tip.y == 324, "at 24 past the pointer: " .. tip.x .. "," .. tip.y)
S.pass("the card stands in for the game's tooltip with the item's rows and the module's section")

-- Turned off by the caller: the game's tooltip, and no card.
enabled = false
Tooltip.forget()
clock.ms = clock.ms + 1000
tip = newTip()
D.reset()
tip:render()
check(has(drawnByGame, "Screws"), "turned off: the game's own tooltip draws")
check(not has(texts(tip), "Second Nature"), "and the section is not drawn")
S.pass("the caller turning the card off gives the game's tooltip back")

-- Beside the tooltip rather than in place of it.
enabled, only = true, false
Tooltip.forget()
drawnByGame = {}
clock.ms = clock.ms + 1000
tip = newTip()
D.reset()
tip:render()
check(has(drawnByGame, "Screws"), "beside: the game's tooltip draws too")
check(has(texts(tip), "Second Nature"), "and the card has the section")
S.pass("the card beside the tooltip")
-- What other mods draw on the tooltip is read onto the card that stands in for it: a mod's own wrapper is read, the core's
-- (a module of Second Nature wrapping the tooltip through Hooks) is not, so a food tooltip is never shown twice.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
enabled, only = true, true
Tooltip.forget()
Tooltip.removeSection("mod", "food")
local broken = false
Hooks.wrap("autopilot", ISToolTipInv, "render", function(original, self, ...)
    original(self, ...)
    self:drawText("Food twice", 0, 0, 1, 1, 1, 1, UIFont.Small)
end, { id = "foodhover" })
local mods = ISToolTipInv.render
ISToolTipInv.render = function(self, ...)
    if broken then error("another mod's tooltip broke") end
    mods(self, ...)
    self:drawText("Other mod line", 0, 0, 1, 1, 1, 1, UIFont.Small)
end
events.fire("OnGameStart")
events.fire("OnTick")
clock.ms = clock.ms + 1000
drawnByGame = {}
tip = newTip()
D.reset()
tip:render()
local function count(list, text) local n = 0 for _, t in ipairs(list) do if t == text then n = n + 1 end end return n end
check(count(texts(tip), "Other mod line") >= 1, "what a mod drew on the tooltip is on the card")
eq(count(texts(tip), "Food twice"), 0, "what Second Nature's own wrapper drew is not")
S.pass("the core's own wrappers of the tooltip are not read as another mod's")

-- A failure in another mod's tooltip is that mod's: it is not charged to the card, whose reading goes on working.
local Log = require "SecondNature/Core/Runtime/Log"
broken = true
for _ = 1, 12 do
    clock.ms = clock.ms + 1000
    tip = newTip()
    D.reset()
    pcall(tip.render, tip)
end
check(not Log.resting("tooltip.read"), "the card's reading did not rest")
local faults = 0
for _, line in ipairs(Log.module("core"):recent(200, "tooltip.read")) do
    if line:find(" guard.fault ", 1, true) then faults = faults + 1 end
end
eq(faults, 0, "and no fault was logged against it")
broken = false
clock.ms = clock.ms + 1000
tip = newTip()
D.reset()
tip:render()
check(count(texts(tip), "Other mod line") >= 1, "once the mod is fixed its line is read again")
S.pass("another mod's failing tooltip is not the card's fault")
S.pass("tooltip game cases")
