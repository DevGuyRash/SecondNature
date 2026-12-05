-- The Wounds card: each hurt part, most dangerous first, every condition in
-- its colour, what comes next for it, and one click to see it through.
local Clock = require "SecondNature/Autopilot/Clock"
local Controller = require "SecondNature/Autopilot/Controller"
local Options = require "SecondNature/Autopilot/Options"
local Theme = require "SecondNature/Autopilot/Theme"
local Treat = require "SecondNature/Autopilot/Treat"
local CareMenu = require "SecondNature/Autopilot/CareMenu"
local Wounds = require "SecondNature/Autopilot/Wounds"
local colors = Theme.colors

local Card = {id = "wounds", title = "Wounds", order = 10}
-- Tones (good, warn, bad, muted) are colours of the same name.
local tones = colors

function Card.read(player, window)
    local list = Wounds.read(player)
    if #list == 0 then return nil end
    -- Elsewhere than the Body tab only the first wound's plan is shown (its Treat button).
    local all = not window or window.view == "body"
    local model = {player = player, list = list}
    model.care, model.worst = Wounds.summary(list)
    model.allowed, model.why = Treat.allowed(player)
    model.health = math.floor((player:getBodyDamage():getOverallBodyHealth() or 100) + 0.5)
    model.bleeding = player:getBodyDamage():getNumPartsBleeding()
    -- What the First aid job (or the running job) is seeing to now.
    local status = Controller.status(player)
    local focus = status.active and status.aidFocus
    model.treating = focus and function(part) return focus.parts == nil or focus.parts[part] == true end or nil
    for index, wound in ipairs(list) do
        if wound.danger > 0 and (all or index == 1) then wound.plan = Treat.plan(player, wound.part) end
    end
    return model
end

function Card.pill(m)
    if m.care == 0 then return {text = "Healing", tone = "good"} end
    return {text = m.care .. (m.care == 1 and " needs care" or " need care"), tone = m.worst, urgent = m.worst == "bad"}
end

function Card.glance(m)
    local first = m.list[1]
    if m.care == 0 then return nil end
    local bleeding = first.part:bleeding() and not first.part:bandaged()
    local player = m.player
    local action = first.plan and first.plan.count > 0 and {text = "Treat", disabled = not m.allowed, tip = m.allowed and Treat.tip(first.plan) or m.why,
        onClick = function()
            if m.care > 1 and not bleeding then Treat.request(player, nil) else Treat.request(player, first.part) end
        end}
    if action and m.care > 1 and not bleeding then action.text = "Treat all" end
    local text = bleeding and ("Bleeding: " .. first.name) or (m.care .. (m.care == 1 and " wound needs care" or " wounds need care"))
    local spans = bleeding and {{"Bleeding", colors.bad}, {": ", colors.muted}, {first.name, colors.text}}
        or {{tostring(m.care), colors.text}, {m.care == 1 and " wound needs care" or " wounds need care", colors.muted}}
    return {text = text, spans = spans, tone = bleeding and "bad" or m.worst, urgent = bleeding, action = action}
end

function Card.events(m)
    local list = {}
    for _, wound in ipairs(m.list) do
        if wound.dirtyIn then list[#list + 1] = {text = "Dressing on the " .. wound.name:lower() .. " soaks through", minutes = wound.dirtyIn, tone = "warn"} end
        -- With the bone on its own, the heal time is the wounds' only.
        if wound.heal then
            list[#list + 1] = {text = wound.bone and ("Wounds on the " .. wound.name:lower() .. " heal") or (wound.name .. " heals"), minutes = wound.heal, tone = "good"}
        end
        if wound.bone then list[#list + 1] = {text = "Bone in the " .. wound.name:lower() .. " mends", minutes = wound.bone, tone = "good"} end
    end
    return list
end

-- "3h" in the text colour and " (9m real)" quieter.
local function when(minutes)
    local game, realTime = Clock.parts(minutes)
    return {game, colors.text}, {" (" .. realTime .. " real)", colors.faint}
end

-- What comes next for a part, in one line: text, colour and the same in spans.
local function nextLine(wound)
    local plan = wound.plan
    if wound.treating then return "Being seen to now.", colors.recovery end
    if plan and #plan.steps > 0 then
        local text = "Next: " .. plan.steps[1]
        local spans = {{"Next: ", colors.muted}, {plan.steps[1], colors.text}}
        if #plan.steps > 1 then
            text = text .. ", then " .. (#plan.steps - 1) .. " more"
            spans[#spans + 1] = {", then " .. (#plan.steps - 1) .. " more", colors.muted}
        end
        return text, colors.muted, spans
    end
    if plan and #plan.missing > 0 then
        return "Needs " .. plan.missing[1] .. ", none nearby.", colors.warn,
            {{"Needs ", colors.warn}, {plan.missing[1], colors.text}, {", none nearby.", colors.warn}}
    end
    local spans, parts = {}, {}
    local heals = wound.bone and "Wounds heal" or "Heals"
    if wound.heal and wound.healDressed then
        -- Undressed it heals many times slower: the time a dressing would give first.
        local a, b = when(wound.healDressed)
        parts[#parts + 1] = heals:lower() .. " in about " .. Clock.game(wound.healDressed) .. " once dressed; " .. Clock.game(wound.heal) .. " undressed"
        for _, span in ipairs({{heals, colors.good}, {" in about ", colors.muted}, a, {" once dressed", colors.muted}, b,
            {"; " .. Clock.game(wound.heal) .. " undressed", colors.faint}}) do spans[#spans + 1] = span end
    elseif wound.heal then
        local a, b = when(wound.heal)
        parts[#parts + 1] = heals:lower() .. " in about " .. Clock.game(wound.heal)
        for _, span in ipairs({{heals, colors.good}, {" in about ", colors.muted}, a, b}) do spans[#spans + 1] = span end
    end
    if wound.bone then
        -- The broken bone: the time a splint would give, else as it is.
        local a, b = when(wound.boneSplinted or wound.bone)
        parts[#parts + 1] = "bone mends in about " .. Clock.game(wound.boneSplinted or wound.bone) .. (wound.boneSplinted and " once splinted" or "")
        if #spans > 0 then spans[#spans + 1] = {"; ", colors.muted} end
        for _, span in ipairs({{#spans > 0 and "bone mends" or "Bone mends", colors.good}, {" in about ", colors.muted}, a,
            {wound.boneSplinted and " once splinted" or "", colors.muted}, b}) do spans[#spans + 1] = span end
    end
    if wound.dirtyIn then
        local a, b = when(wound.dirtyIn)
        parts[#parts + 1] = "dressing soaks through in about " .. Clock.game(wound.dirtyIn)
        if #spans > 0 then spans[#spans + 1] = {"; ", colors.muted} end
        for _, span in ipairs({{#spans > 0 and "dressing soaks through" or "Dressing soaks through", colors.warn}, {" in about ", colors.muted}, a, b}) do
            spans[#spans + 1] = span
        end
    end
    if #parts == 0 then return wound.danger > 0 and "Nothing to do for it right now." or "Healing.", wound.danger > 0 and colors.muted or colors.good end
    spans[#spans + 1] = {".", colors.muted}
    return Theme.joinSpans(spans), colors.good, spans
end

local function dressingMenu(window, player, wound)
    CareMenu.dressings(window:menu(), player, wound.part)
end

function Card.rows(window, m, rows)
    local player = window.player
    -- The whole body first, as the game's own panel rates it.
    if m.health then
        local healthTone = m.health < 40 and colors.bad or m.health < 75 and colors.warn or colors.good
        local bleeding = m.bleeding or 0
        local summary = "Health " .. m.health .. "%"
        local spans = {{"Health ", colors.muted}, {m.health .. "%", healthTone}}
        if bleeding > 0 then
            local parts = bleeding .. (bleeding == 1 and " part" or " parts")
            summary = summary .. ", bleeding from " .. parts
            spans[#spans + 1] = {", bleeding from ", colors.muted}
            spans[#spans + 1] = {parts, colors.bad}
        end
        spans[#spans + 1] = {".", colors.muted}
        rows[#rows + 1] = {kind = "text", text = summary .. ".", spans = spans, color = bleeding > 0 and colors.bad or healthTone}
    end
    if not m.allowed then rows[#rows + 1] = {kind = "text", text = m.why, color = colors.bad}
    elseif m.why then rows[#rows + 1] = {kind = "text", text = m.why, color = colors.warn} end
    local treatable, tips = 0, {}
    for _, wound in ipairs(m.list) do
        local plan = wound.plan
        wound.treating = m.treating and m.treating(wound.part) and plan and plan.count > 0
        local tags = {}
        for _, tag in ipairs(wound.tags) do tags[#tags + 1] = {text = tag.text, color = tones[tag.tone]} end
        local sub, subColor, subSpans = nextLine(wound)
        local buttons = {}
        -- A part with something still to do is never shown as cared for.
        local tone = wound.tone
        if plan and plan.count > 0 and tone == "good" then tone = "warn" end
        if plan and plan.count > 0 then
            treatable = treatable + 1
            local bleeder = Treat.bleedingElsewhere(player, wound.part)
            local tip = Treat.tip(plan, bleeder and "Any wound that is bleeding is dressed first." or nil)
            tips[#tips + 1] = wound.name .. ": " .. Treat.cost(plan)
            buttons[#buttons + 1] = {text = wound.treating and "Treating" or "Treat", color = tones[tone] or colors.recovery,
                disabled = not m.allowed or wound.treating, tip = tip, onClick = function() Treat.request(player, wound.part) end}
        end
        if wound.covered or (plan and plan.count > 0) then
            -- Quiet until it matters: shown on hover unless the dressing is dirty or soaking through.
            local due = wound.covered and (wound.part:isBandageDirty() or (wound.dirtyIn and wound.dirtyIn < 180))
            buttons[#buttons + 1] = {text = "Dressing", menu = true, color = colors.muted, disabled = not m.allowed,
                hoverOnly = not due and not (plan and plan.count > 0),
                tip = wound.covered and "Choose a fresh dressing for this part." or "Choose what to dress it with.",
                onClick = function() dressingMenu(window, player, wound) end}
        end
        local detail = {}
        if plan then
            local cost = Treat.cost(plan)
            if cost then detail[#detail + 1] = {{cost .. ".", colors.text}} end
            if #plan.missing > 0 then detail[#detail + 1] = {{"Not found nearby: ", colors.warn}, {table.concat(plan.missing, "; ") .. ".", colors.text}} end
        end
        if wound.boneSplinted then
            local a, b = when(wound.boneSplinted)
            detail[#detail + 1] = {{"Bone mends", colors.good}, {" in about ", colors.muted}, a, b, {" once splinted; ", colors.muted},
                {Clock.game(wound.bone) .. " unsplinted.", colors.faint}}
        elseif wound.bone then
            local a, b = when(wound.bone)
            detail[#detail + 1] = {{"Bone mends", colors.good}, {" in about ", colors.muted}, a, b, {" unsplinted.", colors.muted}}
        end
        if wound.healDressed then
            local a, b = when(wound.healDressed)
            detail[#detail + 1] = {{wound.bone and "Wounds heal" or "Heals", colors.good}, {" in about ", colors.muted}, a, b, {" once dressed; ", colors.muted},
                {Clock.game(wound.heal) .. " undressed.", colors.faint}}
        elseif wound.heal then
            local a, b = when(wound.heal)
            detail[#detail + 1] = {{wound.bone and "Wounds heal" or "Heals", colors.good}, {" in about ", colors.muted}, a, b, {" at this rate.", colors.muted}}
        end
        if wound.dirtyIn then
            local a, b = when(wound.dirtyIn)
            detail[#detail + 1] = {{"The dressing soaks through", colors.warn}, {" in about ", colors.muted}, a, b, {".", colors.muted}}
        end
        rows[#rows + 1] = {kind = "wound", title = wound.name, tags = tags, sub = sub, subSpans = subSpans, subColor = subColor,
            color = tones[tone], buttons = buttons, tip = #detail > 0 and Theme.rich(detail) or nil}
    end
    if treatable > 1 then
        rows[#rows + 1] = {kind = "buttons", buttons = {{text = "Treat all " .. treatable, color = colors.bad, disabled = not m.allowed,
            tip = "Every wound in turn, most dangerous first: <LINE> " .. table.concat(tips, " <LINE> "),
            onClick = function() Treat.request(player, nil) end}}}
    end
    local option, text = Options.option("recoveryFirstAid"), Options.windowText.recoveryFirstAid
    rows[#rows + 1] = {kind = "setting", label = "Autopilot treats wounds by itself", tip = text and text[2], toggle = option:getValue() == true,
        onClick = function() Options.set("recoveryFirstAid", option:getValue() ~= true); window:invalidate() end}
end

return Card
