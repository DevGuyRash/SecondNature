-- Places others have listed, from snapshot packs: separate mods, usually from the
-- Workshop, that carry the file media/knoxatlas/pack.txt. A pack is data, never code.
--
-- The file is JSON lines: a manifest, then one line for each place, then {"end": n}
-- with the number of places, so a file cut short is never taken for a smaller one.
--   {"pack":1,"providerId":"a","lineageId":"a-upstream","version":3,"license":"CC-BY-4.0",
--    "attribution":"Mapped by A","domains":["places"],"builds":["42"],"maps":["Muldraugh, KY"]}
--   {"id":"p1","name":"Gas station","x":10650,"y":9800,"z":0,"cat":"fuel","key":"shared-id"}
--   {"end":1}
--
-- Each provider's places are taken whole or not at all. The last good copy of each is
-- kept with the world, so a damaged or emptied pack leaves the places it had, marked as
-- stale. Places from several providers that share a `key` are one place: for each field
-- the provider the player put first gives the value, and the others are kept as
-- disagreements. Providers with the same lineage are one source when counting how many
-- agree. Saved places are the player's own and never touched by a pack.
local Json = require "KnoxAtlas/Json"
local Log = require "KnoxAtlas/Log"
local Packs = {
    providers = {}, -- by id: { id, manifest, mod, state, why, from, n, cols }
    list = {}, -- ids, in the order found
    byKey = {}, -- shared key -> "id\ti;id\ti"
    settings = { off = {}, first = { name = {}, cat = {}, place = {} } },
    version = 0, loaded = false,
}

Packs.FILE = "media/knoxatlas/pack.txt"
Packs.FORMAT = 1
Packs.MOST = 20000 -- places in one pack
Packs.LONGEST = 2000 -- characters in one line
Packs.DOMAINS = { places = true } -- what this version can use
Packs.FIELDS = { "name", "cat", "place" } -- the ones whose provider the player can choose
Packs.LINES = 25 -- lines read in one step: about half a millisecond in plain Lua 5.1

local function text(v, most)
    if type(v) ~= "string" then return nil end
    -- Shown as it is, so nothing that could be taken for anything but text.
    v = string.gsub(v, "[%c]", " ")
    v = string.gsub(v, "^%s+", "")
    v = string.gsub(v, "%s+$", "")
    if v == "" or #v > most then return nil end
    return v
end

local function strings(v, most)
    if type(v) ~= "table" or #v == 0 or #v > most then return nil end
    local out = {}
    for i, s in ipairs(v) do
        out[i] = text(s, 80)
        if not out[i] then return nil end
    end
    return out
end

local whole = require("KnoxAtlas/Util").whole

-- The manifest, checked: nil and why when it cannot be used.
function Packs.manifest(t)
    if type(t) ~= "table" then return nil, "not a manifest" end
    if t.pack ~= Packs.FORMAT then return nil, "format " .. tostring(t.pack) end
    local m = {}
    m.id = text(t.providerId, 64)
    if not m.id or not string.match(m.id, "^[%w_%-%.]+$") then return nil, "providerId" end
    m.lineage = text(t.lineageId, 64)
    if not m.lineage then return nil, "lineageId" end
    if not whole(t.version, 1, 2 ^ 31) then return nil, "version" end
    m.version = t.version
    m.license = text(t.license, 80)
    if not m.license then return nil, "license" end
    m.attribution = text(t.attribution, 160)
    if not m.attribution then return nil, "attribution" end
    m.domains = strings(t.domains, 20)
    if not m.domains then return nil, "domains" end
    m.builds = strings(t.builds, 20)
    if not m.builds then return nil, "builds" end
    m.maps = strings(t.maps, 50)
    if not m.maps then return nil, "maps" end
    m.updated = text(t.updated, 40)
    m.name = text(t.name, 80) or m.id
    m.unsupported = {}
    for _, d in ipairs(m.domains) do if not Packs.DOMAINS[d] then m.unsupported[#m.unsupported + 1] = d end end
    return m
end

-- Whether a manifest is for this game: its build and maps. nil when it is, else why.
function Packs.misfit(m, build, maps)
    local ok = false
    for _, b in ipairs(m.builds) do if b == build or string.sub(build, 1, #b + 1) == b .. "." then ok = true end end
    if not ok then return "build" end
    ok = false
    for _, name in ipairs(m.maps) do
        if name == "*" then ok = true end
        for _, active in ipairs(maps) do if name == active then ok = true end end
    end
    if not ok then return "map" end
    if #m.unsupported == #m.domains then return "domains" end
    return nil
end

-- One place, checked: { id, name, x, y, z?, cat?, key? } or nil and why.
function Packs.record(t)
    if type(t) ~= "table" then return nil, "not a place" end
    local r = { id = text(t.id, 64), name = text(t.name, 80) }
    if not r.id then return nil, "id" end
    if not r.name then return nil, "name" end
    if not whole(t.x, 0, 100000) or not whole(t.y, 0, 100000) then return nil, "position" end
    r.x, r.y = t.x, t.y
    -- No floor given is an unknown floor, not the ground.
    if t.z ~= nil then
        if not whole(t.z, -32, 31) then return nil, "floor" end
        r.z = t.z
    end
    if t.cat ~= nil then
        r.cat = text(t.cat, 40)
        if not r.cat then return nil, "cat" end
        r.cat = string.lower(r.cat)
    end
    if t.key ~= nil then
        r.key = text(t.key, 64)
        if not r.key then return nil, "key" end
    end
    return r
end

-- Columns rather than a table for each place: a pack can hold thousands.
local function columns()
    return { id = {}, name = {}, lower = {}, x = {}, y = {}, z = {}, cat = {}, key = {}, n = 0 }
end
local function put(cols, r)
    local i = cols.n + 1
    cols.n = i
    cols.id[i], cols.name[i], cols.lower[i] = r.id, r.name, string.lower(r.name)
    cols.x[i], cols.y[i], cols.z[i] = r.x, r.y, r.z or false
    cols.cat[i], cols.key[i] = r.cat or false, r.key or false
end

-- A cheap fingerprint of the lines, to tell a changed pack from the kept copy when its
-- author forgot to raise the version.
local function mix(sum, line)
    local byte = string.byte
    for i = 1, #line do sum = (sum * 31 + byte(line, i)) % 2147483647 end
    return (sum * 31 + 10) % 2147483647
end

-- Reads a pack as a job from anything with readLine(). The table it fills holds the
-- `manifest` and `cols` once the whole file was good, or `problem` and the `line` it is on.
function Packs.readJob(reader)
    local out = { line = 0, sum = 0 }
    local cols, ids, keys, manifest, ended = columns(), {}, {}, nil, false
    local function fail(why)
        out.problem, out.cols = why, nil
        return true
    end
    return function()
        for _ = 1, Packs.LINES do
            local ok, line = pcall(reader.readLine, reader)
            if not ok then return fail("unreadable") end
            out.line = out.line + 1
            if ended then
                -- Nothing but blank lines after the end.
                if line == nil then
                    out.cols = cols
                    return true
                end
                if string.find(line, "%S") then return fail("text after the end") end
            else
                if line == nil then return fail("cut short") end
                if #line > Packs.LONGEST then return fail("line too long") end
                out.sum = mix(out.sum, line)
                local value = Json.decode(line)
                if type(value) ~= "table" then return fail("not JSON") end
                if not manifest then
                    local why
                    manifest, why = Packs.manifest(value)
                    if not manifest then return fail("manifest: " .. why) end
                    out.manifest = manifest
                elseif value["end"] ~= nil then
                    if value["end"] ~= cols.n then return fail("count") end
                    if cols.n == 0 then return fail("empty") end
                    ended = true
                else
                    if cols.n >= Packs.MOST then return fail("too many") end
                    local r, why = Packs.record(value)
                    if not r then return fail("place: " .. why) end
                    if ids[r.id] then return fail("place: same id twice") end
                    -- A key names one place; within a pack it cannot name two.
                    if r.key and keys[r.key] then return fail("place: same key twice") end
                    ids[r.id] = true
                    if r.key then keys[r.key] = true end
                    put(cols, r)
                end
            end
        end
        return false
    end, out
end

-- What is kept with the world: the manifest as given, then each place as a list. Rows
-- and a function that makes each one as it is written (Store.saveJob).
function Packs.cacheRows(p)
    local m, c = p.manifest, p.cols
    local rows = {}
    for i = 0, c.n do rows[i + 1] = i end
    return rows, function(i)
        if i == 0 then
            return { pack = Packs.FORMAT, providerId = m.id, lineageId = m.lineage, version = m.version, license = m.license, attribution = m.attribution,
                domains = m.domains, builds = m.builds, maps = m.maps, updated = m.updated, name = m.name, n = c.n, sum = p.sum }
        end
        -- false where there is no value, so the list keeps its length.
        return { c.id[i], c.name[i], c.x[i], c.y[i], c.z[i], c.cat[i], c.key[i] }
    end
end

-- The kept copy back, as a job: fills `manifest`, `cols` and `sum`, or leaves them nil
-- when the copy does not hold together.
function Packs.fromCacheJob(rows)
    local out = {}
    if not rows or #rows < 2 then return function() return true end, out end
    local m = Packs.manifest(rows[1])
    if not m or rows[1].n ~= #rows - 1 then return function() return true end, out end
    local cols, ids, i = columns(), {}, 2
    return function()
        for _ = 1, 60 do
            local row = rows[i]
            if not row then
                out.manifest, out.cols, out.sum = m, cols, rows[1].sum
                return true
            end
            i = i + 1
            local function v(k) if row[k] == false then return nil end return row[k] end
            local r = type(row) == "table" and Packs.record({ id = v(1), name = v(2), x = v(3), y = v(4), z = v(5), cat = v(6), key = v(7) })
            if not r or ids[r.id] then return true end
            ids[r.id] = true
            put(cols, r)
        end
        return false
    end, out
end

-- Which of a fresh read and a kept copy to use, and why. `fresh` is a finished
-- readJob's table or nil (no pack); `kept` is { manifest, cols } or nil; `misfit(m)`
-- says why a manifest is not for this game, or nil.
--   use = "pack" | "cache" | nil; state = ok | stale | older | quarantined | error | absent
function Packs.decide(fresh, kept, misfit)
    misfit = misfit or function() return nil end
    local keptFits = kept and not misfit(kept.manifest)
    if fresh and fresh.cols then
        local wrong = misfit(fresh.manifest)
        if wrong then
            -- A pack for another build or map does not replace a copy that was for this one.
            if keptFits then return "cache", "stale", "the pack is for another " .. wrong end
            return nil, "quarantined", wrong
        end
        if kept and kept.manifest.version > fresh.manifest.version then
            -- A pack older than one already seen is still old data.
            if keptFits then return "cache", "older", "version " .. fresh.manifest.version .. " is older than " .. kept.manifest.version end
        end
        return "pack", "ok", nil
    end
    -- A pack no longer installed gives nothing; its kept copy stays in case it comes back.
    if not fresh then return nil, "absent", "not installed" end
    local why = fresh.problem .. " at line " .. fresh.line
    if keptFits then return "cache", "stale", why end
    return nil, "error", why
end

-- The order of providers for a field: the ones the player put first, then the rest
-- in the order found.
function Packs.order(field)
    local out, seen = {}, {}
    for _, id in ipairs(Packs.settings.first[field] or {}) do
        if Packs.providers[id] and not seen[id] then out[#out + 1] = id seen[id] = true end
    end
    for _, id in ipairs(Packs.list) do if not seen[id] then out[#out + 1] = id seen[id] = true end end
    return out
end

-- The provider in use that comes first for a field.
function Packs.first(field)
    for _, id in ipairs(Packs.order(field)) do if Packs.usable(id) then return id end end
    return nil
end

function Packs.usable(id)
    local p = Packs.providers[id]
    return p ~= nil and p.cols ~= nil and not Packs.settings.off[id]
end

-- Puts a provider first for a field.
function Packs.prefer(id, field)
    local list = { id }
    for _, other in ipairs(Packs.settings.first[field] or {}) do if other ~= id then list[#list + 1] = other end end
    Packs.settings.first[field] = list
    Packs.version = Packs.version + 1
end

-- Turns a provider on or off. Returns the job that rebuilds the shared keys.
function Packs.setOn(id, on)
    Packs.settings.off[id] = (not on) or nil
    Packs.version = Packs.version + 1
    return Packs.reindexJob()
end

-- More records than this under one key is not one place listed by several providers.
Packs.SHARED = 16

-- Shared keys, from the providers in use, as a job. A key held by one record is a
-- string "id\ti"; by several, a list of them. Until it is done, Packs.indexing is set
-- and listed places are not searched.
function Packs.reindexJob()
    local byKey, p, i = {}, 1, 1
    Packs.indexing = (Packs.indexing or 0) + 1
    local mine = Packs.indexing
    local crowded = 0
    return function()
        if Packs.indexing ~= mine then return true end -- a newer one took over
        for _ = 1, 200 do
            local id = Packs.list[p]
            if not id then
                Packs.byKey, Packs.indexing = byKey, nil
                Packs.version = Packs.version + 1
                if crowded > 0 then Log.warn("packs", { what = "keys shared by too many places", ignored = crowded, most = Packs.SHARED }) end
                return true
            end
            local c = Packs.usable(id) and Packs.providers[id].cols
            if not c or i > c.n then
                p, i = p + 1, 1
            else
                local key = c.key[i]
                if key then
                    local entry, here = byKey[key], id .. "\t" .. i
                    if entry == nil then byKey[key] = here
                    elseif type(entry) == "string" then byKey[key] = { entry, here }
                    elseif #entry < Packs.SHARED then entry[#entry + 1] = here
                    else crowded = crowded + 1 end
                end
                i = i + 1
            end
        end
        return false
    end
end

function Packs.reindex()
    local step = Packs.reindexJob()
    while not step() do end
end

local function split(part)
    local pid, at = string.match(part, "^(.-)\t(%d+)$")
    return pid, tonumber(at)
end

-- Every provider's record of the place that record (id, i) is part of, and the key the
-- place is known by: "k:" and the shared key, or "p:" provider ":" record id. Provider
-- ids hold no ":", so the two cannot be mistaken for each other.
function Packs.members(id, i)
    local c = Packs.providers[id].cols
    local key = c.key[i]
    local entry = key and Packs.byKey[key]
    if not entry then return { { id = id, i = i } }, "p:" .. id .. ":" .. c.id[i] end
    local out = {}
    if type(entry) == "string" then entry = { entry } end
    for _, part in ipairs(entry) do
        local pid, at = split(part)
        out[#out + 1] = { id = pid, i = at }
    end
    return out, "k:" .. key
end

-- A place as shown: each field from the provider first for it, the others' values that
-- differ kept as disagreements, and how many independent sources agree on the name.
function Packs.view(id, i)
    local members, key = Packs.members(id, i)
    local by = {}
    for _, m in ipairs(members) do by[m.id] = m.i end
    local v = { key = key, sources = {}, others = {}, names = {} }
    local function pick(field, get)
        for _, pid in ipairs(Packs.order(field)) do
            local at = by[pid]
            if at and Packs.usable(pid) then
                local value = get(Packs.providers[pid].cols, at)
                if value ~= nil and value ~= false then return value, pid end
            end
        end
        return nil, nil
    end
    v.name, v.nameFrom = pick("name", function(c, at) return c.name[at] end)
    v.cat, v.catFrom = pick("cat", function(c, at) return c.cat[at] end)
    local where, from = pick("place", function(c, at) return { c.x[at], c.y[at], c.z[at] } end)
    v.placeFrom = from
    if where then
        v.x, v.y = where[1], where[2]
        if where[3] ~= false then v.z = where[3] end
    end
    local agree = {}
    for _, m in ipairs(members) do
        if Packs.usable(m.id) then
            local p, c = Packs.providers[m.id], Packs.providers[m.id].cols
            v.sources[#v.sources + 1] = m.id
            v.names[#v.names + 1] = c.lower[m.i]
            if c.name[m.i] ~= v.name then v.others[#v.others + 1] = { field = "name", value = c.name[m.i], from = m.id } else agree[p.manifest.lineage] = true end
            if c.cat[m.i] and c.cat[m.i] ~= v.cat then v.others[#v.others + 1] = { field = "cat", value = c.cat[m.i], from = m.id } end
            local z = c.z[m.i] ~= false and c.z[m.i] or nil
            if c.x[m.i] ~= v.x or c.y[m.i] ~= v.y or (z ~= nil and z ~= v.z) then
                v.others[#v.others + 1] = { field = "place", value = c.x[m.i] .. ", " .. c.y[m.i] .. (z and (" z" .. z) or ""), from = m.id }
            end
        end
    end
    v.independent = 0
    for _ in pairs(agree) do v.independent = v.independent + 1 end
    return v
end

-- A place by the key a view gave it, for picks kept from an earlier session. nil when
-- no provider in use lists it now.
function Packs.find(key)
    local shared = string.match(key, "^k:(.+)$")
    if shared then
        local entry = Packs.byKey[shared]
        if not entry then return nil end
        local pid, at = split(type(entry) == "string" and entry or entry[1])
        return Packs.view(pid, at)
    end
    local pid, rid = string.match(key, "^p:([^:]+):(.+)$")
    local p = pid and Packs.usable(pid) and Packs.providers[pid]
    if not p then return nil end
    -- The record ids of a provider are looked up once and kept with it.
    if not p.ids then
        p.ids = {}
        for i = 1, p.cols.n do p.ids[p.cols.id[i]] = i end
    end
    local i = p.ids[rid]
    return i and Packs.view(pid, i) or nil
end

-- Providers that are not giving what they have: for saying what may be missing.
function Packs.problems()
    local out = {}
    for _, id in ipairs(Packs.list) do
        local p = Packs.providers[id]
        if p.state ~= "ok" or Packs.settings.off[id] or p.keptFailed then out[#out + 1] = p end
    end
    return out
end

-- Settings kept with the world: which are off, which mod each came from, and which come
-- first for each field.
function Packs.settingsRows()
    local rows = {}
    for _, id in ipairs(Packs.list) do
        local p = Packs.providers[id]
        if p.manifest then rows[#rows + 1] = { id = id, off = Packs.settings.off[id] or nil, mod = p.mod, version = p.manifest.version } end
    end
    for field, list in pairs(Packs.settings.first) do if #list > 0 then rows[#rows + 1] = { first = field, ids = list } end end
    return rows
end

function Packs.applySettings(rows)
    Packs.settings = { off = {}, first = { name = {}, cat = {}, place = {} } }
    Packs.known, Packs.modOf = {}, {}
    for _, row in ipairs(rows or {}) do
        if type(row.id) == "string" then
            if row.off == true then Packs.settings.off[row.id] = true end
            Packs.known[#Packs.known + 1] = row.id
            if type(row.mod) == "string" then Packs.modOf[row.mod] = row.id end
        elseif type(row.first) == "string" and Packs.settings.first[row.first] and type(row.ids) == "table" then
            for _, id in ipairs(row.ids) do if type(id) == "string" then table.insert(Packs.settings.first[row.first], id) end end
        end
    end
end

-- Finds and reads every pack among the active mods, as a job, one pack at a time: read
-- it, load its kept copy, decide which to use. `env` gives what the game holds: mods
-- (ids), build, maps, open(mod) -> reader or nil, and load(id) -> a Store.loadJob.
function Packs.loadJob(env)
    local m, stage = 1, "next"
    local mod, reader, step, fresh, id = nil, nil, nil, nil, nil
    local keptStep, keptOut, fromStep, fromOut = nil, nil, nil, nil
    local seen, absent, index = {}, nil, nil
    -- Built aside and put in place whole, so what was there stays usable meanwhile.
    local providers, list = {}, {}
    local function misfit(manifest) return Packs.misfit(manifest, env.build, env.maps) end
    local function commit()
        local kept = fromOut and fromOut.cols and { manifest = fromOut.manifest, cols = fromOut.cols, sum = fromOut.sum } or nil
        local use, state, why = Packs.decide(fresh, kept, misfit)
        local p = { id = id, mod = mod, state = state, why = why }
        if use == "pack" then
            p.manifest, p.cols, p.from, p.sum = fresh.manifest, fresh.cols, "pack", fresh.sum
            if not kept or kept.manifest.version ~= p.manifest.version or kept.sum ~= p.sum then p.save = true end
        elseif use == "cache" then
            p.manifest, p.cols, p.from, p.sum = kept.manifest, kept.cols, "cache", kept.sum
        else
            p.manifest = (fresh and fresh.manifest) or (kept and kept.manifest)
        end
        providers[id] = p
        list[#list + 1] = id
        Log.info("packs", { what = "provider", provider = id, mod = mod, state = p.state, why = p.why, from = p.from, kept = kept ~= nil,
            version = p.manifest and p.manifest.version, places = p.cols and p.cols.n or 0, unsupported = p.manifest and #p.manifest.unsupported or nil })
    end
    return function()
        if stage == "next" then
            mod, fresh, id, keptStep, fromStep, fromOut = env.mods[m], nil, nil, nil, nil, nil
            if not mod then
                -- Providers known before whose pack is gone are still listed, as absent.
                absent = absent or 1
                local known = (Packs.known or {})[absent]
                if not known then stage = "index" return false end
                absent = absent + 1
                if not seen[known] then
                    seen[known], id, stage = true, known, "kept"
                end
                return false
            end
            m = m + 1
            reader = env.open(mod)
            if reader then step, fresh = Packs.readJob(reader) stage = "read" end
            return false
        end
        if stage == "read" then
            if not step() then return false end
            pcall(reader.close, reader)
            step, reader = nil, nil
            -- Who it is from: its manifest, or the mod it came in before.
            id = fresh.manifest and fresh.manifest.id or (Packs.modOf and Packs.modOf[mod])
            if not id then
                Log.warn("packs", { what = "refused", mod = mod, why = fresh.problem, line = fresh.line })
                local name = "?" .. mod
                providers[name] = { id = name, mod = mod, state = "error", why = fresh.problem .. " at line " .. fresh.line }
                list[#list + 1] = name
                stage = "next"
                return false
            end
            if seen[id] then
                Log.warn("packs", { what = "same provider twice", provider = id, mod = mod, first = seen[id] })
                stage = "next"
                return false
            end
            seen[id] = mod
            stage = "kept"
            return false
        end
        if stage == "kept" then
            if not keptStep then keptStep, keptOut = env.load(id) return false end
            if not keptStep() then return false end
            -- A copy that had to be pieced together from what could be read is not used.
            if keptOut.damaged then keptOut.rows = nil end
            fromStep, fromOut = Packs.fromCacheJob(keptOut.rows)
            stage = "from"
            return false
        end
        if stage == "from" then
            if not fromStep() then return false end
            commit()
            stage = "next"
            return false
        end
        -- The shared keys, then done.
        if not index then
            Packs.providers, Packs.list = providers, list
            index = Packs.reindexJob()
        end
        if not index() then return false end
        Packs.loaded = true
        return true
    end
end

-- A provider the player no longer wants anything kept of: no longer listed as known, so
-- its kept copy is not read again (Game.forgetSource empties the file). Its pack, if
-- still installed, is read again next time.
function Packs.forget(id)
    local known = {}
    for _, k in ipairs(Packs.known or {}) do if k ~= id then known[#known + 1] = k end end
    Packs.known = known
    Packs.settings.off[id] = nil
    for field, list in pairs(Packs.settings.first) do
        local kept = {}
        for _, k in ipairs(list) do if k ~= id then kept[#kept + 1] = k end end
        Packs.settings.first[field] = kept
    end
    Packs.providers[id] = nil
    local list = {}
    for _, k in ipairs(Packs.list) do if k ~= id then list[#list + 1] = k end end
    Packs.list = list
    Packs.version = Packs.version + 1
end

function Packs.reset()
    Packs.providers, Packs.list, Packs.byKey, Packs.loaded, Packs.indexing = {}, {}, {}, false, nil
    Packs.version = Packs.version + 1
end

return Packs
