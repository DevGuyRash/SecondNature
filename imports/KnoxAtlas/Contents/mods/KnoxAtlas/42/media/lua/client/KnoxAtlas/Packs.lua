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
Packs.LINES = 100 -- lines read in one step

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

local function whole(v, lo, hi) return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi end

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

-- Reads a pack as a job from anything with readLine(). The table it fills holds the
-- `manifest` and `cols` once the whole file was good, or `problem` and the `line` it is on.
function Packs.readJob(reader)
    local out = { line = 0 }
    local cols, ids, manifest = columns(), {}, nil
    local function fail(why)
        out.problem, out.cols = why, nil
        return true
    end
    return function()
        for _ = 1, Packs.LINES do
            local ok, line = pcall(reader.readLine, reader)
            if not ok then return fail("unreadable") end
            if line == nil then out.line = out.line + 1 return fail("cut short") end
            out.line = out.line + 1
            if #line > Packs.LONGEST then return fail("line too long") end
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
                out.cols = cols
                return true
            else
                if cols.n >= Packs.MOST then return fail("too many") end
                local r, why = Packs.record(value)
                if not r then return fail("place: " .. why) end
                if ids[r.id] then return fail("place: same id twice") end
                ids[r.id] = true
                put(cols, r)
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
                domains = m.domains, builds = m.builds, maps = m.maps, updated = m.updated, name = m.name, n = c.n }
        end
        -- false where there is no value, so the list keeps its length.
        return { c.id[i], c.name[i], c.x[i], c.y[i], c.z[i], c.cat[i], c.key[i] }
    end
end

-- The kept copy back: manifest and columns, or nil when it does not hold together.
function Packs.fromCache(rows)
    if not rows or #rows < 2 then return nil end
    local m = Packs.manifest(rows[1])
    if not m or rows[1].n ~= #rows - 1 then return nil end
    local cols = columns()
    for i = 2, #rows do
        local row = rows[i]
        local function v(k) if row[k] == false then return nil end return row[k] end
        local r = type(row) == "table" and Packs.record({ id = v(1), name = v(2), x = v(3), y = v(4), z = v(5), cat = v(6), key = v(7) })
        if not r then return nil end
        put(cols, r)
    end
    return m, cols
end

-- Which of a fresh read and a kept copy to use, and why. `fresh` is a finished
-- readJob's table or nil (no pack); `kept` is { manifest, cols } or nil.
--   use = "pack" | "cache" | nil; state = ok | stale | older | error | absent
function Packs.decide(fresh, kept)
    if fresh and fresh.cols then
        if kept and kept.manifest.version > fresh.manifest.version then
            -- A pack older than one already seen is still old data.
            return "cache", "older", "version " .. fresh.manifest.version .. " is older than " .. kept.manifest.version
        end
        return "pack", "ok", nil
    end
    -- A pack no longer installed gives nothing; its kept copy stays in case it comes back.
    if not fresh then return nil, "absent", "not installed" end
    local why = fresh.problem .. " at line " .. fresh.line
    if kept then return "cache", "stale", why end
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

function Packs.setOn(id, on)
    Packs.settings.off[id] = (not on) or nil
    Packs.reindex()
end

-- Shared keys, from the providers in use. Run whenever a provider comes or goes.
function Packs.reindex()
    local byKey = {}
    for _, id in ipairs(Packs.list) do
        if Packs.usable(id) then
            local c = Packs.providers[id].cols
            for i = 1, c.n do
                local key = c.key[i]
                if key then byKey[key] = (byKey[key] and (byKey[key] .. ";") or "") .. id .. "\t" .. i end
            end
        end
    end
    Packs.byKey = byKey
    Packs.version = Packs.version + 1
end

-- Every provider's record of the place that record (id, i) is part of.
function Packs.members(id, i)
    local c = Packs.providers[id].cols
    local key = c.key[i]
    local joined = key and Packs.byKey[key]
    if not joined then return { { id = id, i = i } }, id .. ":" .. c.id[i] end
    local out = {}
    for part in string.gmatch(joined, "[^;]+") do
        local pid, at = string.match(part, "^(.-)\t(%d+)$")
        out[#out + 1] = { id = pid, i = tonumber(at) }
    end
    return out, "key:" .. key
end

-- A place as shown: each field from the provider first for it, the others' values that
-- differ kept as disagreements, and how many independent sources agree on the name.
function Packs.view(id, i)
    local members, key = Packs.members(id, i)
    local by = {}
    for _, m in ipairs(members) do by[m.id] = m.i end
    local v = { key = key, sources = {}, others = {} }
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
    local where, from = pick("place", function(c, at) return { c.x[at], c.y[at], c.z[at] or nil } end)
    v.placeFrom = from
    if where then v.x, v.y, v.z = where[1], where[2], where[3] end
    local agree = {}
    for _, m in ipairs(members) do
        if Packs.usable(m.id) then
            local p, c = Packs.providers[m.id], Packs.providers[m.id].cols
            v.sources[#v.sources + 1] = m.id
            if c.name[m.i] ~= v.name then v.others[#v.others + 1] = { field = "name", value = c.name[m.i], from = m.id } else agree[p.manifest.lineage] = true end
            if c.cat[m.i] and c.cat[m.i] ~= v.cat then v.others[#v.others + 1] = { field = "cat", value = c.cat[m.i], from = m.id } end
            if c.x[m.i] ~= v.x or c.y[m.i] ~= v.y then v.others[#v.others + 1] = { field = "place", value = c.x[m.i] .. ", " .. c.y[m.i], from = m.id } end
        end
    end
    v.independent = 0
    for _ in pairs(agree) do v.independent = v.independent + 1 end
    return v
end

-- A place by the key a view gave it, for picks kept from an earlier session.
function Packs.find(key)
    local shared = string.match(key, "^key:(.+)$")
    if shared then
        local joined = Packs.byKey[shared]
        if not joined then return nil end
        local pid, at = string.match(joined, "^(.-)\t(%d+)")
        return Packs.view(pid, tonumber(at))
    end
    local pid, rid = string.match(key, "^(.-):(.+)$")
    local p = pid and Packs.usable(pid) and Packs.providers[pid]
    if not p then return nil end
    for i = 1, p.cols.n do if p.cols.id[i] == rid then return Packs.view(pid, i) end end
    return nil
end

-- Providers that are not giving what they have: for saying what may be missing.
function Packs.problems()
    local out = {}
    for _, id in ipairs(Packs.list) do
        local p = Packs.providers[id]
        if p.state ~= "ok" or Packs.settings.off[id] then out[#out + 1] = p end
    end
    return out
end

-- Settings kept with the world: which are off and which come first for each field.
function Packs.settingsRows()
    local rows = {}
    for _, id in ipairs(Packs.list) do
        local p = Packs.providers[id]
        rows[#rows + 1] = { id = id, off = Packs.settings.off[id] or nil, mod = p.mod, version = p.manifest and p.manifest.version }
    end
    for field, list in pairs(Packs.settings.first) do if #list > 0 then rows[#rows + 1] = { first = field, ids = list } end end
    return rows
end

function Packs.applySettings(rows)
    Packs.settings = { off = {}, first = { name = {}, cat = {}, place = {} } }
    Packs.known = {}
    for _, row in ipairs(rows or {}) do
        if type(row.id) == "string" then
            if row.off == true then Packs.settings.off[row.id] = true end
            Packs.known[#Packs.known + 1] = row.id
        elseif type(row.first) == "string" and Packs.settings.first[row.first] and type(row.ids) == "table" then
            for _, id in ipairs(row.ids) do if type(id) == "string" then table.insert(Packs.settings.first[row.first], id) end end
        end
    end
end

-- Finds and reads every pack among the active mods, as a job. `env` gives what the
-- game holds: mods (ids), build, maps, open(mod) -> reader or nil, and
-- load(id) / save(id, rows) for the kept copies.
function Packs.loadJob(env)
    local m, reader, step, fresh, stage = 1, nil, nil, nil, "find"
    local kept, keptStep, keptOut = nil, nil, nil
    local found, seen = {}, {}
    local function finishOne(mod)
        local id = fresh and fresh.manifest and fresh.manifest.id
        if id and seen[id] then
            Log.warn("packs", { what = "same provider twice", provider = id, mod = mod, first = seen[id] })
            return
        end
        if id then seen[id] = mod end
        found[#found + 1] = { mod = mod, fresh = fresh, id = id }
    end
    return function()
        if stage == "find" then
            if step then
                if not step() then return false end
                pcall(reader.close, reader)
                step, reader = nil, nil
                finishOne(env.mods[m - 1])
                return false
            end
            local mod = env.mods[m]
            if not mod then stage, m = "keep", 1 return false end
            m = m + 1
            reader = env.open(mod)
            if reader then step, fresh = Packs.readJob(reader) end
            return false
        end
        if stage == "keep" then
            -- Providers known before whose pack is gone are still listed, as absent.
            if m == 1 then
                for _, id in ipairs(Packs.known or {}) do
                    if not seen[id] then found[#found + 1] = { id = id, fresh = nil } seen[id] = true end
                end
            end
            local f = found[m]
            if not f then stage = "done" return false end
            local id = f.id
            if not id then
                -- A pack that could not say who it is from cannot be kept or named.
                Log.warn("packs", { what = "refused", mod = f.mod, why = f.fresh.problem, line = f.fresh.line })
                local name = "?" .. f.mod
                Packs.providers[name] = { id = name, mod = f.mod, state = "error", why = f.fresh.problem .. " at line " .. f.fresh.line, manifest = nil }
                Packs.list[#Packs.list + 1] = name
                m = m + 1
                return false
            end
            if not keptStep then
                keptStep, keptOut = env.load(id)
                return false
            end
            if not keptStep() then return false end
            keptStep = nil
            local km, kc = Packs.fromCache(keptOut.rows)
            kept = km and { manifest = km, cols = kc } or nil
            local use, state, why = Packs.decide(f.fresh, kept)
            local p = { id = id, mod = f.mod, state = state, why = why }
            if use == "pack" then
                p.manifest, p.cols, p.from = f.fresh.manifest, f.fresh.cols, "pack"
                if not kept or kept.manifest.version ~= p.manifest.version or kept.cols.n ~= p.cols.n then
                    p.save = true
                end
            elseif use == "cache" then
                p.manifest, p.cols, p.from = kept.manifest, kept.cols, "cache"
            else
                p.manifest = f.fresh and f.fresh.manifest
            end
            -- A pack for another build or map is not used at all.
            local misfit = p.manifest and Packs.misfit(p.manifest, env.build, env.maps)
            if misfit and p.cols then p.state, p.why, p.cols, p.save = "quarantined", misfit, nil, nil end
            Packs.providers[id] = p
            Packs.list[#Packs.list + 1] = id
            Log.info("packs", { what = "provider", provider = id, mod = f.mod, state = p.state, why = p.why, from = p.from,
                version = p.manifest and p.manifest.version, places = p.cols and p.cols.n or 0, unsupported = p.manifest and #p.manifest.unsupported or nil })
            m = m + 1
            return false
        end
        Packs.reindex()
        Packs.loaded = true
        return true
    end
end

function Packs.reset()
    Packs.providers, Packs.list, Packs.byKey, Packs.loaded = {}, {}, {}, false
    Packs.version = Packs.version + 1
end

return Packs
