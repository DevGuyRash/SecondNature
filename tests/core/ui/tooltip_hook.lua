-- UI/Tooltip's wrap of ISToolTipInv.render against doubles of the game's tooltip panel: the card stands in for the tooltip
-- (where it should), the game's tooltip draws when the card cannot, the wrap stays outermost over a mod that wraps at game
-- start, and boxes another mod draws beside the tooltip are measured against its final size. The card, its sections and the
-- reading of other mods' lines are the real ones; only what the card reads from the game (its stats) is a double. Expected values come from the game's own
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

-- What the card reads from the game is a double: every item has one row, unless the test says the game's stats fail.
package.loaded[P .. "Stats"] = { title = function() return "Item" end,
    card = function()
        if f.statsFail then error("the stats cannot be read") end
        return { title = "Item", summary = {}, notes = {}, folded = 0, groups = { { name = "Stats", rows = { { label = "Weight", text = "1" } } } } }
    end }
package.loaded[P .. "Catalog"] = { call = function() return nil end }
package.loaded[P .. "Formulas"] = { durabilityHitPoints = function() return nil end }

local Log = S.fresh("SecondNature/Core/Runtime/Log")
local Hooks = S.fresh("SecondNature/Core/Runtime/Hooks")
S.fresh(P .. "Sections")
S.fresh(P .. "Lines")
local Card = S.fresh(P .. "Card")
local Tooltip = S.fresh("SecondNature/Core/UI/Tooltip")

local base = ISToolTipInv.render
local function fixture()
    f = { now = 100000, only = true, players = { [0] = { getPrimaryHandItem = function() end, getSecondaryHandItem = function() end } } }
    ISToolTipInv.render = base
    Card.forget()
    for _, id in ipairs({ "food", "a" }) do Tooltip.removeSection("mod", id) end
end
local function tick() game.fire("OnTick") end

local function newTip()
    local tip = { item = { class = "InventoryItem" }, width = 100, height = 50, x = 0, y = 0, boxes = {}, backgroundColor = { r = 0, g = 0, b = 0, a = 0.8 }, borderColor = { r = 1, g = 1, b = 1, a = 1 },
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
    -- The card draws one border; the game's own tooltip double draws none.
    function tip:drawRectBorder(x, y) self.cards, self.cardX, self.cardY = (self.cards or 0) + 1, x, y end
    function tip:drawText() end
    function tip:drawTextRight() end
    return tip
end

local passed = 0
local function test(name, run)
    fixture()
    run()
    passed = passed + 1
    S.pass(name)
end

test("install wraps the tooltip's render through Hooks and hands the card the caller's choices, which later calls keep", function()
    local enabled, only = function() return true end, function() return false end
    Tooltip.install({ enabled = enabled, only = only })
    check(ISToolTipInv.render ~= base, "render is wrapped")
    eq(Card.options.enabled, enabled, "enabled choice passed on")
    eq(Card.options.only, only, "only choice passed on")
    local tip = newTip()
    ISToolTipInv.render(tip)
    eq(tip.rendered, 1, "the game's own render ran underneath")
    eq(tip.cards, 1, "and the card is shown beside it")
    -- Another install changes nothing: the same wrapper, still one layer, and the choices it does not repeat stay.
    local wrapper = ISToolTipInv.render
    Tooltip.install()
    eq(ISToolTipInv.render, wrapper, "installed again: the same wrapper, not a second layer")
    eq(Card.options.enabled, enabled, "an install with no choices keeps them")
    eq(Card.options.only, only, "both")
    local other = function() return false end
    Tooltip.configure({ only = other })
    eq(Card.options.only, other, "configure changes the one it names")
    eq(Card.options.enabled, enabled, "and leaves the other as it was")
end)

test("where the card stands in for the tooltip, the tooltip is not drawn and the card goes where it would have been", function()
    Tooltip.install({ only = function() return f.only end })
    local tip = newTip()
    ISToolTipInv.render(tip)
    -- The stand-in takes the game's spot (24 past the pointer at 200, 150) with no size, so nothing sits under the pointer
    -- to take the hover, and tells the card to keep off the 48-pixel square around the pointer.
    check(not tip.rendered, "the game's tooltip is not drawn")
    check(tip.secondNature.lines ~= nil, "what other mods add is read for the card")
    eq(tip.cards, 1, "the card is drawn once")
    eq(tip.x, 224, "x 24 past the pointer")
    eq(tip.y, 174, "y 24 past the pointer")
    check(tip.width == 0 and tip.height == 0, "no size")
    check(not tip.secondNature.up, "not hanging")
    eq(tip.secondNature.left, -48, "the card keeps off the square on the left")
    eq(tip.secondNature.above, -48, "and above")
    -- For the player the tooltip's owner names: no such player, no card.
    local stranger = newTip()
    stranger.owner = { player = 1 }
    ISToolTipInv.render(stranger)
    check(stranger.rendered == 1 and (stranger.cards or 0) == 0, "player 1 is not in the game: the game's tooltip")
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
    Card.forget()
    f.statsFail = true
    ISToolTipInv.render(tip)
    eq(tip.rendered, 1, "the tooltip draws when the card cannot")
    f.statsFail = nil
    -- Where the card cannot stand in, the game's tooltip draws as before, with the card beside it.
    Card.forget()
    f.only = false
    tip.width, tip.height = 100, 50
    ISToolTipInv.render(tip)
    check(tip.rendered == 2 and not tip.secondNature.up, "the game's tooltip draws")
    check(tip.secondNature.lines == nil, "beside the tooltip, which shows them, other mods' lines are neither read nor added")
end)

test("a section meant to replace or sit below the tooltip works with the item card off, and the card's own rows stay off", function()
    f.cardOn = false
    Tooltip.install({ enabled = function() return f.cardOn end })
    Tooltip.section("mod", "food", function(item)
        if f.food == "off" then return nil end
        return { mode = f.food, { note = "Nutrition" } }
    end)
    local function draws(tip) return tip.cards or 0 end
    -- Below: the game's tooltip, and the section's rows in a card of their own after it.
    f.food = "below"
    local tip = newTip()
    ISToolTipInv.render(tip)
    check(tip.rendered == 1 and draws(tip) == 1, "the game's tooltip, then one card of the section's rows: the card is off")
    -- Underneath the 100 x 50 tooltip at 0, 0 on the 1000 x 600 screen: at its left edge, 4 below its bottom (50 + 4).
    check(tip.cardX == 0 and tip.cardY == 54, "the rows' card goes underneath the tooltip: " .. tip.cardX .. ", " .. tip.cardY)
    -- No room underneath (a tooltip 590 tall): beside it on the right, 4 past its right edge (100 + 4).
    Card.forget()
    tip = newTip()
    tip.height = 590
    ISToolTipInv.render(tip)
    check(tip.cardX == 104 and tip.cardY == 0, "without room underneath, beside it: " .. tip.cardX .. ", " .. tip.cardY)
    Card.forget()
    -- Replace: the section's card in the tooltip's place, the game's tooltip not drawn.
    Card.forget()
    f.food = "replace"
    tip = newTip()
    ISToolTipInv.render(tip)
    check(not tip.rendered and draws(tip) == 1, "the game's tooltip is not drawn, the section's card is")
    eq(tip.x, 224, "where the tooltip would have been")
    -- Off for this item (the module's own setting): the game's tooltip alone.
    Card.forget()
    f.food = "off"
    tip = newTip()
    ISToolTipInv.render(tip)
    check(tip.rendered == 1 and draws(tip) == 0, "nothing of the section")
    -- The card on: "below" rows join it, "replace" rows still stand alone and the item card is not drawn for that item.
    f.cardOn = true
    Card.forget()
    f.food = "below"
    tip = newTip()
    ISToolTipInv.render(tip)
    check(not tip.rendered and draws(tip) == 1, "one card, standing in, with the section's rows on it")
    Card.forget()
    f.food = "replace"
    tip = newTip()
    ISToolTipInv.render(tip)
    check(not tip.rendered and draws(tip) == 1, "one card: the section's, not the item card and the section's both")
end)

test("a caller that only adds sections leaves the item card off until a caller gives its choice, before or after", function()
    local kept = Card.options.enabled
    Card.options.enabled = nil
    Tooltip.install({ card = false })
    eq(type(Card.options.enabled), "function", "a choice is made for the card")
    eq(Card.options.enabled(), false, "and it is off")
    Tooltip.section("mod", "food", function() return { mode = "below", { note = "Nutrition" } } end)
    local tip = newTip()
    ISToolTipInv.render(tip)
    check(tip.rendered == 1 and (tip.cards or 0) == 1, "the game's tooltip and the section's rows after it: no item card")
    local mine = function() return true end
    Tooltip.install({ enabled = mine })
    eq(Card.options.enabled, mine, "a caller that gives the choice later has it")
    Tooltip.install({ card = false })
    eq(Card.options.enabled, mine, "and a sections-only install after it leaves it")
    Card.options.enabled = kept
end)

test("a switched-off module's sections are not asked, and a card kept for them is made again", function()
    Tooltip.install()
    local asked = 0
    Tooltip.section("mod", "a", function() asked = asked + 1; return { { note = "mod row" } } end)
    local item = { class = "InventoryItem" }
    local model = Card.model(item, 0, nil, true, nil)
    eq(#model.groups, 2, "the card's stats and the section")
    eq(asked, 1, "asked once")
    Hooks.off("mod")
    local off = Card.model(item, 0, nil, true, nil)
    eq(#off.groups, 1, "the module is off: the same item within half a second has only the stats")
    eq(asked, 1, "and the section was not asked")
    Hooks.enable("mod")
    eq(#Card.model(item, 0, nil, true, nil).groups, 2, "on again: back")
    eq(asked, 2, "asked again")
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
    Tooltip.install({ only = function() return false end })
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
    Tooltip.install({ only = function() return false end })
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
    Tooltip.install({ only = function() return false end })
    local tip = newTip()
    local wrapped = ISToolTipInv.render
    ISToolTipInv.render = function() error("the game's tooltip failed") end
    game.fire("OnGameStart"); tick()
    local ok, failure = pcall(ISToolTipInv.render, tip)
    check(not ok and tostring(failure):find("the game's tooltip failed", 1, true), "the game's error reaches the caller")
    check(not Log.resting("tooltip.card"), "the card's site is not resting")
    eq((tip.secondNature or {}).rendering, nil, "and the render flag is cleared")
end)

test("Tooltip.forget, and each game start, drop the kept card", function()
    Tooltip.install()
    local reads = 0
    package.loaded[P .. "Stats"].card = function()
        reads = reads + 1
        return { title = "Item", summary = {}, notes = {}, folded = 0, groups = { { name = "Stats", rows = { { label = "Weight", text = "1" } } } } }
    end
    local item = { class = "InventoryItem" }
    Card.model(item, 0, nil, true, nil)
    Card.model(item, 0, nil, true, nil)
    eq(reads, 1, "kept")
    Tooltip.forget()
    Card.model(item, 0, nil, true, nil)
    eq(reads, 2, "forgotten: read again")
    game.fire("OnGameStart")
    Card.model(item, 0, nil, true, nil)
    eq(reads, 3, "a new game forgets it too")
end)

test("the wrap goes outside a mod that short-circuits the tooltip after a second game start", function()
    Tooltip.install()
    game.fire("OnGameStart")
    tick()
    -- The second world: the card is already outermost when the game starts, and a mod then wraps over it before the first tick.
    game.fire("OnGameStart")
    local wrapped = ISToolTipInv.render
    ISToolTipInv.render = function(self, ...)
        self.fullDrawn = true
    end
    tick()
    local tip = newTip()
    ISToolTipInv.render(tip)
    eq(tip.cards, 1, "the card still draws: it went back outside the mod that never calls what it wraps")
    check(tip.fullDrawn and wrapped, "after the mod's own tooltip, which does not call what it wraps")
end)

S.pass(passed .. " tooltip hook cases")
