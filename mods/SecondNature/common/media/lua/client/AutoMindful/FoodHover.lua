-- A food's tooltip. By default Second Nature's own replaces the game's for
-- food: the name and its state (fresh, stale, rotten, cooked, burnt, frozen),
-- how long until it goes stale and rots and how long until it is cooked or
-- burns, measured from this very item as it ages or cooks, what eating it does
-- (hunger, thirst, boredom, unhappiness, stress...), and what eating all of it
-- would do to this survivor now against the lines where weight starts to rise
-- or fall, where the energy comes from and how it suits the diet goal. Or the
-- game's tooltip with that last part under it. A bait or lure also lists the
-- fish it brings in. Chains ISToolTipInv.render (other mods wrap or replace it).
local Diet = require "AutoMindful/Diet"
local Nutrition = require "AutoMindful/Nutrition"
local Options = require "AutoMindful/Options"
local Theme = require "AutoMindful/Theme"
local colors = Theme.colors

AutoMindful = AutoMindful or {}
local Hover = AutoMindful.FoodHover or {}
AutoMindful.FoodHover = Hover
local shared = AutoMindful.foodHoverHook or {depth = 0}
AutoMindful.foodHoverHook = shared

-- Where the energy comes from: hues apart from the good/warn/bad colours.
Hover.hues = {carbs = {r=0.50, g=0.66, b=0.92, a=1}, fat = {r=0.40, g=0.80, b=0.80, a=1}, protein = {r=0.76, g=0.60, b=0.94, a=1}}
local goalWords = {more = "gaining weight", fewer = "losing weight", protein = "high protein", lowcarb = "low carb", lowfat = "low fat"}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

local function trait(player, name)
    return read(function() return player:hasTrait(CharacterTrait[name]) end, false) == true
end

-- As the game decides whether to print the nutrition label.
function Hover.readable(player, item)
    if trait(player, "NUTRITIONIST") or trait(player, "NUTRITIONIST2") then return true end
    if not read(function() return item:isPackaged() end, false) then return false end
    if trait(player, "ILLITERATE") or read(function() return player:tooDarkToRead() end, false) then return false end
    return not read(function() return item:getModData().NoLabel end, false)
end

local function kcal(value) return string.format("%d", math.floor(value + 0.5)) end

-- The lines to draw, each {text, color, bar}, or nil for nothing to add.
function Hover.lines(player, item)
    local mode = Options.foodHover()
    if mode == "off" then return nil end
    local bait = read(function() return Hover.bait(player, item) end, nil)
    local lines = Hover.foodLines(player, item, mode)
    if not bait then return lines end
    lines = lines or {}
    for _, line in ipairs(bait) do lines[#lines + 1] = line end
    return lines
end

function Hover.foodLines(player, item, mode)
    if mode == "label" and not Hover.readable(player, item) then return nil end
    local food = Nutrition.food(item)
    if not food or (food.calories == 0 and food.carbs == 0 and food.fat == 0 and food.protein == 0) then return nil end
    local s = Nutrition.read(player)
    local goal = Diet.goal(player)
    local lines = {}
    -- Calories: now, and after eating it all, against the gain and loss lines.
    if s then
        local after = math.max(Nutrition.rules.calories.low, math.min(Nutrition.rules.calories.high, s.calories + food.calories))
        local effect, tone
        if s.calories <= s.gainLine and after > s.gainLine then
            effect, tone = "This starts weight gain.", goal == "more" and colors.good or colors.warn
        elseif s.calories < s.lossLine and after >= s.lossLine then
            effect, tone = "This stops the weight loss.", goal == "fewer" and colors.warn or colors.good
        elseif after > s.gainLine then
            effect, tone = "Weight keeps going up.", goal == "more" and colors.good or colors.warn
        elseif after < s.lossLine then
            effect, tone = "Weight keeps going down.", goal == "fewer" and colors.good or colors.muted
        end
        local spans = {{"Eating it all: ", colors.muted}, {"+" .. kcal(food.calories) .. " kcal", colors.text}, {", stored energy ", colors.muted},
            {kcal(s.calories), colors.text}, {" to ", colors.muted}, {kcal(after), tone or colors.text}}
        lines[#lines + 1] = {spans = spans, text = Theme.joinSpans(spans), color = colors.text}
        lines[#lines + 1] = {text = effect or "Weight stays steady.", color = tone or colors.muted}
        local p = Nutrition.rules.protein
        local protein = s.protein + food.protein
        if s.protein <= p.bonus and protein > p.bonus and protein < p.bonusTop then
            lines[#lines + 1] = {text = "Reaches the protein bonus to Strength XP.", color = colors.good}
        elseif s.proteinEffect == "penalty" and protein >= p.penalty then
            lines[#lines + 1] = {text = "Ends the low-protein penalty to Strength XP.", color = colors.good}
        end
    else
        lines[#lines + 1] = {text = kcal(food.calories) .. " kcal", color = colors.text}
    end
    -- Where the energy comes from, then the grams in the same hues.
    if food.share then lines[#lines + 1] = {bar = food.share} end
    local function gram(value) return string.format("%d g", math.floor(value + 0.5)) end
    local rich = s and (s.calories + food.calories > s.gainLine) and goal ~= "more"
    local function macroColor(kind, value)
        if s and kind ~= "protein" and rich and (s[kind] + value > Nutrition.rules.gain.rich) then return colors.warn end
        local p = Nutrition.rules.protein
        if s and kind == "protein" and s.protein <= p.bonus and s.protein + value > p.bonus and s.protein + value < p.bonusTop then return colors.good end
        return colors.text
    end
    -- The game prints the grams on a label it can read: then say what it does not, the share of energy.
    local labelled = Hover.readable(player, item)
    local function amount(kind)
        if labelled and food.share then return string.format("%d%%", math.floor(food.share[kind] * 100 + 0.5)) end
        return gram(food[kind])
    end
    lines[#lines + 1] = {cells = {
        {text = "Carbs " .. amount("carbs"), hue = Hover.hues.carbs, color = macroColor("carbs", food.carbs)},
        {text = "Fat " .. amount("fat"), hue = Hover.hues.fat, color = macroColor("fat", food.fat)},
        {text = "Protein " .. amount("protein"), hue = Hover.hues.protein, color = macroColor("protein", food.protein)},
    }}
    if labelled and food.share then lines[#lines + 1] = {text = "Share of its energy.", color = colors.faint} end
    -- The diet goal, when there is one to speak of.
    local fit = read(function() return Diet.fit(goal, item) end, 0)
    if goalWords[goal] and math.abs(fit) >= 0.15 then
        lines[#lines + 1] = {text = (fit > 0 and "Suits " or "Works against ") .. goalWords[goal] .. ".", color = fit > 0 and colors.good or colors.warn}
    end
    if food.hunger > 0.001 then
        -- Truncated as the game prints it: 7.5 reads 7, as on its own tooltip.
        local points = math.floor(food.hunger * 100)
        if points >= 1 then
            local spans = {{"Eases ", colors.muted}, {points .. " hunger", colors.text}, {", ", colors.muted},
                {math.floor(food.calories / (food.hunger * 100) + 0.5) .. " kcal", colors.text}, {" for each point.", colors.muted}}
            lines[#lines + 1] = {spans = spans, text = Theme.joinSpans(spans), color = colors.muted}
        end
    end
    Hover.last = {player = player, food = food, at = getTimestampMs()}
    return lines
end

-- What a bait or lure catches, from the game's fishing table (Fishing.fishes,
-- shared/Fishing/fishing_properties.lua). With a bait on the hook the game
-- picks among the fish it can land in that water, each in proportion to how
-- much it likes the bait (Fishing.Fish), so that share is what is shown: for
-- this survivor's Fishing level (heavier fish need more), with a reel (the
-- predators bite only on one). Nil when the item is no bait.
local baitShown = 3

local function lureTables()
    local lure = Fishing and Fishing.lure
    if type(lure) ~= "table" or type(Fishing.fishes) ~= "table" then return nil end
    return lure
end

-- The fishing table is filled once the game has loaded and not changed
-- after, so what it says is kept per item type (and Fishing level), keyed to
-- the table itself in case another mod swaps it.
local known = {}
local function memory(lure)
    if known.lure ~= lure or known.fishes ~= Fishing.fishes then known = {lure = lure, fishes = Fishing.fishes, bait = {}, catches = {}} end
    return known
end

function Hover.isBait(item)
    local lure = lureTables()
    local fullType = lure and read(function() return item:getFullType() end, nil)
    if not fullType then return false end
    local seen = memory(lure).bait
    if seen[fullType] == nil then
        seen[fullType] = false
        for name, list in pairs(lure) do
            if name ~= "All" and type(list) == "table" and list[fullType] then seen[fullType] = true end
        end
    end
    return seen[fullType]
end

local function fishName(config)
    local script = read(function() return getScriptManager():FindItem(config.itemType) end, nil)
    return script and read(function() return script:getDisplayName() end, nil) or (tostring(config.itemType):gsub("^.*%.", ""))
end

-- {name, share, predator} sorted by share, for fish living in this water.
function Hover.catches(item, level, water)
    local fullType = item:getFullType()
    local key = fullType .. ":" .. tostring(level) .. ":" .. water
    local cache = memory(Fishing.lure).catches
    if not cache[key] then cache[key] = Hover.listCatches(fullType, level, water) end
    return cache[key]
end

function Hover.listCatches(fullType, level, water)
    local limit = Fishing.Utils and Fishing.Utils.skillSizeLimit and Fishing.Utils.skillSizeLimit[level]
    local list, total = {}, 0
    for _, config in ipairs(Fishing.fishes) do
        local liking = config.lure and config.lure[fullType]
        local lives = water == "river" and config.isRiver or water == "lake" and config.isLake
        if lives and liking and liking > 0 and (not limit or not config.maxWeight or config.maxWeight <= limit) then
            list[#list + 1] = {name = fishName(config), liking = liking, predator = config.isPredator == true}
            total = total + liking
        end
    end
    for _, fish in ipairs(list) do fish.share = fish.liking / total end
    table.sort(list, function(a, b) if a.share ~= b.share then return a.share > b.share end return a.name < b.name end)
    return list
end

local function catchText(list)
    local parts = {}
    for index = 1, math.min(baitShown, #list) do
        local fish = list[index]
        parts[#parts + 1] = string.format("%s %d%%", fish.name, math.floor(fish.share * 100 + 0.5)) .. (fish.predator and " (reel)" or "")
    end
    if #list > baitShown then parts[#parts + 1] = "+" .. (#list - baitShown) .. " more" end
    return table.concat(parts, ", ")
end

function Hover.bait(player, item)
    if not Hover.isBait(item) then return nil end
    if instanceof(item, "Food") and read(function() return item:isCooked() end, false) then
        return {{text = "Cooked, so it is no longer fishing bait.", color = colors.muted}}
    end
    local level = read(function() return player:getPerkLevel(Perks.Fishing) end, 0)
    local river, lake = Hover.catches(item, level, "river"), Hover.catches(item, level, "lake")
    local riverText, lakeText = catchText(river), catchText(lake)
    local lines = {{text = "As bait on a rod with a reel, of the fish you catch at Fishing " .. level .. ":", color = colors.muted}}
    if riverText == "" and lakeText == "" then
        lines[#lines + 1] = {text = "None that you can land yet takes it.", color = colors.warn}
    elseif riverText == lakeText then
        lines[#lines + 1] = {text = riverText, color = colors.text}
    else
        lines[#lines + 1] = {text = "Rivers: " .. (riverText ~= "" and riverText or "none"), color = colors.text}
        lines[#lines + 1] = {text = "Lakes: " .. (lakeText ~= "" and lakeText or "none"), color = colors.text}
    end
    return lines
end

-- The food under the pointer a moment ago, for the Body tab's "after" markers.
function Hover.recent(player)
    local last = Hover.last
    if last and last.player == player and getTimestampMs() - last.at < 1500 then return last end
end

-- Rows a tooltip box draws: {spans}, {text, color}, {bar = shares},
-- {cells}, {progress = fraction, color}, {gap = pixels}.
local function rowHeight(row, line)
    if row.gap then return row.gap end
    if row.bar then return 10 end
    if row.progress then return 8 end
    return line
end

local function rowWidth(row, line, font)
    if row.spans then return Theme.spansWidth(row.spans, font) end
    if row.cells then
        local w = 0
        for _, cell in ipairs(row.cells) do w = w + Theme.width(cell.text, font) + line + 4 end
        return w
    end
    if row.text then return Theme.width(row.text, font) end
    return 0
end

local function measure(lines, font)
    local line = Theme.line(font)
    local width, height = 0, 0
    for _, row in ipairs(lines) do
        width, height = math.max(width, rowWidth(row, line, font)), height + rowHeight(row, line)
    end
    return width, height
end

local function drawRows(tip, lines, x0, y, width, font)
    local line = Theme.line(font)
    for _, row in ipairs(lines) do
        if row.bar then
            local x = x0
            for _, kind in ipairs({"carbs", "fat", "protein"}) do
                local part = math.floor(width * row.bar[kind] + 0.5)
                local c = Hover.hues[kind]
                if part > 0 then tip:drawRect(x, y + 2, math.min(part, x0 + width - x), 6, 1, c.r, c.g, c.b) end
                x = x + part
            end
        elseif row.progress then
            local c = row.color or colors.warn
            tip:drawRect(x0, y + 2, width, 4, 0.35, 1, 1, 1)
            tip:drawRect(x0, y + 2, math.floor(width * math.max(0, math.min(1, row.progress)) + 0.5), 4, 1, c.r, c.g, c.b)
        elseif row.cells then
            local x = x0
            for _, cell in ipairs(row.cells) do
                local c = cell.hue
                tip:drawRect(x, y + math.floor(line / 2) - 3, 6, 6, 1, c.r, c.g, c.b)
                tip:drawText(cell.text, x + 10, y, cell.color.r, cell.color.g, cell.color.b, 1, font)
                x = x + 10 + Theme.width(cell.text, font) + line - 6
            end
        elseif row.spans then
            for _, word in ipairs(Theme.wrapSpans(row.spans, math.huge, font)[1] or {}) do
                local c = word.color or row.color or colors.text
                tip:drawText(word.text, x0 + word.x, y, c.r, c.g, c.b, 1, font)
            end
        elseif row.text then
            tip:drawText(row.text, x0, y, row.color.r, row.color.g, row.color.b, 1, font)
        end
        y = y + rowHeight(row, line)
    end
end

function Hover.draw(tip)
    if ISContextMenu.instance and ISContextMenu.instance.visibleCheck then return end
    local item = tip.item
    if not item or not (instanceof(item, "Food") or Hover.isBait(item)) then return end
    local player = read(function() return tip.tooltip:getCharacter() end, nil) or (getPlayer and getPlayer())
    if not player then return end
    local lines = Hover.lines(player, item)
    if not lines then return end
    local font, pad = UIFont.Small, 6
    local contentW, contentH = measure(lines, font)
    local w = math.max(tip.width, contentW + pad * 2)
    local h = contentH + pad * 2
    -- Below the tooltip; above it when the screen ends first, and never past its right edge.
    local top = tip.height
    if tip:getY() + tip.height + h > getCore():getScreenHeight() and tip:getY() - h >= 0 then top = -h end
    local left = math.min(0, getCore():getScreenWidth() - 1 - (tip:getX() + w))
    if tip:getX() + left < 0 then left = -tip:getX() end
    local bg, border = tip.backgroundColor or {r=0, g=0, b=0, a=0.8}, tip.borderColor or {r=0.4, g=0.4, b=0.4, a=1}
    tip:drawRect(left, top, w, h, math.max(bg.a or 0.8, 0.8), bg.r, bg.g, bg.b)
    tip:drawRectBorder(left, top, w, h, border.a or 1, border.r, border.g, border.b)
    drawRows(tip, lines, left + pad, top + pad, w - pad * 2, font)
end

-- ------------------------------------------------------------ full tooltip

-- Changes as the game prints them: hundredths truncated, so -7.5 reads -7.
local function truncated(value)
    local v = (value or 0) * 100
    return v >= 0 and math.floor(v) or -math.floor(-v)
end

-- What it does when eaten, as the game's own numbers: {label, change, good when}.
-- good > 0: a rise is good; good < 0: a fall is good.
function Hover.effects(item)
    local list = {}
    local function add(label, value, good)
        if value and value ~= 0 then list[#list + 1] = {label = label, value = value, good = (value > 0) == (good > 0)} end
    end
    add("Hunger", truncated(read(function() return item:getHungerChange() end, 0)), -1)
    add("Thirst", truncated(read(function() return item:getThirstChange() end, 0)), -1)
    add("Endurance", truncated(read(function() return item:getEnduranceChange() end, 0)), 1)
    add("Fatigue", truncated(read(function() return item:getFatigueChange() end, 0)), -1)
    add("Stress", truncated(read(function() return item:getStressChange() end, 0)), -1)
    -- Boredom and unhappiness are whole points already.
    local function whole(value) value = value or 0; return value >= 0 and math.floor(value + 0.5) or -math.floor(-value + 0.5) end
    add("Boredom", whole(read(function() return item:getBoredomChange() end, 0)), -1)
    add("Unhappiness", whole(read(function() return item:getUnhappyChange() end, 0)), -1)
    return list
end

-- Measured, not assumed: how fast this item ages (days of age per game hour)
-- and how fast it cooks (cooking time per game minute), from what it read the
-- last time it was hovered. Kept for a handful of items (no weak tables in the
-- game's Lua: the list is simply cleared when it grows).
local watched, watchedCount = {}, 0
local function sample(item, now)
    local id = read(function() return item:getID() end, nil)
    if not id then return {} end
    local entry = watched[id]
    if not entry then
        if watchedCount >= 200 then watched, watchedCount = {}, 0 end
        entry = {}
        watched[id] = entry
        watchedCount = watchedCount + 1
    end
    local age, cooking = read(function() return item:getAge() end, nil), read(function() return item:getCookingTime() end, nil)
    -- Cooking time grows in steps once a game minute: read over three minutes
    -- or more, and each reading blended with the last, so times hold steady.
    if entry.at and now - entry.at >= 3 / 60 then
        local hours = now - entry.at
        local function blend(old, new) return old and (old + new) / 2 or new end
        if age and entry.age then entry.ageRate = blend(entry.ageRate, math.max(0, (age - entry.age) / hours)) end
        if cooking and entry.cooking then
            local rate = math.max(0, (cooking - entry.cooking) / (hours * 60))
            -- Off the heat it stops: a new pace, not a blend.
            entry.cookRate = rate > 0 and blend(entry.cookRate, rate) or 0
        end
        entry.at, entry.age, entry.cooking = now, age, cooking
    elseif not entry.at then
        entry.at, entry.age, entry.cooking = now, age, cooking
    end
    return entry
end
Hover.sample = sample

-- "1d 4h" in the text colour and " (40m real)" quieter.
local function when(minutes)
    local Clock = require "AutoMindful/Clock"
    local game, realTime = Clock.parts(minutes)
    return {game, colors.text}, {" (" .. realTime .. " real)", colors.faint}
end

-- The state words, each in its colour.
function Hover.state(item)
    local spans = {}
    local function add(text, color) if #spans > 0 then spans[#spans + 1] = {", ", colors.muted} end; spans[#spans + 1] = {text, color} end
    local age, fresh, rots = read(function() return item:getAge() end, 0), read(function() return item:getOffAge() end, 0), read(function() return item:getOffAgeMax() end, 0)
    local perishable = rots > 0 and rots < 1000000
    if perishable then
        if age >= rots then add("Rotten", colors.bad) elseif age >= fresh then add("Stale", colors.warn) else add("Fresh", colors.good) end
    end
    if read(function() return item:isBurnt() end, false) then add("Burnt", colors.bad)
    elseif read(function() return item:isCooked() end, false) then add("Cooked", colors.good)
    elseif read(function() return item:isCookable() end, false) then
        add("Uncooked", read(function() return item:isbDangerousUncooked() end, false) and colors.bad or colors.muted)
    end
    if read(function() return item:isFrozen() end, false) then add("Frozen", colors.recovery) end
    return spans
end

-- The rows above the nutrition part: name, state, weight, freshness, cooking, effects.
function Hover.fullLines(player, item)
    local now = read(function() return getGameTime():getWorldAgeHours() end, 0)
    local seen = sample(item, now)
    local lines = {}
    local name = read(function() return item:getDisplayName() end, "?")
    lines[#lines + 1] = {spans = {{name, colors.text}}}
    local state = Hover.state(item)
    local weight = read(function() return item:getUnequippedWeight() end, nil)
    if weight then
        if #state > 0 then state[#state + 1] = {", ", colors.muted} end
        state[#state + 1] = {"weight ", colors.muted}
        state[#state + 1] = {string.format("%.2f", weight), colors.text}
    end
    if #state > 0 then lines[#lines + 1] = {spans = state} end
    -- Freshness, from how fast this item has been ageing (else a day a day).
    local age, fresh, rots = read(function() return item:getAge() end, 0), read(function() return item:getOffAge() end, 0), read(function() return item:getOffAgeMax() end, 0)
    local frozen = read(function() return item:isFrozen() end, false)
    if rots > 0 and rots < 1000000 and age < rots then
        if frozen then
            lines[#lines + 1] = {spans = {{"Not ageing while frozen.", colors.recovery}}}
        else
            local rate, measured = seen.ageRate, seen.ageRate ~= nil
            if not rate then rate = 1 / 24 end
            if rate > 0 then
                local spans = {}
                -- Until it has been seen ageing, a day a day: said as "about".
                local function add(label, days, tone)
                    local a, b = when(days / rate * 60)
                    if #spans > 0 then spans[#spans + 1] = {"; ", colors.muted} end
                    spans[#spans + 1] = {label, tone}
                    spans[#spans + 1] = {measured and " in " or " in about ", colors.muted}
                    spans[#spans + 1] = a
                    spans[#spans + 1] = b
                end
                if age < fresh then add("Stale", fresh - age, colors.warn) end
                add("Rots", rots - age, colors.bad)
                lines[#lines + 1] = {spans = spans}
            else
                lines[#lines + 1] = {spans = {{"Not ageing here.", colors.good}}}
            end
        end
    end
    -- Cooking, live while it heats.
    if read(function() return item:isCookable() end, false) and not read(function() return item:isBurnt() end, false) then
        local cooking, cook, burn = read(function() return item:getCookingTime() end, 0), read(function() return item:getMinutesToCook() end, 0),
            read(function() return item:getMinutesToBurn() end, 0)
        local heat = read(function() return item:getHeat() end, 1)
        local cooked = read(function() return item:isCooked() end, false)
        local heating = heat > 1.6 and not frozen
        if heating and cook > 0 then
            -- Measured from this item; until then the game's pace at this heat.
            local rate = seen.cookRate and seen.cookRate > 0 and seen.cookRate or heat / 1.5
            local spans = {}
            if not cooked then
                local a, b = when((cook - cooking) / rate)
                spans = {{"Cooking ", colors.warn}, {math.floor(cooking / cook * 100) .. "%", colors.text}, {": cooked in ", colors.muted}, a, b}
                lines[#lines + 1] = {spans = spans}
                lines[#lines + 1] = {progress = cooking / cook, color = colors.warn}
            end
            if burn > cooking then
                local a, b = when((burn - cooking) / rate)
                lines[#lines + 1] = {spans = {{cooked and "Cooked. " or "", colors.good}, {"Burns in ", cooked and colors.bad or colors.muted}, a, b,
                    {cooked and ": take it off the heat." or ".", cooked and colors.bad or colors.muted}}}
                if cooked then lines[#lines + 1] = {progress = (cooking - cook) / math.max(0.001, burn - cook), color = colors.bad} end
            end
        elseif not cooked and cook > cooking then
            local need = cook - cooking
            local a, b = when(need / 2)
            lines[#lines + 1] = {spans = {{"Needs cooking", colors.warn}, {": about ", colors.muted}, a, b, {" in a hot oven", colors.muted}}}
        end
    end
    if not read(function() return item:isCooked() end, false) and read(function() return item:isbDangerousUncooked() end, false) then
        lines[#lines + 1] = {spans = {{"Dangerous uncooked: ", colors.bad}, {"cook it before eating.", colors.text}}}
    end
    if read(function() return item:isBadInMicrowave() end, false) then
        lines[#lines + 1] = {spans = {{"A microwave spoils it: ", colors.warn}, {"unhappiness and boredom once cooked there.", colors.muted}}}
    end
    -- What eating it does, in the game's own numbers.
    local effects = Hover.effects(item)
    if #effects > 0 then
        local spans = {}
        for index, effect in ipairs(effects) do
            if index > 1 then spans[#spans + 1] = {", ", colors.muted} end
            spans[#spans + 1] = {effect.label .. " ", colors.muted}
            spans[#spans + 1] = {(effect.value > 0 and "+" or "") .. effect.value, effect.good and colors.good or colors.bad}
        end
        lines[#lines + 1] = {gap = 2}
        lines[#lines + 1] = {spans = spans}
    end
    return lines
end

-- Whether ours replaces the game's tooltip for this item.
function Hover.replaces(item)
    if Options.foodTooltip and Options.foodTooltip() ~= "full" then return false end
    if Options.foodHover() == "off" then return false end
    return item ~= nil and instanceof(item, "Food")
end

-- Laid out as the game lays out its own: beside the pointer, kept on screen,
-- clear of an open context menu (ISToolTipInv.render).
function Hover.renderFull(tip)
    if ISContextMenu.instance and ISContextMenu.instance.visibleCheck then return end
    local item = tip.item
    local player = read(function() return tip.tooltip:getCharacter() end, nil) or (getPlayer and getPlayer())
    if not item or not player then return end
    local lines = Hover.fullLines(player, item)
    local more = Hover.lines(player, item)
    if more and #more > 0 then
        lines[#lines + 1] = {gap = 4}
        for _, row in ipairs(more) do lines[#lines + 1] = row end
    end
    local font, pad = UIFont.Small, 8
    local contentW, contentH = measure(lines, font)
    local w, h = math.max(180, contentW + pad * 2), contentH + pad * 2
    local mx, my = getMouseX() + 24, getMouseY() + 24
    if not tip.followMouse then
        mx, my = tip:getX(), tip:getY()
        if tip.anchorBottomLeft then mx, my = tip.anchorBottomLeft.x, tip.anchorBottomLeft.y end
    end
    local core = getCore()
    local x = math.max(0, math.min(mx, core:getScreenWidth() - w - 1))
    local y = (not tip.followMouse and tip.anchorBottomLeft) and math.max(0, math.min(my - h, core:getScreenHeight() - h - 1))
        or math.max(0, math.min(my, core:getScreenHeight() - h - 1))
    tip:setX(x); tip:setY(y); tip:setWidth(w); tip:setHeight(h)
    if tip.contextMenu and tip.contextMenu.currentOptionRect and tip.adjustPositionToAvoidOverlap then
        tip:adjustPositionToAvoidOverlap(tip.contextMenu.currentOptionRect)
    elseif tip.followMouse and tip.contextMenu == nil and tip.adjustPositionToAvoidOverlap then
        tip:adjustPositionToAvoidOverlap({x = mx - 48, y = my - 48, width = 48, height = 48})
    end
    local bg, border = tip.backgroundColor or {r=0, g=0, b=0, a=0.8}, tip.borderColor or {r=0.4, g=0.4, b=0.4, a=1}
    tip:drawRect(0, 0, w, h, math.max(bg.a or 0.8, 0.85), bg.r, bg.g, bg.b)
    tip:drawRectBorder(0, 0, w, h, border.a or 1, border.r, border.g, border.b)
    drawRows(tip, lines, pad, pad, w - pad * 2, font)
end

-- Wrapped once per load. Another mod may wrap this wrapper, or replace it and
-- be wrapped again at game start; only the outermost of ours draws.
function Hover.install()
    local class = ISToolTipInv
    if not class or type(class.render) ~= "function" or class.render == shared.wrapper then return end
    local original = class.render
    local function render(self, ...)
        -- Food: ours in place of the game's, unless it fails (then the game's, said once).
        if shared.depth == 0 and Hover.replaces(self.item) then
            local drawn, failure = pcall(Hover.renderFull, self)
            if drawn then return end
            if not shared.loggedFull then
                shared.loggedFull = true
                print("[AutoMindful] Full food tooltip skipped: " .. tostring(failure))
            end
        end
        shared.depth = shared.depth + 1
        local ok, err = pcall(original, self, ...)
        shared.depth = shared.depth - 1
        if not ok then error(err, 0) end
        if shared.depth == 0 then
            local drawn, failure = pcall(Hover.draw, self)
            if not drawn and not shared.logged then
                shared.logged = true
                print("[AutoMindful] Food tooltip skipped: " .. tostring(failure))
            end
        end
    end
    shared.wrapper = render
    class.render = render
end

return Hover
