-- UI/Tooltip's wrap of ISToolTipInv.render against doubles of the game's tooltip panel: the card stands in for the tooltip
-- (where it should), the game's tooltip draws when the card cannot, the wrap stays outermost over a mod that wraps at game
-- start, and boxes another mod draws beside the tooltip are measured against its final size. The card and the reading of
-- other mods' lines have their own suites; here they only record being asked. Expected values come from the game's own
-- ISToolTipInv.render (read in media/lua/client/ISUI/ISToolTipInv.lua): it puts its tooltip 24 past the pointer and keeps it
-- off the 48-pixel square around the pointer.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = S.load("core/ui/tooltip_support.lua")
local eq, check = S.eq, S.check
next = nil -- Kahlua has none

S.game()
local game = S.events({ "OnGameStart", "OnTick" })
T.theme {}
local P = "SecondNature/Core/UI/Tooltip/"

local f
function getTimestampMs() return f and f.now or 0 end
function getMouseX() return 200 end
function getMouseY() return 150 end
function getCore() return { getScreenWidth = function() return 1000 end, getScreenHeight = function() return 600 end } end
function instanceof(object, class) return type(object) == "table" and object.class == class end
function getSpecificPlayer(index) return f.players[index] end
package.loaded["ISUI/ISToolTipInv"] = true
ISToolTipInv = { render = function(tip) tip.rendered = (tip.rendered or 0) + 1 end }
ISContextMenu = { instance = { visibleCheck = false } }

-- The item card beside the tooltip has its own suite; here it only records being asked.
package.loaded[P .. "Card"] = { options = {}, show = function(tip, owner)
        tip.cards = (tip.cards or 0) + 1
        tip.cardOwner = owner
        if tip.cardFails then error("the card cannot draw") end
        return true
    end,
    replaces = function(tip) return tip.cardReplaces == true end, mayReplace = function(tip) return tip.cardReplaces == true end,
    forget = function() f.forgotten = (f.forgotten or 0) + 1 end, install = function() f.installed = (f.installed or 0) + 1 end }
-- Reading other mods' lines has its own suite; here it only records being asked, with what the card is given.
package.loaded[P .. "Lines"] = { active = function() return false end,
    read = function(tip) tip.linesRead = (tip.linesRead or 0) + 1; return { lines = { { label = "Theirs" } } } end }

local Log = S.fresh("SecondNature/Core/Runtime/Log")
local Hooks = S.fresh("SecondNature/Core/Runtime/Hooks")
S.fresh(P .. "Sections")
local Tooltip = S.fresh("SecondNature/Core/UI/Tooltip")
local Card = package.loaded[P .. "Card"]

local base = ISToolTipInv.render
local function fixture()
    f = { now = 100000, players = {}, installed = 0 }
    ISToolTipInv.render = base
end
local function tick() game.fire("OnTick") end

local function newTip()
    local tip = { item = { class = "InventoryItem" }, width = 100, height = 50, x = 0, y = 0, boxes = {}, backgroundColor = {}, borderColor = {},
        followMouse = true, owner = { player = 0 } }
    function tip:isVisible() return true end
    function tip:getX() return self.x end
    function tip:getY() return self.y end
    function tip:setX(v) self.x = v end
    function tip:setY(v) self.y = v end
    function tip:setWidth(v) self.width = v end
    function tip:setHeight(v) self.height = v end
    function tip:getAbsoluteX() return self.x end
    function tip:getAbsoluteY() return self.y end
    function tip:drawRect(x, y) self.boxes[#self.boxes + 1] = y end
    function tip:drawRectBorder() end
    function tip:drawText() end
    return tip
end

local passed = 0
local function test(name, run)
    fixture()
    run()
    passed = passed + 1
    S.pass(name)
end

test("install wraps the tooltip's render through Hooks, builds the links at game start, and hands the card the caller's choices", function()
    local enabled, only = function() return true end, function() return false end
    Tooltip.install({ enabled = enabled, only = only })
    check(ISToolTipInv.render ~= base, "render is wrapped")
    eq(Card.options.enabled, enabled, "enabled choice passed on")
    eq(Card.options.only, only, "only choice passed on")
    eq(f.installed, 1, "the card installed its own game-start work")
    local tip = newTip()
    ISToolTipInv.render(tip)
    eq(tip.rendered, 1, "the game's own render ran underneath")
    eq(tip.cards, 1, "and the card is shown beside it")
    -- Another install changes nothing: the same wrapper, still one layer.
    local wrapper = ISToolTipInv.render
    Tooltip.install()
    eq(ISToolTipInv.render, wrapper, "installed again: the same wrapper, not a second layer")
    eq(Card.options.enabled, nil, "an install with no choices clears them: the card's defaults (on) apply")
    Tooltip.install({ enabled = enabled, only = only })
end)

test("where the card stands in for the tooltip, the tooltip is not drawn and the card goes where it would have been", function()
    Tooltip.install()
    local tip = newTip()
    tip.cardReplaces = true
    ISToolTipInv.render(tip)
    -- The stand-in takes the game's spot (24 past the pointer at 200, 150) with no size, so nothing sits under the pointer
    -- to take the hover, and tells the card to keep off the 48-pixel square around the pointer.
    check(not tip.rendered, "the game's tooltip is not drawn")
    eq(tip.linesRead, 1, "what other mods add is read for the card")
    eq(tip.secondNature.lines.lines[1].label, "Theirs", "and handed to it")
    eq(tip.cards, 1, "the card is drawn once")
    eq(tip.x, 224, "x 24 past the pointer")
    eq(tip.y, 174, "y 24 past the pointer")
    check(tip.width == 0 and tip.height == 0, "no size")
    check(not tip.secondNature.up, "not hanging")
    eq(tip.secondNature.left, -48, "the card keeps off the square on the left")
    eq(tip.secondNature.above, -48, "and above")
    eq(tip.cardOwner, 0, "for the player the tooltip's owner names")
    -- A tooltip its owner placed stays where it was put.
    tip.followMouse, tip.x, tip.y = false, 40, 60
    ISToolTipInv.render(tip)
    check(tip.x == 40 and tip.y == 60 and tip.width == 0 and not tip.rendered and not tip.secondNature.up, "left where it was put")
    -- A controller's tooltip hangs above its window from the anchor; the card is told to hang too.
    tip.anchorBottomLeft = { x = 300, y = 400 }
    ISToolTipInv.render(tip)
    check(tip.x == 300 and tip.y == 400 and tip.secondNature.up == true and not tip.rendered, "hangs from the anchor")
    tip.anchorBottomLeft, tip.followMouse = nil, true
    -- A card that fails to draw leaves the game's tooltip, not nothing.
    tip.cardFails = true
    ISToolTipInv.render(tip)
    eq(tip.rendered, 1, "the tooltip draws when the card cannot")
    tip.cardFails = nil
    -- Where the card cannot stand in, the game's tooltip draws as before, with the card beside it.
    local reads = tip.linesRead
    tip.cardReplaces, tip.width, tip.height = false, 100, 50
    ISToolTipInv.render(tip)
    check(tip.rendered == 2 and not tip.secondNature.up, "the game's tooltip draws")
    check(tip.linesRead == reads and tip.secondNature.lines == nil, "beside the tooltip, which shows them, they are neither read nor added")
end)

test("a mod that wraps the tooltip at game start and draws some itself still gets the card, once", function()
    Tooltip.install()
    local tip = newTip()
    -- As a mod's own tooltip: drawn by the mod, without calling what it wraps. It wraps at game start, after the card.
    local wrapped = ISToolTipInv.render
    ISToolTipInv.render = function(self, ...)
        if self.full then self.fullDrawn = true; return end
        return wrapped(self, ...)
    end
    tip.full = true
    ISToolTipInv.render(tip)
    check(tip.fullDrawn and (tip.cards or 0) == 0, "before the first tick the mod's own tooltip hides the card")
    tick()
    ISToolTipInv.render(tip)
    eq(tip.cards, 1, "after it the card wraps outside the mod and draws")
    tip.full, tip.cards = nil, 0
    ISToolTipInv.render(tip)
    eq(tip.cards, 1, "a tooltip the mod passes on gets one card, not one per layer")
    local again = ISToolTipInv.render
    game.fire("OnGameStart")
    tick()
    eq(ISToolTipInv.render, again, "already outermost at game start: not wrapped again")
    -- Another mod wraps at the next game start too: the card goes outside it again.
    local outer = ISToolTipInv.render
    ISToolTipInv.render = function(self, ...) return outer(self, ...) end
    local theirs = ISToolTipInv.render
    game.fire("OnGameStart")
    check(ISToolTipInv.render ~= theirs, "a wrapper put over it since is gone over at game start")
    tick()
    tip.cards = 0
    ISToolTipInv.render(tip)
    eq(tip.cards, 1, "still one card")
end)

test("a switched-off module's wrapper passes the tooltip straight through", function()
    Tooltip.install()
    local tip = newTip()
    Hooks.off("core")
    ISToolTipInv.render(tip)
    check(tip.rendered == 1 and (tip.cards or 0) == 0, "the game's tooltip alone")
    Hooks.enable("core")
    ISToolTipInv.render(tip)
    eq(tip.cards, 1, "back on: the card")
end)

test("a box another mod draws beside the tooltip is measured, and the card is told how far it reaches", function()
    Tooltip.install()
    local tip = newTip()
    local ownDraw = tip.drawRect
    -- As a mod's supplement: its own box under the tooltip, 40 tall and 160 wide, without growing the tooltip.
    local wrapped = ISToolTipInv.render
    ISToolTipInv.render = function(self, ...) wrapped(self, ...); self:drawRect(0, self.height, 160, 40) end
    game.fire("OnGameStart"); tick()
    ISToolTipInv.render(tip)
    eq(tip.boxes[1], 50, "the mod's box under the tooltip")
    eq(tip.secondNature.right, 160, "the card is told the mod's box reaches 160 to the right")
    eq(tip.secondNature.below, 90, "and 90 down")
    eq(rawget(tip, "drawRect"), ownDraw, "the panel's own drawRect is back")
end)

test("boxes are measured against the tooltip's final size, which can change while it renders", function()
    Tooltip.install()
    local tip = newTip()
    -- The game resizes the tooltip for its new item while it renders.
    local size = { 100, 100 }
    local wrapped = ISToolTipInv.render
    ISToolTipInv.render = function(self, ...) self.width, self.height = size[1], size[2]; return wrapped(self, ...) end
    game.fire("OnGameStart"); tick()
    ISToolTipInv.render(tip)
    eq(tip.secondNature.below, 100, "grown from 50 to 100: nothing outside it, so it reaches 100")
    -- A reused tooltip that shrinks and then has a box drawn under it by another mod.
    local inner = ISToolTipInv.render
    ISToolTipInv.render = function(self, ...) inner(self, ...); self:drawRect(0, self.height, 160, 40) end
    game.fire("OnGameStart"); tick()
    size = { 120, 50 }
    tip.boxes = {}
    ISToolTipInv.render(tip)
    eq(tip.secondNature.below, 90, "shrunk to 50 with a 40-tall box under it: the card goes past 90")
end)

test("a failure in the game's own render reaches the caller, and the card is not blamed for it", function()
    Tooltip.install()
    local tip = newTip()
    local wrapped = ISToolTipInv.render
    ISToolTipInv.render = function() error("the game's tooltip failed") end
    game.fire("OnGameStart"); tick()
    local ok, failure = pcall(ISToolTipInv.render, tip)
    check(not ok and tostring(failure):find("the game's tooltip failed", 1, true), "the game's error reaches the caller")
    check(not Log.resting("tooltip.card"), "the card's site is not resting")
    eq((tip.secondNature or {}).rendering, nil, "and the render flag is cleared")
end)

test("Tooltip.forget drops the kept card", function()
    Tooltip.forget()
    eq(f.forgotten, 1, "the card's kept model is dropped")
end)

S.pass(passed .. " tooltip hook cases")
