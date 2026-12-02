-- Pure fallback contracts; expected ratios below follow PRD 11.2/11.3 by hand.
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near
local H = require "KnoxAtlas/Hypotheses"
local R = require "KnoxAtlas/Revisit"
local Json = require "KnoxAtlas/Json"
T.quietLog()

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

test("legacy evidence is scoped only when knowable, never fabricated into phase evidence", function()
    local legacy = { t = "hypo", n = 12, w = { .125, .125, .125, .125, .125, .125, .125, .125 } }
    R.load({ legacy }) R.Mechanics.load(nil)
    eq(R.Mechanics.entries[1].id, "unknown legacy")
    eq(R.hypothesis().n, 0)
    R.load({ legacy, { t = "rules", epoch = 0, maxItems = 5 }, { t = "world", epoch = 0, maps = "A" } })
    R.Mechanics.load(nil)
    eq(string.sub(R.Mechanics.entries[1].id, 1, 7), "legacy/")
    eq(R.Mechanics.entries[1].h.n, 12)
    eq(R.hypothesis().n, 0, "old marginal shares are not phase observations")
    R.load({ legacy, { t = "rules", epoch = 0, serial = 2 }, { t = "world", epoch = 0, maps = "A" } })
    R.Mechanics.load(nil)
    eq(R.Mechanics.entries[1].id, "unknown legacy", "past changes may have mixed the old accumulator")
end)

test("invalid saved phase support is refused rather than made into a default", function()
    R.reset() R.weigh(0, 24, true)
    local row = R.Mechanics.rows()[1]
    eq(R.Mechanics.accept(row), row)
    row.h.phase[1] = -1
    eq(R.Mechanics.accept(row), nil)
end)
test("expanded support loads without trusting the derived legacy shares", function()
    local Store = require "KnoxAtlas/Store"
    local files = {}
    T.installGame({ files = function() return files end })
    Store.open(100)
    -- Two periods, four phases each: eight shares of 1/16 plus never/other
    -- at 1/4 each. The legacy summary is therefore 1/4 for each of 24, 48,
    -- never and other, with zero support for the other four legacy periods.
    for _, w in ipairs({ false, "bad", { 99 } }) do
        R.reset()
        local row = { id = "?/s0/w0", proof = "{}", h = { n = 2, c = { 24, 48 },
            phase = { 1/16, 1/16, 1/16, 1/16, 1/16, 1/16, 1/16, 1/16 }, never = 1/4, other = 1/4 } }
        if w then row.h.w = w end
        Store.save("mechanics", { row })
        local rows, damaged = Store.load("mechanics", R.Mechanics.accept)
        eq(damaged, false) eq(#rows, 1)
        R.Mechanics.load(rows)
        local h = R.hypothesis()
        eq(h.n, 2)
        for i = 1, 8 do eq(h.w[i], (i == 1 or i == 2 or i == 7 or i == 8) and 1/4 or 0) end
        eq(#R.Mechanics.rows(), 1, "loaded support can be saved again")
    end
    local bad = { id = "?/s0/w0", h = { n = 2, c = { 24, 48 },
        phase = { -1, 0, 0, 0, 0, 0, 0, 0 }, never = 1/4, other = 1/4 } }
    Store.save("mechanics", { bad })
    local rows, damaged = Store.load("mechanics", R.Mechanics.accept)
    eq(damaged, true) eq(#rows, 0)
    local saved = files[Store.root .. Store.world .. "/mechanics.damaged.txt"]
    assert(saved and string.find(saved, Json.encode(bad), 1, true), "rejected phase data is preserved in Store's damaged file")
    R.Mechanics.load(rows)
end)

T.finish()
