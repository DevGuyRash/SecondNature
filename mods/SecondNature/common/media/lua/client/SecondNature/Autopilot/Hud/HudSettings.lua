-- The HUD's settings, each declared once here: the HUD settings window draws
-- them (its tabs are their sections), the panels' right-click menu offers the
-- quick ones, every one resets to its default, and they are saved per computer
-- and per split-screen player (like the window's place), in
-- Zomboid/Lua/SecondNature/autopilot/hud-<player> (Core/Data/Store).
--
-- Per stat: how it shows (mode), which way it counts (direction) and where it
-- starts to count as a problem (warn). Per group: hidden, or folded on the
-- panel, and the order of the groups (and of the skill categories inside
-- Skills). What belongs to the panels' frames (lock, hold, clicks through,
-- title bar, hint, the HUD key's hiding, each panel's background and size) is
-- kept with the core HUD's settings (Core/UI/Hud, HudSettings.frame); the
-- panels' places and docking are only the core's.
local Metrics = require "SecondNature/Autopilot/Hud/Metrics"
local Style = require "SecondNature/Autopilot/Hud/Style"
local Num = require "SecondNature/Core/Lang/Num"

local HudSettings = {}

local function choicesOf(list)
    local out = {}
    for _, item in ipairs(list) do out[#out + 1] = {item.id, item.label, item.tip} end
    return out
end
local accentChoices = {{"theme", "Theme's", "The theme's own accent."}}
for _, accent in ipairs(Style.accents) do accentChoices[#accentChoices + 1] = {accent.id, accent.label} end

-- {key, section, kind = "toggle" | "choice" | "slider", default, choices =
-- {{value, label, tip}}, min, max, step, unit, label, tip, quick, panel}.
-- Sections: "panel", "layout", "rows", "style", "body".
HudSettings.schema = {
    -- The panel
    {key = "vitals", section = "panel", kind = "toggle", default = true, label = "Show the Vitals panel", quick = true,
        tip = "A panel on the screen with the stats you choose, read live from the game."},
    {key = "lock", section = "panel", kind = "toggle", default = false, label = "Lock in place", quick = true,
        tip = "The panels cannot be moved or resized, so nothing shifts by accident."},
    {key = "hold", section = "panel", kind = "choice", default = 400, label = "Hold to move",
        choices = {{0, "Instant", "Pressing moves the panel at once, as most windows do."},
            {250, "Short", "Hold the button a quarter of a second, then drag."},
            {400, "Normal", "Hold the button for 0.4 seconds, then drag. A click, or a quick press while fighting, never moves it."},
            {700, "Long", "Hold the button for 0.7 seconds, then drag."}},
        tip = "How long to hold the mouse button on a panel before it follows the mouse. A quick click never moves it, so a panel stays put while you fight or move."},
    {key = "clickThrough", section = "panel", kind = "toggle", default = true, label = "Clicks pass through while aiming",
        tip = "While you aim (holding right-click), a swing or shot over a panel reaches the world instead of the panel."},
    {key = "title", section = "panel", kind = "toggle", default = true, label = "Title bar",
        tip = "A slim bar on top with the panel's name and how things stand at a glance."},
    {key = "hint", section = "panel", kind = "toggle", default = true, label = "Right-click hint",
        tip = "A faint \"Right-click for options\" while the pointer is over a panel."},
    {key = "keyAction", section = "panel", kind = "choice", default = "toggle", label = "HUD key",
        choices = {{"toggle", "Show / hide", "The key hides every panel, and shows them again."},
            {"cycle", "Cycle", "Each press steps on: every stat, then only problems, then hidden, then every stat again."}},
        tip = "What the HUD key does (set the key in Options, Mods, Second Nature)."},
    {key = "rate", section = "panel", kind = "choice", default = 250, label = "Update rate",
        choices = {{250, "Instant", "Four times a second."}, {1000, "1 s", "Once a second."}, {5000, "5 s", "Every five seconds."}},
        tip = "How often the values are read from the game. Slower is lighter; the changes are slow anyway."},
    -- Arrangement
    {key = "columns", section = "layout", kind = "choice", default = 1, label = "Arrangement",
        choices = {{1, "Vertical", "One column of stats."}, {2, "Two columns", "Split over two columns side by side: shorter, wider."},
            {"strip", "Horizontal", "A strip of small cells side by side, each its picture, value and bar, wrapping at the screen's edge."}},
        tip = "How the stats are laid out on the panel."},
    {key = "width", section = "layout", kind = "slider", default = 230, min = 150, max = 600, step = 10, unit = "px", label = "Width",
        tip = "How wide the Vitals panel (each column) is. Drag the grip at its bottom right corner too; double-click the grip for the default."},
    {key = "grouped", section = "layout", kind = "toggle", default = true, label = "Group headings",
        tip = "Survival, Mental, Body, Nutrition, Moodles, Other and Skills (a heading for each skill category inside) as headings; off lists the stats one after another."},
    {key = "foldClick", section = "layout", kind = "toggle", default = true, label = "Click a heading to fold it",
        tip = "Click a group's heading on the panel to fold it to one line (it still counts its problems), and again to open it."},
    {key = "onlyProblems", section = "layout", kind = "toggle", default = false, label = "Only show problems", quick = true,
        tip = "Stats set to Auto show only once they pass their warning line. Nothing showing means nothing is wrong. Stats set to Always still show."},
    {key = "needs", section = "layout", kind = "choice", default = "perStat", label = "Needs count",
        choices = {{"perStat", "Per stat", "Hunger and Thirst count down. Other needs count up."},
            {"need", "Up (empty is fine)", "Hunger's bar fills as you get hungry, as the game counts it."},
            {"left", "Down (full is fine)", "Hunger's bar is full when you are fed and empties as you get hungry, like Health."}},
        tip = "The bar and its percentage count in the same direction. Set a direction for all needs here, or change one in the Stats tab."},
    -- Rows
    {key = "rowStyle", section = "rows", kind = "choice", default = "inline", label = "Row layout",
        choices = {{"inline", "One line", "Picture, name, bar and value in one line, lined up in columns."},
            {"stacked", "Two lines", "Name and value on top, the bar under them: roomier names on a narrow panel."}},
        tip = "How each stat's row is laid out (vertical and two-column arrangements)."},
    {key = "compact", section = "rows", kind = "toggle", default = false, label = "Compact rows",
        tip = "Rows closer together, for more stats in less height."},
    {key = "icons", section = "rows", kind = "toggle", default = true, label = "Pictures",
        tip = "The game's moodle picture beside each stat that has one."},
    {key = "names", section = "rows", kind = "choice", default = "full", label = "Stat names",
        choices = {{"full", "Shown", "The stat's name beside its bar."}, {"auto", "Auto", "Names on a wide panel, pictures alone on a narrow one."},
            {"off", "Hidden", "Pictures only (a stat with no picture keeps its name)."}},
        tip = "Whether each stat's name shows."},
    {key = "values", section = "rows", kind = "choice", default = "beside", label = "Values",
        choices = {{"beside", "Beside the bar", "The number at the end of the row."}, {"bar", "In the bar", "Written over a taller bar."},
            {"off", "Hidden", "Bars only; hover a row for the number."}},
        tip = "Where each stat's number shows."},
    {key = "decimals", section = "rows", kind = "choice", default = "hover", label = "Exact percentages",
        choices = {{"hover", "On hover", "Whole percentages on the panel. Hover for the exact reading."},
            {"right", "On right", "Exact percentages beside the bars. The hover tip rounds the reading."},
            {"both", "Both", "Exact percentages beside the bars and on hover."}},
        tip = "Up to two decimal places. With Values hidden, the exact reading stays on hover only."},
    {key = "trend", section = "rows", kind = "toggle", default = true, label = "Trend arrows",
        tip = "Up or down since the last panel reading, in the direction the stat counts. No arrow while steady."},
    -- Style
    {key = "theme", section = "style", kind = "choice", default = "field", label = "Theme", choices = choicesOf(Style.themes),
        tip = "The panels' look: background, edge, text and bar colours."},
    {key = "accent", section = "style", kind = "choice", default = "theme", label = "Accent", choices = accentChoices,
        tip = "The colour of headings, the title and the panel's edge while you move it."},
    {key = "palette", section = "style", kind = "choice", default = "standard", label = "Colours",
        choices = {{"standard", "Standard", "Green through amber to red as a stat worsens."},
            {"colourblind", "Colour-blind safe", "Blue through yellow to vermillion, which differ in lightness too, so they stay apart with any colour vision."},
            {"grey", "Greys", "Brighter as it worsens; no colour at all."}},
        tip = "The colours a stat runs through as it worsens."},
    {key = "gradient", section = "style", kind = "choice", default = "smooth", label = "Colour change",
        choices = {{"smooth", "Smooth", "The colour shifts a little with every step toward the next moodle tier."},
            {"steps", "At moodle tiers", "One colour per moodle tier, changing as each tier starts."}},
        tip = "How a stat's colour follows it as it worsens."},
    {key = "calm", section = "style", kind = "toggle", default = true, label = "Quiet when fine",
        tip = "A stat with nothing wrong is drawn in a soft, muted colour; only what needs you stands out."},
    {key = "bar", section = "style", kind = "choice", default = "pill", label = "Bars",
        choices = {{"pill", "Rounded", "A smooth bar with round ends."}, {"segments", "Segments", "Split at the moodle's tier lines (or in quarters)."},
            {"slim", "Slim", "A thin line under the row."}, {"none", "None", "No bar: the value alone, coloured."}},
        tip = "How each stat's bar is drawn."},
    {key = "ticks", section = "style", kind = "toggle", default = true, label = "Moodle tier marks",
        tip = "A small notch on the bar where each of the moodle's tiers starts, from the game's own lines."},
    {key = "font", section = "style", kind = "choice", default = "small", label = "Text size", choices = {{"small", "Small"}, {"medium", "Medium"}, {"large", "Large"}},
        tip = "The panels' text, in the game's own fonts so it stays sharp. Small follows the game's font size option."},
    {key = "opacity", section = "style", kind = "slider", default = 0.72, min = 0, max = 1, step = 0.05, unit = "%", label = "Vitals background",
        tip = "How solid the Vitals panel's background is, from none to fully dark."},
    -- Body figure
    {key = "body", section = "body", kind = "choice", default = "hurt", label = "Body figure",
        choices = {{"hurt", "When hurt", "Shows while a wound needs care and a little after, and never hides from under the pointer."},
            {"always", "Always", "Always on screen."}, {"off", "Hidden", "Never shown."}},
        tip = "The survivor's outline, male or female as they are, each hurt part coloured by its worst wound."},
    {key = "bodySize", section = "body", kind = "slider", default = 190, min = 110, max = 420, step = 10, unit = "px", label = "Figure size",
        tip = "How tall the body figure is. Drag the grip at its bottom right corner too; double-click the grip for the default."},
    {key = "bodyOpacity", section = "body", kind = "slider", default = 0.72, min = 0, max = 1, step = 0.05, unit = "%", label = "Figure background",
        tip = "How solid the body figure's background is, from none to fully dark."},
    {key = "bodyStyle", section = "body", kind = "choice", default = "silhouette", label = "Figure style",
        choices = {{"silhouette", "Silhouette", "A soft filled figure with its outline; hurt parts in their colour."},
            {"outline", "Outline", "The outline only, so the world shows through; hurt parts still filled."},
            {"solid", "Solid", "A bold filled figure, easiest to read at a small size."}},
        tip = "How the figure is drawn."},
    {key = "healthBar", section = "body", kind = "choice", default = "below", label = "Health bar",
        choices = {{"below", "Below", "Under the figure."}, {"above", "Above", "Over the figure."}, {"off", "Hidden", "No health bar."}},
        tip = "The survivor's overall health as a bar with the figure, coloured as it falls."},
    {key = "badges", section = "body", kind = "toggle", default = true, label = "Wound badges",
        tip = "A small letter on each hurt part for what colour alone cannot say: ! bleeding, B bite, * glass or a bullet, ~ infected, D deep wound, / broken, ^ burn, x dirty dressing."},
}

local byKey = {}
for _, entry in ipairs(HudSettings.schema) do byKey[entry.key] = entry end
HudSettings.byKey = byKey

-- The settings window's tabs and what each resets.
HudSettings.tabs = {
    {id = "stats", label = "Stats", tip = "Which stats show, how, in what order, and which way they count."},
    {id = "warnings", label = "Warnings", tip = "Where each stat starts to count as a problem."},
    {id = "layout", label = "Layout", sections = {"panel", "layout", "rows"}, tip = "The panel, the arrangement and the rows."},
    {id = "style", label = "Style", sections = {"style"}, tip = "Theme, colours, bars and text."},
    {id = "body", label = "Body", sections = {"body"}, tip = "The body figure."},
}
HudSettings.sectionTitles = {panel = "Panel", layout = "Arrangement", rows = "Each stat", style = "Look", body = "Body figure"}

local stores = {}

local Store = require "SecondNature/Core/Data/Store"
local function file(playerNum) return "autopilot/hud-" .. string.format("%d", Num.of(playerNum, 0)) end

-- The settings kept with the core HUD's (its own settings, or the setting of one of Autopilot's pieces there), by
-- their key here. The core's defaults for its own are this schema's.
HudSettings.frame = {lock = "lock", hold = "hold", clickThrough = "clickThrough", title = "title", hint = "hint", hidden = "hidden",
    opacity = "autopilot.vitals.opacity", bodyOpacity = "autopilot.body.opacity", width = "autopilot.vitals.width",
    bodySize = "autopilot.body.size"}
local frame = HudSettings.frame
local function core() return require "SecondNature/Core/UI/Hud" end

-- A setting kept with the core HUD's: the default is stored as nothing there too.
local function setFrame(playerNum, key, value)
    local entry = byKey[key]
    if entry and value == entry.default then value = nil end
    core().set(playerNum or 0, frame[key], value)
end

local function load(playerNum)
    local store = {}
    local ok, value = pcall(Store.load, file(playerNum))
    if ok and type(value) == "table" then
        for key, item in pairs(value) do
            if type(key) == "string" then store[key] = item end
        end
    end
    return store
end

-- Settings saved before the frames were the core's: what belongs to them moves there once (a place kept in pixels
-- becomes a share of the survivor's screen, a separated figure stays separated). Settings from before 0.9 had one
-- background for both panels: the figure's starts from it. Nothing moves before the core keeps its settings (Boot gives it
-- their file), and this file lets go of what moved only once the core's save of it has ended well.
local migrating = {}   -- player number -> true while what moved waits for the core's save

local function migrate(playerNum, store)
    if (tonumber(store.settings) or 0) >= 3 or migrating[playerNum] then return store end
    local Hud = core()
    if not Hud.configured then return store end
    if store.settings == nil and store.bodyOpacity == nil and type(store.opacity) == "number" then store.bodyOpacity = store.opacity end
    local moves, retired = {}, {"dock", "dockSide"}
    for key, coreKey in pairs(frame) do
        if store[key] ~= nil then
            local entry, value = byKey[key], store[key]
            if entry and value == entry.default then value = nil end
            moves[#moves + 1], retired[#retired + 1] = {coreKey, value}, key
        end
    end
    local left, top, width, height = Hud.screen(playerNum)
    for _, kind in ipairs({"vitals", "body"}) do
        local x, y = tonumber(store[kind .. ".x"]), tonumber(store[kind .. ".y"])
        if x and y and width > 0 and height > 0 then
            moves[#moves + 1] = {"autopilot." .. kind .. ".x", math.floor((x - left) / width * 1000000 + 0.5) / 1000000}
            moves[#moves + 1] = {"autopilot." .. kind .. ".y", math.floor((y - top) / height * 1000000 + 0.5) / 1000000}
        end
        retired[#retired + 1], retired[#retired + 1] = kind .. ".x", kind .. ".y"
    end
    if store.dock == false then moves[#moves + 1] = {"autopilot.body.dock", "none"}
    elseif store.dockSide == "left" then moves[#moves + 1] = {"autopilot.body.dock", "autopilot.vitals|left"} end
    local function retire()
        for _, key in ipairs(retired) do store[key] = nil end
        store.settings, migrating[playerNum] = 3, nil
    end
    if #moves == 0 then retire() return store end
    migrating[playerNum] = true
    Hud.setMany(playerNum, moves, function()
        retire()
        pcall(Store.save, file(playerNum), store)
    end)
    return store
end

function HudSettings.store(playerNum)
    playerNum = playerNum or 0
    local store = stores[playerNum]
    if not store then
        store = load(playerNum)
        stores[playerNum] = store
    end
    return migrate(playerNum, store)
end

function HudSettings.save(playerNum)
    local ok, done = pcall(Store.save, file(playerNum), HudSettings.store(playerNum))
    return ok and done == true
end

-- Bumped by every change; starts at 0 so a cache stamped with it is never taken as current before it is filled.
HudSettings.revision = HudSettings.revision or 0
-- (The core's frames read the pieces' look again too.)
local function changed()
    HudSettings.revision = HudSettings.revision + 1
    core().refresh()
end

-- A setting's value: the player's, else the schema's default.
function HudSettings.get(playerNum, key)
    -- (The player's own settings are read first, so what an older save kept for the frames has moved over.)
    local store = HudSettings.store(playerNum)
    local value
    if frame[key] then value = core().get(playerNum or 0, frame[key]) else value = store[key] end
    if value ~= nil then return value end
    local entry = byKey[key]
    return entry and entry.default
end

function HudSettings.set(playerNum, key, value)
    HudSettings.store(playerNum)
    if frame[key] then setFrame(playerNum, key, value) else
        HudSettings.store(playerNum)[key] = value
        HudSettings.save(playerNum)
    end
    changed()
end

-- During a drag (a slider, a grip): the value takes effect at once, saved when let go (save()).
function HudSettings.preview(playerNum, key, value)
    HudSettings.store(playerNum)
    if frame[key] then setFrame(playerNum, key, value) else HudSettings.store(playerNum)[key] = value end
    changed()
end

-- A grip's drag: the value takes effect at once, and nothing that reads the settings hears of it until the drag ends.
function HudSettings.live(playerNum, key, value)
    HudSettings.store(playerNum)
    if frame[key] then setFrame(playerNum, key, value) else HudSettings.store(playerNum)[key] = value end
end

-- Several at once, saved once: a list of {key, value} (value nil clears it).
function HudSettings.setMany(playerNum, list)
    local store = HudSettings.store(playerNum)
    for _, pair in ipairs(list) do
        if frame[pair[1]] then setFrame(playerNum, pair[1], pair[2]) else store[pair[1]] = pair[2] end
    end
    HudSettings.save(playerNum)
    changed()
end

function HudSettings.isDefault(playerNum, key)
    if frame[key] then
        HudSettings.store(playerNum)
        local entry = byKey[key]
        local value = core().get(playerNum or 0, frame[key])
        return value == nil or (entry ~= nil and value == entry.default)
    end
    return HudSettings.store(playerNum)[key] == nil
end

function HudSettings.label(key, value)
    local entry = byKey[key]
    if entry and entry.kind == "toggle" then return value and "On" or "Off" end
    for _, choice in ipairs(entry and entry.choices or {}) do
        if choice[1] == value then return choice[2] end
    end
    if entry and entry.kind == "slider" then return HudSettings.format(entry, value) end
    return tostring(value)
end

function HudSettings.format(entry, value)
    value = tonumber(value) or entry.default
    if entry.unit == "%" then return math.floor(value * 100 + 0.5) .. "%" end
    return tostring(math.floor(value + 0.5)) .. (entry.unit == "px" and " px" or "")
end

-- A slider's value kept on its steps and inside its range.
function HudSettings.clampSlider(entry, value)
    value = math.max(entry.min, math.min(entry.max, tonumber(value) or entry.default))
    local steps = math.floor((value - entry.min) / entry.step + 0.5)
    return entry.min + steps * entry.step
end

-- Back to the defaults: one tab ("stats", "warnings", "layout", "style",
-- "body") or everything ("all"). The panels' places stay where they are.
function HudSettings.reset(playerNum, tab)
    local store = HudSettings.store(playerNum)
    local sections = {}
    for _, t in ipairs(HudSettings.tabs) do
        if tab == "all" or t.id == tab then for _, s in ipairs(t.sections or {}) do sections[s] = true end end
    end
    for _, entry in ipairs(HudSettings.schema) do
        if sections[entry.section] then
            if frame[entry.key] then setFrame(playerNum, entry.key, nil) else store[entry.key] = nil end
        end
    end
    for key in pairs(store) do
        local stats = key == "order" or key == "groupOrder" or key == "skillOrder" or key:find("^show%.") or key:find("^pin%.") or key:find("^mode%.")
            or key:find("^dir%.") or key:find("^group%.") or key:find("^fold%.")
        if ((tab == "all" or tab == "stats") and stats) or ((tab == "all" or tab == "warnings") and key:find("^warn%.")) then
            store[key] = nil
        end
    end
    -- Everything back means the panels showing too, not still hidden by the HUD key.
    if tab == "all" then setFrame(playerNum, "hidden", nil) end
    HudSettings.save(playerNum)
    changed()
end

-- How a stat shows: "auto" (follows Only show problems), "always", "problem"
-- (only once past its warning line) or "off". Settings from before 0.9 (shown,
-- pinned) read the same way.
HudSettings.modes = {
    {"auto", "Auto", "Shows, or only once it is a problem when Only show problems is on."},
    {"always", "Always", "Always shows, even with Only show problems on."},
    {"problem", "If a problem", "Shows only once it passes its warning line."},
    {"off", "Off", "Never shows."},
}
function HudSettings.mode(playerNum, metric)
    local store = HudSettings.store(playerNum)
    local mode = store["mode." .. metric.id]
    if mode == "auto" or mode == "always" or mode == "problem" or mode == "off" then return mode end
    if store["show." .. metric.id] == false then return "off" end
    if store["pin." .. metric.id] == true then return "always" end
    if store["show." .. metric.id] == true then return "auto" end
    return Metrics.defaults[metric.id] or "off"
end

-- How several stats show, saved once: changes is {{metric, mode}, ...};
-- also, other settings to change in the same save ({{key, value}, ...}).
function HudSettings.setModes(playerNum, changes, also)
    local store = HudSettings.store(playerNum)
    for _, pair in ipairs(also or {}) do store[pair[1]] = pair[2] end
    for _, change in ipairs(changes) do
        local id, mode = change[1].id, change[2]
        store["show." .. id], store["pin." .. id] = nil, nil
        if mode == (Metrics.defaults[id] or "off") then store["mode." .. id] = nil else store["mode." .. id] = mode end
    end
    HudSettings.save(playerNum)
    changed()
end

function HudSettings.setMode(playerNum, metric, mode) HudSettings.setModes(playerNum, {{metric, mode}}) end

function HudSettings.shown(playerNum, metric) return HudSettings.mode(playerNum, metric) ~= "off" end

-- Whether a stat shows now, given whether it is a problem.
function HudSettings.visible(playerNum, metric, problem)
    local mode = HudSettings.mode(playerNum, metric)
    if mode == "off" then return false end
    if mode == "always" then return true end
    if mode == "problem" then return problem == true end
    return problem == true or HudSettings.get(playerNum, "onlyProblems") ~= true
end

-- Which way a stat counts: "left" (full when fine) or "need" (empty when fine).
-- A need (good low) follows the Needs count setting; a stat good high counts
-- down; each can be set its own way.
function HudSettings.direction(playerNum, metric)
    if metric.percent then
        local own = HudSettings.store(playerNum)["dir." .. metric.id]
        if own == "left" or own == "need" then return own end
        if metric.good == "low" and metric.need then
            local needs = HudSettings.get(playerNum, "needs")
            if needs == "left" or needs == "need" then return needs end
            if metric.id == "HUNGER" or metric.id == "THIRST" then return "left" end
        end
    end
    return metric.good == "high" and "left" or "need"
end

function HudSettings.setDirection(playerNum, metric, direction)
    local store = HudSettings.store(playerNum)
    store["dir." .. metric.id] = nil
    if direction ~= HudSettings.direction(playerNum, metric) then store["dir." .. metric.id] = direction end
    HudSettings.save(playerNum)
    changed()
end

-- Whether a stat counts the other way from how the game keeps it.
function HudSettings.flipped(playerNum, metric)
    if not metric.percent or not metric.good or metric.good == "middle" then return false end
    local direction = HudSettings.direction(playerNum, metric)
    return (metric.good == "low") == (direction == "left")
end

function HudSettings.warn(playerNum, metric)
    local value = HudSettings.store(playerNum)["warn." .. metric.id]
    if type(value) == "number" then return value end
    return metric.warn
end

function HudSettings.setWarn(playerNum, metric, value, live)
    local store, key = HudSettings.store(playerNum), "warn." .. metric.id
    local new = (value ~= nil and not HudSettings.same(value, metric.warn)) and value or nil
    -- A slider held still sets the same line every frame: nothing changed, nothing redrawn.
    local same = store[key] == new
    store[key] = new
    if not live then HudSettings.save(playerNum) end
    if not same then changed() end
end

-- A group hidden from the panel (in the settings), or folded on it.
function HudSettings.groupHidden(playerNum, group) return HudSettings.store(playerNum)["group." .. group] == "hidden" end
function HudSettings.setGroupHidden(playerNum, group, hidden) HudSettings.set(playerNum, "group." .. group, hidden and "hidden" or nil) end
function HudSettings.folded(playerNum, group) return HudSettings.store(playerNum)["fold." .. group] == true end
function HudSettings.setFolded(playerNum, group, folded) HudSettings.set(playerNum, "fold." .. group, folded and true or nil) end

-- The player's order of the stats: id -> position, from "order=id,id,...".
function HudSettings.rank(playerNum)
    local rank, text = {}, HudSettings.store(playerNum).order
    if type(text) == "string" then
        local index = 0
        for id in text:gmatch("[^,]+") do index = index + 1; rank[id] = index end
    end
    return rank
end

-- The player's order of the groups ("groups": Survival, Mental, ..., Skills) or
-- of the skill categories inside Skills ("skills"), as a list of keys: from
-- "groupOrder=a,b,..." and "skillOrder=a,b,...", then whatever they have not
-- placed in its default place (a category a mod adds later turns up last).
local orderKeys = {groups = "groupOrder", skills = "skillOrder"}
local function listOf(text)
    local out = {}
    if type(text) == "string" then for key in text:gmatch("[^,]+") do out[#out + 1] = key end end
    return out
end
function HudSettings.groupOrder(playerNum, scope)
    scope = scope or "groups"
    return Metrics.order(scope, listOf(HudSettings.store(playerNum)[orderKeys[scope]]))
end

-- Every metric, in the player's order (stats, groups and skill categories).
function HudSettings.metrics(playerNum)
    return Metrics.all(HudSettings.rank(playerNum), HudSettings.groupOrder(playerNum, "groups"), HudSettings.groupOrder(playerNum, "skills"))
end

-- Move a group (scope "groups") or a skill category (scope "skills") before
-- `target` (another of its kind), after it with `after`, or last with no
-- target. Saved as nothing when it comes to the default order. True if it moved.
function HudSettings.reorder(playerNum, scope, key, target, after)
    local order = HudSettings.groupOrder(playerNum, scope)
    local present = false
    local rest = {}
    for _, k in ipairs(order) do
        if k == key then present = true else rest[#rest + 1] = k end
    end
    if not present then return false end
    local at = #rest + 1
    for index, k in ipairs(rest) do
        if k == target then at = after and index + 1 or index end
    end
    table.insert(rest, at, key)
    local same = true
    for index, k in ipairs(order) do if rest[index] ~= k then same = false end end
    if same then return false end
    local text = table.concat(rest, ",")
    HudSettings.set(playerNum, orderKeys[scope], text ~= table.concat(Metrics.order(scope, nil), ",") and text or nil)
    return true
end

-- Both orders back to the defaults.
function HudSettings.resetGroupOrder(playerNum)
    HudSettings.setMany(playerNum, {{"groupOrder", nil}, {"skillOrder", nil}})
end
function HudSettings.groupOrderIsDefault(playerNum)
    local store = HudSettings.store(playerNum)
    return store.groupOrder == nil and store.skillOrder == nil
end

-- Put a stat at a new place among the stats of its group (of its skill
-- category, for a skill): before `before` (another stat of the group), or last
-- with before nil.
function HudSettings.place(playerNum, metric, before)
    local list = HudSettings.metrics(playerNum)
    local function together(m) return m.group == metric.group and m.subKey == metric.subKey end
    local ids = {}
    for _, m in ipairs(list) do
        if m.id ~= metric.id then
            if before and m.id == before.id then ids[#ids + 1] = metric.id end
            ids[#ids + 1] = m.id
        end
    end
    if not before then
        -- Last of its group: after the group's last stat.
        local at
        for index, id in ipairs(ids) do
            for _, m in ipairs(list) do if m.id == id and together(m) then at = index end end
        end
        table.insert(ids, (at or #ids) + 1, metric.id)
    end
    HudSettings.set(playerNum, "order", table.concat(ids, ","))
    return true
end

-- Whether two warning lines are the same (a saved number may come back a hair off).
function HudSettings.same(a, b) return a ~= nil and b ~= nil and math.abs(a - b) <= 1e-6 * math.max(1, math.abs(a)) end

-- The look now: the theme, its accent (or the chosen one), the colour ramp,
-- smooth or stepped, quiet when fine, the bar, the font.
local looks = {}
function HudSettings.look(playerNum)
    local cached = looks[playerNum or 0]
    if cached and cached.revision == HudSettings.revision then return cached end
    local theme = Style.themeById[HudSettings.get(playerNum, "theme")] or Style.themes[1]
    local accentId = HudSettings.get(playerNum, "accent")
    local accent = Style.accentById[accentId ~= "theme" and accentId or theme.accent] or Style.accents[1]
    cached = {theme = theme, accent = accent.color, ramp = HudSettings.get(playerNum, "palette"),
        steps = HudSettings.get(playerNum, "gradient") == "steps", calm = HudSettings.get(playerNum, "calm") == true,
        bar = HudSettings.get(playerNum, "bar"), font = Style.font(HudSettings.get(playerNum, "font")),
        shadow = theme.shadow == true, revision = HudSettings.revision}
    looks[playerNum or 0] = cached
    return cached
end

-- good, warning and bad as single colours (badges, tooltips): from the ramp.
function HudSettings.tones(playerNum)
    local ramp = HudSettings.get(playerNum, "palette")
    local Theme = require "SecondNature/Core/UI/Theme"
    return {good = Style.rampInto({}, ramp, 0), warn = Style.rampInto({}, ramp, 0.5), bad = Style.rampInto({}, ramp, 1),
        muted = Theme.colors.dim}
end

function HudSettings.forget() stores, looks, migrating = {}, {}, {} end

return HudSettings
