-- Places the player saved, saved routes, collections of picked results, and saved searches.
local Files = require "SecondNature/Map/Files"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local squareKey = require("SecondNature/Core/World/Memory").squareKey
local Num = require "SecondNature/Core/Lang/Num"
local Random = require "SecondNature/Map/Random"
local Sort = require "SecondNature/Core/Lang/Sort"
local Tables = require "SecondNature/Core/Lang/Tables"
local Work = require "SecondNature/Core/Runtime/Work"
local Text = require "SecondNature/Core/Lang/Text"
local Places = { list = {}, routes = {}, collections = {}, searches = {}, nextId = 1, dirty = false, hiddenFolders = {} }
-- How many rows of an import a step takes up (fewer once the step has had its time).
Places.IMPORT_STEP = 100

-- Nothing is written while the files are still being read: a half-loaded list written
-- back would lose what had not been read yet.
local function write(name, rows)
    if Places.loading then
        log:warn("places", { what = "not saved", file = name, why = "still loading" })
        return false
    end
    return Files.save(name, rows)
end

-- The collections file was written whole: it says each place as it is now, so what it said before a rename or move (`was`) is
-- let go, here and from the places file with its next write (the load lets go of one that no member needs, Places.loadJob).
-- The collections were written whole: they say each place as it is now, so a place's record of what they said before (`was`) is
-- let go, here and from the places file with its next write. No member in memory says a record when they are written: the load
-- brings those up (Places.loadJob), a change makes members follow (Places.change), a collection saved is brought up first
-- (upToDate), and an import keeps no id of another world's place.
local function collectionsWritten()
    Places.membersChanged = false
    for _, p in ipairs(Places.list) do p.was = nil end
end
-- A collection's members as the places are now: one that is what a place renamed or moved was before (`was`) is that place, and
-- is written as it is now (a copy of the picks taken before the change, saved after it).
local function upToDate(members)
    local was = {}
    for _, p in ipairs(Places.list) do if p.was and p.id ~= nil then was[p.id] = p end end
    for _, m in ipairs(members or {}) do
        local p = type(m) == "table" and m.kind == "saved" and m.id ~= nil and was[m.id]
        if p and m.title == p.was.title and m.x == p.was.x and m.y == p.was.y then m.title, m.x, m.y = p.name, p.x, p.y end
    end
    return members
end


-- How long a name, note or tag may be, and how many tags a place has.
local LONGEST, TAGS = 200, 12
local NOTE = LONGEST * 5

-- A number that is a real place on the map.
local function coordinate(v) return Num.finite(v, 0, 100000) end

Places.icons = { "map_star", "map_house", "map_lock", "map_apple", "map_medcross", "map_gun", "map_hammer", "map_fuel", "map_wrench", "map_book", "map_skull", "map_question", "map_x" }
Places.colors = { { id = "white", 1, 1, 1 }, { id = "yellow", 1, 0.82, 0.25 }, { id = "green", 0.45, 0.85, 0.45 }, { id = "blue", 0.45, 0.7, 1 }, { id = "red", 1, 0.42, 0.38 } }

-- A saved place as read from a file, or nil if it makes no sense. Anything optional that
-- is wrong is dropped rather than the place.
local function aPlace(row)
    if not coordinate(row.x) or not coordinate(row.y) or type(row.name) ~= "string" or row.name == "" then return nil end
    -- Only the fields a saved place has; anything else in a file is left behind.
    local p = { name = string.sub(row.name, 1, LONGEST), x = math.floor(row.x), y = math.floor(row.y) }
    if type(row.id) == "number" then p.id = row.id end
    -- A floor not known stays not known (nil), not the ground floor.
    p.z = (type(row.z) == "number" and row.z >= -32 and row.z <= 32) and math.floor(row.z) or nil
    if type(row.note) == "string" and row.note ~= "" then p.note = string.sub(row.note, 1, NOTE) end
    if type(row.folder) == "string" and row.folder ~= "" then p.folder = string.sub(row.folder, 1, LONGEST) end
    if type(row.tags) == "table" then
        local text = {}
        for _, tag in ipairs(row.tags) do if type(tag) == "string" then text[#text + 1] = tag end end
        local tags = Places.tagsFrom(table.concat(text, ","))
        p.tags = #tags > 0 and tags or nil
    end
    if row.hidden == true then p.hidden = true end
    p.icon = Tables.indexOf(Places.icons, row.icon) and row.icon or "map_star"
    p.color = "yellow"
    for _, c in ipairs(Places.colors) do if c.id == row.color then p.color = row.color end end
    return p
end
Places.aPlace = aPlace

-- Whether a collection member says this name and position (a saved place's member is its name and whole-tile position).
local function sameAs(m, name, x, y) return m.title == name and m.x == x and m.y == y end

-- The key of a member that names a saved place of another world (or one not known to be this world's): its id, name and position
-- (a member has no floor), under a prefix no pick makes (Picked.entry keys a pick by kind and id), so two such are two keys and
-- none is the key of a place here.
local function elsewhereKey(m)
    return "saved:elsewhere:" .. tostring(m.id) .. ":" .. tostring(m.title or "") .. "@" .. tostring(m.x) .. "," .. tostring(m.y)
end

-- "a, B ,a" -> { "a", "b" }: lower case, trimmed, each once.
function Places.tagsFrom(text)
    local out, seen = {}, {}
    for piece in string.gmatch(text or "", "[^,]+") do
        local tag = string.lower(Text.trim(piece))
        if tag ~= "" and not seen[tag] and #out < TAGS then
            seen[tag] = true
            out[#out + 1] = string.sub(tag, 1, LONGEST)
        end
    end
    return out
end

function Places.folders()
    local seen, out = {}, {}
    for _, place in ipairs(Places.list) do
        if place.folder and not seen[place.folder] then seen[place.folder] = true out[#out + 1] = place.folder end
    end
    Sort.sort(out, function(a, b) return string.lower(a) < string.lower(b) end, nil)
    return out
end

-- Drawn on the map: not hidden itself, nor its folder.
function Places.shown(place)
    return not place.hidden and not (place.folder and Places.hiddenFolders[place.folder])
end

function Places.setFolderShown(folder, shown)
    folder = string.sub(folder, 1, LONGEST)
    if folder ~= "" then Places.hiddenFolders[folder] = not shown or nil end
    local rows = {}
    for name in pairs(Places.hiddenFolders) do rows[#rows + 1] = { folder = name } end
    write("folders", rows)
end

function Places.aRoute(row)
    if type(row.stops) ~= "table" then return nil end
    if (row.vias ~= nil and type(row.vias) ~= "table") or (row.avoid ~= nil and type(row.avoid) ~= "table") then return nil end
    for _, stop in ipairs(row.stops) do
        if type(stop) ~= "table" or not coordinate(stop.x) or not coordinate(stop.y) or type(stop.name) ~= "string" or type(stop.id) ~= "number" then return nil end
        -- The rules a stop can carry (Route.setRule), each what it says or absent.
        for _, flag in ipairs({ "locked", "optional", "back", "done", "skipped" }) do if stop[flag] ~= nil and type(stop[flag]) ~= "boolean" then return nil end end
        if stop.after ~= nil and type(stop.after) ~= "number" then return nil end
        if stop.z ~= nil and (type(stop.z) ~= "number" or stop.z ~= math.floor(stop.z) or stop.z < -32 or stop.z > 31) then return nil end
        if stop.approach ~= nil and (type(stop.approach) ~= "table" or not coordinate(stop.approach.x) or not coordinate(stop.approach.y)) then return nil end
        if stop.dwell ~= nil and not Num.integer(stop.dwell, 1, 1440) then return nil end
        if stop.withoutRoad ~= nil and type(stop.withoutRoad) ~= "boolean" then return nil end
    end
    -- Before floors could be not known, every stop without one was given the ground floor
    -- (0): in such a plan, 0 is read as not known, so arrival is not held to it.
    if row.floorsKnown ~= true then
        for _, stop in ipairs(row.stops) do if stop.z == 0 then stop.z = nil end end
        row.floorsKnown = true
    end
    -- Unique ids, and rules that point at a stop that is there and could be kept.
    if not require("SecondNature/Map/Order").valid(row.stops) then return nil end
    for _, stop in ipairs(row.stops) do if stop.back then stop.locked = true end end
    for _, v in ipairs(row.vias or {}) do
        if type(v) == "table" and v.stop ~= nil then
            local found = false
            for _, stop in ipairs(row.stops) do if stop.id == v.stop then found = true end end
            if not found then return nil end
        end
    end
    local HEADINGS = { N = true, NE = true, E = true, SE = true, S = true, SW = true, W = true, NW = true }
    if row.prefer ~= nil and type(row.prefer) ~= "table" then return nil end
    for _, v in ipairs(row.vias or {}) do
        if type(v) ~= "table" or type(v.key) ~= "table" or not coordinate(v.key.x) or not coordinate(v.key.y) then return nil end
        if v.heading ~= nil and not HEADINGS[v.heading] then return nil end
        -- A part of a stretch: where it starts and ends, two different points on the map.
        local q = v.part
        if q ~= nil then
            if type(q) ~= "table" or not coordinate(q.x1) or not coordinate(q.y1) or not coordinate(q.x2) or not coordinate(q.y2) then return nil end
            if q.x1 == q.x2 and q.y1 == q.y2 then return nil end
        end
    end
    for _, k in ipairs(row.avoid or {}) do
        if type(k) ~= "table" or not coordinate(k.x) or not coordinate(k.y) then return nil end
        if k.soft ~= nil and k.soft ~= true then return nil end
    end
    for _, k in ipairs(row.prefer or {}) do if type(k) ~= "table" or not coordinate(k.x) or not coordinate(k.y) then return nil end end
    -- What a route needs to be used, from what it has.
    if row.areas ~= nil and type(row.areas) ~= "table" then return nil end
    for _, a in ipairs(row.areas or {}) do
        if type(a) ~= "table" or not coordinate(a.x) or not coordinate(a.y) or type(a.r) ~= "number" or a.r <= 0 or a.r > 2000 then return nil end
        if a.hard ~= nil and a.hard ~= true then return nil end
    end
    row.areas = row.areas or {}
    -- No objective is the default; one this version does not know is not guessed at.
    local OBJECTIVES = { fast = true, short = true, quiet = true, fuel = true, balanced = true }
    if row.objective == nil then row.objective = "fast" end
    if not OBJECTIVES[row.objective] then return nil end
    row.avoidHighways = row.avoidHighways == true
    -- Turn rules (Route.setTurns): rules that ask nothing are none. Rules that cannot be read are not guessed at, and not
    -- dropped either: the route is kept with them as they are (written back as read), Route refuses to work it out and
    -- says so, and a choice in its Turns menu replaces them (the player's intent kept and flagged, not lost).
    if row.turns ~= nil then
        local turns, active = require("SecondNature/Map/Roads").checkTurns(row.turns)
        if turns then row.turns = active and turns or nil
        else row.turns = Places.unreadableTurns(row.turns) end
    end
    local next = 1
    for _, stop in ipairs(row.stops) do if stop.id >= next then next = stop.id + 1 end end
    if type(row.nextId) ~= "number" or row.nextId < next then row.nextId = next end
    row.vias, row.avoid, row.prefer = row.vias or {}, row.avoid or {}, row.prefer or {}
    return row
end

local function validMember(m)
    return type(m) == "table" and type(m.key) == "string" and type(m.kind) == "string"
end

-- The files saved places are kept in, each with what makes a row usable and what to do
-- with the rows once read.
local function files()
    return {
        { "places", function(row)
            local p = aPlace(row)
            -- The name and position the collections file may still hold for it (Places.change): this world's own file only.
            local was = p and row.was
            if type(was) == "table" and type(was.title) == "string" and coordinate(was.x) and coordinate(was.y) then
                p.was = { title = was.title, x = math.floor(was.x), y = math.floor(was.y) }
            end
            return p
        end, function(rows)
            Places.list, Places.nextId = {}, 1
            for _, row in ipairs(rows) do
                Places.list[#Places.list + 1] = row
                if row.id and row.id >= Places.nextId then Places.nextId = row.id + 1 end
            end
        end },
        -- An id is never given twice, even after the place that had it is gone: a
        -- collection may still point at it.
        { "ids", nil, function(rows)
            local kept = rows[1]
            if kept and type(kept.next) == "number" and kept.next > Places.nextId then Places.nextId = kept.next end
        end },
        { "routes", function(row) return type(row.name) == "string" and Places.aRoute(row) or nil end, function(rows) Places.routes = rows end },
        { "collections", function(row)
            if type(row.name) ~= "string" or type(row.members) ~= "table" then return nil end
            local i = 1
            return function()
                for _ = 1, Files.ROWS_STEP do
                    local m = row.members[i]
                    if m == nil then return true, row end
                    if not validMember(m) then return true, nil end
                    i = i + 1
                end
                return false
            end
        end, function(rows) Places.collections = rows end },
        { "trips", function(row) return type(row.name) == "string" and type(row.done) == "table" and type(row.skipped) == "table" and row or nil end, function(rows)
            Places.progress = {}
            for _, row in ipairs(rows) do
                local passed = nil
                if type(row.passed) == "table" then
                    passed = {}
                    for _, p in ipairs(row.passed) do
                        if type(p) == "table" and type(p.stop) == "number" and type(p.x) == "number" and type(p.y) == "number" then passed[#passed + 1] = p end
                    end
                end
                Places.progress[row.name] = { done = row.done, skipped = row.skipped, passed = passed }
            end
        end },
        { "searches", function(row) return type(row.name) == "string" and type(row.query) == "string" and row or nil end, function(rows) Places.searches = rows end },
        { "folders", function(row) return type(row.folder) == "string" and row or nil end, function(rows)
            Places.hiddenFolders = {}
            for _, row in ipairs(rows) do Places.hiddenFolders[row.folder] = true end
        end },
    }
end

-- Everything saved, as a job: one file after another, large rows in steps; then the collections' saved-place members read against the
-- places, in units of RECONCILE a step: a member or a place looked at is one; a log line is a step of its own, begun only when
-- nothing else was done in it (encoding it is the dear part; the names in it are cut to SAID characters, so a long one does not
-- make it dearer). Measured in standard Lua 5.1, every step under the 8,000 a step may cost (tests/spec/export_whitelist.lua:
-- whole and partial steps of members, lines of their own, 200-character names).
Places.RECONCILE, Places.RECONCILE_LINE, Places.SAID, Places.KEPT_NAMED = 50, 50, 60, 3
-- A name as a log line says it: the first SAID characters, and how long it was when cut.
local function said(name)
    if type(name) ~= "string" or #name <= Places.SAID then return name end
    return string.sub(name, 1, Places.SAID) .. "... (" .. #name .. ")"
end
function Places.loadJob()
    local list, f, step, out = files(), 1, nil, nil
    Places.list, Places.routes, Places.collections, Places.searches, Places.progress, Places.hiddenFolders, Places.nextId = {}, {}, {}, {}, {}, {}, 1
    Places.membersChanged, Places.dirty = nil, false
    Places.loading = true
    -- The places by id, then where the walk over the members is, how many it changed and kept, and the lines of the collection
    -- being read: one for each place whose members it brought up and each member it kept as it is, with how many.
    local byId, pi, ci, mi, changed, kept = nil, 1, 1, 1, 0, 0
    -- The places whose record (`was`) brought a member up, and where the last walk, over the places again, is; how many kept
    -- members were named in the log.
    local needed, wi, named, rekeyed = {}, 1, 0, 0
    -- `current`: the lines of the collection being read; `queue`: those of the one read last, being written.
    local groups, current, queue, qi = {}, {}, {}, 1
    local function reconcile()
        if not byId then byId = {} end
        local units = Places.RECONCILE
        while units > 0 do
            local line = queue[qi]
            local p = Places.list[pi]
            -- The lines of a collection are written before anything else is read, so the next collection never meets them.
            -- Kept members are named only up to KEPT_NAMED a load (they are kept, and would be named, every load; the line of
            -- counts says how many there were): one past that is let go for a unit, and nothing else is done for it.
            if line and line.kept and named >= Places.KEPT_NAMED then
                qi, units = qi + 1, units - 1
            elseif line and units < Places.RECONCILE then
                -- A line is written only at the start of a step, alone: one waiting ends the step it was queued in.
                return false
            elseif line then
                if line.kept then
                    named = named + 1
                    -- Kept every load: named in the detailed log only (the line of counts below says how many, every load).
                    log:detail("places", { what = "collection member kept as it is", collection = line.collection, id = line.id, member = line.member, members = line.n,
                        place = line.place, why = "the id of a place here with another name or position; held back from a plain export" })
                else
                    log:event("places", { what = "collection members brought up to their place", collection = line.collection, id = line.id, members = line.n,
                        before = line.before, after = line.after, why = "the place was renamed or moved and the collections were not written after it" })
                end
                qi, units = qi + 1, units - Places.RECONCILE_LINE
            elseif p then
                if p.id ~= nil then byId[p.id] = p end
                pi, units = pi + 1, units - 1
            else
                local c = Places.collections[ci]
                if not c then
                    -- A record no member needed: the collections already say the place as it is (a later write of them
                    -- succeeded, or they never held it). Let go, so the next change records what they say now.
                    local q = Places.list[wi]
                    if q then
                        if q.was and not needed[q] then q.was = nil end
                        wi, units = wi + 1, units - 1
                    else
                        if changed > 0 or rekeyed > 0 then Places.membersChanged = true end
                        if changed > 0 or kept > 0 then
                            -- One line of counts a load, in a step of its own.
                            if units < Places.RECONCILE then return false end
                            log:event("places", { what = "collection members read", broughtUp = changed, keptAsTheyAre = kept, keyedApart = rekeyed,
                                named = kept > 0 and named or nil,
                                why = kept > 0 and "kept: the id of a place here with another name or position; held back from a plain export" or nil })
                        end
                        return true
                    end
                else
                    local m = (c.members or {})[mi]
                    if m == nil then
                        -- The collection read: its lines are written, then the next one is.
                        queue, qi, current, groups = current, 1, {}, {}
                        ci, mi, units = ci + 1, 1, units - 1
                    else
                        -- The places file is written before the collections file, and holds what the collections may still say for a
                        -- place renamed or moved (`was`) until they are written: a member that says that is brought up to the place.
                        -- So is one at the place's position (within a tile) under another name: a rename that was not made the
                        -- members follow (no version before this one moved a place, only renamed it); the name it had is kept on it
                        -- (`formerly`: on disk and in a full export, not in a plain one), so nothing is lost if it was not one.
                        -- Any other member with the id of a place here (the name far away, or another name and position) may be
                        -- another world's place (a collection imported before imports let go of such ids) or one deleted before its id
                        -- was given again (ids.txt lost): kept as it is (its name, position and id never rewritten; only a key that
                        -- is the place here's, as an import is kept, is given one of its own, so picks keep it apart), held
                        -- back, and said.
                        local place = type(m) == "table" and m.kind == "saved" and m.id ~= nil and byId[m.id] or nil
                        if place and not sameAs(m, place.name, place.x, place.y) then
                            local fromWas = place.was and sameAs(m, place.was.title, place.was.x, place.was.y)
                            local near = type(m.x) == "number" and type(m.y) == "number" and math.abs(m.x - place.x) <= 1 and math.abs(m.y - place.y) <= 1
                            local brought = fromWas or near
                            local key = (brought and "b|" or "k|") .. tostring(m.id) .. "|" .. tostring(m.title) .. "|" .. tostring(m.x) .. "|" .. tostring(m.y)
                            local g = groups[key]
                            if not g then
                                g = { collection = said(c.name), id = m.id, n = 0, kept = not brought }
                                if brought then
                                    g.before, g.after = { title = said(m.title), x = m.x, y = m.y }, { title = said(place.name), x = place.x, y = place.y }
                                else
                                    g.member, g.place = { title = said(m.title), x = m.x, y = m.y }, { title = said(place.name), x = place.x, y = place.y }
                                end
                                groups[key] = g
                                current[#current + 1] = g
                                -- A new group costs about three members (its tables, its key, the names cut).
                                units = units - 2
                            end
                            g.n = g.n + 1
                            if brought then
                                if not fromWas and m.title ~= place.name then m.formerly = m.title end
                                m.title, m.x, m.y = place.name, place.x, place.y
                                changed = changed + 1
                                if fromWas then needed[place] = true end
                            else
                                kept = kept + 1
                                -- Kept with the key of the place here (as an import is kept): picking it would be picking the
                                -- place, and two such one pick. A key of its own (written by the next save); the rest stays.
                                if m.key == "saved:" .. tostring(m.id) then
                                    m.key, rekeyed, units = elsewhereKey(m), rekeyed + 1, units - 1
                                end
                            end
                        end
                        mi, units = mi + 1, units - 1
                    end
                end
            end
        end
        return false
    end
    return function()
        local file = list[f]
        if not file then
            if not reconcile() then return false end
            Places.loading = false
            return true
        end
        if not step then step, out = Files.loadJob(file[1], file[2]) end
        if step() then
            file[3](out.rows or {})
            f, step = f + 1, nil
        end
        return false
    end
end

function Places.load()
    local step = Places.loadJob()
    while not step() do end
end

-- Export and import ------------------------------------------------------------------

local copy = Tables.copy

-- The fields of a route and of a collection, as the mod uses them today: a plan (Route.lua) with its
-- stops, road choices and areas, and a picked result (Picked.lua). A route or collection read from a
-- file that is not the player's own is rebuilt from these alone, and an export is written from these
-- alone, so a field this version does not know is neither kept nor handed on. Left out on purpose,
-- because they describe the live trip or are worked out again: a plan's `active` and `draftWhy`, a
-- road choice's `lost`, and what Places.template takes out of a saved route (a stop's done, skipped, byHand and
-- withoutRoad, a road choice's passed). Values of the wrong type are left out, never turned into something
-- else. Names and notes to read are cut to LONGEST (`str`); what is looked up by (a street's name, a
-- building's id, the keys of a picked result) is kept whole (`whole`), as a cut one would find nothing.
-- Nothing from a file is longer than Files.LONGEST_LINE, 20000 bytes a line (a longer line is not read), so
-- a string kept whole is at most that; no name the engine gives comes near it.
local function str(v) return type(v) == "string" and string.sub(v, 1, LONGEST) or nil end
local function whole(v) return type(v) == "string" and v or nil end
local num = Num.real
local function flag(v) if type(v) == "boolean" then return v end return nil end
-- A road: the street's name and a point on it (Roads.keyOf).
local function road(k)
    if type(k) ~= "table" then return nil end
    return { street = whole(k.street), x = num(k.x), y = num(k.y) }
end

-- Turn rules that cannot be read, kept so: the six fields of them as read, except that a number that is not finite (which a
-- file can hold as 1e999 but the writer would write as null, read back as no field: a weaker rule that can be read) becomes
-- the text "inf", "-inf" or "nan", which is written and read as it is and never read as a cost (GPT's and Opus's reviews).
local TURN_FIELDS = { "straight", "slight", "turn", "sharp", "uturn", "noUturn" }
function Places.unreadableTurns(t)
    local function keep(v)
        if type(v) == "number" and v ~= v then return "nan" end
        if v == math.huge then return "inf" end
        if v == -math.huge then return "-inf" end
        return Tables.copy(v)
    end
    if type(t) ~= "table" then return keep(t) end
    local out = {}
    for _, k in ipairs(TURN_FIELDS) do out[k] = keep(t[k]) end
    return out
end

local STOP_FLAGS = { "locked", "optional", "back" }
function Places.cleanRoute(r)
    local out = { name = str(r.name), rid = whole(r.rid), from = whole(r.from), trip = whole(r.trip), objective = str(r.objective),
        avoidHighways = r.avoidHighways == true, nextId = num(r.nextId), floorsKnown = r.floorsKnown == true or nil,
        stops = {}, vias = {}, avoid = {}, prefer = {}, areas = {} }
    if type(r.tags) == "table" then
        local text = {}
        for _, tag in ipairs(r.tags) do if type(tag) == "string" then text[#text + 1] = tag end end
        local tags = Places.tagsFrom(table.concat(text, ","))
        out.tags = #tags > 0 and tags or nil
    end
    for _, s in ipairs(r.stops or {}) do
        local c = { id = num(s.id), name = str(s.name), x = num(s.x), y = num(s.y), z = num(s.z), building = whole(s.building), after = num(s.after), dwell = num(s.dwell) }
        if type(s.box) == "table" and num(s.box[1]) and num(s.box[2]) and num(s.box[3]) and num(s.box[4]) then c.box = { s.box[1], s.box[2], s.box[3], s.box[4] } end
        if type(s.approach) == "table" then c.approach = { x = num(s.approach.x), y = num(s.approach.y) } end
        for _, name in ipairs(STOP_FLAGS) do c[name] = flag(s[name]) end
        out.stops[#out.stops + 1] = c
    end
    for _, v in ipairs(r.vias or {}) do
        if type(v) == "table" and type(v.key) == "table" then
            local c = { key = road(v.key), stop = num(v.stop), heading = whole(v.heading) }
            if type(v.part) == "table" then c.part = { x1 = num(v.part.x1), y1 = num(v.part.y1), x2 = num(v.part.x2), y2 = num(v.part.y2) } end
            out.vias[#out.vias + 1] = c
        end
    end
    for _, k in ipairs(r.avoid or {}) do
        local c = road(k)
        if c then
            c.soft = k.soft == true or nil
            out.avoid[#out.avoid + 1] = c
        end
    end
    for _, k in ipairs(r.prefer or {}) do
        local c = road(k)
        if c then out.prefer[#out.prefer + 1] = c end
    end
    for _, a in ipairs(r.areas or {}) do
        if type(a) == "table" then out.areas[#out.areas + 1] = { x = num(a.x), y = num(a.y), r = num(a.r), hard = a.hard == true or nil } end
    end
    -- The turn rules. Rules that can be read are written as the five costs and the ban, every field there. Rules that cannot
    -- be read are copied exactly as read, the six fields of them (anything else in them is left out), so that they stay
    -- unreadable and the route flagged until the player replaces them: cleaning them could turn them into weaker rules that
    -- can be read (a ban of "yes" dropped; GPT's and Opus's reviews of 10e8323). Turns that are not a table are kept as read.
    if r.turns ~= nil then
        local readable = require("SecondNature/Map/Roads").checkTurns(r.turns)
        if readable then out.turns = readable
        else out.turns = Places.unreadableTurns(r.turns) end
    end
    return out
end

function Places.cleanCollection(c)
    local out = { name = str(c.name), query = str(c.query), total = num(c.total), members = {} }
    for _, m in ipairs(c.members or {}) do
        if type(m) == "table" then
            out.members[#out.members + 1] = { key = whole(m.key), kind = whole(m.kind), title = str(m.title), x = num(m.x), y = num(m.y),
                id = (type(m.id) == "number" and num(m.id)) or whole(m.id),
                -- A former name is a saved place's member's only (Places.loadJob brings one up from a rename the places did not follow).
                formerly = m.kind == "saved" and str(m.formerly) or nil }
        end
    end
    return out
end

-- Everything the player made, as rows to write: { t = "place" | "route" | "collection" |
-- "folder", ... }. `full` false leaves out notes, tags, folders, places hidden from the
-- map, remembered containers and vehicles, and the searches collections came from:
-- names and positions only. A route's tags
-- go too, and so do the ids of its saving and its trip (rid, trip, from), which hold the
-- real time they were made at and mean nothing in another world.
-- The kinds of collection member a plain export keeps (Picked.lua lists them all): not remembered containers or vehicles,
-- which are what this player saw.
local PLAIN_KINDS = { item = true, place = true, street = true, saved = true, route = true, building = true, room = true, fixture = true, listed = true }

-- One remembered container or vehicle is its kind and id, never the `key` a member carries (an imported file can give a crate
-- and a car the same one); a member with no id cannot be told from another, so each is one.
local function observedKey(m)
    if m.id == nil then return nil end
    return m.kind .. "|" .. type(m.id) .. "|" .. tostring(m.id)
end

-- Something the player wrote there: a string or a list that is not empty.
local function written(v) return (type(v) == "string" and v ~= "") or (type(v) == "table" and #v > 0) end

-- The rows (Places.exportRows) and, for a plain export, what it left out as it made them, for the log:
-- { hiddenPlaces, savedMembers (members that are a saved place that does not go: hidden, no longer saved, or not the shown place
-- by its id, name and position), unsavedPlaces (the places those name that are not saved here, each once by id, name and position,
-- a hidden one not among them),
-- rememberedMembers (containers and vehicles,
-- each once however many collections hold it: what the export's question counts), unknownKinds (members of a kind a
-- plain export does not know: a later version's, another file's), notes, tags (places and routes that had them), folders (folder names: of the
-- places that go, and the hidden folders), searches (collections that came from one) }.
function Places.exportRowsCounted(full)
    -- Everything has its own version so an older reader refuses it instead of silently merging neighboring notes.
    local header = { t = "secondnature.map", format = 1 }
    if full then header.format, header.preserveTiles = 2, true end
    local rows = { header }
    local kept = {}
    local left = not full and { hiddenPlaces = 0, savedMembers = 0, unsavedPlaces = 0, rememberedMembers = 0, unknownKinds = 0, notes = 0, tags = 0, folders = 0, searches = 0 } or nil
    local folders, remembered, hidden, unsaved = {}, {}, {}, {}
    for _, p in ipairs(Places.list) do
        if full or Places.shown(p) then
            local r = copy(p)
            r.was = nil
            if not full then
                if written(r.note) then left.notes = left.notes + 1 end
                if written(r.tags) then left.tags = left.tags + 1 end
                if written(r.folder) then folders[r.folder] = true end
                r.note, r.tags, r.folder, r.hidden = nil, nil, nil, nil
            end
            r.t = "place"
            rows[#rows + 1] = r
            kept[p.id] = p
        else
            left.hiddenPlaces = left.hiddenPlaces + 1
            if p.id ~= nil then hidden[p.id] = p end
        end
    end
    for _, r0 in ipairs(Places.routes) do
        local r = Places.cleanRoute(r0)
        if not full then
            if written(r.tags) then left.tags = left.tags + 1 end
            r.tags, r.rid, r.trip, r.from = nil, nil, nil, nil
        end
        r.t = "route"
        rows[#rows + 1] = r
    end
    for _, c in ipairs(Places.collections) do
        local r = Places.cleanCollection(c)
        if not full then
            if written(r.query) then left.searches = left.searches + 1 end
            r.query = nil
            -- Observations and hidden places are not given away by a collection either: only the kinds of member that are
            -- names and positions anyone could look up go (an allow list, so a kind from another file or a later version does
            -- not slip through), and the count is of what goes.
            local members = {}
            for _, m in ipairs(r.members) do
                -- A saved place goes only as the shown place it is: its id, name and position (the load brings a member left
                -- behind by a lost collections write up to its place), written with the place's own key; a member with the id of
                -- a place here and another name or position may be another world's place, and is held back.
                local place = m.kind == "saved" and kept[m.id] or nil
                if place and sameAs(m, place.name, place.x, place.y) then
                    members[#members + 1] = { key = "saved:" .. tostring(place.id), kind = "saved", id = place.id, title = place.name, x = place.x, y = place.y }
                elseif PLAIN_KINDS[m.kind] and m.kind ~= "saved" then
                    -- Its own fields, never a former name (a saved place's alone may have one, and it stays out of a plain export).
                    members[#members + 1] = { key = m.key, kind = m.kind, title = m.title, x = m.x, y = m.y, id = m.id }
                elseif m.kind == "saved" then
                    left.savedMembers = left.savedMembers + 1
                    -- The places they name that are not saved here (no longer, or another world's), each once; a hidden place
                    -- is counted among the hidden places. A place is told by its id, name and position (with no id, by its name and
                    -- position).
                    local h = m.id ~= nil and hidden[m.id] or nil
                    local identity = tostring(m.id) .. "|" .. tostring(m.title) .. "|" .. tostring(m.x) .. "|" .. tostring(m.y)
                    if not (h and sameAs(m, h.name, h.x, h.y)) and not unsaved[identity] then
                        unsaved[identity], left.unsavedPlaces = true, left.unsavedPlaces + 1
                    end
                elseif m.kind == "container" or m.kind == "vehicle" then
                    local key = observedKey(m)
                    if not key or not remembered[key] then
                        if key then remembered[key] = true end
                        left.rememberedMembers = left.rememberedMembers + 1
                    end
                else
                    left.unknownKinds = left.unknownKinds + 1
                end
            end
            r.members, r.total = members, #members
        end
        r.t = "collection"
        rows[#rows + 1] = r
    end
    if full then
        for folder in pairs(Places.hiddenFolders) do rows[#rows + 1] = { t = "folder", folder = folder, hidden = true } end
    else
        for folder in pairs(Places.hiddenFolders) do folders[folder] = true end
        left.folders = Tables.count(folders)
    end
    return rows, left
end

function Places.exportRows(full)
    return (Places.exportRowsCounted(full))
end

-- Only a plain or legacy share treats an unknown floor as ground and looks one tile away.
local function placeFloor(p, preserveTiles)
    if preserveTiles then return p.z end
    return p.z or 0
end

-- A collection can hold thousands of namesakes: don't scan them all for every member.
local function rememberPlace(byName, p, preserveTiles)
    local tiles = byName[p.name] or {}
    byName[p.name] = tiles
    local key = squareKey(p.x, p.y, placeFloor(p, preserveTiles))
    if tiles[key] == nil then tiles[key] = p else tiles[key] = false end
end

-- Prefer one exact tile to any nearby namesakes. False means a tie, not a missing place:
-- don't add a duplicate, but don't attach a collection to whichever place was saved first.
local function matchPlace(byName, p, preserveTiles)
    local tiles = byName[p.name]
    if not tiles then return nil end
    local z = placeFloor(p, preserveTiles)
    local exact = tiles[squareKey(p.x, p.y, z)]
    if exact ~= nil or preserveTiles then return exact end
    local near
    for x = p.x - 1, p.x + 1 do
        for y = p.y - 1, p.y + 1 do
            if x ~= p.x or y ~= p.y then
                local q = tiles[squareKey(x, y, z)]
                if q ~= nil then
                    if near or q == false then return false end
                    near = q
                end
            end
        end
    end
    return near
end

-- What importing rows would do, without doing it: { places, routes, collections, folders }
-- to add, how many are already here, and how many make no sense. Rows are looked at with
-- what is here and with each other, so nothing comes in twice.
function Places.importPlanJob(rows, unreadable)
    local plan = { places = {}, routes = {}, collections = {}, folders = {}, already = 0, bad = unreadable or 0 }
    local out = { plan = plan }
    if type(rows[1]) ~= "table" or rows[1].t ~= "secondnature.map" then plan.notOurs = true return function() return true end, out end
    if rows[1].format == 2 and rows[1].preserveTiles == true then plan.preserveTiles = true
    elseif rows[1].format ~= 1 then plan.newer = true return function() return true end, out end
    local byName, byOld, routes, collections = nil, {}, {}, {}
    local i = 2
    return function()
        if not byName then
            byName = {}
            for _, q in ipairs(Places.list) do rememberPlace(byName, q, plan.preserveTiles) end
            for _, r in ipairs(Places.routes) do routes[r.name] = true end
            for _, c in ipairs(Places.collections) do collections[c.name] = true end
            return false
        end
        -- A hundred rows a step, fewer once the step has had its time.
        local over = Work.slice(8)
        local last = math.min(#rows, i + Places.IMPORT_STEP - 1)
        while i <= last do
            local row = rows[i]
            i = i + 1
            local t = row.t
            row.t = nil
            if t == "place" then
                local old = row.id
                local p = aPlace(row)
                if not p then plan.bad = plan.bad + 1
                else
                    local here = matchPlace(byName, p, plan.preserveTiles)
                    -- A preview owns the ids in its file, never the live places. Several ids can point to one local
                    -- match, but a single id on different places is ambiguous (a collection member has no floor).
                    if old then
                        local prior = byOld[old]
                        if here == false then byOld[old] = false
                        elseif prior == nil then byOld[old] = { source = p, place = here or p }
                        elseif prior and prior.place ~= (here or p) then byOld[old] = false end
                    end
                    if here ~= nil then
                        plan.already = plan.already + 1
                    else
                        plan.places[#plan.places + 1] = p
                        rememberPlace(byName, p, plan.preserveTiles)
                    end
                end
            elseif t == "route" then
                local r = type(row.name) == "string" and row.name ~= "" and type(row.stops) == "table" and #row.stops <= 101 and Places.aRoute(row)
                if not r then plan.bad = plan.bad + 1
                elseif routes[r.name] then plan.already = plan.already + 1
                else
                    routes[r.name] = true
                    r.name = string.sub(r.name, 1, LONGEST)
                    for _, stop in ipairs(r.stops) do stop.name = string.sub(stop.name, 1, LONGEST) end
                    plan.routes[#plan.routes + 1] = Places.cleanRoute(r)
                end
            elseif t == "collection" then
                local ok = type(row.name) == "string" and row.name ~= "" and type(row.members) == "table" and #row.members <= 2000
                for _, m in ipairs(ok and row.members or {}) do
                    if not validMember(m) or (m.title ~= nil and type(m.title) ~= "string") then ok = false
                    end
                end
                if not ok then plan.bad = plan.bad + 1
                elseif collections[row.name] then plan.already = plan.already + 1
                else
                    collections[row.name] = true
                    row.name = string.sub(row.name, 1, LONGEST)
                    row.query = type(row.query) == "string" and string.sub(row.query, 1, LONGEST) or nil
                    plan.collections[#plan.collections + 1] = Places.cleanCollection(row)
                end
            elseif t == "folder" and type(row.folder) == "string" then
                plan.folders[#plan.folders + 1] = string.sub(row.folder, 1, LONGEST)
            else plan.bad = plan.bad + 1 end
            if over() then break end
        end
        if i <= #rows then return false end
        -- Everything cannot offer a partial restore. Count both lines the reader dropped and rows we rejected here.
        if plan.preserveTiles and plan.bad > 0 then plan.invalid = true end
        plan.byOld = byOld
        return true
    end, out
end

function Places.importPlan(rows, unreadable)
    local step, out = Places.importPlanJob(rows, unreadable)
    Work.finish(step)
    return out.plan
end

-- Adds a plan: everything or nothing, in steps; the plan is put in place once, when the four files are written. Saved places
-- get new ids here, and collections that pointed at them by their old ids are pointed at the new ones. `out.ok` says whether
-- it was done. (The files are written a whole file at a time, each through the store's own steps.)
function Places.importApplyJob(plan)
    local out = { ok = false }
    if plan.invalid then return function() return true end, out end
    local list, routes, collections, nextId = {}, {}, {}, Places.nextId
    local byName, checked = {}, {}
    local phase, i, collection = "list", 1, 1
    local files, f, writing, wout = nil, 1, nil, nil
    -- The rows of a list taken up a step at a time.
    local function each(source, fn, over)
        local last = math.min(#source, i + Places.IMPORT_STEP - 1)
        while i <= last do
            fn(source[i], i)
            i = i + 1
            if over() then break end
        end
        return i > #source
    end
    local function go(name) phase, i = name, 1 end
    local function member(m)
        -- A full export can also carry another world's snapshot with the same id. Match the file's name and
        -- position before redirecting to the place here (which may be a tile away).
        local match = m.kind == "saved" and plan.byOld[m.id]
        local source = match and match.source
        local p = source and sameAs(m, source.name, source.x, source.y) and match.place
        -- The list can change while the question is open. Only the same unique place can still win;
        -- a replacement or a new tie leaves the file's snapshot detached. Check once per file match.
        if p and checked[match] == nil then checked[match] = matchPlace(byName, source, plan.preserveTiles) == p end
        if p and checked[match] then m.id, m.key, m.title, m.x, m.y = p.id, "saved:" .. tostring(p.id), p.name, p.x, p.y
        -- A saved place the file did not bring is another world's: its id names no place here, and is not kept as if it did;
        -- nor its key, which a pick of the place here with that id has (Picked.entry: kind and id). Its id, name and position
        -- stay in the key (a member has no floor), so two of that world's places are two keys.
        elseif m.kind == "saved" then
            m.key = elsewhereKey(m)
            m.id = nil
        end
    end
    local function failed()
        -- Some files may be written: put back what was there.
        Places.save()
        write("collections", Places.collections)
        log:error("places.import", { what = "import not saved" })
        return true
    end
    return function()
        local over = Work.slice(8)
        if phase == "list" then
            if each(Places.list, function(p, n)
                list[n] = p
                rememberPlace(byName, p, plan.preserveTiles)
            end, over) then go("routes") end
        elseif phase == "routes" then
            for n, r in ipairs(Places.routes) do routes[n] = r end
            for n, c in ipairs(Places.collections) do collections[n] = c end
            go("places")
        elseif phase == "places" then
            if each(plan.places, function(p)
                p.id = nextId
                nextId = nextId + 1
                list[#list + 1] = p
                rememberPlace(byName, p, plan.preserveTiles)
            end, over) then go("collections") end
        elseif phase == "collections" then
            -- A collection can hold 2,000 members. Keep its index while each advances through the members.
            local c = plan.collections[collection]
            if not c then go("saved") return false end
            if each(c.members, member, over) then
                collections[#collections + 1] = c
                collection, i = collection + 1, 1
            end
        elseif phase == "saved" then
            -- A route from a file is its own saving: it takes none of the other person's ids for a saving or a trip.
            if each(plan.routes, function(r)
                r.rid, r.trip, r.from = Random.uid(), nil, nil
                routes[#routes + 1] = r
            end, over) then go("sort") end
        elseif phase == "sort" then
            Sort.sortBy(routes, function(r) return string.lower(r.name) end)
            Sort.sortBy(collections, function(r) return string.lower(r.name) end)
            files = { { "ids", { { next = nextId } } }, { "places", list }, { "routes", routes }, { "collections", collections } }
            go("write")
        elseif phase == "write" then
            local file = files[f]
            if not file then
                Places.list, Places.routes, Places.collections, Places.nextId = list, routes, collections, nextId
                for _, folder in ipairs(plan.folders) do Places.setFolderShown(folder, false) end
                log:event("places.imported", { places = #plan.places, routes = #plan.routes, collections = #plan.collections, already = plan.already, bad = plan.bad })
                out.ok = true
                return true
            end
            if not writing then
                if Places.loading then
                    log:warn("places", { what = "not saved", file = file[1], why = "still loading" })
                    return failed()
                end
                writing, wout = Files.saveJob(file[1], file[2])
                return false
            end
            if not writing() then return false end
            if not wout.ok then return failed() end
            writing, f = nil, f + 1
        end
        return false
    end, out
end

function Places.importApply(plan)
    local step, out = Places.importApplyJob(plan)
    Work.finish(step)
    return out.ok
end

-- Kept by name, newest replacing an older one of the same name. Nothing changes unless it
-- is safely written: returns the row, or nil.
local function keep(list, file, row, what)
    local copy = {}
    for i, r in ipairs(list) do copy[i] = r end
    local replaced = false
    for i, r in ipairs(copy) do
        if r.name == row.name then copy[i], replaced = row, true break end
    end
    if not replaced then
        copy[#copy + 1] = row
        Sort.sortBy(copy, function(r) return string.lower(r.name) end)
    end
    -- Members that followed a rename or move go only after the places file that records it (Places.save).
    if file == "collections" and Places.membersChanged and not write("places", Places.list) then return nil end
    if not write(file, copy) then return nil end
    if file == "collections" then collectionsWritten() end
    for i = #list, 1, -1 do list[i] = nil end
    for i, r in ipairs(copy) do list[i] = r end
    log:event(what .. (replaced and ".replaced" or ".saved"), { name = row.name })
    return row
end

local function drop(list, file, name, what)
    for i, r in ipairs(list) do
        if r.name == name then
            local copy = {}
            for k, other in ipairs(list) do if k ~= i then copy[#copy + 1] = other end end
            if file == "collections" and Places.membersChanged and not write("places", Places.list) then return false end
            if not write(file, copy) then return false end
            if file == "collections" then collectionsWritten() end
            table.remove(list, i)
            log:event(what .. ".deleted", { name = name })
            return true
        end
    end
    return false
end

function Places.find(list, name)
    for _, r in ipairs(list) do if r.name == name then return r end end
    return nil
end

-- members: picked entries (see Picked.lua); query: the search they came from, if any.
function Places.saveCollection(name, members, query, total)
    return keep(Places.collections, "collections", { name = name, members = upToDate(members), query = query, total = total }, "collection")
end
function Places.removeCollection(name) return drop(Places.collections, "collections", name, "collection") end

-- `made` is what it was made with ({ mods, game, language }): the same words can mean
-- other things with other mods, another version or another language.
function Places.saveSearch(name, query, made)
    return keep(Places.searches, "searches", { name = name, query = query, made = made }, "search")
end
function Places.removeSearch(name) return drop(Places.searches, "searches", name, "search") end

-- Returns whether everything was written, and the names of the files that were not. A write that did not happen leaves
-- `Places.dirty` set: what waits is written again by the next save round (Game.savePlaces), and told to the player by whoever asked.
function Places.save()
    -- A folder that no longer has places is not kept hidden for a new one of that name.
    local used = {}
    for _, p in ipairs(Places.list) do if p.folder then used[p.folder] = true end end
    local pruned = false
    for folder in pairs(Places.hiddenFolders) do if not used[folder] then Places.hiddenFolders[folder] = nil pruned = true end end
    if pruned then Places.setFolderShown("", true) end
    local failed = {}
    if not write("ids", { { next = Places.nextId } }) then failed[#failed + 1] = "ids" end
    local placesOk = write("places", Places.list)
    if not placesOk then failed[#failed + 1] = "places" end
    -- Members changed by a rename or move wait until the collections are written: a failed write is tried again by the save of
    -- the next edit of a place or route, and meanwhile the next load brings them up to their places (Places.loadJob). Never
    -- over places that could not be written: the places file holds what the collections may still say (`was`), so it goes first.
    if Places.membersChanged then
        if placesOk and write("collections", Places.collections) then collectionsWritten() else failed[#failed + 1] = "collections" end
    end
    if not write("routes", Places.routes) then failed[#failed + 1] = "routes" end
    Places.dirty = #failed > 0
    return #failed == 0, failed
end

function Places.add(name, x, y, z, icon)
    local place = { id = Places.nextId, name = name, x = math.floor(x), y = math.floor(y), z = z, icon = icon or "map_star", color = "yellow" }
    Places.nextId = Places.nextId + 1
    Places.list[#Places.list + 1] = place
    local saved, failed = Places.save()
    log:event("place.saved", { place = place, saved = saved })
    -- The place is kept in memory either way; `saved` says whether it is on disk (it is written again by the next save round if not).
    return place, saved, failed
end

function Places.remove(place)
    local i = Tables.indexOf(Places.list, place)
    if not i then return false end
    table.remove(Places.list, i)
    local saved, failed = Places.save()
    log:event("place.removed", { place = place, saved = saved })
    return true, saved, failed
end

-- Text is cut to what is read back, so what is saved is what comes back. `later` leaves
-- the writing to the caller, for many changes at once.
local LIMITS = { name = LONGEST, note = NOTE, folder = LONGEST }
function Places.change(place, field, value, later)
    if type(value) == "string" and LIMITS[field] then
        value = string.sub(value, 1, LIMITS[field])
        if value == "" and field ~= "name" then value = nil end
    end
    log:event("place.changed", { id = place.id, field = field, from = place[field], to = value })
    -- The collections that hold it say its name and position: they follow, each member that is this place as it is (its id, name
    -- and position). Until they are written, the place keeps what they said (`was`, in the places file, which is written first),
    -- so a crash between the two files is mended when the world loads.
    if field == "name" or field == "x" or field == "y" then
        if not place.was then place.was = { title = place.name, x = place.x, y = place.y } end
        for _, c in ipairs(Places.collections) do
            for _, m in ipairs(c.members or {}) do
                if type(m) == "table" and m.kind == "saved" and m.id == place.id and sameAs(m, place.name, place.x, place.y) then
                    m[field == "name" and "title" or field] = value
                    Places.membersChanged = true
                end
            end
        end
        -- And what is picked now, which a collection is saved from.
        require("SecondNature/Map/Picked").followPlace(place.id, place.name, place.x, place.y, field, value)
    end
    place[field] = value
    -- A place moved is found again where it is now (the map keeps the places by square of the world).
    if field == "x" or field == "y" then Places.moved = (Places.moved or 0) + 1 end
    -- Whether it was saved, and the files that were not (Places.save).
    if not later then return Places.save() end
    -- Left to the caller's one write: pending until it is made.
    Places.dirty = true
    return true, {}
end

function Places.color(place)
    for _, c in ipairs(Places.colors) do if c.id == place.color then return c end end
    return Places.colors[1]
end

function Places.findRoute(name)
    for _, r in ipairs(Places.routes) do if r.name == name then return r end end
    return nil
end

-- A saved route is a plan to follow again, not a trip: what was reached, skipped or
-- driven past is left out of it, and so is whether it was being followed.
local function template(plan)
    local t = copy(plan)
    t.active = nil
    for _, s in ipairs(t.stops or {}) do s.done, s.skipped, s.withoutRoad, s.byHand = nil, nil, nil, nil end
    for _, v in ipairs(t.vias or {}) do v.passed = nil end
    return t
end
Places.template = template

-- Each saving of a route under a name is that route; one deleted and saved again under
-- the same name is another (`rid`), so a trip on the old one is not taken up by it.
local newRid = Random.uid

function Places.saveRoute(name, plan)
    plan = template(plan)
    for i, r in ipairs(Places.routes) do
        if r.name == name then
            plan.rid = r.rid or newRid()
            Places.routes[i] = plan
            plan.name = name
            local saved, failed = Places.save()
            log:event("route.replaced", { name = name, stops = #plan.stops, saved = saved })
            return saved, failed
        end
    end
    plan.name = name
    plan.rid = newRid()
    Places.routes[#Places.routes + 1] = plan
    Sort.sortBy(Places.routes, function(r) return string.lower(r.name) end)
    local saved, failed = Places.save()
    log:event("route.saved", { name = name, stops = #plan.stops, saved = saved })
    return saved, failed
end

-- Another name for a saved route; refused when that name is taken.
function Places.renameRoute(name, newName)
    if Places.findRoute(newName) then return false, "taken" end
    local r = Places.findRoute(name)
    if not r then return false, "gone" end
    r.name = newName
    -- The trip being followed on it keeps up with the new name.
    local live = require("SecondNature/Map/Route").plan
    if live and live.name == name and live.from == r.rid then
        live.name = newName
        require("SecondNature/Map/Route").dirty = true
    end
    if Places.progress[name] then
        Places.progress[newName], Places.progress[name] = Places.progress[name], nil
        write("trips", Places.progressRows())
    end
    Sort.sortBy(Places.routes, function(x) return string.lower(x.name) end)
    log:event("route.renamed", { from = name, to = newName })
    return Places.save()
end

-- A copy under the first free name "name (2)", "name (3)" ...
function Places.duplicateRoute(name)
    local r = Places.findRoute(name)
    if not r then return nil end
    local n, newName = 2, nil
    repeat
        newName = name .. " (" .. n .. ")"
        n = n + 1
    until not Places.findRoute(newName)
    local c = copy(r)
    c.name = newName
    c.rid = newRid() -- a copy is another route: no trip on the original is its
    Places.routes[#Places.routes + 1] = c
    Sort.sortBy(Places.routes, function(x) return string.lower(x.name) end)
    log:event("route.duplicated", { from = name, to = newName })
    if not Places.save() then return nil end
    return newName
end

function Places.tagRoute(name, tags)
    local r = Places.findRoute(name)
    if not r then return false end
    r.tags = #tags > 0 and tags or nil
    return Places.save()
end

-- How far a trip on a saved route got, kept when another route is loaded so it can be
-- taken up again: the ids of the stops reached and skipped.
Places.progress = {}
function Places.keepProgress(plan)
    local route = plan and plan.name and Places.findRoute(plan.name)
    if not route then return end
    -- Only a trip on this saving of the route, not on one deleted before it.
    if route.rid and plan.from ~= route.rid then return end
    local done, skipped = {}, {}
    for _, s in ipairs(plan.stops) do
        if s.done and s.skipped then skipped[#skipped + 1] = s.id elseif s.done then done[#done + 1] = s.id end
    end
    -- Roads already driven on that trip, so resuming does not ask for them again.
    local passed = {}
    for _, v in ipairs(plan.vias or {}) do if v.passed then passed[#passed + 1] = { stop = v.stop, x = v.key.x, y = v.key.y } end end
    if #done + #skipped + #passed == 0 then Places.progress[plan.name] = nil
    else Places.progress[plan.name] = { done = done, skipped = skipped, passed = passed } end
    write("trips", Places.progressRows())
end

function Places.progressRows()
    local rows = {}
    for name, p in pairs(Places.progress) do rows[#rows + 1] = { name = name, done = p.done, skipped = p.skipped, passed = p.passed } end
    return rows
end

-- A trip on a saved route, left for another, is kept to be taken up again.
require("SecondNature/Map/Route").onLeave = function(plan) Places.keepProgress(plan) end

function Places.removeRoute(name)
    for i, r in ipairs(Places.routes) do
        if r.name == name then
            table.remove(Places.routes, i)
            -- A trip on a route that is gone is not taken up by a new route of that name.
            if Places.progress[name] then
                Places.progress[name] = nil
                write("trips", Places.progressRows())
            end
            local saved, failed = Places.save()
            log:event("route.deleted", { name = name, saved = saved })
            return true, saved, failed
        end
    end
    return false
end

return Places
