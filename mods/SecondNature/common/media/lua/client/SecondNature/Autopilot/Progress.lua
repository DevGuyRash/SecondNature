local Text = require "SecondNature/Core/Lang/Text"
local Num = require "SecondNature/Core/Lang/Num"
local Progress = {}

local function sample(level, current, required, total)
    local capped = level >= 10
    return {level=level, current=capped and 0 or math.max(0, current), required=capped and 0 or required,
        fraction=capped and 1 or Num.clamp(required > 0 and current / required or 0, 0, 1),
        total=total, capped=capped}
end

local function hidden(player, name)
    if not player or not HiddenSkills or not HiddenSkills.getSkill then return nil end
    local values = HiddenSkills.getSkill(player, name)
    if type(values) ~= "table" then return nil end
    local level, current, required = values[1], values[2], values[3]
    if type(level) ~= "number" or level < 0 or level > 10 or level ~= math.floor(level) then return nil end
    if level == 10 then return sample(level, 0, 0) end
    if type(current) ~= "number" or not (current >= 0 and current-current == 0)
        or type(required) ~= "number" or not (required > 0 and required-required == 0) then return nil end
    return sample(level, current, required)
end

function Progress.yoga(player) return hidden(player, "Yoga") end

-- Art and Wellness are independent. Lifestyle filters and caches its own active contexts.
function Progress.inventions()
    local bench = InventionsMenu and InventionsMenu.workbench
    if not bench or not LSGetContextOptions then return end
    local contexts = LSGetContextOptions(0, "contextCGTable") or {}
    for _, entry in ipairs(contexts) do
        if entry.contextname == bench then return contexts end
    end
end

function Progress.inventing(player)
    if Progress.inventions() then return hidden(player, "Inventing") end
end

-- Any game perk: level, XP into it and XP it needs.
function Progress.perk(player, perk)
    if not player or not perk or not perk.getXpForLevel or not perk.getTotalXpForLevel then return nil end
    local level, total = player:getPerkLevel(perk), player:getXp():getXP(perk)
    local required = level < 10 and perk:getXpForLevel(level + 1) or 0
    return sample(level, total - perk:getTotalXpForLevel(level), required, total)
end

-- Every declared skill that can be read, by the entry that owns it.
function Progress.snapshot(player)
    local result = {}
    if not player then return result end
    local Registry = require "SecondNature/Autopilot/Registry"
    for _, entry in ipairs(Registry.all()) do
        result[entry.id] = Registry.progress(player, entry)
    end
    return result
end

function Progress.number(value)
    if value == math.floor(value) then return tostring(value) end
    return Text.decimal(value)
end

function Progress.xpText(value)
    if not value then return "XP unavailable" end
    if value.capped then return "MAX" end
    return string.format("%s / %s XP (%.1f%%)", Progress.number(value.current), Progress.number(value.required), value.fraction * 100)
end

function Progress.text(value)
    if not value then return "XP unavailable" end
    return string.format("Level %d / 10 - %s", value.level, Progress.xpText(value))
end

function Progress.change(previous, current)
    if not previous or not current then return nil end
    local difference
    if previous.total and current.total then difference = current.total - previous.total
    elseif current.level == previous.level then
        if current.capped then return nil end
        difference = current.current - previous.current
    elseif current.level == previous.level + 1 and not current.capped then
        difference = previous.required - previous.current + current.current
    end
    if difference and math.abs(difference) >= 0.005 then
        return {amount=difference, positive=difference > 0}
    end
    local levels = current.level - previous.level
    if levels ~= 0 then return {levels=levels, positive=levels > 0} end
end

return Progress
