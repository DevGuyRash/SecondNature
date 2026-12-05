-- What the four former mods called things, and how they wrote them: the only file where those names live. Data/Legacy
-- reads this table; nothing else names a former mod, page, option, key binding, file or mod data key. Plain data and
-- parsers, nothing runs at load.
local Former = {}

-- Mod Options pages, and the module each became. Autopilot's page was this mod's own, `AutoMindful`.
Former.pages = { AutoMindful = "autopilot", LootBox = "logistics", ZedWatch = "defense", KnoxAtlas = "map" }

-- The former mod ids that are separate mods (the module is off while one is enabled). Autopilot's is the id the mod was first
-- published under, before 0.7, and may still be installed beside this one.
Former.mods = { autopilot = "AutoMindful", logistics = "LootBox", defense = "ZedWatch", map = "KnoxAtlas" }

-- Option ids that changed their name on the way: `[module][former id] = new id`. None did.
Former.renames = {}

-- The game's own key bindings LootBox added (not Mod Options): former name -> the keybind option on the new page.
Former.keyBindings = {
    LootBoxCurrentJob = "logistics.currentJob", LootBoxScrollTop = "logistics.scrollTop",
    LootBoxScrollBottom = "logistics.scrollBottom", LootBoxScrollPageUp = "logistics.scrollPageUp",
    LootBoxScrollPageDown = "logistics.scrollPageDown",
}
Former.keyBindingOrder = { "LootBoxCurrentJob", "LootBoxScrollTop", "LootBoxScrollBottom", "LootBoxScrollPageUp", "LootBoxScrollPageDown" }

-- Mod Options stores a combo's position. What each position meant, from the former code's choice lists, by the label the
-- player saw (matched to the new option's choice label or name) or, for the tier choices, by tier: `tiers = true` says
-- position n meant tier n - 1, which is the new choice named "n - 1".
local function seconds(list, zero)
    local out = {}
    for index, n in ipairs(list) do out[index] = n == 0 and zero or n .. " seconds" end
    return out
end
local function minutes(list)
    local out = {}
    for index, n in ipairs(list) do
        out[index] = n == 0 and "Forever" or n == 60 and "1 hour" or n .. " minutes"
    end
    return out
end
local tiers = { tiers = true }
Former.combos = {
    autopilot = {
        rejoinDelay = { labels = seconds({ 0, 5, 10, 15, 30, 60 }, "At once (0 seconds)") },
        rejoinInterval = { labels = { "10 seconds", "30 seconds", "1 minute", "5 minutes" } },
        rejoinFor = { labels = minutes({ 5, 15, 60, 0 }) },
        roamDistance = { labels = { "10 tiles", "20 tiles", "30 tiles", "50 tiles", "75 tiles" } },
        firstAidGlassHealth = { labels = { "Health 90", "Health 80", "Health 70", "Health 60" } },
        stationFuel = { labels = { "Spare fuel only: keep the last 5", "Keep the last 10", "Keep the last 20", "Burn no fuel" } },
        mechanicsMinChance = { labels = { "100%: never fails", "90%", "75%", "50%", "25%" } },
        searchScope = { labels = { "Whole building", "This floor", "This room" } },
        searchFloorsUp = { labels = { "No limit", "None", "1 floor", "2 floors", "3 floors", "5 floors" } },
        searchFloorsDown = { labels = { "No limit", "None", "1 floor", "2 floors", "3 floors", "5 floors" } },
        searchArea = { labels = { "Whole rooms and vehicles", "Exact tiles" } },
        outdoorTrips = { labels = { "Only when it is quiet", "Never", "Always" } },
        -- Slot 2 was the first default: the other positions kept their meaning.
        recoveryAway = { labels = { "1 minute", "15 seconds", "5 minutes", "10 minutes", "3 minutes" } },
        dangerAway = { labels = { "Log off", "Hide first, then log off", "Keep still only" } },
        cookTraining = { labels = { "Cook food that would spoil", "Cook all spare raw food", "Off" } },
        cyclePolicy = { labels = { "Alternate", "Lowest progress first", "Closest to level 10 first" } },
        dietGoal = { labels = { "Auto: keep a healthy weight", "Balanced", "High protein", "More calories (gain weight)",
            "Fewer calories (lose weight)", "Low carb", "Low fat" } },
        foodHover = { labels = { "Always", "When the label can be read", "Off" } },
        foodTooltip = { labels = { "Second Nature's", "The game's, ours under it" } },
        logLevel = { labels = { "Off", "Decisions", "Everything" } },
        recoveryMindfulnessTier = tiers, recoveryYogaZenTier = tiers, cappedMindfulnessTier = tiers,
        cappedYogaZenTier = tiers, rotationMindfulnessTier = tiers, rotationYogaZenTier = tiers,
    },
    defense = {
        autoLevel = { labels = { "Never", "Asleep or away", "Busy/sitting/idle", "Any danger" } },
        combatLevel = { labels = { "Never", "Only when cornered", "Winnable fights", "Clear the area" } },
    },
    map = {
        log = { labels = { "off", "normal", "detailed" } },
        size = { labels = { "normal", "large" } },
        contrast = { labels = { "normal", "high" } },
        budget = { labels = { "low", "normal", "high" } },
    },
}

-- Files. Each item: `id` (what Data/Legacy records), `scope` (`machine`: needs no key; `world`: needs the world key;
-- `character`: needs the character's keys), `path` under Zomboid/Lua/ and, for Autopilot's own, `to`, the Data/Store path
-- of the new file, and `read(lines, ctx)` giving the value to store (nil when there is nothing to carry).
-- The other modules' items carry only the former path: their module registers what to do with it (Legacy.register).
local function slotted(base, list)
    for _, item in ipairs(list) do base[#base + 1] = item end
    return base
end

-- Former Autopilot text formats. A line `key=value` ----------------------------------------------------------------
local function pairsOf(lines, pattern)
    local out, any = {}, false
    for _, line in ipairs(lines) do
        local key, value = line:match(pattern)
        if key then out[key], any = value, true end
    end
    return any and out or nil
end

local function decodeScalar(text)
    if text == "true" then return true elseif text == "false" then return false end
    return tonumber(text) or text
end

local function integer(text, minimum)
    local n = tonumber(text)
    if n and n >= minimum and n <= 65535 then return math.floor(n + 0.5) end
end

local function window(lines)
    local line = lines[1]
    if type(line) ~= "string" or #line >= 80 then return nil end
    local x, y, w, h, mini = line:match("^2 ([%d-]+) ([%d-]+) ([%d-]+) ([%d-]+) ([01])$")
    if mini then
        return { x = integer(x, -65535), y = integer(y, -65535), width = integer(w, 1), height = integer(h, 1), mini = mini == "1" }
    end
    x, y = line:match("^1 ([%d-]+) ([%d-]+) ")
    if x then return { x = integer(x, -65535), y = integer(y, -65535) } end
end

local function hud(lines)
    local out, any = {}, false
    for _, line in ipairs(lines) do
        local key, value = line:match("^([^=]+)=(.*)$")
        if key then out[key], any = decodeScalar(value), true end
    end
    return any and out or nil
end

local function idleTraining(lines)
    local out, any = {}, false
    for index = 1, math.min(#lines, 64) do
        local id, goal = lines[index]:match("^(%w+)=(%d+)$")
        goal = tonumber(goal)
        if id and goal and goal >= 1 and goal <= 10 then out[id], any = goal, true end
    end
    return any and out or nil
end

Former.files = {
    autopilot = slotted({
        { id = "rejoin", scope = "machine", path = "AutoMindful/rejoin.txt", to = "autopilot/rejoin",
            read = function(lines) return pairsOf(lines, "^(%w+)=(.*)$") end },
        { id = "resume", scope = "machine", path = "AutoMindful/resume.txt", to = "autopilot/resume",
            read = function(lines) return pairsOf(lines, "^(%w+)=(.*)$") end },
        { id = "shelter", scope = "machine", path = "AutoMindful/shelter.txt", to = "autopilot/shelter",
            read = function(lines) return pairsOf(lines, "^(%w+)=(.*)$") end },
        { id = "idle-training", scope = "machine", path = "AutoMindful/idle-training.txt", to = "autopilot/idle-training",
            read = idleTraining },
        -- (an older version kept its values in the mod data only: the item runs without the file too)
        { id = "saved", scope = "character", path = "AutoMindful/saved.txt", always = true },
        { id = "opened", scope = "character", path = "AutoMindful/opened.txt" },
    }, (function()
        local out = {}
        for slot = 0, 3 do
            out[#out + 1] = { id = "window-" .. slot, scope = "machine", path = "AutoMindful/window-" .. slot .. ".txt",
                to = "autopilot/window-" .. slot, read = window }
            out[#out + 1] = { id = "hud-" .. slot, scope = "machine", path = "AutoMindful/hud-" .. slot .. ".txt",
                to = "autopilot/hud-" .. slot, read = hud }
        end
        return out
    end)()),
    logistics = {
        { id = "preferences", scope = "machine", path = "LootBox/preferences" },
        { id = "categories", scope = "machine", path = "LootBox/categories" },
        -- A folder per `world:username:player number` (hex escaped), with the world's setups and recovery files in it.
        { id = "world", scope = "player", path = "LootBox/world/" },
    },
    defense = {},
    map = {
        { id = "profiles", scope = "machine", path = "KnoxAtlas/shared/profiles.txt" },
        { id = "import", scope = "machine", path = "KnoxAtlas/import.txt" },
        { id = "import-profiles", scope = "machine", path = "KnoxAtlas/import-profiles.txt" },
        -- A folder per world (`sp-<save>-<id>`, `mp-<server folder>`, with `-<generation>` after a reset) and `ids/`.
        { id = "world", scope = "world", path = "KnoxAtlas/" },
    },
}

-- Mod data keys on a survivor. `filed` are the ones Saved kept in saved.txt (and adopted from the mod data), `mirror` the ones
-- kept only in mod data. The new key is `SecondNature<Name>` where <Name> is the old key without its prefix.
Former.savedKeys = { "AutoMindfulReceipt", "AutoMindfulKitchen", "AutoMindfulLeftovers", "AutoMindfulSetAside",
    "AutoMindfulRecovery", "AutoMindfulLoops", "AutoMindfulMechanics", "AutoMindfulRoam", "AutoMindfulTraps",
    "AutoMindfulGlass", "AutoMindfulGlassRound" }
Former.mirrorKeys = { "AutoMindfulPreferences", "AutoMindfulPainCare", "AutoMindfulReadHistory", "AutoMindfulLastCompleted" }
function Former.name(key) return (key:gsub("^AutoMindful", "")) end

local function try(fn) local ok, value = pcall(fn); if ok then return value end end

-- Whose a row of saved.txt or opened.txt was: where, the account, the survivor's name and the player number.
function Former.owner(player)
    local name = try(function() local d = player:getDescriptor(); return d:getForename() .. " " .. d:getSurname() end) or "?"
    local user = try(function() return player:getUsername() end) or ""
    local slot = tostring(try(function() return player:getPlayerNum() end) or 0)
    local where
    if isClient and try(isClient) == true then
        where = "mp:" .. tostring(try(getServerIP) or "") .. ":" .. tostring(try(getServerPort) or "")
    else
        where = "sp:" .. tostring(try(function() return getWorld():getWorld() end) or "") .. ":"
            .. tostring(try(function() return getCore():getGameMode() end) or "")
    end
    return (table.concat({ where, user, name, slot }, "|"):gsub("[\t\r\n]", " "))
end

-- saved.txt: `owner<TAB>key<TAB>value`, the value in the former text encoding (T and F, quoted strings, `{k=v,...}`).
local unescapes = { n = "\n", r = "\r", t = "\t" }
function Former.decodeSaved(text)
    local at = 1
    local function value()
        local c = text:sub(at, at)
        if c == "T" then at = at + 1; return true end
        if c == "F" then at = at + 1; return false end
        if c == '"' then
            local out = {}
            at = at + 1
            while true do
                local ch = text:sub(at, at)
                if ch == "" then error("unterminated") end
                at = at + 1
                if ch == '"' then break end
                if ch == "\\" then
                    local nextCharacter = text:sub(at, at)
                    at = at + 1
                    ch = unescapes[nextCharacter] or nextCharacter
                end
                out[#out + 1] = ch
            end
            return table.concat(out)
        end
        if c == "{" then
            local result = {}
            at = at + 1
            if text:sub(at, at) == "}" then at = at + 1; return result end
            while true do
                local k = value()
                if text:sub(at, at) ~= "=" then error("no =") end
                at = at + 1
                result[k] = value()
                local sep = text:sub(at, at)
                at = at + 1
                if sep == "}" then return result end
                if sep ~= "," then error("no ,") end
            end
        end
        local number = text:match("^[-+%d.eE]+", at)
        if not number or tonumber(number) == nil then error("bad value") end
        at = at + #number
        return tonumber(number)
    end
    local result = value()
    if at <= #text then error("trailing") end
    return result
end

-- One survivor's rows of saved.txt: key -> decoded value.
function Former.savedRows(lines, owner)
    local out = {}
    for _, line in ipairs(lines) do
        local who, key, text = line:match("^([^\t]*)\t([^\t]*)\t(.*)$")
        if who == owner then
            local ok, value = pcall(Former.decodeSaved, text)
            if ok then out[key] = value end
        end
    end
    return out
end

-- opened.txt: `owner<TAB>D<TAB>key<TAB>ax<TAB>ay<TAB>bx<TAB>by<TAB>z<TAB>hx<TAB>hy<TAB>hours<TAB>tag` for a door and
-- `owner<TAB>C<TAB>script<TAB>door<TAB>x<TAB>y<TAB>z<TAB>hours<TAB>keyId` for a car, `-` for nothing.
local function integerField(text) local n = tonumber(text); if n and n == math.floor(n) then return n end end
local function unfield(text) if text == nil or text == "-" then return nil end return text end
local function splitTabs(line)
    local f = {}
    for part in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = part end
    return f
end
function Former.openedLedger(lines, owner)
    local ledger = { doors = {}, cars = {} }
    for _, line in ipairs(lines) do
        local f = splitTabs(line)
        if f[1] == owner and f[2] == "D" and #f >= 12 then
            local ax, ay, bx, by, z, hx, hy = integerField(f[4]), integerField(f[5]), integerField(f[6]), integerField(f[7]),
                integerField(f[8]), integerField(f[9]), integerField(f[10])
            if type(f[3]) == "string" and f[3] ~= "" and ax and ay and bx and by and z and hx and hy then
                ledger.doors[#ledger.doors + 1] = { key = f[3], ax = ax, ay = ay, bx = bx, by = by, z = z, hx = hx, hy = hy,
                    hours = tonumber(unfield(f[11]) or ""), tag = unfield(f[12]) }
            end
        elseif f[1] == owner and f[2] == "C" and #f >= 10 then
            local x, y, z = integerField(f[5]), integerField(f[6]), integerField(f[7])
            if f[3] and f[3] ~= "" and f[4] and f[4] ~= "" and x and y and z then
                ledger.cars[#ledger.cars + 1] = { script = f[3], door = f[4], x = x, y = y, z = z,
                    hours = tonumber(unfield(f[8]) or ""), keyId = tonumber(unfield(f[9]) or "") }
            end
        end
    end
    return ledger
end

return Former
