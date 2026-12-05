-- The Nutrition card: the weight and where it is heading first, on the
-- game's own weight bands, then the energy balance and the three macros with
-- the game's lines drawn on them, and the details on demand. Every threshold
-- and multiplier is the game's (Nutrition.rules, checked by tools/game_rules.py).
-- Colours follow the diet goal: green moves toward it, amber away.
local Handles = require "SecondNature/Autopilot/Handles"
local Clock = require "SecondNature/Autopilot/Clock"
local Diet = require "SecondNature/Autopilot/Diet"
local Nutrition = require "SecondNature/Autopilot/Nutrition"
local Options = require "SecondNature/Autopilot/Options"
local Theme = require "SecondNature/Autopilot/Theme"
local colors = Theme.colors
local number = Theme.number

local Card = {id = "nutrition", title = "Nutrition", order = 20}
-- Tones (good, warn, bad, muted) are colours of the same name.
local tones = colors

local cache = setmetatable({}, {__mode = "k"})
local projectMs, horizonDays = 2000, 60
local weekDays = Nutrition.weekDays
-- How much of the weight scale shows around the survivor, in kg each side.
local scaleReach = 15

-- The projection is a few thousand steps: once every two seconds is plenty.
local function project(player, s)
    local now = getTimestampMs()
    local seen = cache[player]
    if seen and now >= seen.at and now - seen.at < projectMs then return seen.events, seen.week end
    local events, week = Nutrition.project(s, horizonDays)
    cache[player] = {at = now, events = events, week = week}
    return events, week
end

-- Which way the goal wants calories to go: 1 up, -1 down, 0 hold.
local function direction(goal) return goal == "more" and 1 or goal == "fewer" and -1 or 0 end

function Card.read(player)
    local s = Nutrition.read(player)
    if not s then return nil end
    s.events = project(player, s)
    s.goal = Diet.goal(player)
    s.setGoal = Options.dietGoal and Options.dietGoal() or "auto"
    local hover = Handles.FoodHover and Handles.FoodHover.recent(player)
    s.hover = hover
    return s
end

local function kcal(value) return number(value) .. " kcal" end
local function grams(value) return number(value) .. " g" end
local function factor(value) return string.format("x%g", value) end
-- A stretch of a macro bar with no effect is named too: x1, unchanged.
local function plain(from, to) return {from = from, to = to, color = colors.muted, alpha = 0.16, label = factor(1)} end

local function trendText(s)
    if s.perDay == 0 then return "Steady" end
    return string.format("%s%.2f kg/day", s.perDay > 0 and "+" or "-", math.abs(s.perDay))
end

-- Toward the goal is good; away is a warning; holding is neutral.
local function trendTone(s)
    local want = direction(s.goal)
    if s.perDay == 0 then return want == 0 and colors.good or colors.muted end
    local moving = s.perDay > 0 and 1 or -1
    if want == 0 then
        -- Auto holds a healthy weight: moving toward the healthy band is good.
        if s.band.tone == "good" then return colors.muted end
        local floor = Nutrition.range(Nutrition.healthy())
        return ((s.weight < floor) == (moving > 0)) and colors.good or colors.warn
    end
    return moving == want and colors.good or colors.warn
end

-- "8d 3h" in the text colour and "(1d real)" quieter: when something happens.
local function when(minutes, strong)
    local game, realTime = Clock.parts(minutes)
    return {game, strong or colors.text}, {" (" .. realTime .. " real)", colors.faint}
end

-- The one event worth leading with: a change of weight band, else the next change.
local function headline(s)
    for _, event in ipairs(s.events) do
        if event.id:find("^band") then return event end
    end
    return s.events[1]
end

local function find(s, id)
    for _, event in ipairs(s.events) do if event.id == id then return event end end
end

-- Starting to lose or stopping gaining is only news against the goal.
local function eventTone(s, event)
    local want = direction(s.goal)
    if event.id == "lossStarts" then return want > 0 and "warn" or want < 0 and "good" or "muted" end
    if event.id == "gainStops" then return want > 0 and "warn" or "muted" end
    return event.tone
end

function Card.pill(s) return {text = Nutrition.name(s.band), tone = s.band.tone} end

function Card.glance(s)
    local lead = headline(s)
    local away = trendTone(s) == colors.warn
    local soon = lead and lead.id:find("^band") and lead.minutes < 3 * 1440
    if not (soon or away or s.proteinEffect == "penalty") then return nil end
    local weight = string.format("%.1f kg", s.weight)
    local text = weight .. ", " .. trendText(s):lower()
    -- Punctuation stays with the word before it, so the two are measured as one.
    local spans = {{weight .. ",", tones[s.band.tone]}, {" ", colors.muted}, {trendText(s):lower(), trendTone(s)}}
    if soon then
        text = text .. "; " .. lead.text:lower() .. " in " .. Clock.game(lead.minutes)
        local a, b = when(lead.minutes)
        spans[#spans][1] = spans[#spans][1] .. ";"
        spans[#spans + 1] = {" ", colors.muted}
        spans[#spans + 1] = {lead.text:lower(), tones[eventTone(s, lead)] or colors.text}
        spans[#spans + 1] = {" in ", colors.muted}
        spans[#spans + 1] = a
        spans[#spans + 1] = b
    end
    -- The plain text says what the spans draw, real time included.
    return {text = Theme.joinSpans(spans), spans = spans, tone = soon and "warn" or "muted"}
end

function Card.events(s)
    local list = {}
    for _, event in ipairs(s.events) do
        if event.minutes <= weekDays * 1440 then list[#list + 1] = {text = event.text, minutes = event.minutes, tone = eventTone(s, event)} end
    end
    return list
end

-- What it takes, with the numbers standing out: what stops a loss, or what holds it.
local function advice(s)
    local day = math.floor(s.restHour * 24 / 10 + 0.5) * 10
    local strong, quiet = colors.text, colors.muted
    if s.calories < s.lossLine then
        local need = math.ceil((s.lossLine - s.calories) / 10) * 10
        return {{"Eat about ", quiet}, {kcal(need), strong}, {" to stop losing weight, then ", quiet},
            {kcal(day) .. "/day", strong}, {" at rest holds it.", quiet}}
    end
    if s.calories > s.gainLine then
        local hours = (s.calories - s.gainLine) / math.max(1, s.restHour)
        local game, realTime = Clock.parts(hours * 60)
        return {{"Gaining until about ", quiet}, {game, strong}, {" (" .. realTime .. " real)", colors.faint},
            {" of rest burns it back to steady.", quiet}}
    end
    return {{"Steady. About ", quiet}, {kcal(day) .. "/day", strong}, {" at rest keeps it here.", quiet}}
end

local function calorieZones(s)
    local want = direction(s.goal)
    local r = Nutrition.rules.calories
    local losing = want < 0 and colors.good or colors.warn
    local gaining = want > 0 and colors.good or colors.warn
    return {
        {from = r.low, to = s.lossLine, color = losing, label = "Losing"},
        {from = s.lossLine, to = s.gainLine, color = want == 0 and colors.good or colors.muted, label = "Steady"},
        {from = s.gainLine, to = r.high, color = gaining, label = "Gaining"},
    }
end

local function zoneColor(zones, value)
    for _, zone in ipairs(zones) do if value >= zone.from and value <= zone.to then return zone.color end end
    return colors.text
end

-- "In 8d 3h (1d real)" for an event the tips mention, or nothing.
local function soonLine(s, id, text)
    local event = find(s, id)
    if not event then return false end
    local a, b = when(event.minutes)
    return {{text .. " in ", colors.muted}, a, b, {" if you rest and eat nothing.", colors.muted}}
end

local function calorieTip(s, zones)
    local value = zoneColor(zones, s.calories)
    return Theme.rich({
        {{"Stored energy: ", colors.muted}, {kcal(s.calories), value}},
        {{"Weight goes down below ", colors.muted}, {kcal(s.lossLine), colors.text}, {" and up above ", colors.muted}, {kcal(s.gainLine), colors.text}, {".", colors.muted}},
        {{"Resting burns ", colors.muted}, {kcal(s.restHour), colors.text}, {" per in-game hour.", colors.muted}},
        soonLine(s, "lossStarts", "Starts losing weight") or soonLine(s, "gainStops", "Stops gaining weight"),
    })
end

Card.trendTone, Card.trendText = trendTone, trendText

-- Carbs, fat and protein as three aligned scales over the game's range, each
-- with its lines numbered and the zone it is in named inside the bar. The
-- effect that applies now is also written by the value, so it never depends on
-- the zone being wide enough to name.
local function macros(s, rows)
    local r, g, p = Nutrition.rules.macros, Nutrition.rules.gain, Nutrition.rules.protein
    local richTone = direction(s.goal) > 0 and colors.good or colors.warn
    -- Past these lines carbs or fat speed weight gain up: the higher of the two
    -- counts, and only while gaining (Nutrition.rate).
    local gaining = s.calories > s.gainLine
    local richMarks = {{value = g.rich, text = number(g.rich)}, {value = g.richer, text = number(g.richer)}}
    local function boost(value) return value > g.richer and g.richerBoost or value > g.rich and g.richBoost or nil end
    -- Only the macro that sets the boost shows it (both when they tie).
    local applied = boost(math.max(s.carbs, s.fat))
    local function sets(value) return gaining and applied ~= nil and boost(value) == applied end
    local function richEffect(value)
        if not sets(value) then return nil, colors.muted end
        return factor(applied), richTone
    end
    -- The zones stay quiet for a macro that is not setting the boost right now.
    local function richZones(value)
        local quiet = not sets(value)
        return {plain(r.low, g.rich), {from = g.rich, to = g.richer, color = richTone, alpha = 0.25, label = factor(g.richBoost), quiet = quiet},
            {from = g.richer, to = r.high, color = richTone, alpha = 0.5, label = factor(g.richerBoost), quiet = quiet}}
    end
    local function richTip(name, value, tone)
        return Theme.rich({
            {{name .. ": ", colors.muted}, {grams(value), tone == colors.muted and colors.text or tone}},
            {{"Above " .. grams(g.rich) .. ": weight goes on ", colors.muted}, {factor(g.richBoost), richTone}, {" faster while gaining.", colors.muted}},
            {{"Above " .. grams(g.richer) .. ": ", colors.muted}, {factor(g.richerBoost), richTone}, {". The higher of carbs or fat counts.", colors.muted}},
            not gaining and {{"Not gaining now, so it has no effect.", colors.faint}} or false,
            soonLine(s, "richEnds", "Fast weight gain ends"),
        })
    end
    local proteinEffect, proteinColor
    if s.proteinEffect == "bonus" then proteinEffect, proteinColor = factor(p.bonusXp), colors.good
    elseif s.proteinEffect == "penalty" then proteinEffect, proteinColor = factor(p.penaltyXp), colors.bad
    else proteinColor = colors.muted end
    local proteinTip = Theme.rich({
        {{"Protein: ", colors.muted}, {grams(s.protein), proteinColor == colors.muted and colors.text or proteinColor}},
        {{"From " .. grams(p.bonus) .. " to " .. grams(p.bonusTop) .. ": Strength XP ", colors.muted}, {factor(p.bonusXp), colors.good}, {".", colors.muted}},
        {{"Below " .. grams(p.penalty) .. ": Strength XP ", colors.muted}, {factor(p.penaltyXp), colors.bad}, {".", colors.muted}},
        soonLine(s, "bonusEnds", "The bonus ends") or soonLine(s, "penaltyStarts", "The penalty starts") or soonLine(s, "bonusStarts", "The bonus starts"),
    })
    local proteinZones = {{from = r.low, to = p.penalty, color = colors.bad, alpha = 0.45, label = factor(p.penaltyXp)},
        plain(p.penalty, p.bonus), {from = p.bonus, to = p.bonusTop, color = colors.good, alpha = 0.45, label = factor(p.bonusXp)},
        plain(p.bonusTop, r.high)}
    local proteinMarks = {{value = p.penalty, text = number(p.penalty)}, {value = p.bonus, text = number(p.bonus)}, {value = p.bonusTop, text = number(p.bonusTop)}}
    local hover = s.hover and s.hover.food
    local carbEffect, carbColor = richEffect(s.carbs)
    local fatEffect, fatColor = richEffect(s.fat)
    local list = {
        {"Carbs", s.carbs, carbEffect, carbColor, richZones(s.carbs), richMarks, hover and hover.carbs, richTip("Carbs", s.carbs, carbColor)},
        {"Fat", s.fat, fatEffect, fatColor, richZones(s.fat), richMarks, hover and hover.fat, richTip("Fat", s.fat, fatColor)},
        {"Protein", s.protein, proteinEffect, proteinColor, proteinZones, proteinMarks, hover and hover.protein, proteinTip},
    }
    local function value(m) return m[3] and {{grams(m[2]), m[4]}, {" " .. m[3], m[4]}} or {{grams(m[2]), m[4] == colors.muted and colors.text or m[4]}} end
    -- The three bars line up: one label column and one value column.
    local labelWidth, valueWidth = 0, 0
    for _, m in ipairs(list) do
        labelWidth = math.max(labelWidth, Theme.width(m[1]))
        valueWidth = math.max(valueWidth, Theme.spansWidth(value(m)))
    end
    rows[#rows + 1] = {kind = "text", spans = {{"Past the lines, the higher of carbs or fat speeds up weight gain; protein changes Strength XP.", colors.faint}}, tight = true}
    for _, m in ipairs(list) do
        local label, amount, tone, zones, marks, add, tip = m[1], m[2], m[4], m[5], m[6], m[7], m[8]
        rows[#rows + 1] = {kind = "meter", compact = true, label = label, labelWidth = labelWidth, valueWidth = valueWidth,
            low = r.low, high = r.high, value = amount, zones = zones, marks = marks,
            color = tone == colors.muted and colors.text or tone, rightSpans = value(m),
            -- A food that adds none of it leaves no hollow marker.
            ghost = add and add ~= 0 and math.max(r.low, math.min(r.high, amount + add)) or nil, tip = tip}
    end
end

-- The weight on the game's bands, zoomed to the survivor, with an arrow on
-- the marker for the way it is moving. (The rate and when the next band
-- comes are in the line above, so the bar carries no second marker.)
local function weightScale(s)
    local low = math.floor(s.weight - scaleReach)
    local high = math.ceil(s.weight + scaleReach)
    local zones, from = {}, Nutrition.rules.weight.floor
    for _, band in ipairs(Nutrition.bands) do
        local to = math.min(band.upTo, high)
        zones[#zones + 1] = {from = from, to = to, color = tones[band.tone], label = Nutrition.name(band), alpha = 0.45}
        from = to
    end
    local _, description = Nutrition.trait(s.band)
    local floor, top = Nutrition.range(s.bandIndex)
    local range = top < math.huge and string.format("%g to %g kg", floor, top) or string.format("over %g kg", floor)
    local tip = {{{Nutrition.name(s.band), tones[s.band.tone]}}, {{range, colors.faint}}}
    if description then tip[#tip + 1] = {{description, colors.text}} end
    local lead = headline(s)
    if lead and lead.id:find("^band") then
        local a, b = when(lead.minutes)
        tip[#tip + 1] = {{lead.text, tones[lead.tone]}, {" in ", colors.muted}, a, b, {" if you rest and eat nothing.", colors.muted}}
    end
    -- The band lines inside the visible range, numbered under the bar.
    local marks = {}
    for _, band in ipairs(Nutrition.bands) do
        if band.upTo > low and band.upTo < high then marks[#marks + 1] = {value = band.upTo, text = string.format("%g", band.upTo)} end
    end
    local legend = {{spans = {{"now ", colors.muted}, {string.format("%.1f kg", s.weight), tones[s.band.tone]}}}}
    local trend = s.perDay > 0 and 1 or s.perDay < 0 and -1 or 0
    if trend ~= 0 then tip[#tip + 1] = {{"The arrow shows which way your weight is moving: ", colors.faint}, {trendText(s), trendTone(s)}, {".", colors.faint}} end
    return {kind = "meter", label = "Weight band", low = low, high = high, value = s.weight, trend = trend, zones = zones,
        color = tones[s.band.tone], marks = marks, legend = legend, tip = Theme.rich(tip)}
end

local activityNames = {asleep = "Asleep", resting = "Resting", walking = "Walking", running = "Running", sprinting = "Sprinting"}

local function details(window, s, rows)
    if #s.events > 0 then
        rows[#rows + 1] = {kind = "text", text = "If you rest and eat nothing:", color = colors.faint, tight = true}
        for _, event in ipairs(s.events) do
            local a, b = when(event.minutes)
            local tone = tones[eventTone(s, event)] or colors.muted
            rows[#rows + 1] = {kind = "event", text = event.text, color = tone, textColor = tone == colors.muted and colors.text or tone,
                rightSpans = {a, b}, tip = Clock.tip(event.minutes)}
        end
        rows[#rows + 1] = {kind = "gap", height = 4}
    end
    local p = Nutrition.rules.protein
    local metabolism = s.slow and "Slow" or s.fast and "Fast" or "Normal"
    rows[#rows + 1] = {kind = "fact", label = "Metabolism", value = metabolism, valueColor = (s.slow or s.fast) and colors.warn or colors.text,
        note = "Gains above " .. kcal(s.gainLine) .. ", loses below " .. kcal(s.lossLine) .. ".",
        noteSpans = {{"Gains above ", colors.faint}, {kcal(s.gainLine), colors.text}, {", loses below ", colors.faint}, {kcal(s.lossLine), colors.text}, {".", colors.faint}}}
    local doing = activityNames[s.activity] or activityNames.resting
    local extra = s.warmth > 1.05 and string.format(", keeping warm %s", factor(math.floor(s.warmth * 10 + 0.5) / 10)) or ""
    rows[#rows + 1] = {kind = "fact", label = "Burning now", valueSpans = {{kcal(s.burnHour), colors.text}, {" per hour", colors.faint}},
        note = doing .. extra .. ".",
        noteSpans = {{doing, colors.muted}, {extra ~= "" and ", keeping warm " or "", colors.faint},
            {extra ~= "" and factor(math.floor(s.warmth * 10 + 0.5) / 10) or "", colors.warn}, {".", colors.faint}}}
    local strength = s.proteinEffect == "bonus" and p.bonusXp or s.proteinEffect == "penalty" and p.penaltyXp or 1
    rows[#rows + 1] = {kind = "fact", label = "Strength XP", value = factor(strength),
        valueColor = strength > 1 and colors.good or strength < 1 and colors.bad or colors.muted}
    rows[#rows + 1] = {kind = "fact", label = "Fitness XP", value = s.fitnessBlocked and "Blocked at this weight" or "Normal",
        valueColor = s.fitnessBlocked and colors.bad or colors.muted}
    rows[#rows + 1] = {kind = "gap", height = 4}
    for _, id in ipairs({"dietGoal", "foodTooltip", "foodHover"}) do
        local entry, text = Options.choice(id), Options.windowText[id]
        rows[#rows + 1] = {kind = "setting", label = text[1], value = entry.short or entry.label, menu = true,
            tip = entry.help or text[2], onClick = function() window:openChoiceMenu(id) end}
    end
end

function Card.rows(window, s, rows)
    local lead = headline(s)
    local sub
    if lead then
        local a, b = when(lead.minutes)
        sub = {{lead.text, tones[eventTone(s, lead)] or colors.text}, {" in ", colors.muted}, a, b, {" if you rest and eat nothing.", colors.muted}}
    else sub = {{"No change ahead while resting.", colors.muted}} end
    rows[#rows + 1] = {kind = "headline", big = string.format("%.1f kg", s.weight), word = Nutrition.name(s.band),
        wordColor = tones[s.band.tone], right = trendText(s), rightColor = trendTone(s), subSpans = sub}
    rows[#rows + 1] = weightScale(s)
    local zones = calorieZones(s)
    local r = Nutrition.rules.calories
    local food = s.hover and s.hover.food
    local value = zoneColor(zones, s.calories)
    local legend = {{spans = {{kcal(s.calories), value}}}}
    local after = food and food.calories ~= 0 and math.max(r.low, math.min(r.high, s.calories + food.calories)) or nil
    if after then legend[2] = {ghost = true, spans = {{"after eating ", colors.muted}, {kcal(after), zoneColor(zones, after)}}} end
    rows[#rows + 1] = {kind = "meter", label = "Calories", legend = legend,
        low = r.low, high = r.high, value = s.calories, zones = zones, color = value, ghost = after,
        marks = {{value = s.lossLine, text = number(s.lossLine)}, {value = s.gainLine, text = number(s.gainLine)}},
        tip = calorieTip(s, zones)}
    rows[#rows + 1] = {kind = "text", spans = advice(s), color = colors.muted}
    macros(s, rows)
    local open = window.cardDetail and window.cardDetail.nutrition
    rows[#rows + 1] = {kind = "setting", label = "Details", value = open and "Hide" or "Show",
        onClick = function()
            window.cardDetail = window.cardDetail or {}
            window.cardDetail.nutrition = not open or nil
            window:invalidate(true)
        end}
    if open then details(window, s, rows) end
end

return Card
