-- The area picker: drag across the ground, or click two corners, on one floor; right-click or Escape leaves. The game's
-- screen-to-world functions and grid squares are doubles (the pointer position is the tile it names); the panel, Theme and the
-- ISUI doubles are real. Expected boxes are worked by hand from the tiles dragged.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
S.clock(1000)
S.fresh "SecondNature/Core/Runtime/Log"
local Theme = S.fresh "SecondNature/Core/UI/Theme"

local highlights = {}
function addAreaHighlightForPlayer(index, x1, y1, x2, y2, z, r, g, b, a) highlights[#highlights + 1] = { x1, y1, x2, y2, z } end
-- The pointer's screen position is the tile it is over, one pixel to a tile.
function screenToIsoX(_, x) return x end
function screenToIsoY(_, _, y) return y end
local square = { getFloor = function() return {} end }
local missing = {}
function getCell() return { getGridSquare = function(_, x, y) if missing[x .. "," .. y] then return nil end return square end } end
local survivor = { dead = false }
function survivor:isDead() return self.dead end
function survivor:getCurrentSquare() return { getZ = function() return 1 end } end
function getSpecificPlayer(index) return index == 0 and survivor or nil end
function ISUIElement:setWantMouseEvents() end -- the game's own, not in the double
local AreaPicker = S.fresh "SecondNature/Logistics/AreaPicker"

local function fixture()
    D.reset_all()
    survivor.dead = false
    highlights = {}
    AreaPicker.closeAll()
end
local function at(x, y) D.mouse.x, D.mouse.y = x, y end

fixture()
local none = AreaPicker.start(1, function() end)
eq(none, nil, "no such player: no picker")
survivor.dead = true
local picker, why = AreaPicker.start(0, function() end)
check(picker == nil and why == "Enter the world first", "a dead survivor cannot mark an area")
survivor.dead = false

-- Drag across ------------------------------------------------------------------------------------------------------------------------
local got = {}
picker = AreaPicker.start(0, function(area) got[#got + 1] = area or "none" end)
check(picker:getIsVisible() and AreaPicker.open[0] == picker, "it is up and tracked for this player")
eq(picker.width, D.screen.width, "it covers the player's screen")
at(10, 20); picker:onMouseDown(10, 20)
at(14, 22); picker:prerender()
local last = highlights[#highlights]
check(last[1] == 10 and last[2] == 20 and last[3] == 15 and last[4] == 23 and last[5] == 1, "the box being dragged is lit, one past each far corner, on the survivor's floor")
D.reset()
picker:prerender()
local text = {}
for _, e in ipairs(D.texts_of(picker)) do text[#text + 1] = e.text end
check(table.concat(text):find("5 x 3 tiles.", 1, true), "and measured in tiles: " .. table.concat(text))
picker:onMouseUp(14, 22)
check(got[1] ~= "none" and got[1].x1 == 10 and got[1].y1 == 20 and got[1].x2 == 14 and got[1].y2 == 22 and got[1].z == 1, "letting go gives the box")
check(AreaPicker.open[0] == nil and not picker:getIsVisible(), "and it is gone")

-- Two clicks ---------------------------------------------------------------------------------------------------------------------------
got = {}
picker = AreaPicker.start(0, function(area) got[#got + 1] = area or "none" end)
at(5, 5); picker:onMouseDown(5, 5); picker:onMouseUp(5, 5)
eq(#got, 0, "a click on one tile marks a first corner and waits")
at(3, 9); picker:onMouseDown(3, 9)
picker:onMouseUp(3, 9)
check(got[1] ~= "none" and got[1].x1 == 3 and got[1].y1 == 5 and got[1].x2 == 5 and got[1].y2 == 9, "the second click closes the box, whichever way it runs")

-- A tile with no floor is not a point -----------------------------------------------------------------------------------------------------------
got = {}
picker = AreaPicker.start(0, function(area) got[#got + 1] = area or "none" end)
missing["7,7"] = true
at(7, 7)
eq(picker:onMouseDown(7, 7), true, "the click is taken")
eq(picker.first, nil, "but a tile off the map starts nothing")
missing["7,7"] = nil

-- Leaving ------------------------------------------------------------------------------------------------------------------------------------------
picker:onRightMouseUp(1, 1)
eq(got[1], "none", "right-click cancels")
got = {}
picker = AreaPicker.start(0, function(area) got[#got + 1] = area or "none" end)
check(picker:isKeyConsumed(Keyboard.KEY_ESCAPE), "Escape is the picker's while it is up")
picker:onKeyPress(Keyboard.KEY_ESCAPE)
eq(got[1], "none", "and cancels")
eq(D.eaten[1], Keyboard.KEY_ESCAPE, "the press does not reach the game's own handlers")
got = {}
picker = AreaPicker.start(0, function(area) got[#got + 1] = area or "none" end)
survivor.dead = true
picker:update()
eq(got[1], "none", "a survivor who dies ends the pick")
survivor.dead = false
-- A new pick replaces the old, and closing all lets go quietly.
local first = {}
picker = AreaPicker.start(0, function(area) first[#first + 1] = area or "none" end)
AreaPicker.start(0, function() end)
eq(first[1], "none", "starting again cancels the one in progress")
AreaPicker.closeAll()
check(AreaPicker.open[0] == nil, "closeAll leaves none")
eq(D.speedTouched, nil, "it never touches the game's speed")
S.pass("logistics area picker")
