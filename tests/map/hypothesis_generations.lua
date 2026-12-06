-- Pure fallback contracts; expected ratios below follow PRD 11.2/11.3 by hand. The files the support is kept in (the revisit
-- file and its sidecar) are Map/Files over the core Store: a row the accept function refuses is counted as damaged and the rest
-- is read; the core keeps the refused line aside when the file is next written (tests/core/data/store.lua).
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
local test, eq, near = T.test, T.eq, T.near
local H = require "SecondNature/Map/Hypotheses"
local R = require "SecondNature/Map/Revisit"
local Json = require "SecondNature/Core/Lang/Json"
local Files = require "SecondNature/Map/Files"
local Store = require "SecondNature/Core/Data/Store"
local Owner = require "SecondNature/Core/Data/Owner"
T.quietLog()
local game = T.installGame()
-- The world's key is the core's to settle (tests/core/data/owner.lua); here it is given.
Owner.world = function() return "sp-test" end
-- Writes a file twice more: the first goes over the older copy, the second over the copy that holds the refused row, which the core Store keeps aside
-- first (the damaged file) rather than lose it.
local function writeOver(name)
    for _ = 1, 2 do
        if not Files.save(name, {}) then return false end
    end
    return true
end
-- The disk's name of the copies of a file of the world.
local function copyPath(name, which) return Store.root .. Files.path(name) .. "." .. which .. ".txt" end
local function asidePath(name) return Store.root .. Files.path(name) .. ".damaged.txt" end
-- The text of the newest copy a save wrote (a save writes the copy that is not the newest: a first one is "a", a second "b").
local function newest(name, saves) return copyPath(name, saves % 2 == 1 and "a" or "b") end

test("elapsed windows count every opportunity, excluding l and including u", function()
    eq(H.opportunities(24, 0, 0, 24), 1)
    eq(H.opportunities(24, 0, 24, 48), 1)
    eq(H.opportunities(24, 6, 6, 54), 2)
    eq(H.opportunities(24, 6, 7, 29), 0)
    local h = H.new()
    H.observe(h, 0, 48, true)
    -- Two opportunities: P(Y)=1-(1/2)^2*(19/20)=61/80.
    -- Prior alias/never = (1/32)/(1/8)=1/4; never likelihood=1/20.
    near(h.phase[1] / h.never, 61 / 16, 1e-10)
end)

test("phase alternatives retain their own support across inspections", function()
    local h = H.new()
    H.observe(h, 0, 24, true)
    -- Period 48: phases 0 and 36 have no tick, phases 12 and 24 have one.
    -- One tick gives 1-(1/2)*(19/20)=21/40, no tick gives 1/20.
    near(h.phase[6] / h.phase[5], 21 / 2, 1e-10)
    near(h.phase[6], h.phase[7], 1e-10, "aliases with equal windows stay equal")
    near(h.never / h.other, 1 / 6, 1e-10, "stray 1/20 versus residual 3/10")
    H.observe(h, 24, 48, false)
    -- Now phase 0 ticks and phase 12 does not. Negative likelihood ratio= (19/20)/(19/40)=2.
    near(h.phase[6] / h.phase[5], 21, 1e-10)
end)

test("duration-only calls marginalize unknown phase and retain multiple opportunities", function()
    local h = H.new()
    H.observe(h, 48, true)
    near(h.phase[1] / h.never, 61 / 16, 1e-10)
    local n = h.n
    H.observe(h, 5, 4, true)
    eq(h.n, n, "reversed clocks supply no evidence")
end)

local function edge(h, last)
    for i = 1, #h.phase do h.phase[i] = 0 end
    local k = last and #h.c or 1
    for j = 1, H.PHASES do h.phase[(k - 1) * H.PHASES + j] = 0.2 end
    h.never, h.other, h.n = 0.1, 0.1, 10
end

test("boundary support expands outward and refines inward within 128 aliases", function()
    for _, last in ipairs({ false, true }) do
        local h = H.new()
        edge(h, last)
        H.observe(h, 0, 0, false)
        if last then eq(h.c[#h.c], 1440) eq(h.c[#h.c - 2], 528)
        else eq(h.c[1], 12) eq(h.c[3], 36) end
        for _ = 1, 40 do edge(h, last) H.observe(h, 0, 0, false) end
        eq(#h.c, H.MAX_PERIODS)
        eq(#h.phase, 128)
        edge(h, last)
        eq(H.range(h), nil, "a hard boundary never becomes the answer")
        local sum = h.never + h.other
        for _, w in ipairs(h.phase) do sum = sum + w end
        near(sum, 1, 1e-10)
    end
end)

test("fallback generations survive serialization, separate A B A and let the oldest go", function()
    R.reset()
    R.noteWorld({ maps = "A" })
    R.noteRules({ maxItems = 5 })
    R.weigh(0, 24, true)
    local first = R.hypothesis()
    R.noteRules({ maxItems = 6 }) R.weigh(24, 48, false)
    R.noteRules({ maxItems = 5 })
    eq(R.hypothesis().n, 0)
    R.weigh(48, 72, true)
    eq(first.n, 1)
    local oldId = R.Mechanics.entries[1].id
    local rows, mechanics = R.rows(), Json.decode(Json.encode(R.Mechanics.rows()))
    R.load(rows) R.Mechanics.load(mechanics)
    eq(R.hypo.n, 1, "loaded current support is available to the existing wording caller")
    eq(R.hypothesis().n, 1)
    R.noteWorld({ maps = "B" }) eq(R.hypothesis().n, 0)
    R.noteWorld({ maps = "C" }) R.weigh(72, 96, false)
    eq(#R.Mechanics.entries, R.MOST_HYPOTHESES)
    for _, entry in ipairs(R.Mechanics.entries) do eq(entry.id == oldId, false) end
    local step, out = R.Mechanics.rowsJob()
    R.weigh(96, 120, true)
    while not step() do end
    eq(out.rows[#out.rows].h.n, 1, "save snapshot does not change under observation")
end)

test("invalid saved phase support is refused rather than made into a default", function()
    R.reset() R.weigh(0, 24, true)
    local row = R.Mechanics.rows()[1]
    eq(R.Mechanics.accept(row), row)
    row.h.phase[1] = -1
    eq(R.Mechanics.accept(row), nil)
end)
test("expanded support loads without trusting the derived legacy shares", function()
    game.files = {}
    -- Two periods, four phases each: eight shares of 1/16 plus never/other
    -- at 1/4 each. The legacy summary is therefore 1/4 for each of 24, 48,
    -- never and other, with zero support for the other four legacy periods.
    for _, w in ipairs({ false, "bad", { 99 } }) do
        R.reset()
        local row = { id = "?/s0/w0", proof = "[]", h = { n = 2, c = { 24, 48 },
            phase = { 1/16, 1/16, 1/16, 1/16, 1/16, 1/16, 1/16, 1/16 }, never = 1/4, other = 1/4 } }
        if w then row.h.w = w end
        eq(Files.save("mechanics", { row }), true)
        local rows, damaged = Files.load("mechanics", R.Mechanics.accept)
        eq(damaged, false) eq(#rows, 1)
        R.Mechanics.load(rows)
        local h = R.hypothesis()
        eq(h.n, 2)
        for i = 1, 8 do eq(h.w[i], (i == 1 or i == 2 or i == 7 or i == 8) and 1/4 or 0) end
        eq(#R.Mechanics.rows(), 1, "loaded support can be saved again")
    end
    local bad = { id = "?/s0/w0", proof = "[]", h = { n = 2, c = { 24, 48 },
        phase = { -1, 0, 0, 0, 0, 0, 0, 0 }, never = 1/4, other = 1/4 } }
    eq(Files.save("mechanics", { bad }), true)
    local rows, damaged = Files.load("mechanics", R.Mechanics.accept)
    eq(damaged, true) eq(#rows, 0)
    -- The refused row is kept, whole, when the file is written over.
    eq(writeOver("mechanics"), true)
    local saved = game.files[asidePath("mechanics")]
    assert(saved and string.find(saved, Json.encode(bad), 1, true), "rejected phase data is preserved in the damaged file")
    R.Mechanics.load(rows)
end)

test("a saved row with a hole in a list is set aside as damaged, and loading goes on", function()
    game.files = {}
    R.reset()
    -- By hand: two periods (24, 48) need 2 and 2 x 4 = 8 entries; a null where the second phase weight is leaves a hole that
    -- the sum of the others (0 + 0.5 + 0.5 = 1) does not show. The same for a hole among three periods.
    local cases = {
        { id = "?/s0/w0", h = { n = 2, c = { 24, 48 }, phase = { 0, 0, 0, 0, 0, 0, 0, 0 }, never = 0.5, other = 0.5 },
          from = '"phase":[0,0,', to = '"phase":[0,null,' },
        { id = "?/s0/w0", h = { n = 2, c = { 24, 48, 72 }, phase = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, never = 0.5, other = 0.5 },
          from = '"c":[24,48,', to = '"c":[24,null,' },
    }
    for _, case in ipairs(cases) do
        local row = { id = case.id, proof = "[]", h = case.h }
        eq(R.Mechanics.accept(row), row, "whole, it is accepted")
        game.files = {}
        eq(Files.save("mechanics", { row }), true)
        local path = copyPath("mechanics", "a")
        local at = string.find(game.files[path], case.from, 1, true)
        assert(at, "the place for the hole: " .. case.from)
        game.files[path] = string.sub(game.files[path], 1, at - 1) .. case.to .. string.sub(game.files[path], at + #case.from)
        local rows, damaged = Files.load("mechanics", R.Mechanics.accept)
        eq(damaged, true, case.to) eq(#rows, 0, case.to)
        R.Mechanics.load(rows)
        eq(#R.Mechanics.entries, 0, case.to)
        eq(writeOver("mechanics"), true)
        assert(game.files[asidePath("mechanics")] and string.find(game.files[asidePath("mechanics")], case.to, 1, true), "the damaged row is kept aside: " .. case.to)
    end
end)

test("a row carries the proof the pairing compares, the count of each scope the support may have learned from", function()
    R.reset()
    -- One weighed scope (?|mp, 1 revisit) and one not (168/5/0|mp, 3: rules that were read, so no fallback). By byte order "1" comes before "?".
    R.scores["?|mp"] = { n = 1, brier = 0, base = 0, buildings = {}, windows = {}, nb = 0, nw = 0 }
    R.scores["168/5/0|mp"] = { n = 3, brier = 0, base = 0, buildings = {}, windows = {}, nb = 0, nw = 0 }
    eq(R.observe("?|mp|kitchen|1", "b", 10, true), "counted")
    R.weigh(0, 48, true)
    local row = R.Mechanics.rows()[1]
    eq(row.proof, '[["?|mp",2]]', "the weighed scope with its two revisits; the scope of read rules is no part of it")
    -- A row read back with that proof pairs on the same counts.
    R.Mechanics.load({ { id = row.id, h = row.h, proof = row.proof } })
    eq(R.Mechanics.entries[1].id, row.id)
end)

test("a row is checked on the scopes the support weighs, those whose interval could not be read", function()
    local function scope(n) return { n = n, brier = 0, base = 0, buildings = {}, windows = {}, nb = 0, nw = 0 } end
    local h = { n = 2, c = { 24, 48 }, phase = { 0, 0, 0, 0, 0, 0, 0, 0 }, never = 0.5, other = 0.5 }
    local proof = '[["?|mp",2]]'
    -- A revisit counted under rules that were read since: 168/5/0|mp is 4. Not a scope the support weighs: still paired.
    R.reset() R.scores["?|mp"], R.scores["168/5/0|mp"] = scope(2), scope(4)
    R.Mechanics.load({ { id = "?/s0/w0", h = h, proof = proof } })
    eq(R.Mechanics.entries[1].id, "?/s0/w0")
    -- A fallback revisit counted since (?|mp 3): set aside.
    R.reset() R.scores["?|mp"], R.scores["168/5/0|mp"] = scope(3), scope(3)
    R.Mechanics.load({ { id = "?/s0/w0", h = h, proof = proof } })
    eq(R.Mechanics.entries[1].id, "unpaired/?/s0/w0")
    -- A fallback scope the proof does not list, with a revisit (nil/5/0|mp 1): set aside; with none, paired.
    R.reset() R.scores["?|mp"], R.scores["168/5/0|mp"], R.scores["nil/5/0|mp"] = scope(2), scope(3), scope(1)
    R.Mechanics.load({ { id = "?/s0/w0", h = h, proof = proof } })
    eq(R.Mechanics.entries[1].id, "unpaired/?/s0/w0")
    R.reset() R.scores["?|mp"], R.scores["168/5/0|mp"], R.scores["nil/5/0|mp"] = scope(2), scope(3), scope(0)
    R.Mechanics.load({ { id = "?/s0/w0", h = h, proof = proof } })
    eq(R.Mechanics.entries[1].id, "?/s0/w0")
end)

test("a null the decoder would drop, in a list or in a proof, sets the row aside as damaged", function()
    game.files = {}
    R.reset()
    -- By hand: [24,48,null] declares three periods, so 12 phase weights; the eight there fit two, which is all the decoder
    -- leaves. "[null]" declares one proof entry and decodes to none; [[a,1],null,[b,2]] declares three and has a hole.
    local whole = { id = "?/s0/w0", proof = "[]", h = { n = 2, c = { 24, 48 }, phase = { 0, 0, 0, 0, 0, 0, 0, 0 }, never = 0.5, other = 0.5 } }
    local cases = {
        { from = '"c":[24,48]', to = '"c":[24,48,null]' },
        { from = '"proof":"[]"', to = '"proof":"[null]"' },
        { from = '"proof":"[]"', to = '"proof":"[[\\"?|mp\\",0],null,[\\"x|mp\\",0]]"' },
        { from = '"proof":"[]"', to = '"proof":"["' },
        { from = '"proof":"[]"', to = '"proof":"[[\\"?|mp\\",0,7]]"' },
    }
    for _, case in ipairs(cases) do
        game.files = {}
        eq(Files.save("mechanics", { whole }), true)
        local path = copyPath("mechanics", "a")
        local at = string.find(game.files[path], case.from, 1, true)
        assert(at, "the place to plant: " .. case.from)
        game.files[path] = string.sub(game.files[path], 1, at - 1) .. case.to .. string.sub(game.files[path], at + #case.from)
        local rows, damaged = Files.load("mechanics", R.Mechanics.accept)
        eq(damaged, true, case.to) eq(#rows, 0, case.to)
        eq(writeOver("mechanics"), true)
        assert(game.files[asidePath("mechanics")] and string.find(game.files[asidePath("mechanics")], case.to, 1, true), "kept aside: " .. case.to)
    end
    -- The same row whole is read.
    game.files = {}
    eq(Files.save("mechanics", { whole }), true)
    local rows, damaged = Files.load("mechanics", R.Mechanics.accept)
    eq(damaged, false) eq(#rows, 1)
end)

T.finish()
