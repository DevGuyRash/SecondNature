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
--                                                card = false        the caller only adds sections: the wrap goes in, and
--                                                                    the item card stays off until a caller gives `enabled`
--                                                                    (before or after), so a module's sections never switch
--                                                                    the item card on
--   Tooltip.configure(opts)                    changes the choices the call names (the others stay), without installing
--   Tooltip.section(module, id, fn[, opts])    adds (or replaces) a section: fn(item, character, ctx) returns rows as data
--                                              (see Tooltip/Sections for the rows and the modes "card", "below" and
--                                              "replace"); opts.order, opts.title, opts.mode. A section of a module that has been
--                                              switched off is not asked
--   Tooltip.removeSection(module, id)
--   Tooltip.forget()                           drops the kept card (a new world; install does it at each game start)
--
-- The card reads the game and names no other mod. What other mods add to the game's tooltip is read without naming any
-- (Tooltip/Lines) and goes on the card in a group of its own, under the sections. The core's own wrappers of the tooltip are
-- not read as another mod's. Built from the former item card of the loot mod and its tooltip reading; the section API is what
-- that card's open idea asked for.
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
local function ownerOf(tip)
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
local function measure(tip, boxes)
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
local function standIn(tip)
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

-- The wrapper. A section that replaces the tooltip for this item takes its place. Otherwise, where the card stands in, the card
-- goes where the tooltip would have been and nothing else draws it; if the card fails to draw, the tooltip draws after all.
-- Otherwise the tooltip draws and the card goes beside it, or, with the card off, the rows meant to go below the tooltip.
local function render(nextFn, tip, ...)
    local mine = mineOf(tip)
    -- A tooltip drawn inside a read of another's is drawn as it is, and read for nothing.
    if mine.rendering or Lines.active() then return nextFn(tip, ...) end
    local owner = ownerOf(tip)
    local read = Log.guard("tooltip.sections", Card.read, tip, owner)
    if read and #read.replace > 0 then
        standIn(tip)
        if Log.guard("tooltip.replace", Card.showGroups, tip, owner, read.replace) == true then return end
    end
    -- What other mods add to the tooltip goes on the card that stands in for it.
    mine.lines = nil
    if Log.guard("tooltip.mayReplace", Card.mayReplace, tip, owner) == true then
        local ok, found = pcall(Lines.read, tip, nextFn, owner, ...)
        if ok then
            mine.lines = found
        elseif type(found) == "string" then
            -- A fault of the card's own reading is logged. Anything else came out of the game's tooltip or another mod's wrapper
            -- under it (Hooks marks it with a table): not the card's, and it reaches the caller when the tooltip draws below.
            Log.guard("tooltip.read", error, found, 0)
        end
    end
    if Log.guard("tooltip.replaces", Card.replaces, tip, owner) == true then
        standIn(tip)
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
    measure(tip, boxes)
    mine.rendering = nil
    if not ok then error(failure, 0) end
    if Log.guard("tooltip.card", Card.show, tip, ownerOf(tip)) ~= true and read and #read.below > 0 then
        Log.guard("tooltip.below", Card.showGroups, tip, ownerOf(tip), read.below, "below")
    end
end

local function hook()
    if not ISToolTipInv then return end
    Hooks.wrap("core", ISToolTipInv, "render", render, { outermost = true, id = "tooltip.render" })
end

-- Changes the choices the call names; what it leaves out stays as it was.
function Tooltip.configure(opts)
    opts = opts or {}
    if opts.enabled ~= nil then Card.options.enabled = opts.enabled end
    if opts.only ~= nil then Card.options.only = opts.only end
end

local function off() return false end

-- Tooltip replacements load after this file, so the wrap is made when the game starts (and again on the next tick, by
-- Hooks, so it stays outside whatever another mod wrapped at game start). A new world starts with no card kept.
function Tooltip.install(opts)
    if opts and opts.card == false and Card.options.enabled == nil then Card.options.enabled = off end
    Tooltip.configure(opts)
    Hooks.on("core", "OnGameStart", function()
        Tooltip.forget()
        hook()
    end, "tooltip.hook")
    hook()
    Card.install()
end

function Tooltip.section(module, id, fn, opts) return Sections.add(module, id, fn, opts) end

function Tooltip.removeSection(module, id) return Sections.remove(module, id) end

function Tooltip.forget() Card.forget() end

return Tooltip
