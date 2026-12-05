-- The one Mod Options page, id `SecondNature`, titled "Second Nature". At the top a tick box per module (`modules.<module>`,
-- on by default; a change applies to the next world loaded), then the section "Look" with the core's own options
-- (`core.size` normal | large, `core.contrast` normal | high: the one look of every module, applied by Runtime/Boot), then a
-- titled section per module with the options its Feature.lua declares. Option ids are `<module>.<name>`; every key binding is
-- a keybind option on this page.
--
--   Settings.register(decls)        build the page from the declared modules (`{ id, title, about, settings = { ... } }`);
--                                   called at OnGameBoot, before the game loads the Mod Options values. Calling it again
--                                   adds modules not seen before and does nothing else.
--   Settings.get(id)                the value: a tick box a boolean, a slider a number inside its range, a combo box the
--                                   NAME of the chosen choice (never its position), a key its key code (0 = none), text a
--                                   string. An override wins; a stored value that does not fit the option gives its default.
--                                   nil for an id that is not on the page.
--   Settings.index(id)              a combo box's position in force (an override's, else the stored one), or nil while what is
--                                   stored is not one of its choices
--   Settings.choices(id)            a combo box's choices as `{ name, label, ... }` in order (a schema entry's other fields
--                                   stay on it, for the window's menus)
--   Settings.set(id, value)         what a player's own choice does: validates, stores, tells the page's own hooks and
--                                   saves Mod Options. A combo takes a choice name. False when refused or unchanged.
--                                   `Settings.set(id, value, { save = false })` leaves the saving to a later `Settings.save()`
--                                   (a batch of changes, as an upgrade makes).
--   Settings.default(id)            the default value (a combo's choice name)
--   Settings.override(id, value)    a value for this session that wins over the stored one (the lab, a module's own world
--                                   level setting); `nil` takes it away. Nothing is stored. False when the value does not fit.
--   Settings.key(id)                a keybind option's key code, 0 when none
--   Settings.onKey(id, fn[, opts])  `fn(body, key)` when that key is pressed (not while typing), through Hooks under the
--                                   id's module, with `Body.fromInput()` for the body: the key and the mouse belong to the
--                                   local player no controller steers. `opts.key()` supplies the code when the module
--                                   resolves it itself (Autopilot's fallback key).
--   Settings.load()                 read Mod Options from the file now (Boot does it once the page is built)
--   Settings.save()                 write Mod Options without gluing the lines of pages the game does not know
--   Settings.option(id)             the game's own option object (nil without the page)
--
-- A schema (`settings = { ... }`) is a list of
--   { id = "name", kind = "tick" | "slider" | "combo" | "key" | "button" | "text", default = ..., label = "...",
--     tooltip = "...", choices = { "name" | { name = "...", label = "...", text = "..." }, ... }, range = { min, max, step },
--     action = function() end }
-- A choice's `name` (or `id`) is its value, `label` what the window shows and `text` what Mod Options shows (the game's
-- translator treats a percent sign as a placeholder, so a text may not hold one). The default of a combo is a choice
-- name (the first when none is given). Mod Options stores a combo's position, so the order of `choices` is kept as it
-- is once a player has chosen: a new choice goes at the end.
--
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Num = require "SecondNature/Core/Lang/Num"
local Store = require "SecondNature/Core/Data/Store"

local Settings = { PAGE = "SecondNature", TITLE = "Second Nature" }

-- The core's own options, registered with the first modules (not declared by any module, so no module's switch changes them).
local CORE = {
    { id = "size", kind = "combo", default = "normal", label = "Text size", choices = {
        { name = "normal", label = "Normal" }, { name = "large", label = "Large" } },
        tooltip = "The size of Second Nature text and panels. It is the one size for every part of the mod." },
    { id = "contrast", kind = "combo", default = "normal", label = "Contrast", choices = {
        { name = "normal", label = "Normal" }, { name = "high", label = "High" } },
        tooltip = "High contrast makes panels darker and text and lines brighter. It is the one look for every part of the mod." },
}
local coreDone = false

local entries = {}      -- id -> entry
local registered = {}   -- module id -> true
local overrides = {}
local protected
local page

local log
local function logger()
    if not log then log = Log.module("core") end
    return log
end

local function isInteger(value) return type(value) == "number" and value == math.floor(value) and Num.finite(value) ~= nil end

local function pageOf()
    if page then return page end
    pcall(require, "PZAPI/ModOptions")
    local registry = PZAPI and PZAPI.ModOptions
    if not registry then return nil end
    page = registry:getOptions(Settings.PAGE) or registry:create(Settings.PAGE, Settings.TITLE)
    return page
end

-- Choices as `{ name, label, text, ... }`: a plain string is its own name and label.
local function normalise(list)
    local out = {}
    for index, choice in ipairs(list or {}) do
        local entry = type(choice) == "table" and choice or { name = choice, label = choice }
        entry.name = tostring(entry.name or entry.id or entry.label or index)
        entry.label = entry.label or entry.name
        out[index] = entry
    end
    return out
end

local function positionOf(entry, name)
    for index, choice in ipairs(entry.choices) do
        if choice.name == name then return index end
    end
end

local function fits(entry, value)
    local kind = entry.kind
    if kind == "tick" then return type(value) == "boolean" end
    if kind == "slider" then return type(value) == "number" and Num.finite(value) ~= nil and value >= entry.min and value <= entry.max end
    if kind == "combo" then return type(value) == "string" and positionOf(entry, value) ~= nil end
    if kind == "key" then return isInteger(value) and value >= 0 end
    if kind == "text" then return type(value) == "string" end
    return false
end

-- What the option holds, in the form the game stores it (a combo's position).
local function stored(entry)
    if entry.option then return entry.option:getValue() end
    return entry.memory
end

local function defaultOf(entry)
    if entry.kind == "combo" then return entry.choices[entry.defaultIndex] and entry.choices[entry.defaultIndex].name end
    return entry.default
end

function Settings.index(id)
    local entry = entries[id]
    if not entry or entry.kind ~= "combo" then return nil end
    -- What is in force: an override first, then what is stored.
    if overrides[id] ~= nil then return positionOf(entry, overrides[id]) end
    local value = stored(entry)
    if isInteger(value) and entry.choices[value] then return value end
    return nil
end

function Settings.get(id)
    local entry = entries[id]
    if not entry or entry.kind == "button" then return nil end
    local over = overrides[id]
    if over ~= nil then return over end
    local value = stored(entry)
    local kind = entry.kind
    if kind == "combo" then
        local index = Settings.index(id)
        return entry.choices[index or entry.defaultIndex].name
    end
    if kind == "tick" then
        if type(value) == "boolean" then return value end
    elseif kind == "slider" then
        value = tonumber(value)
        if value and Num.finite(value) ~= nil then return math.max(entry.min, math.min(entry.max, value)) end
    elseif kind == "key" then
        value = tonumber(value)
        if isInteger(value) and value >= 0 then return value end
    elseif kind == "text" then
        if type(value) == "string" then return value end
    end
    return entry.default
end

function Settings.choices(id)
    local entry = entries[id]
    return entry and entry.choices or {}
end

function Settings.option(id)
    local entry = entries[id]
    return entry and entry.option or nil
end

-- The lines of ModOptions.ini as the game reads them, or nil.
local function iniLines()
    if type(getFileReader) ~= "function" then return nil end
    local ok, lines = pcall(function()
        local reader = getFileReader("ModOptions.ini", false)
        if not reader then return nil end
        local out = {}
        for _ = 1, 100000 do
            local line = reader:readLine()
            if line == nil then break end
            out[#out + 1] = (tostring(line):gsub("\r$", ""))
        end
        reader:close()
        return out
    end)
    return ok and lines or nil
end

-- The value the file holds for an option of this page (text, as the game writes it), or nil.
local function fileValue(lines, id)
    local suffix = "|" .. Settings.PAGE .. "|" .. id .. "|"
    for _, line in ipairs(lines or {}) do
        local at = line:find(suffix, 1, true)
        if at then return line:sub(at + #suffix) end
    end
end

-- Read Mod Options now (the game does it when it builds its options screen, later than OnGameBoot).
function Settings.load()
    local registry = PZAPI and PZAPI.ModOptions
    if not registry or not pageOf() then return false end
    return (pcall(registry.load, registry))
end

-- B42 reads the lines of pages it does not know (a disabled mod's, or a former one's) with readLine, which drops their
-- line breaks, and writes them back raw: they run together. Put the breaks back for this save, leaving the registry as it was.
function Settings.save()
    local registry = PZAPI and PZAPI.ModOptions
    if not registry or not pageOf() or Settings.newer then return false end
    local unknown = registry.OtherOptions
    if not unknown or #unknown == 0 then return (pcall(registry.save, registry)) end
    local records = {}
    for i, line in ipairs(unknown) do
        local tail = line:sub(-1)
        records[i] = (tail == "\r" or tail == "\n") and line or line .. "\r\n"
    end
    registry.OtherOptions = records
    local ok = pcall(registry.save, registry)
    registry.OtherOptions = unknown
    return ok
end

local function toStored(entry, value)
    if entry.kind == "combo" then return positionOf(entry, value) end
    return value
end

function Settings.default(id)
    local entry = entries[id]
    if not entry or entry.kind == "button" then return nil end
    return defaultOf(entry)
end

function Settings.set(id, value, opts)
    local entry = entries[id]
    if Settings.newer or not entry or entry.kind == "button" or not fits(entry, value) then return false end
    local option = entry.option
    if option and option.isEnabled == false then return false end
    local was = Settings.get(id)
    local new = toStored(entry, value)
    if overrides[id] == nil and was == value and (entry.kind ~= "combo" or Settings.index(id) ~= nil) then return false end
    if option then
        if option.onChange then option:onChange(new) end
        if option.onChangeApply then option:onChangeApply(new) end
        option:setValue(new)
        local element = entry.kind == "key" and option.element
        if element and element.btn then
            -- The game updates keyCode but not the already built button's title.
            element.shift, element.ctrl, element.alt = nil, nil, nil
            if getKeyName then element.btn:setTitle(getKeyName(value)) end
        end
        local owner = pageOf()
        if owner and owner.apply then owner:apply() end
        if not (opts and opts.save == false) then Settings.save() end
    else
        entry.memory = new
    end
    return true
end

function Settings.override(id, value)
    local entry = entries[id]
    if not entry or entry.kind == "button" then return false end
    if value == nil then
        overrides[id] = nil
        return true
    end
    if not fits(entry, value) then return false end
    overrides[id] = value
    return true
end

function Settings.key(id)
    local entry = entries[id]
    if not entry or entry.kind ~= "key" then return 0 end
    return Settings.get(id) or 0
end

local function typing()
    local ok, busy = pcall(function()
        return (getCore and getCore():isDoingTextEntry()) or (ISChat and ISChat.focused) or false
    end)
    return ok and busy == true
end

function Settings.onKey(id, fn, opts)
    local entry = entries[id]
    -- (The page may not be built yet when a module installs: the key is looked up when it is pressed.)
    if (entry and entry.kind ~= "key") or type(fn) ~= "function" then return false end
    local module = id:match("^([^.]+)%.")
    if not module then return false end
    Hooks.on(module, "OnKeyPressed", function(key)
        if not key or key == 0 or typing() then return end
        local code = opts and opts.key and opts.key() or Settings.key(id)
        if code == 0 or key ~= code then return end
        local Body = require "SecondNature/Core/Body/Body"
        fn(Body.fromInput(), key)
    end, "key:" .. id, { rest = false })
    return true
end

-- Page building ----------------------------------------------------------------------------------------------------

local function declare(id, spec)
    local entry = { id = id, kind = spec.kind, label = spec.label, tooltip = spec.tooltip, default = spec.default,
        spec = spec }
    if spec.kind == "tick" then
        entry.default = spec.default == true
    elseif spec.kind == "slider" then
        local range = spec.range or {}
        entry.min, entry.max, entry.step = range[1] or 0, range[2] or 1, range[3] or 1
        entry.default = Num.of(spec.default, entry.min)
    elseif spec.kind == "combo" then
        entry.choices = normalise(spec.choices)
        entry.defaultIndex = (spec.default ~= nil and positionOf(entry, tostring(spec.default))) or 1
        if #entry.choices == 0 then return nil end
    elseif spec.kind == "key" then
        entry.default = isInteger(spec.default) and spec.default or 0
    elseif spec.kind == "text" then
        entry.default = tostring(spec.default or "")
    elseif spec.kind ~= "button" then
        return nil
    end
    entry.memory = entry.kind == "combo" and entry.defaultIndex or entry.default
    return entry
end

local function build(owner, entry)
    local id, label, tip = entry.id, entry.label or entry.id, entry.tooltip
    local kind = entry.kind
    local option = owner:getOption(id)
    if not option then
        if kind == "tick" then option = owner:addTickBox(id, label, entry.default, tip)
        elseif kind == "slider" then option = owner:addSlider(id, label, entry.min, entry.max, entry.step, entry.default, tip)
        elseif kind == "key" then option = owner:addKeyBind(id, label, entry.default, tip)
        elseif kind == "text" then option = owner:addTextEntry(id, label, entry.default, tip)
        elseif kind == "button" then
            option = owner:addButton(id, label, tip, entry.spec.action or function() end)
        else
            option = owner:addComboBox(id, label, tip)
            for _, choice in ipairs(entry.choices) do option:addItem(choice.text or choice.label) end
            option:setValue(entry.defaultIndex)
        end
    end
    entry.option = option
end

-- B42 runs the lines of a page it does not know together when it saves them (the lines of a module that is switched off here
-- are such lines): wrapped once, its save puts the line breaks back, as Settings.save does.
local function protectSave(registry)
    if protected or type(registry.save) ~= "function" then return end
    protected = true
    Hooks.wrap("core", registry, "save", function(nextSave, self, ...)
        local unknown = self.OtherOptions
        if not unknown or #unknown == 0 then return nextSave(self, ...) end
        local records = {}
        for i, line in ipairs(unknown) do
            local tail = line:sub(-1)
            records[i] = (tail == "\r" or tail == "\n") and line or line .. "\r\n"
        end
        self.OtherOptions = records
        local ok, result = pcall(nextSave, self, ...)
        self.OtherOptions = unknown
        if not ok then error(result, 0) end
        return result
    end, { id = "settings.lines" })
end

-- The page's own version, for the changes of a module's options between versions of Second Nature (an id renamed, a choice
-- list reordered, a slider's meaning changed). `Settings.steps[from](old, api)` brings the saved options of version `from` to
-- version `from + 1`: `old` holds the saved text of every option of the page by id, `api.set(id, value)` stores a typed value in
-- an option of the page (checked like any other) and `api.rename(oldId, newId)` carries the text of one over to another. A step
-- must give the same result when run again. Steps run once, at OnGameBoot after the values are read; the version is recorded
-- only after the page is saved. The version a player's page has is kept in `settings-version` through Data/Store: a new
-- player's is the current one at once. A page of a newer version is left as it is (nothing here writes it).
Settings.VERSION = 1
Settings.steps = {}

local function pageText()
    local out = {}
    for _, line in ipairs(iniLines() or {}) do
        local suffix = "|" .. Settings.PAGE .. "|"
        local at = line:find(suffix, 1, true)
        if at then
            local id, text = line:sub(at + #suffix):match("^([^|]+)|(.*)$")
            if id then out[id] = text end
        end
    end
    return out
end

local function fromText(entry, text)
    if entry.kind == "tick" then
        if text == "true" then return true elseif text == "false" then return false end
    elseif entry.kind == "slider" or entry.kind == "key" then
        return tonumber(text)
    elseif entry.kind == "combo" then
        local index = tonumber(text)
        return index and entry.choices[index] and entry.choices[index].name or nil
    elseif entry.kind == "text" then
        return text
    end
end

-- True when the page is at the current version (and saved if steps ran); false when a step failed or the page could not be
-- saved (they are tried again next time); nil when it is newer than this code knows.
function Settings.upgrade()
    local stored = Store.load("settings-version")
    local version = type(stored) == "table" and tonumber(stored.version) or nil
    if version == nil then
        -- Nothing recorded: a page that is new is as new as the code.
        return Store.save("settings-version", { version = Settings.VERSION }) == true
    end
    if version > Settings.VERSION then
        Settings.newer = version
        return nil
    end
    if version == Settings.VERSION then return true end
    local old = pageText()
    local api = {
        set = function(id, value) return Settings.set(id, value, { save = false }) end,
        rename = function(from, to)
            local entry = entries[to]
            local value = entry and old[from] ~= nil and fromText(entry, old[from])
            if value == nil or value == false and entry.kind ~= "tick" then return false end
            return Settings.set(to, value, { save = false })
        end,
    }
    for from = version, Settings.VERSION - 1 do
        local step = Settings.steps[from]
        local ok = type(step) == "function" and pcall(step, old, api)
        if not ok then
            logger():warn("settings.upgrade.failed", { from = from })
            return false
        end
    end
    if not Settings.save() then return false end
    if Store.save("settings-version", { version = Settings.VERSION }) ~= true then return false end
    logger():event("settings.upgraded", { from = version, to = Settings.VERSION })
    return true
end

-- A module whose switch is off in the file gets no section, so its options and key bindings are not on the page (nor in the
-- game's duplicate-key check). Its saved lines stay in the file.
function Settings.register(decls)
    local owner = pageOf()
    local fresh = {}
    for _, decl in ipairs(decls or {}) do
        if type(decl) == "table" and type(decl.id) == "string" and not registered[decl.id] then
            registered[decl.id] = true
            fresh[#fresh + 1] = decl
        end
    end
    if #fresh == 0 and coreDone then return end
    local lines = iniLines()
    local function hidden(decl) return fileValue(lines, "modules." .. decl.id) == "false" end
    local function put(id, spec)
        local entry = declare(id, spec)
        if not entry then
            logger():warn("settings.skipped", { id = id, kind = tostring(spec.kind) })
            return nil
        end
        entries[id] = entry
        return entry
    end
    local switches, sections, shown = {}, {}, {}
    local look = {}
    if not coreDone then
        coreDone = true
        for _, spec in ipairs(CORE) do
            local entry = put("core." .. spec.id, spec)
            if entry then look[#look + 1] = entry end
        end
    end
    for _, decl in ipairs(fresh) do
        local title = decl.title or decl.id
        switches[#switches + 1] = put("modules." .. decl.id, { kind = "tick", default = true, label = title,
            tooltip = "Turns " .. title .. " on or off completely. A change applies to the next world you load." })
        local list = {}
        for _, spec in ipairs(decl.settings or {}) do
            local entry = type(spec) == "table" and type(spec.id) == "string" and put(decl.id .. "." .. spec.id, spec)
            if entry then list[#list + 1] = entry end
        end
        sections[#sections + 1] = list
        shown[#shown + 1] = not hidden(decl)
    end
    if not owner then return end
    if PZAPI and PZAPI.ModOptions then protectSave(PZAPI.ModOptions) end
    -- (The titles and descriptions are only text on the page.)
    if owner.addDescription and (owner.data == nil or #owner.data == 0) then
        owner:addDescription("Each part of Second Nature can be switched off completely. A change here applies to the next world you load.")
    end
    for _, entry in ipairs(switches) do build(owner, entry) end
    if #look > 0 then
        if owner.addTitle then owner:addTitle("Look") end
        for _, entry in ipairs(look) do build(owner, entry) end
    end
    for index, decl in ipairs(fresh) do
        if shown[index] then
            if owner.addTitle then owner:addTitle(decl.title or decl.id) end
            if owner.addDescription and type(decl.about) == "string" then owner:addDescription(decl.about) end
            for _, entry in ipairs(sections[index]) do build(owner, entry) end
        end
    end
end

return Settings
