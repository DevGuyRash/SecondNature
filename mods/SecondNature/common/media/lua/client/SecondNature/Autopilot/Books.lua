-- Skill books: which volume is worth reading for a skill, when reading it pays, and the one way
-- every reader (the plan, Autopilot's idle layer) asks for it.
--
-- The rule for a volume (its levels, its pages, the multiplier it sets) is Supplies.volumeInfo, kept
-- once; the one chooser of a book in reach is Supplies.skillBook; the one reader is the Controller's
-- readBook (an owned ISReadABook, the book borrowed through a loan and put back). This module adds
-- what those leave open:
--   * the perks wanted: those of the plan, then (setting, on by default) those that gained XP in the
--     last 24 game hours, found by polling perk XP (on a server the game's AddXP event reaches only
--     the server, so it cannot be listened to here);
--   * the benefit test: read before training when the time the multiplier saves on the XP still to
--     earn inside the volume's levels is more than the time reading takes; read at any wait;
--   * `book:<Perk>:<level>` wants, so a book on a shelf out of reach is fetched by the same trips,
--     back-off and permissions as anything else a plan asks for;
--   * the XP-side receipt: pages rose or the multiplier rose, never boredom, which a skill book
--     does not change;
--   * the words the Start row and the Now tab show.
-- Nothing here owns the queue, the trips or the loans: the Controller does, through the parts it binds.
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Wants = require "SecondNature/Core/Items/Wants"
-- Supplies is the heavy one (it needs the game's inventory menus): asked for when first used, so the
-- windows and menus that only read what Books says load without it.
local Supplies = setmetatable({}, {__index = function(_, key) return require("SecondNature/Autopilot/Supplies")[key] end})
local Registry = require "SecondNature/Autopilot/Registry"
local Options = require "SecondNature/Autopilot/Options"
local Clock = require "SecondNature/Autopilot/Clock"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"

local Handles = require "SecondNature/Autopilot/Handles"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Books = {}
Handles.Books = Books
local P -- the Controller's parts, bound once it has loaded

function Books.bind(parts) P = parts end

-- A perk that gained XP counts as trained by hand for this many game hours.
Books.recentHours = 24
-- A book set down without a page turned, or a walk to one that ended without reading, is not tried again for this long.
Books.restMs = 600000
-- Looking through every bag and shelf in reach, or for books known further off, is not free: not again for this long.
Books.scanMs = 30000
local pollMs, rowMs = 30000, 5000

-- ------------------------------------------------------------------ perks and volumes

-- The id the game's perk list knows a perk by ("Woodwork" for Carpentry, "Doctor" for First Aid).
local function perkId(perk)
    return tostring(Safe.read(function() return perk:getId() end, nil) or Safe.read(function() return perk:getName() end, perk))
end
Books.perkId = perkId

-- The skill strings whose books train a perk (SkillBook is keyed by them; Carpentry's is Woodwork's).
local function skillsOf(perk)
    local found = {}
    for skill, entry in pairs(SkillBook or {}) do
        if type(entry) == "table" and entry.perk == perk then found[#found + 1] = skill end
    end
    table.sort(found)
    return found
end

-- Every volume the loaded scripts define, by the skill string they teach: the book need not be
-- in the world for the plan to know what reading it would do. Mods' books come with their scripts.
-- The script's top level is one more than the book's (Item.getMaxLevelTrained is start + count,
-- the inventory item's is start + count - 1, which ISReadABook reads), so the item's is kept.
local volumes
local function catalog()
    if volumes then return volumes end
    local built = {}
    pcall(function()
        local all = getScriptManager():getAllItems()
        for index = 0, all:size() - 1 do
            local script = all:get(index)
            local skill = script:getSkillTrained()
            if skill and type(SkillBook[skill]) == "table" and not (LITERATURE_HIDDEN and LITERATURE_HIDDEN[script:getFullName()]) then
                local list = built[skill] or {}
                built[skill] = list
                list[#list + 1] = {fullType = script:getFullName(), skill = skill, from = script:getLevelSkillTrained(),
                    to = script:getMaxLevelTrained() - 1, pages = script:getNumberOfPages()}
            end
        end
    end)
    for _, list in pairs(built) do table.sort(list, function(a, b) return a.from < b.from or (a.from == b.from and a.fullType < b.fullType) end) end
    volumes = built
    return built
end
function Books.reset() volumes = nil end

-- The volume the perk's next level is in, by the game's own rule: {info = what it teaches or nil,
-- why = what ruled it out, volume = its number}. The lowest first volume when several fit.
function Books.volumeFor(player, perk)
    local level = Safe.read(function() return player:getPerkLevel(perk) end, nil)
    if not level or level >= 10 then return nil end
    local best
    for _, skill in ipairs(skillsOf(perk)) do
        for _, record in ipairs(catalog()[skill] or {}) do
            if record.from <= level + 1 and record.to >= level + 1 and (not best or record.from < best.record.from) then
                best = {record = record}
            end
        end
    end
    if not best then return nil end
    best.info, best.why = Supplies.volumeInfo(player, best.record)
    best.volume = math.floor((best.record.from + 1) / 2)
    return best
end

function Books.wantId(perk, level) return "book:" .. perkId(perk) .. ":" .. tostring(level) end

-- "book:Reloading:5": a skill book for that perk that is worth reading now. The level in the id only
-- keeps a scan's cache apart from the one before the level rose; the rule is read live.
Wants.family("book", function(param)
    local id = param:match("^([^:]+)")
    local perk = id and Perks and Perks[id]
    if not perk then return nil end
    local name = Safe.read(function() return perk:getName() end, id)
    return {label = "a " .. tostring(name) .. " skill book",
        match = function(player, item)
            local info = Supplies.skillBookInfo(player, item)
            return info ~= nil and info.perkId == id
        end}
end)

-- ------------------------------------------------------------------ whether it can be read, and what it costs

-- Why nothing can be read now, or nil. The game's own rules (ISReadABook:isValid and the inventory
-- menu): too dark, the Illiterate trait, driving a moving car.
function Books.blocked(player)
    if player:hasTrait(CharacterTrait.ILLITERATE) then return "illiterate" end
    if player:tooDarkToRead() then return "too-dark" end
    local vehicle = Safe.read(function() return player:getVehicle() end, nil)
    if vehicle and Safe.read(function() return vehicle:isDriver(player) and vehicle:isEngineRunning() and vehicle:getSpeed2D() ~= 0 end, false) then
        return "driving"
    end
    return nil
end

Books.blockedText = {illiterate = "Can't read", ["too-dark"] = "Too dark to read", driving = "Not while driving"}

-- Game minutes to read what is left of a volume, as ISReadABook:getDuration has it: pages left
-- times the sandbox's minutes per page (2 when unset or negative), then the trait, glasses and posture factors.
function Books.readMinutes(player, info)
    local per = Safe.read(function() return getSandboxOptions():getOptionByName("MinutesPerPage"):getValue() end, 2.0)
    if type(per) ~= "number" or per < 0 then per = 2.0 end
    local minutes = math.max(0, info.pages - info.read) * per
    if CharacterTrait.FAST_READER and player:hasTrait(CharacterTrait.FAST_READER) then minutes = minutes * 0.7 end
    if CharacterTrait.SLOW_READER and player:hasTrait(CharacterTrait.SLOW_READER) then minutes = minutes * 1.3 end
    local glasses = Safe.read(function()
        local worn = player:getWornItems():getItem(ItemBodyLocation.EYES)
        return worn and worn:getType() == "Glasses_Reading"
    end, false)
    if glasses then minutes = minutes * 0.9 end
    if Safe.read(function() return player:isSitting() end, false) then minutes = minutes * 0.9 end
    return minutes
end

function Books.readMs(player, info) return Clock.realSeconds(Books.readMinutes(player, info)) * 1000 end

-- The benefit test. rate: XP a real millisecond that training earns now, multiplier included.
-- limit: the level the plan stops at. Reading sets the volume's multiplier in place of the one now
-- (ISReadABook:complete), so what is left to earn inside the volume's levels, which takes
-- band / rate now, takes band / rate x current / multiplier after. Returns whether reading is
-- worth it, the real milliseconds it saves, and what it costs.
function Books.worth(player, info, rate, limit)
    local cost = Books.readMs(player, info)
    if not info.multiplier or not info.bandXp or not rate or rate <= 0 then return false, 0, cost, "unknown-gain" end
    local band = info.bandXp
    if limit and limit < info.to then
        local stop = Safe.read(function() return info.perk:getTotalXpForLevel(limit) - player:getXp():getXP(info.perk) end, nil)
        if stop then band = math.max(0, math.min(band, stop)) end
    end
    local saved = band / rate * (1 - info.current / info.multiplier)
    return saved > cost, saved, cost, saved > cost and "pays" or "not-worth"
end

-- What the game does to the XP a skill earns before it is kept, by the points put into the skill
-- (IsoGameCharacter.XP.AddXP: none x0.25, one x1, two x1.33, three or more x1.66). For a rate that is
-- only the game's own timings, not yet measured; a measured rate already has it.
function Books.seedFactor(player, perk)
    local boost = Num.of(Safe.read(function() return player:getXp():getPerkBoost(perk) end))
    return boost == nil and 1 or boost <= 0 and 0.25 or boost == 1 and 1 or boost == 2 and 1.33 or 1.66
end

-- ------------------------------------------------------------------ the perks that gained XP lately

local trackers = setmetatable({}, {__mode = "k"})
local function trackerFor(player)
    local tracker = trackers[player]
    if tracker then return tracker end
    tracker = {xp = {}, at = {}, polledAt = nil}
    trackers[player] = tracker
    return tracker
end

-- Looks at the XP of every perk that has a skill book. A rise since the last look is training;
-- the first look only sets the starting point. Kept in memory: after a load, perks are noticed again
-- as they gain XP (said in the release notes).
function Books.poll(player, now)
    local tracker = trackerFor(player)
    local hours = Clock.worldHours()
    tracker.polledAt = now
    if not hours then return end
    local seen = {}
    for _, entry in pairs(SkillBook or {}) do
        local perk = type(entry) == "table" and entry.perk
        if perk and not seen[perk] then
            seen[perk] = true
            local id = perkId(perk)
            local xp = Safe.read(function() return player:getXp():getXP(perk) end, nil)
            if type(xp) == "number" then
                local before = tracker.xp[id]
                if before and xp > before + 0.0001 then
                    tracker.at[id] = hours
                end
                tracker.xp[id] = xp
            end
        end
    end
    -- Forgotten once a day old, or from a world whose clock is behind this stamp.
    for id, at in pairs(tracker.at) do
        if hours < at or hours - at > Books.recentHours then tracker.at[id] = nil end
    end
end

-- Perks that gained XP in the last day, the latest first. The poll is as old as pollMs at most.
function Books.recent(player, now)
    local tracker = trackerFor(player)
    if not tracker.polledAt or now < tracker.polledAt or now - tracker.polledAt >= pollMs then Books.poll(player, now) end
    local hours, list = Clock.worldHours(), {}
    if not hours then return list end
    for id, at in pairs(tracker.at) do
        local perk = Perks and Perks[id]
        if perk and at <= hours and hours - at <= Books.recentHours then list[#list + 1] = {perk = perk, id = id, at = at} end
    end
    table.sort(list, function(a, b) return a.at > b.at or (a.at == b.at and a.id < b.id) end)
    return list
end

-- The game's own clock calls this for every local survivor, so a perk trained by hand is noticed
-- whether or not Autopilot is running.
function Books.install()
    Hooks.on("autopilot", "EveryTenMinutes", function()
        for index = 0, 3 do
            local player = Safe.read(function() return getSpecificPlayer(index) end, nil)
            if player and Safe.read(function() return player:isLocalPlayer() end, false) then pcall(Books.poll, player, getTimestampMs()) end
        end
    end, "books.poll")
end

-- ------------------------------------------------------------------ the perks wanted

-- The perks a plan trains that have a skill book, in plan order, skipping entries that are done.
function Books.planPerks(state)
    local perks, seen = {}, {}
    for _, entry in ipairs(state and state.plan and state.plan.entries or {}) do
        local def = entry.status ~= "done" and Registry.get(entry.id)
        for _, id in ipairs(def and def.skills or {}) do
            local perk = Perks and Perks[id]
            if perk and not seen[perk] and #skillsOf(perk) > 0 then seen[perk] = true; perks[#perks + 1] = perk end
        end
    end
    return perks
end

-- The perk with this id, when it has a skill book and is not in the list yet.
function Books.addPerk(list, id)
    local perk = Perks and Perks[id]
    if perk and #skillsOf(perk) > 0 then
        for _, have in ipairs(list) do if have == perk then return list end end
        list[#list + 1] = perk
    end
    return list
end

-- What is set aside for now, per perk id; when a walk to a book was last tried; what each reader last found in reach.
local function memory(state)
    state.books = state.books or {aside = {}, trips = {}, scans = {}}
    return state.books
end

function Books.asideUntil(state, id, now)
    local entry = memory(state).aside[id]
    return entry and entry.untilMs > now and entry.untilMs or nil
end

-- ------------------------------------------------------------------ the one entry point

-- Reads a book for the wanted perks, or walks to a known one. opts:
--   source   "plan" or "idle" (what the reading says it is for)
--   plan     the perks of the plan, first in line
--   recent   also the perks that gained XP in the last day
--   others   any other perk whose book is in reach, last (no walking for those)
--   trips    may walk to a known book for the wanted perks
--   worth    function(info) -> ok, detail: the benefit test; nil reads whatever is wanted
-- Returns started, and why not when it did not.
function Books.advance(player, state, now, opts)
    local blocked = Books.blocked(player)
    if blocked then return false, blocked end
    local places, order = {}, {}
    local function add(perk)
        if perk and not places[perk] and not Books.asideUntil(state, perkId(perk), now) then
            order[#order + 1] = perk
            places[perk] = #order
        end
    end
    for _, perk in ipairs(opts.plan or {}) do add(perk) end
    if opts.recent then
        for _, entry in ipairs(Books.recent(player, now)) do add(entry.perk) end
    end
    if #order == 0 and not opts.others then return false, "no-perks" end
    -- A walk to a book known elsewhere, for the first wanted perk with one that is worth it and not in the dark.
    local memo = memory(state)
    local function walk()
        if not opts.trips then return false end
        for _, perk in ipairs(order) do
            local volume = Books.volumeFor(player, perk)
            local info = volume and volume.info
            local lit = false
            for _, entry in ipairs(info and Books.known(player, now)[info.perkId] or {}) do lit = lit or not entry.dark end
            if lit and (not opts.worth or opts.worth(info)) then
                local id = Books.wantId(perk, info.level)
                local rest = memo.trips[id]
                if not (rest and now < rest) then
                    memo.source = opts.source
                    local started = P.supply(player, state, id, false, nil, nil, true)
                    -- Without a start (travel not yet allowed, no way there) it asks again soon; after one it waits.
                    memo.trips[id] = now + (started and Books.restMs or Books.scanMs)
                    if started then
                        log:event("books.trip", {"perk", info.perkId, "volume", info.volume, "for", opts.source}, player)
                        return true
                    end
                end
            end
        end
        return false
    end
    -- Looking through every bag and shelf in reach: not again for a while after finding nothing, unless moved.
    -- Each reader keeps its own, so the plan and idle do not wipe each other's.
    local here = player:getSquare()
    local signature = opts.source .. "|" .. tostring(opts.others)
    for _, perk in ipairs(order) do signature = signature .. "|" .. perkId(perk) end
    local last = memo.scans[signature]
    local book, counts, why
    if last and last.square == here and now >= last.at and now - last.at < Books.scanMs then
        why = last.why
    else
        book, counts, why = Supplies.skillBook(player, {priority = places, only = not opts.others})
        if not book then
            local passed = {}
            for key, value in pairs(counts or {}) do if key ~= "seen" then passed[#passed + 1] = key .. "=" .. value end end
            table.sort(passed)
            why = why or (counts and counts.seen > 0 and "none-useful(" .. table.concat(passed, ",") .. ")" or "no-skill-books")
            memo.scans[signature] = {at = now, square = here, why = why}
        else
            memo.scans[signature] = nil
        end
    end
    -- A book of a skill nobody asked for (carried, in reach) does not come before a wanted one known further off.
    if book and not places[book.perk] and walk() then return true end
    if book then
        if opts.worth and not opts.worth(book) then return false, "not-worth" end
        local started, reason = P.readBook(player, state, now, book, {source = opts.source, waiting = opts.waiting})
        return started == true, reason
    end
    if walk() then return true end
    return false, why
end

-- What a walk to a book was for, so what it reads at the shelf is read for the same.
function Books.tripSource(state) return memory(state).source or "idle" end

-- What a finished or stopped read did, from the pages and the multiplier before and after: the
-- XP-side receipt. A skill book does not change boredom, so that is never the judge.
function Books.receipt(player, study)
    local pages = Safe.read(function() return player:getAlreadyReadPages(study.fullType) end, 0) or 0
    -- On a server the book itself carries the count it was last synced with.
    pages = math.max(pages, Safe.read(function() return study.item:getAlreadyReadPages() end, 0) or 0)
    local multiplier = Supplies.multiplierOf(player, study.perk)
    return {pagesBefore = study.read, pagesAfter = pages, multBefore = study.multiplier or 1, multAfter = multiplier,
        finished = pages >= study.pages,
        progressed = pages > study.read or multiplier > (study.multiplier or 1) + 0.0001}
end

-- A read ended: books that gave nothing wait before they are tried again, longer if it keeps happening.
function Books.noted(player, state, study, result, cause, now)
    local memo = memory(state)
    local id = study.perkId
    if not id then return end
    if result.progressed then memo.aside[id] = nil; return end
    -- Put down for a need or by the player: not the book's fault.
    if cause:find("^care") or cause == "stop" or cause == "asleep" or cause == "context-menu" then return end
    memo.aside[id] = {untilMs = now + Books.restMs}
    log:event("books.aside", {"perk", id, "forS", Books.restMs / 1000}, player)
end

-- ------------------------------------------------------------------ the words

local function multiplierText(value) return "x" .. string.format("%g", value) end

local lookCache = setmetatable({}, {__mode = "k"})

-- Whether a square is too dark to read in, by the game's own test for the survivor (IsoPlayer.tooDarkToRead:
-- the light there, evened out with the worn items' vision, under 0.43). Unknown is not dark.
function Books.dark(player, square)
    return Safe.read(function()
        local light = square:getLightLevel(player:getPlayerNum())
        return (light / player:getWornItemsVisionModifier() + light) / 2 < 0.43
    end, false)
end

-- Where books for each skill are known to lie, for the walk and for the row: one scan for every skill together,
-- kept for scanMs, so neither asks for a scan of its own. perk id -> {{dz, outdoor, dark}}.
local knownCache = setmetatable({}, {__mode = "k"})
function Books.known(player, now)
    local cached = knownCache[player]
    if cached and now >= cached.at and now - cached.at < Books.scanMs then return cached.found end
    local found, ids, owner, seen = {}, {}, {}, {}
    local radius = Safe.read(function() return Options.searchRadius() end, nil)
    for _, entry in pairs(SkillBook or {}) do
        local perk = type(entry) == "table" and entry.perk
        local level = perk and not seen[perk] and Safe.read(function() return player:getPerkLevel(perk) end, nil)
        if level and level < 10 then
            seen[perk] = true
            local id = Books.wantId(perk, level)
            ids[#ids + 1], owner[id] = id, perkId(perk)
        end
    end
    if radius and #ids > 0 then
        local Nearby = require "SecondNature/Autopilot/Nearby"
        local area = Safe.read(function() return Nearby.scan(player, player:getSquare(), radius, nil, ids) end, nil)
        local here = player:getSquare():getZ()
        for id, list in pairs(area and area.wanted or {}) do
            for _, entry in ipairs(list) do
                local at = entry.square
                local records = found[owner[id]] or {}
                found[owner[id]] = records
                records[#records + 1] = {dz = at and at:getZ() - here or 0, outdoor = entry.outdoor, dark = at and Books.dark(player, at) or false}
            end
        end
    end
    knownCache[player] = {at = now, found = found}
    return found
end

-- Where the next volume is: in the survivor's things, next to them, or known elsewhere.
local function whereIs(player, perk, id)
    local near = Safe.read(function() return Supplies.skillBook(player, {priority = {[perk] = 1}, only = true}) end, nil)
    if near then return near.owned and "carried" or "next to you" end
    local best
    for _, entry in ipairs(Books.known(player, getTimestampMs())[id] or {}) do
        if not best or (best.dark and not entry.dark) or (best.dark == entry.dark and math.abs(entry.dz) < math.abs(best.dz)) then best = entry end
    end
    if not best then return nil end
    if best.dz > 0 then return "upstairs" end
    if best.dz < 0 then return "downstairs" end
    return best.outdoor and "outside" or "on this floor"
end

-- One line about the skill's book, for the Start row and the Now tab: {text, spans, tone}, or nil
-- when the skill has no book or is at level 10. Kept for a few seconds: the window asks on every refresh.
function Books.line(player, id)
    local at = getTimestampMs()
    local cached = lookCache[player] and lookCache[player][id]
    if cached and at >= cached.at and at - cached.at < rowMs then return cached.line end
    local colors = Theme.colors
    local line
    pcall(function()
        local perk = Perks and Perks[id]
        local volume = perk and Books.volumeFor(player, perk)
        if not volume then return end
        local name = "Vol " .. volume.volume
        local text, tone, spans
        local blocked = Books.blocked(player)
        if volume.info then
            local info = volume.info
            local first
            if info.read > 0 then
                first = name .. " part read, " .. math.floor(info.read / info.pages * 100) .. "%"
            else
                local where = whereIs(player, perk, info.perkId)
                first = where and ("Reads " .. name .. " next (" .. where .. ")") or ("No " .. name .. " found")
            end
            text = first
            tone = colors.dim
            if blocked then text, tone = text .. ". " .. Books.blockedText[blocked], colors.warn end
            spans = {{text, tone}}
        else
            -- Read, and the multiplier it set is still working; or the multiplier is gone with the level it ended at.
            local current = Supplies.multiplierOf(player, perk)
            if volume.why == "multiplied" or volume.why == "finished" then
                if current > 1 then
                    text = name .. " read, " .. multiplierText(current) .. " until level " .. math.min(10, volume.record.to)
                    tone = colors.good
                else
                    text, tone = name .. " read", colors.dim
                end
                spans = {{text, tone}}
            end
        end
        if text then line = {text = text, spans = spans, tone = tone} end
    end)
    lookCache[player] = lookCache[player] or {}
    lookCache[player][id] = {at = at, line = line}
    return line
end

-- Skills the survivor has been training by hand that no activity trains: shown greyed in the Start
-- list with what Second Nature can do for them, which is read their books.
local function untrainedRows(player, now)
    local rows = {}
    for _, entry in ipairs(Books.recent(player, now)) do
        local owned = Registry.forPerk(entry.id)
        local line = not owned and Books.line(player, entry.id)
        if line then
            local level = Safe.read(function() return player:getPerkLevel(entry.perk) end, 0)
            rows[#rows + 1] = {id = entry.id, title = Look.skillName(entry.id) .. " " .. level,
                text = line.text, spans = line.spans, tone = line.tone}
        end
    end
    return rows
end

function Books.untrained(player, now)
    local ok, rows = pcall(untrainedRows, player, now)
    return ok and rows or {}
end

return Books
