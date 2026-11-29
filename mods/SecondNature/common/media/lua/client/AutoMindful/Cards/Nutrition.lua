-- The Nutrition card: the weight and where it is heading first, on the
-- game's own weight bands, then the energy balance and the three macros with
-- the game's lines drawn on them, and the details on demand. Every threshold
-- and multiplier is the game's (Nutrition.rules, checked by tools/game_rules.py).
-- Colours follow the diet goal: green moves toward it, amber away.
local Clock = require "AutoMindful/Clock"
local Diet = require "AutoMindful/Diet"
local Nutrition = require "AutoMindful/Nutrition"
local Options = require "AutoMindful/Options"
local Theme = require "AutoMindful/Theme"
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
    s.events, s.week = project(player, s)
    s.goal = Diet.goal(player)
    s.setGoal = Options.dietGoal and Options.dietGoal() or "auto"
    local hover = AutoMindful and AutoMindful.FoodHover and AutoMindful.FoodHover.recent(player)
    s.hover = hover
    return s
end

local function kcal(value) return number(value) .. " kcal" end
local function grams(value) return number(value) .. " g" end
local function factor(value) return string.format("x%g", value) end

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

function Card.pill(s) return {text = Nutrition.name(s.band), tone = s.band.tone} end

function Card.glance(s)
    local lead = headline(s)
    local away = trendTone(s) == colors.warn
    local soon = lead and lead.id:find("^band") and lead.minutes < 3 * 1440
    if not (soon or away or s.proteinEffect == "penalty") then return nil end
    local text = string.format("%.1f kg, %s", s.weight, trendText(s):lower())
    if soon then text = text .. "; " .. lead.text:lower() .. " in " .. Clock.game(lead.minutes) end
    return {text = text, tone = soon and "warn" or "muted"}
end

-- Starting to lose or stopping gaining is only news against the goal.
local function eventTone(s, event)
    local want = direction(s.goal)
    if event.id == "lossStarts" then return want > 0 and "warn" or want < 0 and "good" or "muted" end
    if event.id == "gainStops" then return want > 0 and "warn" or "muted" end
    return event.tone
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

local function macros(s)
    local r, g, p = Nutrition.rules.macros, Nutrition.rules.gain, Nutrition.rules.protein
    local function at(value) return (value - r.low) / (r.high - r.low) end
    local gainingGood = direction(s.goal) > 0
    local richTone = gainingGood and colors.good or colors.warn
    -- Carbs and fat past these lines speed weight gain up, while gaining.
    local richZones = {{from = at(g.rich), to = at(g.richer), color = richTone, alpha = 0.25},
        {from = at(g.richer), to = 1, color = richTone, alpha = 0.5}}
    local function rich(value)
        if value > g.richer then return "Gain " .. factor(g.richerBoost), richTone end
        if value > g.rich then return "Gain " .. factor(g.richBoost), richTone end
        return nil, colors.muted
    end
    local function richTip(name, value, tone)
        return Theme.rich({
            {{name .. ": ", colors.muted}, {grams(value), tone == colors.muted and colors.text or tone}},
            {{"Above " .. grams(g.rich) .. ": weight goes on ", colors.muted}, {factor(g.richBoost), richTone}, {" faster while gaining.", colors.muted}},
            {{"Above " .. grams(g.richer) .. ": ", colors.muted}, {factor(g.richerBoost), richTone}, {".", colors.muted}},
            soonLine(s, "richEnds", "Fast weight gain ends"),
        })
    end
    local carbNote, carbColor = rich(s.carbs)
    local fatNote, fatColor = rich(s.fat)
    local proteinNote, proteinColor = "No XP bonus", colors.muted
    if s.proteinEffect == "bonus" then proteinNote, proteinColor = "Strength XP " .. factor(p.bonusXp), colors.good
    elseif s.proteinEffect == "penalty" then proteinNote, proteinColor = "Strength XP " .. factor(p.penaltyXp), colors.bad
    elseif s.protein >= p.bonusTop then proteinNote = "Above the bonus" end
    local proteinTip = Theme.rich({
        {{"Protein: ", colors.muted}, {grams(s.protein), proteinColor == colors.muted and colors.text or proteinColor}},
        {{"From " .. grams(p.bonus) .. " to " .. grams(p.bonusTop) .. ": Strength XP ", colors.muted}, {factor(p.bonusXp), colors.good}, {".", colors.muted}},
        {{"Below " .. grams(p.penalty) .. ": Strength XP ", colors.muted}, {factor(p.penaltyXp), colors.bad}, {".", colors.muted}},
        soonLine(s, "bonusEnds", "The bonus ends") or soonLine(s, "penaltyStarts", "The penalty starts") or soonLine(s, "bonusStarts", "The bonus starts"),
    })
    local hover = s.hover and s.hover.food
    local function after(value, add) return hover and at(math.max(r.low, math.min(r.high, value + add))) or nil end
    local function cell(label, value, note, tone, mark, zones, add, tip)
        return {label = label, value = grams(value), valueColor = tone == colors.muted and colors.text or tone,
            fraction = at(value), mark = at(mark), zones = zones, color = tone == colors.muted and colors.faint or tone,
            note = note or "", noteColor = tone, ghost = after(value, add), tip = tip}
    end
    return {kind = "gauges", cells = {
        cell("Carbs", s.carbs, carbNote, carbColor, g.rich, richZones, hover and hover.carbs or 0, richTip("Carbs", s.carbs, carbColor)),
        cell("Fat", s.fat, fatNote, fatColor, g.rich, richZones, hover and hover.fat or 0, richTip("Fat", s.fat, fatColor)),
        cell("Protein", s.protein, proteinNote, proteinColor, p.bonus,
            {{from = 0, to = at(p.penalty), color = colors.bad, alpha = 0.45}, {from = at(p.bonus), to = at(p.bonusTop), color = colors.good, alpha = 0.45}},
            hover and hover.protein or 0, proteinTip),
    }}
end

-- The weight on the game's bands, zoomed to the survivor, and where a week of
-- resting without food would leave them (the hollow marker).
local function weightScale(s)
    local low = math.floor(math.min(s.weight, s.week or s.weight) - scaleReach)
    local high = math.ceil(math.max(s.weight, s.week or s.weight) + scaleReach)
    local zones, from = {}, Nutrition.rules.weight.floor
    for _, band in ipairs(Nutrition.bands) do
        local to = math.min(band.upTo, high)
        zones[#zones + 1] = {from = from, to = to, color = tones[band.tone], label = Nutrition.name(band), alpha = 0.45}
        from = to
    end
    local weekBand = s.week and Nutrition.band(s.week)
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
    return {kind = "meter", label = "Weight band", low = low, high = high, value = s.weight, ghost = s.week, zones = zones,
        color = tones[s.band.tone],
        rightSpans = s.week and {{"in " .. weekDays .. " days: ", colors.faint}, {string.format("%.1f kg", s.week), tones[weekBand.tone]}} or nil,
        tip = Theme.rich(tip)}
end

local activityNames = {asleep = "Asleep", resting = "Resting", walking = "Walking", running = "Running", sprinting = "Sprinting"}

local function details(window, s, rows)
    if #s.events > 0 then
        rows[#rows + 1] = {kind = "text", text = "If you rest and eat nothing:", color = colors.faint, tight = true}
        for _, event in ipairs(s.events) do
            local a, b = when(event.minutes)
            local tone = tones[eventTone(s, event)] or colors.muted
            rows[#rows + 1] = {kind = "event", text = event.text, color = tone, textColor = tone == colors.muted and colors.text or tone,
                rightSpans = {a, b}, tip = "In " .. Clock.both(event.minutes) .. " at normal speed."}
        end
        rows[#rows + 1] = {kind = "gap", height = 4}
    end
    local p = Nutrition.rules.protein
    local metabolism = s.slow and "Slow" or s.fast and "Fast" or "Normal"
    rows[#rows + 1] = {kind = "fact", label = "Metabolism", value = metabolism, valueColor = (s.slow or s.fast) and colors.warn or colors.text,
        note = "Gains above " .. kcal(s.gainLine) .. ", loses below " .. kcal(s.lossLine) .. "."}
    local doing = activityNames[s.activity] or activityNames.resting
    local extra = s.warmth > 1.05 and string.format(", keeping warm %s", factor(math.floor(s.warmth * 10 + 0.5) / 10)) or ""
    rows[#rows + 1] = {kind = "fact", label = "Burning now", valueSpans = {{kcal(s.burnHour), colors.text}, {" per hour", colors.faint}},
        note = doing .. extra .. "."}
    local strength = s.proteinEffect == "bonus" and p.bonusXp or s.proteinEffect == "penalty" and p.penaltyXp or 1
    rows[#rows + 1] = {kind = "fact", label = "Strength XP", value = factor(strength),
        valueColor = strength > 1 and colors.good or strength < 1 and colors.bad or colors.muted}
    rows[#rows + 1] = {kind = "fact", label = "Fitness XP", value = s.fitnessBlocked and "Blocked at this weight" or "Normal",
        valueColor = s.fitnessBlocked and colors.bad or colors.muted}
    rows[#rows + 1] = {kind = "gap", height = 4}
    for _, id in ipairs({"dietGoal", "foodHover"}) do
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
    local right = {{kcal(s.calories), value}}
    if food then
        local after = math.max(r.low, math.min(r.high, s.calories + food.calories))
        right = {{kcal(s.calories), value}, {" to ", colors.faint}, {kcal(after), zoneColor(zones, after)}}
    end
    rows[#rows + 1] = {kind = "meter", label = "Calories", rightSpans = right,
        low = r.low, high = r.high, value = s.calories, zones = zones, color = value,
        ghost = food and math.max(r.low, math.min(r.high, s.calories + food.calories)) or nil,
        ticks = {s.lossLine, s.gainLine}, tip = calorieTip(s, zones)}
    rows[#rows + 1] = {kind = "text", spans = advice(s), color = colors.muted}
    rows[#rows + 1] = macros(s)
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
