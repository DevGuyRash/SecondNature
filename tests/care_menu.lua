-- The care entries the Health tab, the Body tab and the HUD share. Treat and
-- FirstAid are doubles; what is checked is which entries appear, in what
-- words, and that the game's own Health menu is opened at the mouse.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
package.loaded["ISUI/ISToolTip"], package.loaded["ISUI/ISContextMenu"] = true, true
ISToolTip = {new = function() return {initialise = function() end, setVisible = function() end} end}

local function menu()
    local m = {options = {}, subs = {}}
    function m:addOption(name, target, fn) local o = {name = name, fn = fn}; self.options[#self.options + 1] = o; return o end
    function m:addSubMenu(option, sub) option.sub = sub end
    return m
end
ISContextMenu = {getNew = function() return menu() end}

local requests = {}
local dressings = {}
local allowed = true
local plan = {count = 2, missing = {}, steps = {"Clean the wound", "Bandage it"}}
package.loaded["SecondNature/Autopilot/Treat"] = {
    allowed = function() return allowed, "Not while zombies are near." end,
    plan = function() return plan end,
    cost = function() return "2 steps, uses a Bandage" end,
    tip = function() return "1. Clean the wound <LINE> 2. Bandage it" end,
    bleedingElsewhere = function() return nil end,
    dressings = function() return dressings end,
    dressingName = function(part) return part.dressing end,
    request = function(_, part, choice) requests[#requests + 1] = {part = part, choice = choice} end,
}
local wounds = 1
package.loaded["SecondNature/Autopilot/FirstAid"] = {
    partName = function() return "Left Forearm" end,
    danger = function(_, part) return part.danger or 0 end,
}
package.loaded["SecondNature/Autopilot/Theme"] = {brand = "Second Nature", game = function() end}

local CareMenu = require "SecondNature/Autopilot/CareMenu"

local function part(fields)
    local p = fields or {}
    function p:bandaged() return self.dressing ~= nil end
    function p:isBandageDirty() return self.dirty == true end
    return p
end
local arm = part({danger = 30})
local parts = {arm}
local player = {getBodyDamage = function() return {getBodyParts = function()
    return {size = function() return #parts end, get = function(_, i) return parts[i + 1] end}
end} end, getPlayerNum = function() return 0 end}

local function names(m) local out = {} for _, o in ipairs(m.options) do out[#out + 1] = o.name end return table.concat(out, " | ") end
-- The wounds the survivor has: each part with some danger (Wounds has its own tests).
local Wounds = require "SecondNature/Autopilot/Wounds"
Wounds.read = function()
    local out = {}
    for index, p in ipairs(parts) do
        if (p.danger or 0) > 0 then out[#out + 1] = {name = index == 1 and "Left Forearm" or ("Part " .. index), part = p, danger = p.danger} end
    end
    return out
end

do
    -- One wound, nothing to dress it with: treat it, no dressing submenu, no "all".
    local m = menu()
    CareMenu.fill(m, player, arm)
    assert(names(m) == "Second Nature: treat the left forearm", names(m))
    m.options[1].fn()
    assert(requests[1].part == arm and requests[1].choice == nil)
    -- Two wounds and two dressings: a "dress with" submenu (the best first) and "treat all".
    parts[2] = part({danger = 20})
    dressings = {{item = "rag", name = "Ripped Sheets", where = "carried"}, {item = "band", name = "Bandage", where = "in the bathroom"}}
    m = menu()
    CareMenu.fill(m, player, arm)
    assert(names(m) == "Second Nature: treat the left forearm | Second Nature: dress with | Second Nature: treat all 2 wounds", names(m))
    local sub = m.options[2].sub
    assert(names(sub) == "Dress with Ripped Sheets, carried, best | Dress with Bandage, in the bathroom", names(sub))
    sub.options[2].fn()
    assert(requests[2].choice.change and requests[2].choice.prefer == "band")
    print("care-menu: treat, dress with (best first) and treat all, only when they apply")
end

do
    -- A dirty dressing on the part: "fresh dressing", saying what is on it now.
    arm.dressing, arm.dirty = "Ripped Sheets", true
    local m = menu()
    CareMenu.fill(m, player, arm)
    local sub = m.options[2].sub
    assert(m.options[2].name == "Second Nature: fresh dressing" and sub.options[1].name == "On it now: Ripped Sheets, dirty")
    assert(sub.options[2].name:find("^Replace with Ripped Sheets"), sub.options[2].name)
    -- Refused (danger near): greyed out, the reason first in its tooltip, no dressing submenu.
    allowed = false
    m = menu()
    CareMenu.fill(m, player, arm)
    assert(m.options[1].notAvailable and names(m) == "Second Nature: treat the left forearm | Second Nature: treat all 2 wounds", names(m))
    assert(m.options[1].toolTip.description:find("^Not while zombies are near."))
    allowed = true
    -- The Body tab's own menu: the same words; none within reach says so.
    dressings = {}
    m = menu()
    CareMenu.dressings(m, player, arm)
    assert(names(m) == "On it now: Ripped Sheets, dirty | No clean dressing within reach" and m.options[2].notAvailable)
    print("care-menu: a fresh dressing, what is on it now, and a refusal greyed out with why")
end

do
    -- The game's own Health menu for the part, at the mouse: the panel places it
    -- at its own corner plus the offset, so the offset is the mouse minus the corner.
    local asked
    local health = {character = player, getAbsoluteX = function() return 100 end, getAbsoluteY = function() return 50 end}
    function health:doBodyPartContextMenu(p, x, y) asked = {p = p, x = x, y = y} end
    function getPlayerInfoPanel(num) return num == 0 and {healthView = health} or nil end
    function getMouseX() return 640 end
    function getMouseY() return 300 end
    local shown, speed = true, 1
    local context = {getIsVisible = function() return shown end}
    function getPlayerContextMenu() return context end
    UIManager = {getSpeedControls = function() return {getCurrentGameSpeed = function() return speed end} end}
    local hud = {}
    assert(CareMenu.openGameMenu(player, arm, hud) == true and asked.p == arm and asked.x == 540 and asked.y == 250)
    assert(context.origin == hud, "a joypad's focus goes back to the HUD, not the hidden Health panel")
    -- Nothing to offer (the game left its menu hidden): the caller is told.
    shown = false
    assert(CareMenu.openGameMenu(player, arm) == false)
    shown = true
    -- Paused, like the Health tab: nothing opens.
    speed, asked = 0, nil
    assert(CareMenu.openGameMenu(player, arm) == false and asked == nil)
    speed = 1
    -- No panel yet, or the panel showing someone else: nothing opened.
    health.character = {}
    assert(CareMenu.openGameMenu(player, arm) == false)
    function getPlayerInfoPanel() return nil end
    assert(CareMenu.openGameMenu(player, arm) == false)
    print("care-menu: the game's own Health menu opens at the mouse for the HUD")
end

do
    -- Treat all for menus not about one part: one entry, never a second beside the one fill gave.
    Wounds.read = function() return {{name = "Left Forearm", part = arm, danger = 30}, {name = "Head", part = {}, danger = 5}} end
    requests = {}
    local m = menu()
    local option = CareMenu.treatAll(m, player)
    assert(names(m) == "Second Nature: treat all 2 wounds" and option == m.options[1], names(m))
    m.options[1].fn()
    assert(#requests == 1 and requests[1].part == nil and requests[1].choice == nil, "every wound, as the Wounds card asks")
    assert(m.options[1].toolTip.description == "Every wound in turn, most dangerous first: <LINE> Left Forearm: 2 steps, uses a Bandage <LINE> Head: 2 steps, uses a Bandage")
    assert(CareMenu.treatAll(m, player) == nil and #m.options == 1, "not added twice")
    -- fill's own "treat all" counts: no second one.
    parts = {arm, part({danger = 10})}
    m = menu()
    CareMenu.fill(m, player, arm)
    local before = #m.options
    assert(CareMenu.treatAll(m, player) == nil and #m.options == before)
    -- Refused: greyed out with the reason first. Nothing treatable: nothing added.
    allowed = false
    m = menu()
    CareMenu.treatAll(m, player)
    assert(m.options[1].notAvailable and m.options[1].toolTip.description:find("^Not while zombies are near%. <LINE> Every wound"))
    allowed = true
    Wounds.read = function() return {{name = "Head", part = {}, danger = 0}} end
    m = menu()
    assert(CareMenu.treatAll(m, player) == nil and #m.options == 0)
    print("care-menu: Treat all, once, greyed out with why, absent with nothing to treat")
end
