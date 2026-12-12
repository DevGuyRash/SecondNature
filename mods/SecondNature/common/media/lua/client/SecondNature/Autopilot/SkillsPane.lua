-- Let the stock Skills pane lay out extra read-only rows for Lifestyle's hidden skills (Yoga, Inventing). Lifestyle owns their XP.
-- One implementation serves every hidden skill: the table lives on the bar class (YogaSkillBar.skills).
local Clock = require "SecondNature/Core/Runtime/Clock"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Handles = require "SecondNature/Autopilot/Handles"
local Tables = require "SecondNature/Core/Lang/Tables"
local Skills = Handles.SkillsPane or {}
Handles.SkillsPane = Skills
local REFRESH_MS = 250

local function isPerk(perk, key)
    return (perk.getId and perk:getId() == key) or (Perks[key] and perk:getType() == Perks[key])
end

local function rowName(row) return row.name end
-- B42's parent renderer asks only for boost and multiplier. Give those two reads
-- the real, inert stock enum. A hidden skill's descriptor itself never goes to Java.
local function rowType() return Perks.None end

-- Where a skill's row goes: the end of the first listed group, else after its anchor perk. Returns the group key and
-- the index of the perk the row follows, or nothing when the pane has neither.
local function place(pane, skill)
    for _, id in ipairs(skill.groups or {}) do
        for _, parent in ipairs(pane.sorted) do
            local key = parent:getType()
            local list = pane.perks[key]
            if list and #list > 0 and isPerk(parent, id) then return key, #list end
        end
    end
    for _, id in ipairs(skill.anchors or {}) do
        local group, anchor
        for _, parent in ipairs(pane.sorted) do
            local key = parent:getType()
            for i, perk in ipairs(pane.perks[key] or {}) do
                if isPerk(perk, id) then group, anchor = key, i end
            end
        end
        if group then return group, anchor end
    end
end

local function project(pane, state, skills)
    local listed = {}
    for _, parent in ipairs(pane.sorted) do
        for _, perk in ipairs(pane.perks[parent:getType()] or {}) do
            for _, skill in ipairs(skills) do
                -- upstream owns a skill's visible row, even in a collapsed group
                if isPerk(perk, skill.id) then listed[skill.id] = true end
            end
        end
    end
    local after, hidden, before, width, any = {}, {}, {}, pane.txtLen, false
    for _, skill in ipairs(skills) do
        if not listed[skill.id] then
            -- Optional or not-yet-ready Lifestyle data must not take down the native Skills tab, or another skill's row.
            local ok, progress = pcall(skill.read, pane.char)
            local group, index = nil, nil
            if ok and progress then group, index = place(pane, skill) end
            if group then
                local name = getTextOrNull and getTextOrNull("IGUI_perks_" .. skill.id)
                if not name or name == "" then name = skill.name end
                local row = state.rows[skill.id]
                if not row then
                    row = {skill = skill.id, getName = rowName, getType = rowType}
                    state.rows[skill.id] = row
                end
                row.name = name
                after[group] = after[group] or {}
                after[group][index] = after[group][index] or {}
                table.insert(after[group][index], row)
                hidden[row], any = true, true
                width = math.max(width, getTextManager():MeasureStringX(UIFont.Small, name))
            end
        end
    end
    if not any then return end
    local view, changes = {}, {}
    Tables.assign(view, pane.perks)
    for _, parent in ipairs(pane.sorted) do
        local key = parent:getType()
        local inserts = after[key]
        if inserts then
            after[key] = nil
            local rows, previous = {}, nil
            for i, perk in ipairs(pane.perks[key]) do
                rows[#rows+1], previous = perk, perk
                for _, row in ipairs(inserts[i] or {}) do
                    rows[#rows+1], before[row], previous = row, previous, row
                end
            end
            view[key] = rows
            changes[#changes+1] = {key = key, rows = rows}
        end
    end
    return {view = view, changes = changes, hidden = hidden, before = before, char = pane.char, width = width}
end

local function nativeSame(cache, skills)
    for _, skill in ipairs(skills) do
        if cache.native[skill.id] ~= Perks[skill.id] then return false end
    end
    return true
end

local function current(pane, state, skills)
    if not (Perks and Perks.None and pane.char and pane.char == getSpecificPlayer(pane.playerNum)
        and pane.sorted and pane.perks and pane.collapse and pane.progressBars and pane:isReallyVisible()) then
        state.cache = nil
        return nil
    end
    local t, c = Clock.wallMs(), state.cache
    if c and not pane.reloadSkillBar and pane.progressBarLoaded and c.char == pane.char and c.perks == pane.perks
        and c.sorted == pane.sorted and nativeSame(c, skills) and c.source == HiddenSkills
        and c.txtLen == pane.txtLen and t >= c.at and t-c.at < REFRESH_MS then return c.slot end
    local ok, slot = pcall(project, pane, state, skills)
    local native = {}
    for _, skill in ipairs(skills) do native[skill.id] = Perks[skill.id] end
    state.cache = {at=t, char=pane.char, perks=pane.perks, sorted=pane.sorted, native=native,
        source=HiddenSkills, txtLen=pane.txtLen, slot=ok and slot or nil}
    return state.cache.slot
end

local function sameSlot(a, b)
    if a == b then return true end
    if not a or not b or a.char ~= b.char or a.width ~= b.width or #a.changes ~= #b.changes then return false end
    for i, change in ipairs(a.changes) do
        local other = b.changes[i]
        if change.key ~= other.key or #change.rows ~= #other.rows then return false end
        for j, perk in ipairs(change.rows) do if perk ~= other.rows[j] then return false end end
    end
    return true
end

local function render(pane, original, hiddenBar, ...)
    local barClass = ISSkillProgressBar
    if not barClass or not barClass.new then return original(pane, ...) end
    local skills = hiddenBar.skills
    local state = pane.secondNatureYogaRow
    if not state then
        state = {rows={}, bars={}}
        pane.secondNatureYogaRow = state
    end
    if state.rendering then return original(pane, ...) end
    local slot = current(pane, state, skills)
    if not slot and not state.last and Tables.isEmpty(state.bars) then return original(pane, ...) end
    if pane.progressBarLoaded and not sameSlot(state.last, slot) then pane.reloadSkillBar = true end
    local rebuild = pane.reloadSkillBar or not pane.progressBarLoaded
    local selected, oldIndex, oldBars, hadTooltip, ownTooltip
    if rebuild then
        oldBars, oldIndex = state.bars, pane.joypadIndex
        selected = oldIndex and pane.progressBars[oldIndex]
        hadTooltip = selected and pane.barWithTooltip == selected
        local selectedIsOurs = false
        for _, skill in ipairs(skills) do
            local bar = oldBars[skill.id]
            if bar then
                bar:onMouseMoveOutside()
                if bar == selected then selectedIsOurs = true end
                if pane.barWithTooltip == bar then ownTooltip = true end
            end
        end
        if hadTooltip and not selectedIsOurs then selected:onMouseMoveOutside() end
        if hadTooltip or ownTooltip then pane.barWithTooltip = nil end
        state.bars = {}
    end
    local perks, width, stockNew = pane.perks, pane.txtLen, barClass.new
    local swapNew
    state.last, state.rendering = slot, true
    if slot then
        -- Only the one pane sees this private list, and only while its stock
        -- render runs. Native labels, row spacing, scroll extent and joypad
        -- order now all come from the same unmodified stock layout calculation.
        pane.perks, pane.txtLen = slot.view, slot.width
        if rebuild then
            swapNew = function(class, x, y, w, h, playerNum, perk, owner, ...)
                if class == barClass and owner == pane and slot.hidden[perk] then
                    local neighbor = pane.progressBars[#pane.progressBars]
                    if neighbor and neighbor.perk ~= slot.before[perk] and neighbor.viewDescriptor ~= slot.before[perk] then
                        neighbor = nil
                    end
                    local bar = hiddenBar:new(x, y, w, h, playerNum, perk, owner, neighbor)
                    state.bars[perk.skill] = bar
                    return bar
                end
                return stockNew(class, x, y, w, h, playerNum, perk, owner, ...)
            end
        end
    end

    local function finish(ok, ...)
        -- Restore before returning or propagating an unrelated stock/mod error.
        if slot then
            pane.perks, pane.txtLen = perks, width
        end
        state.rendering = nil
        if not ok then pane.reloadSkillBar = true; error((...), 0) end
        if rebuild and selected then
            local target
            for id, bar in pairs(oldBars) do
                if bar == selected then target = state.bars[id] end
            end
            local index = math.min(oldIndex, #pane.progressBars)
            for i, bar in ipairs(pane.progressBars) do
                if (target and bar == target) or (selected.perk and bar.perk == selected.perk) then index=i; break end
            end
            pane.joypadIndex = index > 0 and index or nil
            if hadTooltip and pane.joyfocus then pane:updateTooltipForJoypad() end
        end
        return ...
    end
    -- The stock bar constructor is replaced only while the stock render runs, and put back whatever it does.
    if swapNew then return finish(Hooks.swap(barClass, "new", swapNew, original, pane, ...)) end
    return finish(pcall(original, pane, ...))
end

function Skills.install()
    local class = ISCharacterInfo
    if not class or not class.render then return end
    local hiddenBar = require "SecondNature/Autopilot/YogaSkillBar"
    require("SecondNature/Autopilot/WellnessInfo").installMeditationTooltip(ISSkillProgressBar)
    Hooks.wrap("autopilot", class, "render", function(original, pane, ...) return render(pane, original, hiddenBar, ...) end,
        {id = "skillspane"})
end

return Skills
