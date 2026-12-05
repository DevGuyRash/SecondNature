-- The survivor's nutrition as the game keeps it, and where it is heading.
-- Every number is read live from the game's Nutrition object; the rules are
-- the game's own (zombie.characters.BodyDamage.Nutrition, B42), so the
-- projection runs them forward instead of guessing a trend. Reads only.
local Safe = require "SecondNature/Core/Lang/Safe"
local Sort = require "SecondNature/Core/Lang/Sort"
local Num = require "SecondNature/Core/Lang/Num"
local Nutrition = {}

-- The game's constants. Rates are per in-game second.
local rules = {
    calories = {low = -2200, high = 3700}, macros = {low = -500, high = 1000},
    decay = {carbs = 0.0035, fat = 0.00113, protein = 0.00086},
    burn = {asleep = 0.003, resting = 0.016, walking = 0.078, running = 0.13, sprinting = 0.169},
    -- richBoost/richerBoost: how much faster weight goes on with carbs or fat past rich/richer.
    gain = {line = 1000, slow = 700, fast = 1800, perKg = 40, rate = 1.3e-5, full = 4000, rich = 400, richer = 700,
        richBoost = 2, richerBoost = 3, slowBelow = 90, fastAbove = 70},
    loss = {perKg = 30, from = 70, rate = 8.5e-6, full = 2500},
    -- bonusXp/penaltyXp: the Strength XP multiplier inside the bonus band and below the penalty line.
    protein = {bonus = 50, bonusTop = 300, penalty = -300, bonusXp = 1.5, penaltyXp = 0.7},
    -- reference: the weight the game's burn and gain line are scaled around.
    weight = {floor = 35, reference = 80},
}
Nutrition.rules = rules
-- How far ahead "where a week of this leaves you" looks, in in-game days.
Nutrition.weekDays = 7

-- Weight bands, lightest first: the trait the game gives at each weight.
-- upTo: the heaviest weight in the band (inclusive), as applyTraitFromWeight.
-- trait: the game's translation key for that trait's name ("..desc" its description).
Nutrition.bands = {
    {id = "emaciated", label = "Emaciated", upTo = 50, tone = "bad", trait = "UI_trait_emaciated"},
    {id = "veryUnderweight", label = "Very underweight", upTo = 65, tone = "bad", trait = "UI_trait_veryunderweight"},
    {id = "underweight", label = "Underweight", upTo = 75, tone = "warn", trait = "UI_trait_underweight"},
    {id = "healthy", label = "Healthy weight", upTo = 85, below = true, tone = "good"},
    {id = "overweight", label = "Overweight", upTo = 100, below = true, tone = "warn", trait = "UI_trait_overweight"},
    {id = "obese", label = "Obese", upTo = math.huge, tone = "bad", trait = "UI_trait_obese"},
}

-- The game's own name and description for a band's trait, in the player's
-- language; nil for the healthy band or when the game has no such text.
function Nutrition.trait(band)
    if not band or not band.trait or not getText then return nil end
    local function text(key)
        local ok, value = pcall(getText, key)
        if ok and type(value) == "string" and value ~= "" and value ~= key then return value end
    end
    local name = text(band.trait)
    if name then return name, text(band.trait .. "desc") end
end

-- The healthy band's index (the good one, as Diet reads it).
function Nutrition.healthy()
    for index, band in ipairs(Nutrition.bands) do if band.tone == "good" then return index end end
end

-- What to call a band: the game's own trait name in the player's language, or
-- ours for the healthy band, which has no trait.
function Nutrition.name(band)
    return Nutrition.trait(band) or band.label
end

-- The lightest and heaviest weight a band covers, for showing its range.
function Nutrition.range(index)
    local band = Nutrition.bands[index]
    local below = Nutrition.bands[index - 1]
    return below and below.upTo or rules.weight.floor, band and band.upTo
end

local function real(value) return type(value) == "number" and value == value and math.abs(value) < math.huge end

function Nutrition.band(weight)
    for index, band in ipairs(Nutrition.bands) do
        if band.below and weight < band.upTo or not band.below and weight <= band.upTo then return band, index end
    end
    return Nutrition.bands[#Nutrition.bands], #Nutrition.bands
end

local function trait(player, name)
    return Safe.read(function() return player:hasTrait(CharacterTrait[name]) end, false) == true
end

-- Above this many calories weight goes up; below lossLine it goes down.
function Nutrition.lines(weight, slow, fast)
    local g = rules.gain
    local gain = g.line
    if slow and weight < g.slowBelow then gain = g.slow end
    if fast and weight > g.fastAbove then gain = g.fast end
    gain = gain + (weight - rules.weight.reference) * g.perKg
    return gain, math.min(0, (weight - rules.loss.from) * rules.loss.perKg)
end

-- Kilograms per in-game second at these values, and the speed-up for a rich diet.
function Nutrition.rate(weight, calories, carbs, fat, slow, fast)
    local gainLine, lossLine = Nutrition.lines(weight, slow, fast)
    if calories > gainLine then
        local g, boost = rules.gain, 1
        if carbs > g.richer or fat > g.richer then boost = g.richerBoost elseif carbs > g.rich or fat > g.rich then boost = g.richBoost end
        return g.rate * boost * math.min(calories / g.full, 1), boost
    end
    if calories < lossLine then
        return -rules.loss.rate * math.min(-calories / rules.loss.full, 1), 1
    end
    return 0, 1
end

-- What the survivor is doing, as the game counts calories for it.
local function activity(player)
    if Safe.read(function() return player:isAsleep() end, false) then return "asleep" end
    local moving = Safe.read(function() return player:isPlayerMoving() end, false)
    if moving and Safe.read(function() return player:isRunning() end, false) then return "running" end
    if moving and Safe.read(function() return player:isSprinting() end, false) then return "sprinting" end
    if moving then return "walking" end
    return "resting"
end

-- Warmth costs energy: the game multiplies resting and sleeping burn by this.
local function thermal(player)
    local value = Safe.read(function() return player:getBodyDamage():getThermoregulator():getEnergyMultiplier() end, 1)
    return real(value) and value > 0 and value or 1
end

-- What the current action costs: the game multiplies resting burn by it
-- (reading 0.5, building and barricading 8, cleaning 5).
local function effort(player)
    local value = Safe.read(function()
        local queue = ISTimedActionQueue.getTimedActionQueue(player).queue
        return queue[1] and queue[1].caloriesModifier
    end, 1)
    return real(value) and value > 0 and value or 1
end

-- Calories burned per in-game second for an activity at this weight.
-- factor: the action's multiplier, for resting and sleep only, as the game does.
function Nutrition.burn(kind, weight, warmth, factor)
    local rate = rules.burn[kind] or rules.burn.resting
    if kind == "asleep" or kind == "resting" then rate = rate * (warmth or 1) * (factor or 1) end
    return rate * weight / rules.weight.reference
end

-- The live state, or nil when this survivor has no nutrition (sandbox off).
function Nutrition.read(player)
    if SandboxVars and SandboxVars.Nutrition == false then return nil end
    local n = Safe.read(function() return player:getNutrition() end, nil)
    if not n then return nil end
    local s = {
        weight = Safe.read(function() return n:getWeight() end, nil), calories = Safe.read(function() return n:getCalories() end, nil),
        carbs = Safe.read(function() return n:getCarbohydrates() end, nil), fat = Safe.read(function() return n:getLipids() end, nil),
        protein = Safe.read(function() return n:getProteins() end, nil),
    }
    for _, key in ipairs({"weight", "calories", "carbs", "fat", "protein"}) do if not real(s[key]) then return nil end end
    s.slow, s.fast = trait(player, "WEIGHT_GAIN"), trait(player, "WEIGHT_LOSS")
    s.gainLine, s.lossLine = Nutrition.lines(s.weight, s.slow, s.fast)
    local rate, boost = Nutrition.rate(s.weight, s.calories, s.carbs, s.fat, s.slow, s.fast)
    s.perDay, s.boost = rate * 86400, boost
    -- The game's own flags: they say which way it moved this moment.
    s.gaining = Safe.read(function() return n:isIncWeight() end, rate > 0) == true
    s.gainingFast = Safe.read(function() return n:isIncWeightLot() end, boost > 1) == true
    s.losing = Safe.read(function() return n:isDecWeight() end, rate < 0) == true
    s.band, s.bandIndex = Nutrition.band(s.weight)
    s.activity, s.warmth = activity(player), thermal(player)
    s.effort = effort(player)
    s.burnHour = Nutrition.burn(s.activity, s.weight, s.warmth, s.effort) * 3600
    s.restHour = Nutrition.burn("resting", s.weight, s.warmth) * 3600
    local p = rules.protein
    s.proteinEffect = s.protein > p.bonus and s.protein < p.bonusTop and "bonus" or s.protein < p.penalty and "penalty" or nil
    s.fitnessBlocked = Safe.read(function() return not n:canAddFitnessXp() end, false) == true
    return s
end

-- What happens if the survivor eats nothing more and rests: the next time
-- each line is crossed, in in-game minutes. Runs the game's rules forward
-- in ten-minute steps for up to `days` in-game days. Also returns the
-- weight a week of that would leave.
function Nutrition.project(s, days)
    local step, limit = 600, (days or 30) * 86400
    local w, cal, carbs, fat, protein = s.weight, s.calories, s.carbs, s.fat, s.protein
    local events, seen = {}, {}
    local function event(id, text, seconds, tone)
        if seen[id] then return end
        seen[id] = true
        events[#events + 1] = {id = id, text = text, minutes = seconds / 60, tone = tone}
    end
    local startRate = Nutrition.rate(w, cal, carbs, fat, s.slow, s.fast)
    local startBand = s.bandIndex
    local wasRich = carbs > rules.gain.rich or fat > rules.gain.rich
    local p = rules.protein
    local wasBonus, wasPenalty = protein > p.bonus and protein < p.bonusTop, protein < p.penalty
    local t, week = 0, nil
    local calories, macros, decay = rules.calories, rules.macros, rules.decay
    -- The band is looked up again only once the weight leaves its edges.
    local _, index = Nutrition.band(w)
    local function edges(at) return Nutrition.bands[at].upTo, at > 1 and Nutrition.bands[at - 1].upTo or -math.huge end
    local top, bottom = edges(index)
    while t < limit do
        local burn = Nutrition.burn("resting", w, s.warmth)
        cal = Num.clamp(cal - burn * step, calories.low, calories.high)
        carbs = Num.clamp(carbs - decay.carbs * step, macros.low, macros.high)
        fat = Num.clamp(fat - decay.fat * step, macros.low, macros.high)
        protein = Num.clamp(protein - decay.protein * step, macros.low, macros.high)
        local rate = Nutrition.rate(w, cal, carbs, fat, s.slow, s.fast)
        w = math.max(rules.weight.floor, w + rate * step)
        t = t + step
        if not week and t >= Nutrition.weekDays * 86400 then week = w end
        if startRate > 0 and rate <= 0 then event("gainStops", "Stops gaining weight", t, "muted") end
        if startRate >= 0 and rate < 0 then event("lossStarts", "Starts losing weight", t, "warn") end
        if wasRich and startRate > 0 and rate > 0 and carbs <= rules.gain.rich and fat <= rules.gain.rich then
            event("richEnds", "Fast weight gain ends", t, "muted")
        end
        local bonus = protein > p.bonus and protein < p.bonusTop
        if wasBonus and not bonus then event("bonusEnds", "Protein bonus to Strength XP ends", t, "warn") end
        if not wasBonus and protein > p.bonus and bonus then event("bonusStarts", "Protein bonus to Strength XP starts", t, "good") end
        if not wasPenalty and protein < p.penalty then event("penaltyStarts", "Low protein starts slowing Strength XP", t, "bad") end
        if w >= top or w <= bottom then
            local band
            band, index = Nutrition.band(w)
            top, bottom = edges(index)
            if index ~= startBand then
                event("band" .. index, Nutrition.name(band), t, band.tone)
                startBand = index
            end
        end
        -- Calories at their floor: weight now falls at one steady rate (losing
        -- weight, carbs and fat no longer count; they only speed up a gain),
        -- and protein falls at another, so the rest is worked out directly
        -- instead of stepped through.
        if cal <= rules.calories.low then
            local drop = rules.decay.protein
            local function crossing(line)
                local at = t + (protein - line) / drop
                if drop > 0 and line > rules.macros.low and at <= limit then return at end
            end
            if protein > p.bonus then
                local starts = protein >= p.bonusTop and crossing(p.bonusTop)
                if starts and not wasBonus then event("bonusStarts", "Protein bonus to Strength XP starts", starts, "good") end
                local ends = wasBonus and crossing(p.bonus)
                if ends then event("bonusEnds", "Protein bonus to Strength XP ends", ends, "warn") end
            end
            local penalty = not wasPenalty and protein >= p.penalty and crossing(p.penalty)
            if penalty then event("penaltyStarts", "Low protein starts slowing Strength XP", penalty, "bad") end
            local fall = -Nutrition.rate(w, cal, carbs, fat, s.slow, s.fast)
            if fall > 0 then
                if not week then week = math.max(rules.weight.floor, w - fall * (Nutrition.weekDays * 86400 - t)) end
                for lower = index - 1, 1, -1 do
                    local edge = Nutrition.bands[lower].upTo
                    local at = t + (w - edge) / fall
                    if edge >= rules.weight.floor and at <= limit then
                        event("band" .. lower, Nutrition.name(Nutrition.bands[lower]), at, Nutrition.bands[lower].tone)
                    end
                end
            end
            break
        end
    end
    Sort.sort(events, function(a, b) return a.minutes < b.minutes end)
    return events, week or w
end

-- Food as the survivor would eat all of it: calories and grams, and where
-- the calories come from (carbs and protein 4 kcal/g, fat 9).
function Nutrition.food(item)
    if not item or not (instanceof and instanceof(item, "Food")) then return nil end
    local f = {calories = Safe.read(function() return item:getCalories() end, 0), carbs = Safe.read(function() return item:getCarbohydrates() end, 0),
        fat = Safe.read(function() return item:getLipids() end, 0), protein = Safe.read(function() return item:getProteins() end, 0),
        hunger = Safe.read(function() return -item:getHungerChange() end, 0)}
    for key, value in pairs(f) do if not real(value) then f[key] = 0 end end
    local energy = f.carbs * 4 + f.fat * 9 + f.protein * 4
    f.share = energy > 0 and {carbs = f.carbs * 4 / energy, fat = f.fat * 9 / energy, protein = f.protein * 4 / energy} or nil
    return f
end

return Nutrition
