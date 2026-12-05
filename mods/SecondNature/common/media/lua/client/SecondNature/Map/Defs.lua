-- The other definitions the running game has that a player looks up by name, searchable though none of
-- them is a place on the map (PRD DAT-03): fluids, traits, professions and skills. Each is read from the list
-- the game's own screens read (found with javap and the vanilla Lua, in docs/developing.md):
--   fluid       Fluid.getAllFluids()                          the fluid's getFluidTypeString() and getDisplayName()
--                                                             (the debug fluid panels read these; the name is the engine's
--                                                             Translator.getFluidText of the fluid's script)
--   trait       CharacterTraitDefinition.getTraits()          getType():toString() (the registry's ID, "namespace:path") and
--                                                             getLabel(), the translated name the character creation shows
--   profession  CharacterProfessionDefinition.getProfessions()  getType():toString() and getUIName(), translated when the
--                                                             definition is made (Translator.getText in its constructor)
--   skill       PerkFactory.PerkList                          getId() and getName(), translated by PerkFactory.initTranslations.
--                                                             As the game's skill screen does (ISCharacterInfo.loadPerk), the
--                                                             groups (a perk whose parent is None: Combat, Agility, ...) are
--                                                             not skills and are left out.
-- Foraging categories are not read: they are a table of the game's Lua (forageSystem), not a registry the engine
-- lists, and the player does not look one up as a thing.
--
-- Built a few entries a step. What cannot be read is counted per kind, not skipped silently: a registry that gave no list,
-- an entry that threw, one with no name, and what is past the bound below are all "not all read" for that kind, which a
-- search says (Defs.missing). A name is the game's own text: no translation made here, and none made up.
--
-- The bound: the first FLAT definitions of a kind are one flat table of five fields each (vanilla has 97 of the largest
-- kind); the next TEXT are kept as text, a line "id<TAB>name", in chunks, and made into an entry only when a search looks at
-- it; past that they are counted as not read. So a mod defining thousands is searchable up to FLAT + TEXT of each kind.
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Work = require "SecondNature/Core/Runtime/Work"
local Defs = { ready = false, failed = 0, failedKinds = {}, unread = {}, list = {}, over = {}, byKey = {} }

Defs.KINDS = { "fluid", "trait", "profession", "skill" }

-- How many entries a step reads (two or three Java calls each).
Defs.PER_STEP = 20
-- Per kind: kept as tables, and kept as text after those.
Defs.FLAT = 400
Defs.TEXT = 5000
-- Lines to a chunk of the text.
Defs.CHUNK = 64

local function lower(s) return string.lower(tostring(s)) end

function Defs.reset()
    Defs.ready, Defs.failed, Defs.failedKinds, Defs.unread, Defs.list, Defs.over, Defs.byKey = false, 0, {}, {}, {}, {}, {}
    for _, kind in ipairs(Defs.KINDS) do Defs.list[kind], Defs.over[kind] = {}, { n = 0, chunks = {} } end
end
Defs.reset()

-- The ID and the name of one object of the list of a kind, as the game gives them. An error is an object that cannot be
-- read (counted); nil is one the game lists that is not a definition to look up (a skill group: left out, no failure).
local READ = {
    fluid = function(f)
        local name = f:getDisplayName()
        -- What the engine says for a fluid whose script it does not have (javap: Fluid.getDisplayName): not a name, so
        -- the fluid cannot be read.
        if name == "<unknown_fluid>" then error("a fluid with no script") end
        return f:getFluidTypeString(), name
    end,
    trait = function(d) return d:getType():toString(), d:getLabel() end,
    profession = function(d) return d:getType():toString(), d:getUIName() end,
    skill = function(p)
        -- A perk whose parent is None is a group; so is None itself (javap: PerkFactory.init sets the parent of None and
        -- MAX to None, and AddPerk without a parent gives it None). The skills are the others.
        local parent = p:getParent()
        if parent == nil or parent:getId() == "None" then return nil end
        return p:getId(), p:getName()
    end,
}
Defs.READ = READ

local function flat(s) return (string.gsub(tostring(s), "[\t\r\n]", " ")) end

-- `sources` = { fluid = list, trait = list, profession = list, skill = list }, each behaving like a Java ArrayList
-- (size, get); a kind with no list (nil: the game would not give one) is not read and is said to be unread. Returns a
-- step function that is true when done. Built aside and put in place in the last step: a search meanwhile sees the
-- definitions as they were, never half of them (DAT-05).
function Defs.builder(sources)
    local list, over, byKey, failedKinds, failed, unread, seen = {}, {}, {}, {}, 0, {}, {}
    local buf = {}
    for _, kind in ipairs(Defs.KINDS) do list[kind], over[kind], failedKinds[kind] = {}, { n = 0, chunks = {} }, 0 end
    local function flush(kind)
        if #buf > 0 then
            local chunks = over[kind].chunks
            chunks[#chunks + 1] = table.concat(buf)
            buf = {}
        end
    end
    local function fail(kind, why)
        failed = failed + 1
        failedKinds[kind] = failedKinds[kind] + 1
        if failed == 1 then log:warn("defs", { what = "a definition could not be read", kind = kind, why = why }) end
    end
    local k, i = 1, 0
    return function()
        -- Up to Defs.PER_STEP definitions, fewer when the step has had its time (Work.slice, every 4th).
        local timeUp = Work.slice(4)
        for _ = 1, Defs.PER_STEP do
            local kind = Defs.KINDS[k]
            if not kind then
                Defs.list, Defs.over, Defs.byKey, Defs.failed, Defs.failedKinds, Defs.unread, Defs.ready = list, over, byKey, failed, failedKinds, unread, true
                if failed > 0 then log:warn("defs", { what = "definitions not all readable", failed = failed }) end
                return true
            end
            local source = sources and sources[kind]
            if not source then
                unread[kind] = true
                log:warn("defs", { what = "no list of definitions", kind = kind })
                k, i = k + 1, 0
            elseif i >= source:size() then
                flush(kind)
                k, i = k + 1, 0
            else
                local object = source:get(i)
                i = i + 1
                local ok, id, name = pcall(READ[kind], object)
                if ok and id and name and name ~= "" then
                    local key = kind .. ":" .. lower(id)
                    if not seen[key] then
                        seen[key] = true
                        if #list[kind] < Defs.FLAT then
                            local entry = { kind = kind, id = tostring(id), name = name, lower = lower(name), lid = lower(id) }
                            byKey[key] = entry
                            list[kind][#list[kind] + 1] = entry
                        elseif over[kind].n < Defs.TEXT then
                            buf[#buf + 1] = flat(id) .. "\t" .. flat(name) .. "\n"
                            over[kind].n = over[kind].n + 1
                            if #buf >= Defs.CHUNK then flush(kind) end
                        else
                            fail(kind, "past the bound")
                        end
                    end
                elseif not (ok and id == nil) then
                    -- Threw, or gave no name.
                    fail(kind, ok and "no name" or tostring(id))
                end
            end
            if timeUp() then return false end
        end
        return false
    end
end

-- The plain version for tests.
function Defs.load(sources)
    local step = Defs.builder(sources)
    while not step() do end
end

-- How many definitions of a kind are searchable.
function Defs.count(kind) return #(Defs.list[kind] or {}) + (Defs.over[kind] and Defs.over[kind].n or 0) end

-- The definition kept as text that starts at position `pos` of chunk `c` of a kind, with where the next one is: entry, c, pos;
-- nil at the end. The entry is made for the search and not kept.
function Defs.overNext(kind, c, pos)
    local o = Defs.over[kind]
    while o and o.chunks[c] do
        local chunk = o.chunks[c]
        if pos > #chunk then
            c, pos = c + 1, 1
        else
            local e = string.find(chunk, "\n", pos, true) or (#chunk + 1)
            local line = string.sub(chunk, pos, e - 1)
            local tab = string.find(line, "\t", 1, true)
            local id, name = string.sub(line, 1, tab - 1), string.sub(line, tab + 1)
            return { kind = kind, id = id, name = name, lower = lower(name), lid = lower(id) }, c, e + 1
        end
    end
    return nil
end

-- Whether definitions of a kind may be missing from what a search found: not read yet, a registry that gave no list,
-- none in it (the game defines some of every kind, so an empty list is not read), an entry of this kind that could not be
-- read or was past the bound. A failure of one kind is not one of another.
function Defs.missing(kind)
    if not Defs.ready or Defs.unread[kind] or (Defs.failedKinds[kind] or 0) > 0 then return true end
    return Defs.count(kind) == 0
end

return Defs
