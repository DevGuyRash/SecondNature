-- Exercise Controller with the real PracticeCare policy and explicit game-boundary doubles.
AutoMindfulContractHarnessOnly = true
if loadTest then loadTest("contracts.lua") else assert(loadfile("tests/contracts.lua"))() end
AutoMindfulContractHarnessOnly = nil
local T, C = AutoMindfulTest, AutoMindfulTest.controller
local Options = require "AutoMindful/Options"
local Facts = require "AutoMindful/WellnessFacts"
local PracticeCare = require "AutoMindful/PracticeCare"
local Q = ISTimedActionQueue
local originalProvider, originalOption = getModInfoByID, Options.practiceCare
local enabled, version = true, Facts.version
function getModInfoByID(id)
    if id == "LifestyleHobbies" and version then return {getModVersion=function() return version end} end
end
Options.practiceCare = function() return enabled end

local function head(p) return Q.getTimedActionQueue(p).queue[1] end
local function step(p)
    T.now = T.now + 250
    C.update(p)
end
local function count(p, kind)
    local n = 0
    for _, seen in ipairs(p.history) do if seen == kind then n = n + 1 end end
    return n
end
local function awaitHead(p, kind)
    for _ = 1, 24 do
        step(p)
        local status, action = C.status(p), head(p)
        assert(status.active, status.message)
        if action and action.Type == kind then return action end
        if action then
            assert(action.Type == "stand", "Expected " .. kind .. "; found " .. tostring(action.Type))
            action:perform()
        end
    end
    error("Did not admit " .. kind .. ": " .. C.status(p).message)
end
local function unchangedYogaCycle(p)
    local cycle = C.status(p).cycle
    local yoga = cycle.skills.yoga
    assert(cycle.lastCompleted == "meditation" and p.data.AutoMindfulLastCompleted == "meditation")
    assert(yoga.started == 0 and yoga.completed == 0 and yoga.positiveXPGains == 0 and yoga.hoursWithoutXP == 0,
        "The optional Yoga course must not enter the training ledger")
end
local function survivor()
    local p = T.playerNew()
    p.meditation, p.xp, p.yoga = 5, 510, {10, 0, 0}
    p.values.BOREDOM, p.fixtureYogaRelief = 46, 28
    p.data.AutoMindfulLastCompleted = "meditation"
    function p:getPrimaryHandItem() return self.fixtureHeldItem end
    function p:getSecondaryHandItem() return nil end
    return p
end
local function start(p)
    assert(C.start(p, "both", false))
end
local function startYogaCare(p)
    start(p)
    local action = awaitHead(p, "Yoga")
    assert(C.status(p).phase == "practice-care" and action.autoMindfulOwner and p.nativeHead == action.action)
    assert(action.begins == 1 and #p.cards == 0)
    unchangedYogaCycle(p)
    return action
end

-- Model an actual menu's unconditional clear, then its separate native action.
-- A capped native skill may change comfort, not XP. The mock changes the stat
-- only inside natural perform so the controller must read a real fixture delta.
local originalMenus = {}
for _, kind in ipairs({"Yoga", "Meditation"}) do
    local option = ZenWellnessContextMenu.Options[kind]
    local onAction = option.onAction
    originalMenus[kind] = onAction
    function option.onAction(world, self, p)
        assert(not head(p) and not p.nativeHead, "A native menu clear must never reach another action")
        assert(p:isSitOnGround() == (kind == "Meditation"), "Native posture changed before dispatch")
        assert(not self.canPerform(p), "A stale Lifestyle eligibility check reached native dispatch")
        Q.clear(p)
        if kind ~= "Yoga" then return onAction(world, self, p) end
        Q.add(T.action(p, "Yoga", function()
            p.fixtureYogaEffects = (p.fixtureYogaEffects or 0) + 1
            p.values.BOREDOM = math.max(0, p.values.BOREDOM - p.fixtureYogaRelief)
        end))
    end
end


-- Relief practice ends when the need it was started for is met. Yoga's early
-- stop costs XP, so it finishes its set while Yoga is being trained (Train Both
-- here) and stops at once otherwise (Meditation mode). Boredom 46 starts it;
-- at Yoga rank 10 the trigger is 25, so 10 means the need is met.
local function yogaCourse(mode, level, gained)
    local p = survivor()
    p.sitting = true
    assert(C.start(p, mode, false))
    local action = awaitHead(p, "Yoga")
    assert(C.status(p).phase == "practice-care")
    action.skillLevel, action.gainedXP = level, gained -- what Lifestyle's reduceXP reads
    p.values.BOREDOM = 10
    for _ = 1, 4 do step(p) end
    return p, action
end
do
    local p, yoga = yogaCourse("meditation", 5, 10)
    assert(yoga.stopped and not yoga.autoMindfulFinished, "Need met: the relief Yoga is stopped, not run to the end")
    C.stop(p)
    print("PASS relief Yoga stops when its need is met outside Yoga training")
end
do
    local p, yoga = yogaCourse("both", 5, 10)
    assert(not yoga.stopped and head(p) == yoga, "Train Both trains Yoga: the set is finished to keep its XP")
    C.stop(p)
    print("PASS relief Yoga finishes its set while Yoga is trained and stopping would cost XP")
end
do
    -- LSYogaAction reduceXP returns early at level 10, and with no XP gained yet: stopping is free.
    local p, yoga = yogaCourse("both", 10, 10)
    assert(yoga.stopped, "Level 10: stopping costs nothing, so it stops")
    C.stop(p)
    p, yoga = yogaCourse("both", 5, 0)
    assert(yoga.stopped, "No XP gained yet: stopping costs nothing, so it stops")
    C.stop(p)
    print("PASS relief Yoga stops at once when stopping is free")
end
do
    local PC = require "AutoMindful/PracticeCare"
    assert(PC.endsWhenMet({kind="meditation", need="boredom"}, true) and PC.endsWhenMet({kind="yoga", need="stress"}, false))
    assert(not PC.endsWhenMet({kind="yoga", need="stress"}, true), "Yoga trained: finish the set")
    assert(not PC.endsWhenMet({kind="yoga", need="training"}, false) and not PC.endsWhenMet({kind="meditation", need="mindfulness"}, false)
        and not PC.endsWhenMet({kind="yoga", need="boredom", strictTier={}}, false)
        and not PC.endsWhenMet({kind="yoga", need="boredom", hungerPrerequisite=true}, false))
    print("PASS only relief sessions end when met")
end

for kind, onAction in pairs(originalMenus) do ZenWellnessContextMenu.Options[kind].onAction = onAction end
getModInfoByID, Options.practiceCare = originalProvider, originalOption
print("RELIEF END PASS 4 cases; explicit game-boundary doubles, not native gameplay evidence")
