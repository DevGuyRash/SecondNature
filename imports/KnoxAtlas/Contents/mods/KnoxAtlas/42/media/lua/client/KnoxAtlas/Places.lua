-- Places the player saved, saved routes, collections of picked results, and saved searches.
local Store = require "KnoxAtlas/Store"
local Log = require "KnoxAtlas/Log"
local Util = require "KnoxAtlas/Util"
local Places = { list = {}, routes = {}, collections = {}, searches = {}, nextId = 1, dirty = false, hiddenFolders = {} }

-- Nothing is written while the files are still being read: a half-loaded list written
-- back would lose what had not been read yet.
local function write(name, rows)
    if Places.loading then
        Log.warn("places", { what = "not saved", file = name, why = "still loading" })
        return false
    end
    return Store.save(name, rows)
end


-- How long a name, note or tag may be, and how many tags a place has.
local LONGEST, TAGS = 200, 12
local NOTE = LONGEST * 5

-- A number that is a real place on the map.
local function coordinate(v) return Util.num(v, 0, 100000) end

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
    p.icon = Util.indexOf(Places.icons, row.icon) and row.icon or "map_star"
    p.color = "yellow"
    for _, c in ipairs(Places.colors) do if c.id == row.color then p.color = row.color end end
    return p
end
Places.aPlace = aPlace

-- "a, B ,a" -> { "a", "b" }: lower case, trimmed, each once.
function Places.tagsFrom(text)
    local out, seen = {}, {}
    for piece in string.gmatch(text or "", "[^,]+") do
        local tag = string.lower(Util.trim(piece))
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
    Util.sort(out, function(a, b) return string.lower(a) < string.lower(b) end)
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
        if stop.dwell ~= nil and not Util.whole(stop.dwell, 1, 1440) then return nil end
        if stop.withoutRoad ~= nil and type(stop.withoutRoad) ~= "boolean" then return nil end
    end
    -- Before floors could be not known, every stop without one was given the ground floor
    -- (0): in such a plan, 0 is read as not known, so arrival is not held to it.
    if row.floorsKnown ~= true then
        for _, stop in ipairs(row.stops) do if stop.z == 0 then stop.z = nil end end
        row.floorsKnown = true
    end
    -- Unique ids, and rules that point at a stop that is there and could be kept.
    if not require("KnoxAtlas/Order").valid(row.stops) then return nil end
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
        local turns, active = require("KnoxAtlas/Roads").checkTurns(row.turns)
        if turns then row.turns = active and turns or nil
        else row.turns = Places.unreadableTurns(row.turns) end
    end
    local next = 1
    for _, stop in ipairs(row.stops) do if stop.id >= next then next = stop.id + 1 end end
    if type(row.nextId) ~= "number" or row.nextId < next then row.nextId = next end
    row.vias, row.avoid, row.prefer = row.vias or {}, row.avoid or {}, row.prefer or {}
    return row
end

-- The files saved places are kept in, each with what makes a row usable and what to do
-- with the rows once read.
local function files()
    return {
        { "places", aPlace, function(rows)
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
            for _, m in ipairs(row.members) do if type(m) ~= "table" or type(m.key) ~= "string" or type(m.kind) ~= "string" then return nil end end
            return row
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

-- Everything saved, as a job: one file after another, a line a step.
function Places.loadJob()
    local list, f, step, out = files(), 1, nil, nil
    Places.list, Places.routes, Places.collections, Places.searches, Places.progress, Places.hiddenFolders, Places.nextId = {}, {}, {}, {}, {}, {}, 1
    Places.loading = true
    return function()
        local file = list[f]
        if not file then
            Places.loading = false
            return true
        end
        if not step then step, out = Store.loadJob(file[1], file[2]) end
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

local copy = Util.copy

-- The fields of a route and of a collection, as the mod uses them today: a plan (Route.lua) with its
-- stops, road choices and areas, and a picked result (Picked.lua). A route or collection read from a
-- file that is not the player's own is rebuilt from these alone, and an export is written from these
-- alone, so a field this version does not know is neither kept nor handed on. Left out on purpose,
-- because they describe the live trip or are worked out again: a plan's `active` and `draftWhy`, a
-- road choice's `lost`, and what Places.template takes out of a saved route (a stop's done, skipped, byHand and
-- withoutRoad, a road choice's passed). Values of the wrong type are left out, never turned into something
-- else. Names and notes to read are cut to LONGEST (`str`); what is looked up by (a street's name, a
-- building's id, the keys of a picked result) is kept whole (`whole`), as a cut one would find nothing.
-- Nothing from a file is longer than Store's LONGEST_LINE, 20000 bytes a line (a longer line is not read), so
-- a string kept whole is at most that; no name the engine gives comes near it.
local function str(v) return type(v) == "string" and string.sub(v, 1, LONGEST) or nil end
local function whole(v) return type(v) == "string" and v or nil end
local function num(v) return Util.num(v) and v or nil end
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
        return Util.copy(v)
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
        local readable = require("KnoxAtlas/Roads").checkTurns(r.turns)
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
                id = (type(m.id) == "number" and num(m.id)) or whole(m.id) }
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

-- How many remembered containers and vehicles only a full export carries, for the export's question, each counted once
-- however many collections hold it (the Opus review: the phrase names containers and vehicles, so only they are counted;
-- members of kinds a plain export does not know are left out of a plain export too, and counted in its log).
function Places.observedMembers()
    local seen, n = {}, 0
    for _, c in ipairs(Places.collections) do
        for _, m in ipairs(c.members or {}) do
            if type(m) == "table" and (m.kind == "container" or m.kind == "vehicle") then
                local key = tostring(m.key or (m.kind .. ":" .. tostring(m.id)))
                if not seen[key] then seen[key], n = true, n + 1 end
            end
        end
    end
    return n
end

-- How many collection members of kinds a plain export does not know (a later version's, another file's), for the log.
function Places.unknownMembers()
    local n = 0
    for _, c in ipairs(Places.collections) do
        for _, m in ipairs(c.members or {}) do
            if type(m) == "table" and not PLAIN_KINDS[m.kind] and m.kind ~= "container" and m.kind ~= "vehicle" then n = n + 1 end
        end
    end
    return n
end

function Places.exportRows(full)
    local rows = { { t = "knoxatlas", format = 1 } }
    local kept = {}
    for _, p in ipairs(Places.list) do
        if full or Places.shown(p) then
            local r = copy(p)
            if not full then r.note, r.tags, r.folder, r.hidden = nil, nil, nil, nil end
            r.t = "place"
            rows[#rows + 1] = r
            kept[p.id] = true
        end
    end
    for _, r0 in ipairs(Places.routes) do
        local r = Places.cleanRoute(r0)
        if not full then r.tags, r.rid, r.trip, r.from = nil, nil, nil, nil end
        r.t = "route"
        rows[#rows + 1] = r
    end
    for _, c in ipairs(Places.collections) do
        local r = Places.cleanCollection(c)
        if not full then
            r.query = nil
            -- Observations and hidden places are not given away by a collection either: only the kinds of member that are
            -- names and positions anyone could look up go (an allow list, so a kind from another file or a later version does
            -- not slip through), and the count is of what goes.
            local members = {}
            for _, m in ipairs(r.members) do
                if PLAIN_KINDS[m.kind] and (m.kind ~= "saved" or kept[m.id]) then members[#members + 1] = m end
            end
            r.members, r.total = members, #members
        end
        r.t = "collection"
        rows[#rows + 1] = r
    end
    if full then for folder in pairs(Places.hiddenFolders) do rows[#rows + 1] = { t = "folder", folder = folder, hidden = true } end end
    return rows
end

local function samePlace(a, b) return a.name == b.name and math.abs(a.x - b.x) <= 1 and math.abs(a.y - b.y) <= 1 and (a.z or 0) == (b.z or 0) end

-- What importing rows would do, without doing it: { places, routes, collections, folders }
-- to add, how many are already here, and how many make no sense. Rows are looked at with
-- what is here and with each other, so nothing comes in twice.
function Places.importPlan(rows, unreadable)
    local plan = { places = {}, routes = {}, collections = {}, folders = {}, already = 0, bad = unreadable or 0 }
    if type(rows[1]) ~= "table" or rows[1].t ~= "knoxatlas" then plan.notOurs = true return plan end
    if rows[1].format ~= 1 then plan.newer = true return plan end
    local byName = {}
    for _, q in ipairs(Places.list) do byName[q.name] = byName[q.name] or {} table.insert(byName[q.name], q) end
    local routes, collections = {}, {}
    for _, r in ipairs(Places.routes) do routes[r.name] = true end
    for _, c in ipairs(Places.collections) do collections[c.name] = true end
    for i = 2, #rows do
        local row = rows[i]
        local t = row.t
        row.t = nil
        if t == "place" then
            local old = row.id
            local p = aPlace(row)
            if not p then plan.bad = plan.bad + 1
            else
                local here = nil
                for _, q in ipairs(byName[p.name] or {}) do if samePlace(p, q) then here = q break end end
                if here then
                    plan.already = plan.already + 1
                    p = here
                else
                    plan.places[#plan.places + 1] = p
                    byName[p.name] = byName[p.name] or {}
                    table.insert(byName[p.name], p)
                end
                p.from = old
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
                if type(m) ~= "table" or type(m.key) ~= "string" or type(m.kind) ~= "string" or (m.title ~= nil and type(m.title) ~= "string") then ok = false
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
    end
    plan.byOld = {}
    for _, list in pairs(byName) do for _, p in ipairs(list) do if p.from then plan.byOld[p.from] = p end end end
    return plan
end

-- Adds a plan: everything or nothing. Saved places get new ids here, and collections that
-- pointed at them by their old ids are pointed at the new ones.
function Places.importApply(plan)
    local list, routes, collections, nextId = {}, {}, {}, Places.nextId
    for i, p in ipairs(Places.list) do list[i] = p end
    for i, r in ipairs(Places.routes) do routes[i] = r end
    for i, c in ipairs(Places.collections) do collections[i] = c end
    for _, p in ipairs(plan.places) do
        p.id = nextId
        nextId = nextId + 1
        list[#list + 1] = p
    end
    for _, c in ipairs(plan.collections) do
        for _, m in ipairs(c.members) do
            local p = m.kind == "saved" and plan.byOld[m.id]
            if p then m.id, m.key, m.title, m.x, m.y = p.id, "saved:" .. tostring(p.id), p.name, p.x, p.y end
        end
        collections[#collections + 1] = c
    end
    -- A route from a file is its own saving: it takes none of the other person's ids for a saving or a trip.
    for _, r in ipairs(plan.routes) do
        r.rid, r.trip, r.from = Util.uid(), nil, nil
        routes[#routes + 1] = r
    end
    for _, p in ipairs(list) do p.from = nil end
    Util.sortBy(routes, function(r) return string.lower(r.name) end)
    Util.sortBy(collections, function(r) return string.lower(r.name) end)
    local ok = write("ids", { { next = nextId } }) and write("places", list) and write("routes", routes) and write("collections", collections)
    if not ok then
        -- Some files may be written: put back what was there.
        Places.save()
        write("collections", Places.collections)
        Log.error("store", { what = "import not saved" })
        return false
    end
    Places.list, Places.routes, Places.collections, Places.nextId = list, routes, collections, nextId
    for _, folder in ipairs(plan.folders) do Places.setFolderShown(folder, false) end
    Log.step("imported", { places = #plan.places, routes = #plan.routes, collections = #plan.collections, already = plan.already, bad = plan.bad })
    return true
end

-- Kept by name, newest replacing an older one of the same name.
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
        Util.sortBy(copy, function(r) return string.lower(r.name) end)
    end
    if not write(file, copy) then return nil end
    for i = #list, 1, -1 do list[i] = nil end
    for i, r in ipairs(copy) do list[i] = r end
    Log.step(what .. (replaced and " replaced" or " saved"), { name = row.name })
    return row
end

local function drop(list, file, name, what)
    for i, r in ipairs(list) do
        if r.name == name then
            local copy = {}
            for k, other in ipairs(list) do if k ~= i then copy[#copy + 1] = other end end
            if not write(file, copy) then return false end
            table.remove(list, i)
            Log.step(what .. " deleted", { name = name })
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
    return keep(Places.collections, "collections", { name = name, members = members, query = query, total = total }, "collection")
end
function Places.removeCollection(name) return drop(Places.collections, "collections", name, "collection") end

-- `made` is what it was made with ({ mods, game, language }): the same words can mean
-- other things with other mods, another version or another language.
function Places.saveSearch(name, query, made)
    return keep(Places.searches, "searches", { name = name, query = query, made = made }, "search")
end
function Places.removeSearch(name) return drop(Places.searches, "searches", name, "search") end

function Places.save()
    Places.dirty = false
    -- A folder that no longer has places is not kept hidden for a new one of that name.
    local used = {}
    for _, p in ipairs(Places.list) do if p.folder then used[p.folder] = true end end
    local pruned = false
    for folder in pairs(Places.hiddenFolders) do if not used[folder] then Places.hiddenFolders[folder] = nil pruned = true end end
    if pruned then Places.setFolderShown("", true) end
    write("ids", { { next = Places.nextId } })
    local ok = write("places", Places.list)
    return write("routes", Places.routes) and ok
end

function Places.add(name, x, y, z, icon)
    local place = { id = Places.nextId, name = name, x = math.floor(x), y = math.floor(y), z = z, icon = icon or "map_star", color = "yellow" }
    Places.nextId = Places.nextId + 1
    Places.list[#Places.list + 1] = place
    Places.save()
    Log.step("place saved", { place = place })
    return place
end

function Places.remove(place)
    local i = Util.indexOf(Places.list, place)
    if not i then return false end
    table.remove(Places.list, i)
    Places.save()
    Log.step("place removed", { place = place })
    return true
end

-- Text is cut to what is read back, so what is saved is what comes back. `later` leaves
-- the writing to the caller, for many changes at once.
local LIMITS = { name = LONGEST, note = NOTE, folder = LONGEST }
function Places.change(place, field, value, later)
    if type(value) == "string" and LIMITS[field] then
        value = string.sub(value, 1, LIMITS[field])
        if value == "" and field ~= "name" then value = nil end
    end
    Log.step("place changed", { id = place.id, field = field, from = place[field], to = value })
    place[field] = value
    -- A place moved is found again where it is now (the map keeps the places by square of the world).
    if field == "x" or field == "y" then Places.moved = (Places.moved or 0) + 1 end
    if not later then return Places.save() end
    return true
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
local newRid = Util.uid

function Places.saveRoute(name, plan)
    plan = template(plan)
    for i, r in ipairs(Places.routes) do
        if r.name == name then
            plan.rid = r.rid or newRid()
            Places.routes[i] = plan
            plan.name = name
            Places.save()
            Log.step("route replaced", { name = name, stops = #plan.stops })
            return
        end
    end
    plan.name = name
    plan.rid = newRid()
    Places.routes[#Places.routes + 1] = plan
    Util.sortBy(Places.routes, function(r) return string.lower(r.name) end)
    Places.save()
    Log.step("route saved", { name = name, stops = #plan.stops })
end

-- Another name for a saved route; refused when that name is taken.
function Places.renameRoute(name, newName)
    if Places.findRoute(newName) then return false, "taken" end
    local r = Places.findRoute(name)
    if not r then return false, "gone" end
    r.name = newName
    -- The trip being followed on it keeps up with the new name.
    local live = require("KnoxAtlas/Route").plan
    if live and live.name == name and live.from == r.rid then
        live.name = newName
        require("KnoxAtlas/Route").dirty = true
    end
    if Places.progress[name] then
        Places.progress[newName], Places.progress[name] = Places.progress[name], nil
        write("trips", Places.progressRows())
    end
    Util.sortBy(Places.routes, function(x) return string.lower(x.name) end)
    Log.step("route renamed", { from = name, to = newName })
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
    Util.sortBy(Places.routes, function(x) return string.lower(x.name) end)
    Log.step("route duplicated", { from = name, to = newName })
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
require("KnoxAtlas/Route").onLeave = function(plan) Places.keepProgress(plan) end

function Places.removeRoute(name)
    for i, r in ipairs(Places.routes) do
        if r.name == name then
            table.remove(Places.routes, i)
            -- A trip on a route that is gone is not taken up by a new route of that name.
            if Places.progress[name] then
                Places.progress[name] = nil
                write("trips", Places.progressRows())
            end
            Places.save()
            Log.step("route deleted", { name = name })
            return
        end
    end
end

return Places
