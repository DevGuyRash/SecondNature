-- The turn chooser over any number of entries. Expected picks are worked out by hand from the policies in the
-- plan's section 4.2: take turns (round robin after the last completed), behind first, nearest to done, one after
-- another; and an entry whose gate is closed keeps its turn while another runs.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. (package.path or "")
local Cycle = require "SecondNature/Autopilot/TrainingCycle"

local function entry(id, level, fraction, eligible, needed)
    return {id = id, needed = needed ~= false, eligible = eligible ~= false, progress = {level = level, fraction = fraction}}
end
local count = 0
local function test(name, run) run(); count = count + 1; print("PASS " .. name) end
local function is(plan, id, reason, owed)
    assert(plan.id == id and plan.reason == reason and plan.owed == owed,
        tostring(plan.id) .. "/" .. tostring(plan.reason) .. "/" .. tostring(plan.owed))
end

test("take turns goes round the entries in order, wrapping, and starts with the first", function()
    local list = {entry("a", 1, 0), entry("b", 2, 0), entry("c", 3, 0)}
    is(Cycle.pick("alternate", nil, nil, list), "a", "ready")
    is(Cycle.pick("alternate", "a", nil, list), "b", "ready")
    is(Cycle.pick("alternate", "b", nil, list), "c", "ready")
    is(Cycle.pick("alternate", "c", nil, list), "a", "ready")
    list[2].needed = false
    is(Cycle.pick("alternate", "a", nil, list), "c", "ready")
end)

test("behind first and nearest to done compare level plus the fraction of the next, and tie into taking turns", function()
    local list = {entry("a", 4, 0.5), entry("b", 2, 0.9), entry("c", 7, 0.1)}
    is(Cycle.pick("lowest", "c", nil, list), "b", "ready")
    is(Cycle.pick("closest", "a", nil, list), "c", "ready")
    list = {entry("a", 3, 0.5), entry("b", 3, 0.5), entry("c", 8, 0)}
    is(Cycle.pick("lowest", "a", nil, list), "b", "ready") -- a tie for the lowest: the one after the last completed
    is(Cycle.pick("lowest", "b", nil, list), "a", "ready")
    list[3].progress = nil
    is(Cycle.pick("closest", "a", nil, list), "b", "ready") -- one level unknown: nothing to compare, so take turns
end)

test("one after another keeps to the first entry that still needs training", function()
    local list = {entry("a", 1, 0), entry("b", 2, 0), entry("c", 3, 0)}
    is(Cycle.pick("sequential", "a", nil, list), "a", "ready")
    list[1].needed = false
    is(Cycle.pick("sequential", "a", nil, list), "b", "ready")
end)

test("a closed gate keeps its turn: another runs, and the first runs when it opens, whatever the policy now prefers", function()
    local seen = 0
    for _, policy in ipairs({"alternate", "lowest", "closest", "sequential"}) do
        local a, b, c = entry("a", 1, 0, false), entry("b", 5, 0), entry("c", 9, 0)
        local list = {a, b, c}
        local plan = Cycle.pick(policy, nil, nil, list)
        if plan.preferred == "a" then
            seen = seen + 1
            assert(plan.reason == "fallback" and plan.owed == "a" and plan.id ~= "a", policy)
            local last, owed = Cycle.settle(nil, plan.owed, plan.id)
            assert(last == plan.id and owed == "a", "a fallback does not spend its turn")
            -- Now it opens, and the other entries' levels change: still its turn.
            a.eligible = true
            b.progress.level, c.progress.level = 0, 0
            is(Cycle.pick(policy, last, owed, list), "a", "ready", "a")
            last, owed = Cycle.settle(last, owed, "a")
            assert(last == "a" and owed == nil)
        end
    end
    assert(seen >= 3, "most policies prefer the first entry here: " .. seen)
end)

test("with nothing ready the preferred entry is blocked and still owed; with nothing needed it is complete", function()
    local list = {entry("a", 1, 0, false), entry("b", 2, 0, false)}
    local plan = Cycle.pick("alternate", nil, nil, list)
    assert(plan.id == nil and plan.reason == "blocked" and plan.preferred == "a" and plan.owed == "a")
    list[1].needed, list[2].needed = false, false
    assert(Cycle.pick("alternate", nil, nil, list).reason == "complete")
    assert(Cycle.pick("alternate", nil, nil, {}).reason == "complete")
end)

test("eligibility is asked only when needed, and inputs are never changed", function()
    local asked = 0
    local list = {entry("a", 1, 0), entry("b", 2, 0)}
    list[1].eligible = function() asked = asked + 1; return true end
    list[2].eligible = function() asked = asked + 10; return true end
    is(Cycle.pick("alternate", nil, nil, list), "a", "ready")
    assert(asked == 1, "only the chosen entry was asked: " .. asked)
    assert(type(list[1].eligible) == "function" and list[1].progress.level == 1)
    assert(Cycle.normalizePolicy("sequential") == "sequential" and Cycle.normalizePolicy("nope") == "alternate")
end)

print("PASS " .. count .. " plan cycle cases")
