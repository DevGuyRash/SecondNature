-- DAT-03 (the rest of the game's definitions: fluids, traits, professions and skills) and TEL-05 (fuel learned per vehicle
-- context and class of road, and the rest of a route priced by its own roads). Expected values come from the game's own files
-- and classes as read (javap of the jar, the game's script files and translations), from the PRD, and from arithmetic written
-- out here, never from running the code under test:
--   - the registries and the calls that read them: Fluid.getAllFluids() (getFluidTypeString, getDisplayName),
--     CharacterTraitDefinition.getTraits() (getType():toString(), getLabel), CharacterProfessionDefinition.getProfessions()
--     (getType():toString(), getUIName), PerkFactory.PerkList (getId, getName, getParent); a fluid with no script says
--     "<unknown_fluid>"; PerkFactory.init puts None and MAX as their own parent and never in the list, AddPerk without a parent
--     gives None, so the groups (Combat, Agility, ...) have the parent None, and ISCharacterInfo.loadPerk leaves those out;
--   - the names are the game's translations: media/lua/shared/Translate/EN (Fluid_Name_Water "Water", Fluid_Name_TaintedWater
--     "Water", Fluid_Name_Petrol "Gasoline", UI_trait_athletic "Athletic", UI_trait_AdrenalineJunkie "Adrenaline Junkie",
--     IGUI_perks_Woodwork "Carpentry", UI_prof_securityguard "Security Guard");
--   - the road classes are the four speeds of Roads.speed (width 13 and over 22, 8 and over 16, 5 and over 12, else 8).
--   lua5.1 tests/map/catalog_context.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near

local Json = require "SecondNature/Core/Lang/Json"
local Roads = require "SecondNature/Map/Roads"
local Route = require "SecondNature/Map/Route"
local Memory = require "SecondNature/Core/World/Memory"
local Search = require "SecondNature/Map/Search"
local Work = require "SecondNature/Core/Runtime/Work"
local Index = require "SecondNature/Map/Index"
local Defs = require "SecondNature/Map/Defs"
local Travel = require "SecondNature/Map/Travel"
local Fuel = require "SecondNature/Map/Fuel"
local Vehicles = require "SecondNature/Map/Vehicles"
local Why = require "SecondNature/Map/Why"
local Body = require "SecondNature/Core/Body/Body"

T.quietLog()
local list = T.list

T.installGame({})
T.installUI()
local Game = T.loadKeepingEnv("SecondNature/Map/Game")
local Actions = T.loadKeepingEnv("SecondNature/Map/UI/Actions")

-- The mod's English as the tests quote it: the words a sentence is made of, by id (the key is `UI_SecondNature_map_<id>`). The
-- translation file is JSON, which Kahlua cannot read, so these are written out here; plain Lua checks them against the file (the
-- last test of this spec).
local english = {
    def_about = "%1 as the game defines it (%2)",
    def_fluidWhere = "Where it can be found is not looked up here: this is its definition",
    def_noPlace = "No place is known: it is a definition, not something in a place",
    defsMissing = "Game definitions: some may be missing",
    defsMissingWhy = "Not all of the game's definitions of these kinds were read yet, or some could not be read, so some may be missing: %1 (the log says why)",
    fuelScopeAnyRoad = "Priced at the rate of any road: next to none of the way is on a class with enough drives",
    fuelScopeFew = "Too few separate drives on %1 roads: any road used",
    fuelScopeMixed = "Priced by the roads ahead: drives on %1 roads, %3 of it on any road (%2)",
    fuelScopeRest = "Priced by the roads ahead: drives on %1 roads, %2 of it on any road",
    fuelScopeRoad = "Priced by the roads ahead: drives on %1 roads",
    kind_fluid = "Fluid",
    kind_profession = "Profession",
    kind_skill = "Skill",
    kind_trait = "Trait",
    roadClass_wide = "wide",
    why_definedFluid = "%1 as the game defines it: where it can be found is not looked up, so no place is given",
    why_definedNoPlace = "%1 as the game defines it: not in any place, so no place is known",
}

-- The key and its arguments, as the tests read a sentence.
local function say(key, ...) return key .. "(" .. table.concat({ ... }, ",") .. ")" end
-- The mod's own English, as getText puts the arguments in.
local function words(key, ...)
    local args = { ... }
    return (string.gsub(assert(english[key], key), "%%(%d)", function(n) return args[tonumber(n)] end))
end

-- DAT-03: fluids, traits, professions and skills ----------------------------------------------------------------------

-- The objects as the game gives them: a fluid (getFluidTypeString, getDisplayName), a trait or profession definition (getType
-- is the registry's entry, which prints as its ID; getLabel and getUIName), a skill (getId, getName, getParent: a group's parent
-- is None, a skill's the group).
local function fluid(id, name) return { getFluidTypeString = function() return id end, getDisplayName = function() return name end } end
local function trait(id, name) return { getType = function() return { toString = function() return id end } end, getLabel = function() return name end } end
local function profession(id, name) return { getType = function() return { toString = function() return id end } end, getUIName = function() return name end } end
local function perk(id, name, parent) return { getId = function() return id end, getName = function() return name end, getParent = function() return { getId = function() return parent end } end } end
local function broken(what) return setmetatable({}, { __index = function() error("unreadable " .. what) end }) end

local function sources()
    return {
        fluid = list({ fluid("Water", "Water"), fluid("TaintedWater", "Water"), fluid("Petrol", "Gasoline"), fluid("FuelBlend", "Fuel Blend") }),
        trait = list({ trait("base:adrenalinejunkie", "Adrenaline Junkie"), trait("base:athletic", "Athletic"), trait("mymod:fanatic", "Fanatic") }),
        profession = list({ profession("base:carpenter", "Carpenter"), profession("base:securityguard", "Security Guard") }),
        skill = list({ perk("Combat", "Combat", "None"), perk("Woodwork", "Carpentry", "Crafting"), perk("Fitness", "Fitness", "Passiv"), perk("Crafting", "Crafting", "None") }),
    }
end

local function names(text, env)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20, env or { now = 10 }))) do out[#out + 1] = r.title end
    table.sort(out)
    return table.concat(out, ",")
end
local function idsOf(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20, { now = 10 }))) do out[#out + 1] = r.def.id end
    table.sort(out)
    return table.concat(out, ",")
end

test("the definitions are read a few at a time from the game's lists, named as the game names them", function()
    Defs.reset()
    -- 45 traits and 45 skills: the most a step may read is PER_STEP objects of the lists.
    local reads = 0
    local function counted(n, make)
        local rows = {}
        for i = 1, n do rows[i] = make(i) end
        return { size = function() return #rows end, get = function(_, i) reads = reads + 1 return rows[i + 1] end }
    end
    local step, most = Defs.builder({ trait = counted(45, function(i) return trait("base:t" .. i, "Trait " .. i) end), skill = counted(45, function(i) return perk("S" .. i, "Skill " .. i, "Crafting") end),
        fluid = list({}), profession = list({}) }), 0
    repeat
        local before = reads
        local done = step()
        if reads - before > most then most = reads - before end
        if not done then eq(Defs.ready, false, "a half-read set is not put in place") end
    until done
    eq(most, Defs.PER_STEP, "a step reads PER_STEP objects") eq(Defs.count("trait"), 45) eq(Defs.count("skill"), 45) eq(Defs.ready, true) eq(Defs.failed, 0)
    Defs.load(sources())
    eq(Defs.count("fluid"), 4) eq(Defs.count("trait"), 3) eq(Defs.count("profession"), 2)
    eq(Defs.count("skill"), 2, "the groups (parent None) are not skills, as the game's skill screen has it")
    eq(Defs.failed, 0, "a group is left out, not a failure")
    eq(Defs.byKey["trait:base:athletic"].name, "Athletic") eq(Defs.byKey["fluid:petrol"].name, "Gasoline", "the name, not the ID")
    eq(Defs.byKey["skill:woodwork"].name, "Carpentry") eq(Defs.byKey["skill:combat"], nil)
    eq(Defs.missing("trait"), false)
end)

test("what cannot be read is counted per kind and said: a fluid with no script, an object that throws, no list, a name that is not there", function()
    Defs.reset()
    local s = sources()
    s.fluid = list({ fluid("Water", "Water"), fluid("Lost", "<unknown_fluid>"), broken("fluid") })
    s.trait = list({ trait("base:athletic", "Athletic"), trait("base:nameless", "") })
    s.profession = nil
    Defs.load(s)
    eq(Defs.count("fluid"), 1) eq(Defs.count("trait"), 1) eq(Defs.failed, 3, "the fluid with no script, the one that threw and the trait with no name")
    eq(Defs.failedKinds.fluid, 2) eq(Defs.failedKinds.trait, 1) eq(Defs.failedKinds.skill, 0)
    eq(Defs.unread.profession, true, "no list from the game") eq(Defs.missing("profession"), true) eq(Defs.missing("fluid"), true) eq(Defs.missing("trait"), true)
    eq(Defs.missing("skill"), false, "a broken fluid is no doubt about the skills")
    eq(Defs.ready, true, "the rest is still put in place")
    -- A list the game gives empty is not read either: the game defines some of every kind.
    Defs.load({ fluid = list({}), trait = list({ trait("base:a", "A") }), profession = list({ profession("base:p", "P") }), skill = list({ perk("Fitness", "Fitness", "Passiv") }) })
    eq(Defs.failed, 0) eq(Defs.missing("fluid"), true, "an empty list is not 'no fluids'") eq(Defs.missing("trait"), false)
    -- The same ID twice is one definition, not a failure.
    Defs.load({ fluid = list({}), trait = list({ trait("base:a", "A"), trait("base:a", "A again") }), profession = list({}), skill = list({}) })
    eq(Defs.count("trait"), 1) eq(Defs.failed, 0)
end)

test("past the tables a kind is kept as text and still found by name and ID; past that it is counted as not read", function()
    -- FLAT 2 as tables, TEXT 3 as text (in chunks of 2 lines), the rest counted: of 8 traits the 6th to 8th are not read.
    local flat, text, chunk = Defs.FLAT, Defs.TEXT, Defs.CHUNK
    Defs.FLAT, Defs.TEXT, Defs.CHUNK = 2, 3, 2
    local ok, why = pcall(function()
        T.index()
        local traits = {}
        for i = 1, 8 do traits[i] = trait("mod:t" .. i, "Trait Number " .. i) end
        Defs.load({ fluid = list({ fluid("Water", "Water") }), trait = list(traits), profession = list({ profession("base:p", "P") }), skill = list({ perk("Fitness", "Fitness", "Passiv") }) })
        eq(#Defs.list.trait, 2) eq(Defs.over.trait.n, 3) eq(#Defs.over.trait.chunks, 2, "three lines in chunks of two") eq(Defs.count("trait"), 5)
        eq(Defs.failedKinds.trait, 3, "the 6th to the 8th are past the bound") eq(Defs.missing("trait"), true) eq(Defs.missing("fluid"), false)
        eq(names("kind:trait"), "Trait Number 1,Trait Number 2,Trait Number 3,Trait Number 4,Trait Number 5", "all five that were kept, tables and text alike")
        eq(names("kind:trait number 4"), "Trait Number 4", "one kept as text is found by its name") eq(names("kind:trait id:t5"), "Trait Number 5", "and by its ID")
        eq(names("kind:trait number 6"), "", "one past the bound is not there")
        local rows, _, _, job = Search.run("kind:trait", 0, 0, 20, { now = 10 })
        eq(job.facets.kind.trait, 5) eq(job.defsMissingKinds[1], "trait") eq(#job.defsMissingKinds, 1)
        eq(rows[1].def.kind, "trait")
    end)
    Defs.FLAT, Defs.TEXT, Defs.CHUNK = flat, text, chunk
    if not ok then error(why, 0) end
    eq(Defs.FLAT, 400) eq(Defs.TEXT, 5000)
end)

test("fluids, traits, professions and skills are searched as kind:<name>, by name and by ID, with nothing known of where", function()
    T.index()
    Memory.reset()
    Defs.load(sources())
    eq(names("kind:fluid"), "Fuel Blend,Gasoline,Water,Water") eq(names("kind:trait"), "Adrenaline Junkie,Athletic,Fanatic", "a trait search looks at no fluid")
    eq(names("kind:profession"), "Carpenter,Security Guard") eq(names("kind:skill"), "Carpentry,Fitness", "the groups Combat and Crafting are not skills")
    eq(names("kind:fluid gasoline"), "Gasoline", "by the name the game shows") eq(names("kind:fluid petrol"), "Gasoline", "and by its ID")
    eq(idsOf("kind:fluid water"), "TaintedWater,Water", "two fluids the game calls Water are two results")
    eq(names("kind:trait athletic"), "Athletic") eq(names("kind:trait id:athletic"), "Athletic", "a registry ID is also found without its namespace")
    eq(names('kind:trait id:"base:athletic"'), "Athletic", "and with it") eq(names("kind:trait id:fanatic"), "Fanatic")
    eq(names("kind:profession security"), "Security Guard") eq(names("kind:skill carpentry"), "Carpentry") eq(names("kind:skill woodwork"), "Carpentry", "the skill's ID")
    eq(names("athletic"), "Athletic", "no kind asked: found among the rest, though no item or place has the name")
    eq(names("kind:trait evidence:definition"), "Adrenaline Junkie,Athletic,Fanatic") eq(names("kind:trait evidence:seen"), "")
    eq(names("kind:fluid kind:trait"), "", "a result is of one kind")
    local rows, _, _, job = Search.run("kind:trait athletic", 0, 0, 10, { now = 10 })
    eq(#rows, 1) eq(rows[1].kind, "trait") eq(rows[1].def.id, "base:athletic") eq(rows[1].evidence[1], "definition")
    eq(rows[1].x, nil, "no place") eq(rows[1].y, nil) eq(rows[1].d, nil)
    eq(job.facets.kind.trait, 1) eq(job.defsMissing, nil, "everything read: nothing missing")
    local _, _, _, both = Search.run("kind:fluid,trait", 0, 0, 20, { now = 10 })
    eq(both.facets.kind.fluid, 4) eq(both.facets.kind.trait, 3)
    eq(names("kind:item kind:trait"), "")
end)

test("a search says which kinds may be missing: not read yet, a list not given, an object that would not read; a failure of one kind is not another's", function()
    T.index()
    Defs.load(sources())
    eq(select(4, Search.run("kind:trait", 0, 0, 10, { now = 10 })).defsMissing, nil)
    Defs.reset()
    local job = select(4, Search.run("kind:trait,skill", 0, 0, 10, { now = 10 }))
    eq(job.defsMissing, true, "not read yet is said") eq(table.concat(job.defsMissingKinds, ","), "trait,skill")
    local s = sources()
    s.fluid = list({ fluid("Water", "Water"), broken("fluid") })
    Defs.load(s)
    job = select(4, Search.run("kind:skill", 0, 0, 10, { now = 10 }))
    eq(job.defsMissing, nil, "a broken fluid says nothing of the skills")
    job = select(4, Search.run("kind:fluid,skill,profession", 0, 0, 10, { now = 10 }))
    eq(table.concat(job.defsMissingKinds, ","), "fluid", "only the kind that failed is named")
    eq(select(4, Search.run("kind:model", 0, 0, 10, { now = 10 })).defsMissing, nil, "a search that looks at no definition says nothing of them")
    s = sources()
    s.profession = nil
    Defs.load(s)
    eq(table.concat(select(4, Search.run("kind:fluid,profession", 0, 0, 10, { now = 10 })).defsMissingKinds, ","), "profession", "a list not given: that kind may be missing")
end)

test("Why this result says what it is: no place for a trait, profession or skill; for a fluid that where it is found is not looked up", function()
    T.index()
    Defs.load(sources())
    local function plain(key, ...) if select("#", ...) == 0 then return key end return key .. ":" .. table.concat({ ... }, "|") end
    local env = { say = plain, ago = function() return "ago" end, chance = function() return "Common" end, source = function(id) return id end }
    local rows = Search.run("athletic", 0, 0, 10, { now = 10 })
    eq(table.concat(Why.lines(rows[1], env), ";"), "why_kind:kind_trait;why_matched:why_name:athletic;why_definedNoPlace:kind_trait;why_evidence:ev_definition",
        "its kind, what matched, the line that it is the game's definition in no place, the evidence; no 'never seen'")
    rows = Search.run("gasoline", 0, 0, 10, { now = 10 })
    eq(table.concat(Why.lines(rows[1], env), ";"), "why_kind:kind_fluid;why_matched:why_name:gasoline;why_definedFluid:kind_fluid;why_evidence:ev_definition", "a fluid is not said to be in no place")
    eq(words("why_definedNoPlace", words("kind_trait")), "Trait as the game defines it: not in any place, so no place is known")
    eq(words("why_definedFluid", words("kind_fluid")), "Fluid as the game defines it: where it can be found is not looked up, so no place is given")
    eq(words("kind_fluid"), "Fluid") eq(words("kind_profession"), "Profession") eq(words("kind_skill"), "Skill")
    eq(table.concat(Why.lines({ kind = "recipe", why = { "name=a" }, evidence = { "definition" } }, env), ";"):find("why_definedNoPlace", 1, true), nil)
end)

test("a definition's menu says what it is and, for a trait, that no place is known, for a fluid that where it is found is not looked up", function()
    T.index()
    Defs.load(sources())
    local function quoted(key) return english[(string.gsub(key, "^UI_SecondNature_map_", ""))] end
    getTextOrNull = function(key) return quoted(key) end
    getText = function(key, a, b)
        local text = quoted(key)
        if not text then return key end
        local args = { a, b }
        return (string.gsub(text, "%%(%d)", function(n) return args[tonumber(n)] end))
    end
    local menu = Actions.definitionMenu(Search.run("kind:fluid gasoline", 0, 0, 10, { now = 10 })[1])
    eq(#menu, 2) eq(menu[1].label, "Fluid as the game defines it (Petrol)") eq(menu[2].label, "Where it can be found is not looked up here: this is its definition")
    menu = Actions.definitionMenu(Search.run("kind:trait athletic", 0, 0, 10, { now = 10 })[1])
    eq(menu[1].label, "Trait as the game defines it (base:athletic)") eq(menu[2].label, "No place is known: it is a definition, not something in a place")
    for _, row in ipairs(menu) do eq(row.run, nil, "nothing to run") eq(row.info, true) end
    -- The notice names the kinds.
    eq(words("defsMissing"), "Game definitions: some may be missing")
    eq(words("defsMissingWhy", "Fluid, Skill"), "Not all of the game's definitions of these kinds were read yet, or some could not be read, so some may be missing: Fluid, Skill (the log says why)")
    getText = function(k) return k end
end)

test("the definitions are an index partition of their own, built by the game's lists in steps and failing nothing when a list is missing", function()
    eq(table.concat(Index.affected({ "mods" }), ","):find("definitions", 1, true) ~= nil, true, "a change of the mods builds them again")
    eq(table.concat(Index.affected({ "loot" }), ","):find("definitions", 1, true), nil, "the loot does not")
    Game.registerPartitions()
    local live = sources()
    Fluid = { getAllFluids = function() return live.fluid end }
    CharacterTraitDefinition = { getTraits = function() return live.trait end }
    CharacterProfessionDefinition = { getProfessions = function() return live.profession end }
    PerkFactory = { PerkList = live.skill }
    local finished, failed = 0, 0
    local clock = 0
    getTimestampMs = function() clock = clock + 1 return clock end
    Defs.reset()
    Index.starters.definitions(function() finished = finished + 1 end, function() failed = failed + 1 end)
    for _ = 1, 50 do Work.tick(3, 3) end
    eq(finished, 1) eq(failed, 0) eq(Defs.count("fluid"), 4) eq(Defs.count("trait"), 3) eq(Defs.count("profession"), 2) eq(Defs.count("skill"), 2) eq(Defs.ready, true)
    -- A registry the game would not give: that kind is unread, the others are read, and the partition does not fail.
    Fluid = { getAllFluids = function() error("no such class") end }
    Defs.reset() finished = 0
    Index.starters.definitions(function() finished = finished + 1 end, function() failed = failed + 1 end)
    for _ = 1, 50 do Work.tick(3, 3) end
    eq(finished, 1) eq(failed, 0) eq(Defs.unread.fluid, true) eq(Defs.count("trait"), 3) eq(Defs.missing("fluid"), true) eq(Defs.missing("trait"), false)
    Fluid, CharacterTraitDefinition, CharacterProfessionDefinition, PerkFactory, getTimestampMs = nil, nil, nil, nil, nil
end)

test("the work of one step of the definitions is bounded: instructions for 20 objects with the calls into the game counted", function()
    Defs.reset()
    local rows = {}
    for i = 1, 100 do rows[i] = trait("base:t" .. i, "Trait " .. i) end
    local step = Defs.builder({ trait = list(rows), fluid = list({}), profession = list({}), skill = list({}) })
    local n = 0
    -- The instructions are counted by plain Lua's debugger; Kahlua only runs the step.
    if T.isPlain then debug.sethook(function() n = n + 1 end, "", 1) end
    step()
    if T.isPlain then debug.sethook() end
    -- 20 objects, each four calls into the game's objects (getType, toString, getLabel, and the list's get) and a few table writes.
    assert(n < 20000, "a step of 20 objects ran " .. n .. " instructions")
    if T.isPlain then io.write(string.format("catalog_context: one step of %d definitions: %d Lua instructions\n", Defs.PER_STEP, n)) end
end)

-- TEL-05: fuel learned per vehicle context and class of road --------------------------------------------------------------

test("the class of road under a vehicle is one of the four speeds the router prices roads by", function()
    -- Roads.speed: width 13 and over 22, 8 and over 16, 5 and over 12, narrower 8.
    local function classOf(width) return Travel.roadClass(Roads.speed({ width = width })) end
    eq(classOf(13), "wide") eq(classOf(12.9), "main") eq(classOf(8), "main") eq(classOf(7.9), "ordinary") eq(classOf(5), "ordinary") eq(classOf(4.9), "narrow") eq(classOf(2), "narrow")
    eq(Travel.roadClass(10), nil, "a number that is no class of road is none")
end)

test("a sample is of a road class only when one class carries four fifths of the run, the unknown counting against it", function()
    -- A run of 250 tiles: four fifths is 200.
    eq(Travel.dominantRoad({ wide = 210, main = 40 }, 250), "wide")
    eq(Travel.dominantRoad({ wide = 200 }, 250), "wide", "exactly four fifths")
    eq(Travel.dominantRoad({ wide = 199 }, 250), nil, "51 tiles where no road was found are not 'wide'")
    eq(Travel.dominantRoad({ wide = 130, main = 120 }, 250), nil, "two classes: neither")
    eq(Travel.dominantRoad({}, 250), nil) eq(Travel.dominantRoad({ wide = 10 }, 0), nil) eq(Travel.dominantRoad(nil, 250), nil)
end)

-- A route as the router makes a leg: its points, the roads that span them, the length along the line at each point and the tiles on
-- each road speed, as Route.weigh keeps them (wide is speed 22, narrow 8: Roads.speed).
local wideStreet, narrowStreet = { name = "Wide", width = 13 }, { name = "Narrow", width = 4 }
local function leg(wide, narrow, extra)
    local pts, cum, roads, sp = { 0, 100, wide, 100, wide + narrow, 100 }, { 0, wide, wide + narrow }, {}, {}
    if wide > 0 then roads[#roads + 1] = { street = wideStreet, from = 1, to = 2 } sp[22] = wide end
    if narrow > 0 then roads[#roads + 1] = { street = narrowStreet, from = 2, to = 3 } sp[8] = narrow end
    local l = { pts = pts, roads = roads, length = wide + narrow, startGap = 0, endGap = 0 }
    l.timed = { pts = pts, roads = roads, cum = cum, sp = sp, done = true }
    for k, v in pairs(extra or {}) do l[k] = v end
    return l
end
local function sum(by) local n = 0 for _, v in pairs(by) do n = n + v end return n end

test("Route.weigh adds up the tiles of a leg on each road speed in the steps that walk it", function()
    local pts = { 0, 0, 10, 0, 30, 0, 60, 0 }
    local l = { pts = pts, roads = { { street = wideStreet, from = 1, to = 3 }, { street = narrowStreet, from = 3, to = 4 } }, length = 60, startGap = 0, endGap = 0 }
    while not Route.weigh(l, 1) do end
    eq(l.timed.sp[22], 30, "the two segments of the wide road: 10 and 20") eq(l.timed.sp[8], 30) eq(l.timed.sp[12], nil)
end)

test("what is left of a route is counted by the class of road it is on, and always comes to the distance it is applied to", function()
    Route.clear()
    Route.legs = { leg(100, 900) }
    local mix = Route.mix(Travel.roadClass, 1000)
    eq(mix.total, 1000) eq(mix.by.wide, 100) eq(mix.by.narrow, 900)
    -- Driven 50 tiles of the leg being followed (Route.progress: its `at` while the plan is active): 50 wide and 900 narrow are left.
    local plan = Route.plan
    Route.plan = { active = true }
    Route.legs[1].at = 50
    mix = Route.mix(Travel.roadClass, 950)
    eq(mix.total, 950) eq(mix.by.wide, 50) eq(mix.by.narrow, 900)
    Route.legs[1].at = 550
    mix = Route.mix(Travel.roadClass, 450)
    eq(mix.total, 450) eq(mix.by.wide, nil, "all of the wide road is behind") eq(mix.by.narrow, 450)
    Route.plan = plan
    -- A straight line (a direct leg) and the gaps are in the total and in no class: 1000 + 200 + 100 on a road and 15 of gaps.
    Route.legs = { leg(100, 900), { pts = { 0, 0, 200, 0 }, roads = {}, direct = true, length = 200, startGap = 0, endGap = 0 }, leg(0, 100, { startGap = 10, endGap = 5 }) }
    mix = Route.mix(Travel.roadClass, 1315)
    eq(mix.total, 1315) eq(mix.by.wide, 100) eq(mix.by.narrow, 1000) eq(sum(mix.by) <= mix.total, true)
    -- Whatever the distance applied is, the classes never come to more than it: past it they are scaled down (550 of 1100 on a road).
    mix = Route.mix(Travel.roadClass, 550)
    eq(mix.total, 550) near(mix.by.wide, 50, 1e-9) near(mix.by.narrow, 500, 1e-9) near(sum(mix.by), 550, 1e-9)
    Route.legs[3].timed.done = false
    eq(Route.mix(Travel.roadClass, 1315), nil, "a leg still being weighed: not known")
    Route.clear()
end)

test("a connector already driven: the mix is made for the distance navigation counts, not the leg's own gaps", function()
    -- The first leg is a connector of 1000 tiles to its stop with no road; the car is 100 from it (Trip's remaining shrinks to the
    -- distance to the stop once the road's end is reached, while the leg's progress stops). Another leg: a connector of 1000 and
    -- 1000 tiles of a narrow road. 100 + 1000 + 1000 = 2100 are left; 1000 are on a narrow road, 1100 on none.
    Route.clear()
    Route.legs = { leg(0, 0, { endGap = 1000 }), leg(0, 1000, { startGap = 1000 }) }
    local mix = Route.mix(Travel.roadClass, 2100)
    eq(mix.total, 2100) eq(mix.by.narrow, 1000) eq(sum(mix.by), 1000)
    -- Narrow roads at 0.01 a tile with three drives, any road 0.001: 1100 * 0.001 + 1000 * 0.01 = 11.1, not the 8.4 of weighing the
    -- connector's full 2000 against the 2100 (900 * 0.001 + 1000 * 0.01 would be 10.9; the old mix made 0.476 of 2100 narrow: 8.4).
    Travel.load({}) Travel.RoadFuel.reset()
    local base = { n = 6, mean = 0.001, m2 = 5e-6 }
    for i = 1, 3 do Travel.RoadFuel.add("Car", "narrow", 0.01 + (i - 2) * 0.001, 1, i) end
    local p = Travel.priceRoute("Car", base, mix)
    near(p.mean * mix.total, 11.1, 1e-9) near(p.baseShare, 1100 / 2100, 1e-12)
    Route.clear()
end)

-- A context with six drives on any road at 0.004 a tile, spread 0.001 (sum of squares 5 * 0.001^2); a class is added with drives of
-- three values mean +- d, whose spread is d: a drive is one sample of one tile here.
local function seed(drivesOf)
    Travel.load({}) Travel.RoadFuel.reset()
    Travel.fuel["Car"] = { n = 6, mean = 0.004, m2 = 5e-6 }
    for class, v in pairs(drivesOf or {}) do
        for i = 1, v.drives do Travel.RoadFuel.add("Car", class, v.mean + (i - 2) * v.d, 1, i) end
    end
end

test("the rest of the route is priced by its own roads: each class at its own rate, weighted by the distance on it", function()
    -- Wide 0.001 a tile (spread 0.0001), narrow 0.01 (spread 0.001), 100 wide tiles and 900 narrow: a tile costs on average
    -- (100 * 0.001 + 900 * 0.01) / 1000 = 0.0091, so 1000 tiles need 9.1 whatever road the car is on now; the spreads add by the
    -- shares: (100 * 0.0001 + 900 * 0.001) / 1000 = 0.00091.
    seed({ wide = { drives = 3, mean = 0.001, d = 0.0001 }, narrow = { drives = 3, mean = 0.01, d = 0.001 } })
    local p = Travel.priceRoute("Car", Travel.fuel["Car"], { by = { wide = 100, narrow = 900 }, total = 1000 })
    near(p.mean, 0.0091, 1e-12) near(p.sd, 0.00091, 1e-12) eq(#p.used, 2) eq(#p.fell, 0) eq(p.need, 3) near(p.baseShare, 0, 1e-12)
    eq(p.used[1].class, "wide") eq(p.used[2].class, "narrow") eq(p.used[1].drives, 3)
    -- A class with too few separate drives is priced at the context's 0.004: narrow with two drives: (100 * 0.001 + 900 * 0.004) / 1000 = 0.0037;
    -- its spread is the context's 0.001 for those 900: (100 * 0.0001 + 900 * 0.001) / 1000 again.
    seed({ wide = { drives = 3, mean = 0.001, d = 0.0001 }, narrow = { drives = 2, mean = 0.01, d = 0.001 } })
    p = Travel.priceRoute("Car", Travel.fuel["Car"], { by = { wide = 100, narrow = 900 }, total = 1000 })
    near(p.mean, 0.0037, 1e-12) near(p.sd, 0.00091, 1e-12) eq(#p.used, 1) eq(p.fell[1].class, "narrow") eq(p.fell[1].drives, 2) near(p.baseShare, 0.9, 1e-12)
    -- Stretches on no road found are the context's rate too: 100 wide of 1000, the other 900 on none: 0.0001 + 0.0036 = 0.0037. The share
    -- priced at that rate is 0.9, though no class fell back.
    p = Travel.priceRoute("Car", Travel.fuel["Car"], { by = { wide = 100 }, total = 1000 })
    near(p.mean, 0.0037, 1e-12) eq(#p.fell, 0) near(p.baseShare, 0.9, 1e-12, "the rest is at the any-road rate and is said")
    -- No mix, no weighing: nothing to say, the context's rate stands.
    eq(Travel.priceRoute("Car", Travel.fuel["Car"], nil), nil) eq(Travel.priceRoute("Car", Travel.fuel["Car"], { by = {}, total = 0 }), nil)
    -- A context with too few drives for a spread gives none where it stands in; a class used alone keeps its own.
    Travel.fuel["Car"] = { n = 2, mean = 0.004, m2 = 0 }
    p = Travel.priceRoute("Car", Travel.fuel["Car"], { by = { wide = 100, narrow = 900 }, total = 1000 })
    eq(p.sd, nil, "no spread where the rate of the context has none")
    p = Travel.priceRoute("Car", Travel.fuel["Car"], { by = { wide = 100 }, total = 100 })
    near(p.mean, 0.001, 1e-12) near(p.sd, 0.0001, 1e-12)
end)

test("the statistic of a class is made of drives: the samples of one drive are one value, so a long drive does not outweigh two short ones", function()
    local R = Travel.RoadFuel
    R.reset()
    -- Drive 1: 48 samples of 0.25 units over 250 tiles (0.001 a tile); drives 2 and 3: one sample each of 2.5 units over 250 (0.01).
    for _ = 1, 48 do R.add("Car", "wide", 0.25, 250, 1) end
    local v = R.get("Car", "wide")
    eq(v.n, 1, "48 samples of one drive are one value") near(v.mean, 0.001, 1e-12)
    R.add("Car", "wide", 2.5, 250, 2) R.add("Car", "wide", 2.5, 250, 3)
    v = R.get("Car", "wide")
    -- The drive values 0.001, 0.01, 0.01: mean 0.007, deviations -0.006, 0.003, 0.003, squares 54e-6, over n - 1 = 2: 27e-6.
    eq(v.n, 3) near(v.mean, 0.007, 1e-12) near(Travel.sd(v), math.sqrt(27e-6), 1e-9, "per sample: mean 0.00136, spread 0.00178")
    -- The drive is its fuel over its tiles, not the mean of its samples: 1 unit over 100 tiles and 4 over 100 in one drive is 0.025.
    R.reset()
    R.add("Car", "main", 1, 100, 7) R.add("Car", "main", 4, 100, 7)
    near(R.get("Car", "main").mean, 5 / 200, 1e-12) eq(R.get("Car", "main").n, 1)
    -- A sample of no known drive is a drive of its own.
    R.add("Car", "main", 1, 100, nil) R.add("Car", "main", 1, 100, nil)
    eq(R.get("Car", "main").n, 3)
    -- One long drive: three samples, one drive, so no class is used; the context's rate stands.
    Travel.load({}) R.reset()
    Travel.fuel["Car"] = { n = 6, mean = 0.004, m2 = 5e-6 }
    for _ = 1, 3 do R.add("Car", "wide", 0.025, 250, 9) end
    local p = Travel.priceRoute("Car", Travel.fuel["Car"], { by = { wide = 1000 }, total = 1000 })
    near(p.mean, 0.004, 1e-12, "a class of one drive is not used") eq(#p.used, 0) eq(p.fell[1].drives, 1)
end)

-- A car on two roads (Roads.build as the router tests do), one after the other along y = 100: Wide Rd (width 13) up to x = 1500
-- and Narrow St (width 4) from there; and no road at y = 900.
local function world()
    Roads.build({ T.street("Wide Rd", 13, 0, 100, 1500, 100), T.street("Narrow St", 4, 1500, 100, 3000, 100) })
    Route.clear() Route.resetUndo()
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
end

-- A vehicle with a tank the test drains, at the position the test sets. Each tick is a second at 22 tiles a second.
local function car()
    local c = { x = 0, y = 100, fuel = 10, capacity = 20 }
    local tank = { getContainerContentAmount = function() return c.fuel end, getContainerCapacity = function() return c.capacity end }
    function c.getPartById(_, id) if id == "GasTank" then return tank end return nil end
    function c.getVehicleTowing() return nil end
    function c.getVehicleTowedBy() return nil end
    function c.getPartCount() return 0 end
    function c.getScriptName() return "Base.Car" end
    function c.getKeyId() return 7 end
    -- The player at the wheel, as the game gives one (the character) and as the module takes one (its Body).
    c.character = { getPlayerNum = function() return 0 end, getVehicle = function() return c end, getX = function() return c.x end, getY = function() return c.y end }
    c.getDriver = function() return c.character end
    c.driver = Body.of(c.character)
    return c
end
-- The car is somewhere else, not driven there (a jump of more than 60 tiles a second is not driving): no run goes on from before.
local function place(c, x, y)
    c.x, c.y = x, y
    Vehicles.sample = nil
    local d = Vehicles.stateOf(c.driver)
    if d then d.sample, d.run, d.hint, d.road, d.roadAt = nil, nil, nil, nil, nil end
end
-- What the watching has found for the driver (the road under the car, as of which tick).
local function seen(c) return Vehicles.stateOf(c.driver) or {} end
-- `secs` seconds driven along the x axis at the given y, `step` tiles a second, using `used` units of fuel a second.
local function drive(c, secs, y, used, step)
    for _ = 1, secs do
        c.x, c.y, c.fuel = c.x + (step or 22), y, c.fuel - used
        c.now = (c.now or 0) + 1000
        Vehicles.tick(c.driver, c.now)
    end
end
-- `secs` seconds standing still.
local function stand(c, secs) drive(c, secs, c.y, 0, 0) end

local function driving(fn)
    local was = { speed = getGameSpeed, ts = getTimestampMs }
    getGameSpeed = function() return 1 end
    local clock = 0
    getTimestampMs = function() clock = clock + 20000 return clock end
    local ok, why = pcall(fn)
    getGameSpeed, getTimestampMs = was.speed, was.ts
    Vehicles.reset()
    if not ok then error(why, 0) end
end

test("fuel is learned in the class of road it was driven on, besides its context, only when one class carried the drive", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        -- 14 seconds of 22 tiles on Wide Rd, 0.1 units a second: the first tick has nothing to compare with, the second starts the run, the
        -- next twelve add 264 tiles (the least is 250) and 1.2 units: 0.1 / 22 = 0.0045454... a tile, once.
        local c = car()
        drive(c, 14, 100, 0.1)
        eq(seen(c).road, "wide", "the road under the car, as the look of this tick found it")
        eq(Travel.fuel["Base.Car"].n, 1) near(Travel.fuel["Base.Car"].mean, 0.1 / 22, 1e-9)
        local r = Travel.RoadFuel.get("Base.Car", "wide")
        eq(r ~= nil and r.n, 1, "and on wide roads, as one drive") near(r.mean, 0.1 / 22, 1e-9)
        -- Half on Wide Rd and half on Narrow St: from x = 1314 the twelve steps counted end at 1380 to 1490 (six on Wide Rd) and
        -- 1512 to 1622 (six on Narrow St): 132 tiles each, neither four fifths of 264: the context learns it, no class does.
        c = car()
        place(c, 1314, 100)
        drive(c, 14, 100, 0.1)
        eq(Travel.fuel["Base.Car"].n, 2, "the mixed run is in the context")
        eq(Travel.RoadFuel.get("Base.Car", "wide").n, 1, "and in no class of road")
        eq(Travel.RoadFuel.get("Base.Car", "narrow"), nil)
        -- Where no road is found (y = 900) the road is not known: the context learns, no class does.
        c = car()
        place(c, 0, 900)
        drive(c, 14, 900, 0.1)
        eq(seen(c).road, nil, "no road found is not known")
        eq(Travel.fuel["Base.Car"].n, 3) eq(Travel.RoadFuel.get("Base.Car", "wide").n, 1)
        -- What an older version reads, the file of the contexts, holds no class of road: it only sees contexts.
        for _, row in ipairs(Travel.rows()) do eq(string.find(row.key or "", "|road:", 1, true), nil, "no road row in travel.txt") end
        local rows = Travel.RoadFuel.rows()
        eq(#rows, 1) eq(rows[1].key, "Base.Car|road:wide") eq(rows[1].t, "fuel") eq(rows[1].n, 1)
    end)
end)

test("movement too slow to be looked at is not credited to any class: 300 tiles at half a tile a second on a wide road are of no class", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        local c = car()
        c.fuel, c.capacity = 100, 100
        -- 0.5 a second is under the 0.6 the road pace and the road look start at. 0.0002 units a second: the context learns
        -- 0.0002 / 0.5 = 0.0004 a tile at the 500th second (250 tiles, 0.1 units), the class nothing.
        drive(c, 520, 100, 0.0002, 0.5)
        eq(seen(c).road, nil, "no look was made")
        eq(Travel.fuel["Base.Car"].n, 1) near(Travel.fuel["Base.Car"].mean, 0.0002 / 0.5, 1e-9)
        eq(Travel.RoadFuel.get("Base.Car", "wide"), nil, "movement with no look is no class's")
    end)
end)

test("what is known of the road is cleared when the watching breaks: another game speed, a late tick, a jump", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        local c = car()
        drive(c, 3, 100, 0)
        eq(seen(c).road, "wide")
        getGameSpeed = function() return 2 end
        drive(c, 1, 100, 0)
        eq(seen(c).road, nil, "another game speed") eq(seen(c).roadAt, nil)
        getGameSpeed = function() return 1 end
        drive(c, 3, 100, 0)
        eq(seen(c).road, "wide")
        c.now = c.now + 5000
        drive(c, 1, 100, 0)
        eq(seen(c).road, nil, "a tick more than 3 seconds late")
        drive(c, 3, 100, 0)
        eq(seen(c).road, "wide")
        c.x = c.x + 500
        Vehicles.tick(c.driver, c.now + 1000)
        eq(seen(c).road, nil, "a jump of more than 60 tiles a second")
    end)
end)

test("a drive ends when the player leaves the car or it stands still for two minutes: a short stop is not a new drive", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        local c = car()
        c.fuel, c.capacity = 100, 100
        eq(Vehicles.STOP, 120)
        drive(c, 14, 100, 0.10)
        eq(Vehicles.driveNo, 1)
        -- Standing 119 seconds (a red light, a queue, a look at the map) is a pause: the next movement is the same drive.
        stand(c, 119) drive(c, 1, 100, 0)
        eq(Vehicles.driveNo, 1, "119 seconds still")
        -- 120 seconds is a stop.
        stand(c, 120) drive(c, 1, 100, 0)
        eq(Vehicles.driveNo, 2, "120 seconds of standing is a stop")
        -- Two short stops in one trip are one drive: 60 seconds twice.
        stand(c, 60) drive(c, 1, 100, 0) stand(c, 60) drive(c, 1, 100, 0)
        eq(Vehicles.driveNo, 2, "two stops of a minute are no new drive")
        -- Leaving the car: the player is no longer the driver.
        local out = { getPlayerNum = function() return 0 end, getVehicle = function() return nil end, getX = function() return c.x end, getY = function() return c.y end }
        c.now = c.now + 1000
        Vehicles.tick(Body.of(out), c.now)
        drive(c, 2, 100, 0)
        eq(Vehicles.driveNo, 3, "after leaving the car")
    end)
end)

test("a run does not go on from one drive into the next: the distance of the last is not carried", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        local c = car()
        c.fuel, c.capacity = 100, 100
        -- Drive A: 14 seconds learn one sample (264 tiles), 11 more seconds are 242 tiles of a run not yet 250.
        drive(c, 14, 100, 0.10)
        eq(Travel.fuel["Base.Car"].n, 1)
        drive(c, 11, 100, 0.10)
        -- A stop of two minutes, then drive B: carried, the 242 tiles would complete a sample two seconds into it.
        stand(c, 120)
        drive(c, 3, 100, 0.12)
        eq(Travel.fuel["Base.Car"].n, 1, "no sample after 2 seconds of the new drive: the 242 tiles were not carried")
        eq(Travel.RoadFuel.get("Base.Car", "wide").n, 1)
        -- Twelve seconds in it (264 tiles; the first tick only starts the run): its own sample, 0.12 / 22 a tile, of drive 2.
        drive(c, 11, 100, 0.12)
        eq(Travel.fuel["Base.Car"].n, 2)
        local v = Travel.RoadFuel.get("Base.Car", "wide")
        eq(v.n, 2) near(v.mean, (0.1 / 22 + 0.12 / 22) / 2, 1e-9)
    end)
end)

-- What the Fuel row says, as the player reads it.
local function lines(a) return Fuel.lines(a, say, tostring) end
local function has(l, piece) for _, line in ipairs(l) do if line == piece then return true end end return false end

test("the cold start: one long drive of three samples does not make a class; the same samples in three drives do", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        -- The context has five drives at 0.01 a tile before; then 0.10, 0.12 and 0.14 units a second of 22 tiles on a wide road:
        -- 0.1 / 22, 0.12 / 22 and 0.14 / 22 a tile, mean 0.12 / 22 = 0.0054545, spread (n - 1) 0.02 / 22. The route ahead is 1000 tiles of wide road.
        Travel.fuel["Base.Car"] = { n = 5, mean = 0.01, m2 = 0 }
        Route.clear() Route.legs = { leg(1000, 0) }
        local c = car()
        c.fuel, c.capacity = 100, 100
        drive(c, 14, 100, 0.10) drive(c, 12, 100, 0.12) drive(c, 12, 100, 0.14)
        eq(Travel.fuel["Base.Car"].n, 8, "three samples in the context")
        local wide = Travel.RoadFuel.get("Base.Car", "wide")
        eq(wide.n, 1, "and one drive in the class")
        local context = Travel.fuel["Base.Car"]
        near(context.mean, (5 * 0.01 + 3 * 0.12 / 22) / 8, 1e-9, "(0.05 + 0.0163636) / 8")
        local a = Vehicles.assess(c.driver, 1000)
        near(a.need.est, 1000 * context.mean, 1e-9, "one drive: the context's rate, not the class's")
        eq(a.scope.used[1], nil) eq(a.scope.fell[1].class, "wide") eq(a.scope.fell[1].drives, 1)
        eq(lines(a).lines[#lines(a).lines], "fuelScopeFew(roadClass_wide())")
        eq(words("fuelScopeFew", words("roadClass_wide")), "Too few separate drives on wide roads: any road used")
        -- The same three samples in three drives (a stop of two minutes between them): the class is used. Each later drive's run begins
        -- on its first moving second, so it takes 13 seconds.
        Travel.load({}) Travel.RoadFuel.reset()
        Travel.fuel["Base.Car"] = { n = 5, mean = 0.01, m2 = 0 }
        place(c, 0, 100)
        c.fuel = 100
        Vehicles.driveNo, seen(c).stood = 0, nil
        drive(c, 14, 100, 0.10) stand(c, 121) drive(c, 13, 100, 0.12) stand(c, 121) drive(c, 13, 100, 0.14)
        wide = Travel.RoadFuel.get("Base.Car", "wide")
        eq(wide.n, 3, "three drives")
        a = Vehicles.assess(c.driver, 1000)
        near(a.need.est, 1000 * 0.12 / 22, 1e-6, "three drives: the wide road's own rate") near(a.need.lo, 1000 * 0.10 / 22, 1e-6, "one spread under") near(a.need.hi, 1000 * 0.14 / 22, 1e-6)
        local l = lines(a)
        eq(l.lines[#l.lines], "fuelScopeRoad(roadClass_wide())") eq(has(l.why, "fuelWhyScopeRoad(roadClass_wide(),3)"), true)
        eq(words("fuelScopeRoad", words("roadClass_wide")), "Priced by the roads ahead: drives on wide roads")
        Travel.fuel["Base.Car"] = nil
        Route.clear()
    end)
end)

local function threeDrivesOn(class, mean, d)
    for i = 1, 3 do Travel.RoadFuel.add("Base.Car", class, mean + (i - 2) * d, 1, i) end
end

test("the verdict follows the roads still ahead, not the one under the car: 100 wide tiles and 900 narrow need 9.1 on a tank of 5", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        -- Three drives each on wide roads at 0.001 a tile (spread 0.0001) and narrow at 0.01 (0.001), in a context of 0.004 (0.001).
        Travel.fuel["Base.Car"] = { n = 6, mean = 0.004, m2 = 5e-6 }
        threeDrivesOn("wide", 0.001, 0.0001) threeDrivesOn("narrow", 0.01, 0.001)
        Route.clear() Route.legs = { leg(100, 900) }
        local c = car()
        c.fuel, c.capacity = 5, 20
        -- On the wide road: the old way (the road under the car prices the whole route) said 1000 * 0.001 = 1 needed, "fits".
        place(c, 0, 100)
        drive(c, 2, 100, 0)
        eq(seen(c).road, "wide")
        local a = Vehicles.assess(c.driver, 1000)
        near(a.need.est, 9.1, 1e-9, "(100 * 0.001 + 900 * 0.01)") near(a.need.lo, 1000 * (0.0091 - 0.00091), 1e-9) near(a.need.hi, 1000 * (0.0091 + 0.00091), 1e-9)
        eq(a.state, "short", "5 is under the low end 8.19")
        -- The same on the narrow road: nothing changes with the road under the car, so nothing flips at a change of class.
        place(c, 2000, 100)
        drive(c, 2, 100, 0)
        eq(seen(c).road, "narrow")
        local b = Vehicles.assess(c.driver, 1000)
        eq(b.state, "short") near(b.need.est, a.need.est, 1e-12) near(b.need.lo, a.need.lo, 1e-9)
        -- The panels' stamp is the vehicle and the tank, not the road: 5 of 20 is 25 per cent.
        eq(Vehicles.stamp(c.driver), "7:Base.Car:25")
        local l = lines(a)
        eq(l.lines[#l.lines], "fuelScopeRoad(roadClass_wide(), roadClass_narrow())")
        -- Part of the route on no road: 2000 tiles to go with 1000 of them on the legs' roads (100 wide, 900 narrow): the other 1000 are at the any-road
        -- rate 0.004, and the row says so with the share: 1000 / 2000 = 50%.
        a = Vehicles.assess(c.driver, 2000)
        near(a.need.est, 100 * 0.001 + 900 * 0.01 + 1000 * 0.004, 1e-9)
        l = lines(a)
        eq(l.lines[#l.lines], "fuelScopeRest(roadClass_wide(), roadClass_narrow(),50%)")
        eq(words("fuelScopeRest", "wide, narrow", "50%"), "Priced by the roads ahead: drives on wide, narrow roads, 50% of it on any road")
        Travel.fuel["Base.Car"] = nil
        Route.clear()
    end)
end)

test("the scope line claims road pricing only where roads carry the price", function()
    local function scope(sc) return Fuel.scope({ from = "context", scope = sc }, say) end
    local used, fell = { { class = "wide", drives = 3 } }, { { class = "narrow", drives = 1 } }
    eq(scope({ used = used, fell = {}, baseShare = 0.996, need = 3 }).line, "fuelScopeAnyRoad()", "100% at the any-road rate: no road pricing is claimed")
    eq(scope({ used = used, fell = fell, baseShare = 0.996, need = 3 }).line, "fuelScopeFew(roadClass_narrow())", "classes that fell back, the used ones next to nothing")
    eq(scope({ used = used, fell = {}, baseShare = 0.994, need = 3 }).line, "fuelScopeRest(roadClass_wide(),99%)", "99% is still said as it is")
    eq(scope({ used = used, fell = fell, baseShare = 0.4, need = 3 }).line, "fuelScopeMixed(roadClass_wide(),roadClass_narrow(),40%)", "the mixed line says the share too")
    eq(words("fuelScopeMixed", "wide", "narrow", "40%"), "Priced by the roads ahead: drives on wide roads, 40% of it on any road (narrow)")
    eq(words("fuelScopeAnyRoad"), "Priced at the rate of any road: next to none of the way is on a class with enough drives")
end)

test("the priced route is worked out again only when what it rests on changes: not on every frame the panel draws", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        Travel.fuel["Base.Car"] = { n = 6, mean = 0.004, m2 = 5e-6 }
        threeDrivesOn("wide", 0.001, 0.0001)
        Route.clear() Route.legs = { leg(1000, 0) }
        local c = car()
        local mixes, priced = 0, 0
        local mix, price = Route.mix, Travel.priceRoute
        Route.mix = function(...) mixes = mixes + 1 return mix(...) end
        Travel.priceRoute = function(...) priced = priced + 1 return price(...) end
        local ok, why = pcall(function()
            for _ = 1, 50 do Vehicles.assess(c.driver, 1000) end
            eq(mixes, 1, "fifty frames, one mix") eq(priced, 1)
            for _ = 1, 10 do Vehicles.assess(c.driver, 1003) end
            eq(mixes, 1, "within 5 tiles")
            Vehicles.assess(c.driver, 990)
            eq(mixes, 2, "ten tiles driven")
            Travel.addFuel("Base.Car", 0.004)
            Vehicles.assess(c.driver, 990)
            eq(mixes, 3, "a sample learned")
            Route.version = Route.version + 1
            Vehicles.assess(c.driver, 990)
            eq(mixes, 4, "the route changed")
            Route.legs[1].timed.done = false
            Route.legs[1].waiting = true
            Vehicles.assess(c.driver, 990)
            eq(mixes, 4, "a leg still being worked out: no mix is asked for")
        end)
        Route.mix, Travel.priceRoute = mix, price
        if not ok then error(why, 0) end
        Travel.fuel["Base.Car"] = nil
        Route.clear()
    end)
end)

test("the cold start keeps its wording: one estimate and unsure, counted by the drives the context has", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        Route.clear() Route.legs = { leg(1000, 0) }
        local c = car()
        -- One drive on a wide road (0.0045454 a tile): one estimate in the context (the vehicle alone, since no load is carried).
        drive(c, 14, 100, 0.1)
        local a = Vehicles.assess(c.driver, 1000)
        eq(a.need.lo, nil, "one drive has no spread") eq(a.from, "vehicle") eq(a.n, 1)
        local l = lines(a)
        -- Needs 1000 * 0.1 / 22 = 4.545 units of the 20; the tank holds 10 - 14 * 0.1 = 8.6: enough for the one estimate, no verdict.
        eq(a.state, "estimate") eq(l.title, "fuelTitleEstimate()") eq(l.lines[2], "fuelNoRange(1,3)", "the cold-start line is as it was")
        eq(l.lines[3], "fuelScopeFew(roadClass_wide())", "and the scope after it")
        -- The tank under the estimate is unsure, never may-not-reach.
        c.fuel = 3
        a = Vehicles.assess(c.driver, 1000)
        eq(a.state, "unsure") eq(lines(a).title, "fuelTitleUnsure()") eq(lines(a).tone, "maybe")
        -- No route worked out into legs: nothing is claimed of any road, and the row is as it was before the classes.
        Route.clear()
        a = Vehicles.assess(c.driver, 1000)
        eq(a.scope, nil) for _, line in ipairs(lines(a).lines) do eq(string.find(line, "fuelScope", 1, true), nil) end
    end)
end)

test("the road classes' fuel is saved in a file of its own, rows that are only ever read as road rows, within a limit that lets the oldest go", function()
    Travel.load({}) Travel.RoadFuel.reset()
    local RoadFuel = Travel.RoadFuel
    -- Three drives, 4, 5 and 6 units over 1000 tiles: 0.004, 0.005, 0.006.
    for i, fuel in ipairs({ 4, 5, 6 }) do RoadFuel.add("Car|tow:Trailer|heavy", "main", fuel, 1000, i) end
    eq(RoadFuel.dirty, true)
    local rows = RoadFuel.rows()
    eq(#rows, 1) eq(rows[1].key, "Car|tow:Trailer|heavy|road:main") eq(rows[1].n, 3, "drives") near(rows[1].mean, 0.005, 1e-12) near(rows[1].m2, 0.000002, 1e-12, "sum of squares: 1e-6 + 1e-6")
    RoadFuel.load(rows)
    eq(RoadFuel.dirty, false) eq(RoadFuel.get("Car|tow:Trailer|heavy", "main").n, 3)
    eq(RoadFuel.accept({ t = "fuel", key = "Car", n = 3, mean = 0.001, m2 = 0 }), nil, "a context row of travel.txt is not a road row")
    eq(RoadFuel.accept({ t = "fuel", key = "Car|road:wide", n = 3, mean = -1, m2 = 0 }), nil) eq(RoadFuel.accept({ t = "fuel", key = "Car|road:wide", n = 99, mean = 1, m2 = 0 }), nil)
    eq(RoadFuel.accept({ t = "eta", key = "Car|road:wide", n = 3, mean = 1, m2 = 0 }), nil) eq(RoadFuel.accept({ t = "fuel", key = 5, n = 3, mean = 1, m2 = 0 }), nil)
    -- The Game keeps it with the world, in the file "roadfuel".
    local found
    for _, k in ipairs(Game.KEPT) do if k.name == "roadfuel" then found = k end end
    eq(found ~= nil and found.module, RoadFuel) eq(type(found.module.accept), "function") eq(type(found.module.reset), "function")
    -- The drive in progress is in what is written: the file is what a later session reads.
    RoadFuel.reset()
    RoadFuel.add("Car", "wide", 1, 1000, 1) RoadFuel.add("Car", "wide", 3, 1000, 2)
    eq(RoadFuel.rows()[1].n, 2) near(RoadFuel.rows()[1].mean, 0.002, 1e-12)
    -- At most ROAD_CONTEXTS: when one more is wanted the least recently learned is let go, and the add says which.
    RoadFuel.reset()
    for i = 1, Travel.ROAD_CONTEXTS do RoadFuel.add("C" .. i, "wide", 1, 1000, 1) end
    RoadFuel.add("C1", "wide", 2, 1000, 2)
    local s, gone = RoadFuel.add("Extra", "wide", 1, 1000, 1)
    eq(gone, "C2|road:wide", "C1 was learned again, so C2 is the oldest") eq(RoadFuel.get("C2", "wide"), nil) eq(RoadFuel.get("C1", "wide").n, 2) eq(s.n, 1)
    eq(#RoadFuel.rows(), Travel.ROAD_CONTEXTS, "still at the limit")
    local _, none = RoadFuel.add("C3", "wide", 1, 1000, 2)
    eq(none, nil, "a context that is there lets none go")
    local big = {}
    for i = 1, Travel.ROAD_CONTEXTS + 5 do big[i] = { t = "fuel", key = "D" .. i .. "|road:wide", n = 1, mean = 0.001, m2 = 0 } end
    RoadFuel.load(big)
    eq(#RoadFuel.rows(), Travel.ROAD_CONTEXTS, "loading keeps no more than the limit")
    RoadFuel.reset()
    eq(#RoadFuel.rows(), 0)
end)

test("what is let go survives a save and a load: the rows are written oldest first, so the same one goes after a reload", function()
    local RoadFuel = Travel.RoadFuel
    RoadFuel.reset()
    for i = 1, Travel.ROAD_CONTEXTS do RoadFuel.add("C" .. i, "wide", 1, 1000, 1) end
    RoadFuel.add("C1", "wide", 2, 1000, 2)
    -- Oldest first: C2 to C400, then C1 learned again.
    local rows = RoadFuel.rows()
    eq(rows[1].key, "C2|road:wide") eq(rows[#rows].key, "C1|road:wide") eq(rows[#rows - 1].key, "C400|road:wide")
    local Files = require "SecondNature/Map/Files"
    eq(Files.save("roadfuel", rows), true)
    local read = Files.load("roadfuel", RoadFuel.accept)
    eq(#read, Travel.ROAD_CONTEXTS) eq(read[1].key, "C2|road:wide", "the order is kept by the file")
    RoadFuel.load(read)
    local _, gone = RoadFuel.add("Extra", "wide", 1, 1000, 1)
    eq(gone, "C2|road:wide", "after the reload the oldest still goes, not an arbitrary one")
    RoadFuel.reset()
end)

test("the English these tests quote is what the mod's translation file says", function()
    if not T.isPlain then T.skip("plain Lua only: reads the translation file") end
    local file = assert(io.open("mods/SecondNature/common/media/lua/shared/Translate/EN/UI.json", "r"))
    local file_ = Json.decode(file:read("*a"))
    file:close()
    local n = 0
    for id, text in pairs(english) do
        eq(file_["UI_SecondNature_map_" .. id], text, id) n = n + 1
    end
    eq(n > 10, true)
end)

T.finish()
