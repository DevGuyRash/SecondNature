-- What an item does for one character, stat by stat, and how that changes from
-- what it would replace. Each stat in Catalog reads the game's own numbers
-- through the methods the item has, so any item with those methods gets the
-- row, modded ones included; nothing here names an item. Slots finds what
-- an item would replace; Card draws the result. The rows' colours by what
-- matters to the character now are one table here (Stats.rules).
local Catalog = require "SecondNature/Core/UI/Tooltip/Catalog"
local Slots = require "SecondNature/Core/UI/Tooltip/Slots"
local F = require "SecondNature/Core/UI/Tooltip/Formulas"
local Capacity = require "SecondNature/Core/Items/Capacity"
local ContainerKey = require "SecondNature/Core/Items/ContainerKey"
local Sort = require "SecondNature/Core/Lang/Sort"
local Num = require "SecondNature/Core/Lang/Num"

local Stats = { SUMMARY = 3, EPSILON = 1e-6, LIST = 6 }

local function matches(item, kind, itemKind)
    if type(kind) == "string" then return kind == itemKind end
    if type(kind) == "table" then
        for _, name in ipairs(kind) do if name == itemKind then return true end end
        return false
    end
    return Catalog.is(item, kind)
end

-- Reads a stat, or nil when the item lacks what it needs or the game refuses.
local function read(stat, item, ctx, itemKind)
    if not stat.value or stat.kind and not matches(item, stat.kind, itemKind) then return nil end
    local ok, value = pcall(stat.value, item, ctx)
    if not ok or value == nil then return nil end
    if type(value) == "number" and value ~= value then return nil end
    return value
end

local function same(a, b, stat)
    if stat and stat.equal and a ~= nil and b ~= nil then return stat.equal(a, b) end
    if type(a) == "number" and type(b) == "number" then return math.abs(a - b) <= Stats.EPSILON * math.max(1, math.abs(a), math.abs(b)) end
    return a == b
end

local function neutral(stat, value)
    if value == nil then return true end
    if stat.empty then return stat.empty(value) end
    if stat.neutral == nil then return false end
    return same(value, stat.neutral)
end

-- Fills values with what the item has; several items are combined into one.
local function readStats(item, ctx, itemKind, values, combine)
    for _, stat in ipairs(Catalog.stats) do
        local value = read(stat, item, ctx, itemKind)
        if value ~= nil then
            if combine then values[stat] = Catalog.combine(stat, values[stat], value) else values[stat] = value end
        end
    end
end

local function text(stat, value, item, ctx)
    if value == nil then return "-" end
    if stat.text then return stat.text(value, item, ctx) end
    if stat.list and type(value) == "table" then
        local words = {}
        for _, entry in ipairs(value) do words[#words + 1] = entry.text end
        return table.concat(words, ", ")
    end
    return Catalog.format(value, stat.unit)
end

-- The top of a stat's bar: its `bar` (a number, or a function of the item), or with `true` the larger of the two values.
local function top(stat, mine, other, item, ctx)
    local size = type(stat.bar) == "function" and stat.bar(item, ctx) or stat.bar
    if size == true then size = math.max(mine, type(other) == "number" and other or 0) end
    if type(size) == "number" and size > 0 then return size end
    return nil
end

-- What matters now ---------------------------------------------------------
-- Which rows are coloured by the character's own state, and how: `Stats.rules`, one function for each stat id. A rule is given
-- the colour the row has on its own (a palette name or nil) and returns the one to show. Three things hold for all of them: a
-- "warn" or "bad" is never made less (`worse`), so what a food or an item warns of stays; a reading the game cannot give
-- (`F.moodle` is nil: no character, or a moodle this build lacks) leaves the row as it was; and a rule that fails leaves the row
-- as it was. The levels are the game's: a moodle's level 1 is the first at which it shows on screen, and what fits is
-- Core/Items/Capacity's answer, which asks the game's own `hasRoomFor`.
Stats.LOW = { { 0.25, "bad" }, { 0.5, "warn" } }  -- a share of its condition that is left
Stats.NEAR = { { 6, "bad" }, { 24, "warn" } }      -- game hours until it spoils

local RANK = { warn = 1, bad = 2 }
local function worse(a, b) return (RANK[b] or 0) > (RANK[a] or 0) and b or a end

-- The tone of the first step a value is at or under.
local function step(value, steps)
    if type(value) ~= "number" then return nil end
    for _, entry in ipairs(steps) do
        if value <= entry[1] then return entry[2] end
    end
    return nil
end

-- A relief is lit while the character feels the need, and plain once it does not.
local function relieves(moodle)
    return function(tone, _, _, ctx)
        if tone == "good" and F.moodle(ctx, moodle) == 0 then return nil end
        return tone
    end
end

-- A cover is lit while the character is feeling what it keeps off.
local function shelters(moodle)
    return function(tone, value, _, ctx)
        if tone == nil and type(value) == "number" and value > 0 and (F.moodle(ctx, moodle) or 0) > 0 then return "good" end
        return tone
    end
end

-- Hours until it goes stale or rots (a frozen one waits, so it is not hurried).
local function nearing(tone, hours, item)
    if Catalog.call(item, "isFrozen") then return tone end
    return worse(tone, step(hours, Stats.NEAR))
end

-- Picking it up: amber when it would load the character past what it can carry (the Heavy Load moodle rises), red when the
-- game would refuse it. Only for what is not yet carried; `value` is the weight the row shows. A character with no inventory to
-- ask is left alone: Capacity.fits answers "room" for it, which is no reason to paint the row red.
local function pickup(tone, weight, item, ctx)
    local chr = ctx.chr
    if not chr or type(weight) ~= "number" or weight <= 0 or not Catalog.call(chr, "getInventory") then return tone end
    if ContainerKey.owns(chr, Catalog.call(item, "getContainer")) then return tone end
    local fits, why = Capacity.fits(chr, weight, true)
    if fits then return tone end
    return worse(tone, why == "room" and "bad" or "warn")
end

-- What this character has read through is a record now.
local function finished(tone, _, item, ctx) return F.readThrough(item, ctx) and "dim" or tone end

-- Condition runs low: the share it has left, as the condition row's bar draws it (`share`, below). The hits rows count the same
-- condition down, so each takes the share of the one it belongs to.
local WEAR = { condition = "condition", genericCondition = "genericCondition", clothingCondition = "clothingCondition",
    headCondition = "headCondition", hitsLeft = "condition", headHitsLeft = "headCondition", fishLineCondition = "fishLineCondition" }
local function wearing(tone, _, _, _, share) return worse(tone, step(share, Stats.LOW)) end

local hunger, thirst = relieves("HUNGRY"), relieves("THIRST")
Stats.rules = {
    hunger = hunger, drinkHunger = hunger,
    thirst = thirst, drinkThirst = thirst,
    pain = relieves("PAIN"),
    insulation = shelters("HYPOTHERMIA"),
    stale = nearing, rotten = nearing,
    weight = pickup, stackWeight = pickup,
    xpBoost = finished, currentBookBoost = finished, savedBookBoost = finished,
}
for id in pairs(WEAR) do Stats.rules[id] = wearing end

-- The colour of a value on its own: whether a signed change helps or hurts, what the stat itself says, and then what matters to
-- the character now. A row without a rule costs one lookup.
local function valueTone(stat, value, item, ctx, share)
    local tone
    if stat.tone then
        tone = stat.tone(value, item, ctx)
    elseif stat.signed and stat.better and type(value) == "number" and value ~= 0 then
        tone = value * stat.better > 0 and "good" or "bad"
    end
    local rule = Stats.rules[stat.id]
    if not rule then return tone end
    local ok, result = pcall(rule, tone, value, item, ctx, share)
    if ok then return result end
    return tone
end

-- How full a bar is reads as health for what wears out or runs down, in the
-- player's own good and bad colours blended as the game blends its condition
-- bars (ColorInfo.interp from Core.getBadHighlitedColor to getGoodHighlitedColor).
function Stats.level(share)
    local core = getCore and getCore() or nil
    local good = core and core.getGoodHighlitedColor and core:getGoodHighlitedColor() or nil
    local bad = core and core.getBadHighlitedColor and core:getBadHighlitedColor() or nil
    if not good or not bad then return share >= 0.5 and "good" or "bad" end
    local t = Num.clamp(share, 0, 1)
    local function mix(a, b) return a + (b - a) * t end
    return { r = mix(bad:getR(), good:getR()), g = mix(bad:getG(), good:getG()), b = mix(bad:getB(), good:getB()), a = 1 }
end

-- Two numbers that a row writes the same way have no change between them. Each is written as the row writes
-- it for its own item: the hovered one with the hovered item, the compared one with the compared item.
-- With no compared item (an empty slot, or several items combined) the baseline is written with the hovered
-- item, but only if the row's text answers to the value: a text that reads the same for any number (a damage
-- range, "Always") is about the item, not the value, and is judged on the numbers.
function Stats.readsSame(stat, a, b, item, ctx, other)
    if stat.diff or type(a) ~= "number" or type(b) ~= "number" then return false end
    if not stat.text then return Catalog.format(a, stat.unit) == Catalog.format(b, stat.unit) end
    local ok, same = pcall(function()
        if other then return text(stat, a, item, ctx) == text(stat, b, other.item, other.ctx) end
        if text(stat, b, item, ctx) == text(stat, b * 2 + 1, item, ctx) then return false end
        return text(stat, a, item, ctx) == text(stat, b, item, ctx)
    end)
    return ok and same
end

-- The change to show and how much better it is, as a signed share.
local function difference(stat, mine, other, item, ctx, against)
    if stat.diff and mine ~= nil and other ~= nil then
        local label, gain = stat.diff(mine, other)
        return label, gain or 0
    end
    if type(mine) ~= "number" or type(other) ~= "number" then return nil, 0 end
    local change = mine - other
    local label
    if Stats.readsSame(stat, mine, other, item, ctx, against) then return nil, 0 end
    if not same(mine, other) then
        if stat.deltaText then
            label = stat.deltaText(change, mine, other)
        else
            local size = Catalog.size(change, stat.unit)
            if not size then return nil, 0 end
            label = (change > 0 and "+" or "-") .. size
        end
        -- A change that reads as nothing is none.
        if Catalog.readsZero(label) then return nil, 0 end
    end
    if not stat.better then return label, 0 end
    local base = math.max(math.abs(other), math.abs(mine), stat.scale or 0, Stats.EPSILON)
    return label, stat.better * change / base
end

local function bar(stat, mine, other, item, ctx)
    if stat.gauge then return stat.gauge(mine, other) end
    if not stat.bar or type(mine) ~= "number" then return nil end
    local size = top(stat, mine, other, item, ctx)
    if not size then return nil end
    local share = mine / size
    return { value = share, other = type(other) == "number" and other / size or nil, tone = stat.health and Stats.level(share) or nil }
end

-- The item's name on its card.
function Stats.title(item, chr)
    local title = chr and Catalog.call(item, "getName", chr) or Catalog.call(item, "getName")
    return title and tostring(title) or Catalog.name(item)
end

-- opts: { all = show unchanged rows too, against = item to compare with }
-- Returns the card model Card draws, or nil when there is nothing to say.
function Stats.card(item, chr, opts)
    opts = opts or {}
    local ctx = Catalog.context(chr, item)
    ctx.stackWeight = opts.stackWeight
    local targets = opts.against ~= nil and { opts.against } or Slots.replaced(item, chr)
    local others = {}
    for _, target in ipairs(targets) do
        if target ~= item then others[#others + 1] = target end
    end
    -- What it would replace is read as one: the sum or the best of each stat.
    local mine, theirs = {}, {}
    local itemKind = Catalog.kindOf(item)
    readStats(item, ctx, itemKind, mine)
    local compared = #others > 0 or (opts.against == nil and Slots.compares(item, chr))
    local against
    if compared then
        for _, other in ipairs(others) do
            local otherCtx = Catalog.context(chr, other)
            readStats(other, otherCtx, Catalog.kindOf(other), theirs, true)
            if #others == 1 then against = { item = other, ctx = otherCtx } end
        end
    end
    -- Stats about the character as a whole (a body part's protection) say
    -- what it is now and what it would be with this item on.
    for _, stat in ipairs(Catalog.stats) do
        if stat.pair and matches(item, stat.kind, itemKind) then
            local ok, after, before = pcall(stat.pair, item, ctx, others)
            if ok then mine[stat], theirs[stat] = after, compared and before or nil end
        end
    end
    local groups, byName, changes, folded, major = {}, {}, {}, 0, false
    -- The share each condition has left, from its bar (a condition comes before the hits rows that count it down).
    local left = {}
    for _, stat in ipairs(Catalog.stats) do
        local value, other = mine[stat], theirs[stat]
        local shown = not neutral(stat, value) or (compared and not neutral(stat, other) and matches(item, stat.kind, itemKind))
        if shown and value == nil and stat.zero ~= nil then value = stat.zero end
        if shown and value ~= nil then
            local otherValue = other == nil and stat.zero or other
            local changed = compared and not same(value, otherValue, stat) and not Stats.readsSame(stat, value, otherValue, item, ctx, against)
            -- Standing in for the game's tooltip, which writes every line, the card folds nothing.
            local folds = compared and not changed and not opts.all and not opts.standalone and not stat.always
            -- The bar is worked out once; a condition's is kept for its hits rows even when its own row folds.
            local wear = WEAR[stat.id]
            local drawn = (not folds or wear == stat.id) and bar(stat, value, compared and otherValue or nil, item, ctx) or nil
            if wear == stat.id and drawn then left[wear] = drawn.value end
            if folds then
                folded = folded + 1
            else
                local label = type(stat.label) == "function" and stat.label(item, ctx) or stat.label
                local row = { label = label, text = text(stat, value, item, ctx), wrap = stat.wrap, bar = drawn,
                    valueTone = valueTone(stat, value, item, ctx, left[wear]) }
                if stat.list and type(value) == "table" then
                    -- A long list shows its first few until Shift is held.
                    local items = value
                    if #items > Stats.LIST and not opts.all and not opts.standalone then
                        items = {}
                        for index = 1, Stats.LIST - 1 do items[index] = value[index] end
                        folded = folded + #value - #items
                        items[#items + 1] = { text = "+" .. (#value - #items) .. " more", tone = "faint" }
                    end
                    row.items = items
                end
                if compared then
                    local g
                    row.delta, g = difference(stat, value, otherValue, item, ctx, against)
                    row.tone = g > Stats.EPSILON and "good" or g < -Stats.EPSILON and "bad" or nil
                    if row.delta and (stat.weight or 0) > 0 and g ~= 0 then
                        changes[#changes + 1] = { stat = stat, gain = g, weight = stat.weight, mine = value, other = otherValue }
                    end
                end
                if not stat.minor then major = true end
                local name = type(stat.group) == "function" and stat.group(item) or stat.group
                local group = byName[name]
                if not group then
                    group = { name = name, rows = {} }
                    byName[name] = group
                    groups[#groups + 1] = group
                end
                group.rows[#group.rows + 1] = row
            end
        end
    end
    local notes = Catalog.notes(item, ctx)
    -- A card with nothing to say is not drawn.
    if not major and #notes == 0 and folded == 0 then return nil end
    -- The few changes that matter most, the biggest first.
    Sort.sort(changes, function(a, b)
        local x, y = math.abs(a.gain) * a.weight, math.abs(b.gain) * b.weight
        if x ~= y then return x > y end
        return tostring(a.stat.id) < tostring(b.stat.id)
    end)
    local summary = {}
    for _, change in ipairs(changes) do
        if #summary >= Stats.SUMMARY then break end
        local phrase = Catalog.phrase(change.stat, change.mine, change.other, change.gain)
        -- A change that rounds to nothing is not one of the biggest.
        if phrase then summary[#summary + 1] = { text = phrase, tone = change.gain > 0 and "good" or "bad" } end
    end
    local vs = nil
    if compared then
        local where = opts.against == nil and Slots.where(item, chr) or nil
        vs = (#others > 0 and "vs " .. Slots.names(others) or where and "vs nothing" or "vs nothing there now") .. (where and " " .. where or "")
    end
    return { title = Stats.title(item, chr), vs = vs, summary = summary, notes = notes, groups = groups,
        folded = folded, compared = compared }
end

return Stats
