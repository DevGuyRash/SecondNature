-- The item card that stands in for the game's item tooltip, with sections modules add.
--
--   Tooltip.install(opts)                      puts the card in: wraps ISToolTipInv.render through Hooks (module "core",
--                                              outermost, so it draws after every other mod's wrapper) at game start and
--                                              again on the next tick, and builds the gun/magazine/part links once at
--                                              game start. Safe to call again. opts, all optional, are the caller's
--                                              choices (the Settings service passes its own):
--                                                enabled(character)  draw the card at all (default true)
--                                                only(character)     the card stands in for the game's tooltip and the
--                                                                    other mods' lines go on it (default true); false
--                                                                    draws it beside the game's tooltip
--   Tooltip.configure(opts)                    the same choices, without installing
--   Tooltip.section(module, id, fn[, opts])    adds (or replaces) a section: fn(item, character, ctx) returns rows as data
--                                              (see Tooltip/Sections for the rows); opts.order, opts.title
--   Tooltip.removeSection(module, id)
--   Tooltip.forget()                           drops the kept card (a new world)
--
-- The card reads the game and names no other mod. What other mods add to the game's tooltip is read without naming any
-- (Tooltip/Lines) and goes on the card in a group of its own, under the sections.
-- Built from LootBox's item card (ItemCard and its stats, formulas, links, slots and catalog), its tooltip reading
-- (TooltipLines) and the tooltip hook in its storage view; the section API is what that card's open idea asked for.
require "ISUI/ISToolTipInv"
local Log = require "SecondNature/Core/Runtime/Log"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Card = require "SecondNature/Core/UI/Tooltip/Card"
local Sections = require "SecondNature/Core/UI/Tooltip/Sections"
local Lines = require "SecondNature/Core/UI/Tooltip/Lines"

local Tooltip = {}

-- Whose tooltip it is. Inventory panes keep the player's number in owner.player, the hotbar and the equipped-item panel
-- in owner.playerNum, and the crafting window's item list, fluid bars and trading keep the player itself in owner.player.
local function playerIndex(value)
    local kind = type(value)
    if kind == "number" then return value end
    if (kind == "userdata" or kind == "table") and value.getPlayerNum then return value:getPlayerNum() end
end

-- An owner that names no player (a crafting output image drawn by another mod) leaves the character the game's tooltip
-- was given.
function Tooltip.ownerOf(tip)
    local owner, native = tip.owner, tip.tooltip
    return owner and (playerIndex(owner.player) or playerIndex(owner.playerNum))
        or native and native.getCharacter and playerIndex(native:getCharacter()) or 0
end

local function mineOf(tip)
    local mine = tip.secondNature
    if not mine then
        mine = {}
        tip.secondNature = mine
    end
    return mine
end

-- How far boxes drawn outside the tooltip reach: below, above, left and right of it, against its final size. Boxes
-- inside it are its own.
function Tooltip.measure(tip, boxes)
    local width, height = tip.width or 0, tip.height or 0
    local below, above, left, right = height, 0, 0, width
    for _, box in ipairs(boxes) do
        local x, y, w, h = box[1], box[2], box[3], box[4]
        local outside = y >= height or y + h <= 0 or x >= width or x + w <= 0
        if outside then
            if y >= height then below = math.max(below, y + h) end
            if y + h <= 0 then above = math.min(above, y) end
            left, right = math.min(left, x), math.max(right, x + w)
        end
    end
    local mine = mineOf(tip)
    mine.below, mine.above, mine.left, mine.right = below, above, left, right
end

-- Where the game puts its tooltip (ISToolTipInv.render), for the card to stand in, with no size: a panel under the
-- pointer would take the hover from the window. Beside the pointer, the card keeps off the square the game keeps its
-- tooltip off (24 each way around the pointer), so it never covers it. Hanging above its window (a controller's), the
-- card hangs too.
function Tooltip.standIn(tip)
    local x, y, clear = getMouseX() + 24, getMouseY() + 24, 48
    if not tip.followMouse then
        x, y, clear = tip:getX(), tip:getY(), 0
        if tip.anchorBottomLeft then x, y = tip.anchorBottomLeft.x, tip.anchorBottomLeft.y end
    end
    tip:setX(x)
    tip:setY(y)
    tip:setWidth(0)
    tip:setHeight(0)
    local mine = mineOf(tip)
    mine.below, mine.above, mine.left, mine.right = 0, -clear, -clear, 0
    mine.up = not tip.followMouse and tip.anchorBottomLeft ~= nil
end

-- The wrapper. In place of the tooltip, the card goes where it would have been and nothing else draws it; if the card
-- fails to draw, the tooltip draws after all. Otherwise the tooltip draws and the card goes beside it.
local function render(nextFn, tip, ...)
    local mine = mineOf(tip)
    -- A tooltip drawn inside a read of another's is drawn as it is, and read for nothing.
    if mine.rendering or Lines.active() then return nextFn(tip, ...) end
    local owner = Tooltip.ownerOf(tip)
    -- What other mods add to the tooltip goes on the card that stands in for it.
    mine.lines = nil
    if Log.guard("tooltip.mayReplace", Card.mayReplace, tip, owner) == true then
        mine.lines = Log.guard("tooltip.read", Lines.read, tip, nextFn, owner, ...)
    end
    if Log.guard("tooltip.replaces", Card.replaces, tip, owner) == true then
        Tooltip.standIn(tip)
        if Log.guard("tooltip.card", Card.show, tip, owner) == true then return end
    end
    mine.up, mine.lines = nil, nil
    mine.rendering = true
    -- Another mod may draw its own box beside the tooltip, which the tooltip's size does not count. Every box drawn while
    -- it renders is noted, then set against the tooltip's final size, so the card goes past such boxes rather than over them.
    local own = rawget(tip, "drawRect")
    local boxes = {}
    tip.drawRect = function(panel, x, y, w, h, ...)
        if type(x) == "number" and type(y) == "number" and type(w) == "number" and type(h) == "number" then
            boxes[#boxes + 1] = { x, y, w, h }
        end
        return (own or ISToolTipInv.drawRect or ISUIElement.drawRect)(panel, x, y, w, h, ...)
    end
    local ok, failure = pcall(nextFn, tip, ...)
    tip.drawRect = own
    Tooltip.measure(tip, boxes)
    mine.rendering = nil
    if not ok then error(failure, 0) end
    Log.guard("tooltip.card", Card.show, tip, Tooltip.ownerOf(tip))
end

local function hook()
    if not ISToolTipInv then return end
    Hooks.wrap("core", ISToolTipInv, "render", render, { outermost = true, id = "tooltip.render" })
end

function Tooltip.configure(opts)
    opts = opts or {}
    Card.options.enabled, Card.options.only = opts.enabled, opts.only
end

-- Tooltip replacements load after this file, so the wrap is made when the game starts (and again on the next tick, by
-- Hooks, so it stays outside whatever another mod wrapped at game start).
function Tooltip.install(opts)
    Tooltip.configure(opts)
    Hooks.on("core", "OnGameStart", hook, "tooltip.hook")
    hook()
    Card.install()
end

function Tooltip.section(module, id, fn, opts) return Sections.add(module, id, fn, opts) end

function Tooltip.removeSection(module, id) return Sections.remove(module, id) end

function Tooltip.forget() Card.forget() end

-- For the tests and for the modules that read a section's rows back.
Tooltip.render = render

return Tooltip
