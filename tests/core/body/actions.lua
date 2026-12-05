-- Body/Actions against the game's queue as ported in double.lua (the installed ISTimedActionQueue's order of events).
-- Expected values come from that queue's behaviour and the contract; the head-stop and handoff cases run against the
-- installed files in stock_actions.lua.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

S.game()
S.clock(1000)
local Base = D.stockQueue()
local Body = S.fresh "SecondNature/Core/Body/Body"
local Control = S.fresh "SecondNature/Core/Body/Control"
local Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
local Actions = S.fresh "SecondNature/Core/Body/Actions"

local player = D.player({ num = 0 })
local body = Body.of(player)
local timed = ISTimedActionQueue.getTimedActionQueue(player)

local function action(who, kind)
    local a = Base.new(who or player)
    a.Type = kind or "Thing"
    return a
end
local function finish(a) a:perform() end

-- queue ----------------------------------------------------------------------------------------------------------------
local first = action()
eq(Actions.queue(body, "logistics", first, "haul"), first, "the action is returned once the game queued it")
eq(first.secondNatureOwner.module, "logistics", "stamped with the module")
eq(first.secondNatureOwner.tag, "haul", "and the tag")
eq(timed.queue[1], first, "it is the head")
eq(Actions.busy(body, "logistics"), true, "the module has an action in the queue")
eq(Actions.busy(body, "autopilot"), false, "another module has none")
eq(Actions.busy(body), true, "any module has")
eq(Actions.foreign(body), nil, "nothing foreign yet")
eq(Actions.foreign(body, "autopilot"), first, "logistics' action is foreign to autopilot")
eq(Actions.foreign(body, "logistics"), nil, "but not to itself")
local theirs = action(nil, "PlayerAction")
ISTimedActionQueue.add(theirs)
eq(Actions.foreign(body), theirs, "an unstamped action is foreign to everyone")
eq(Actions.foreign(body, "logistics"), theirs, "and to the module")
finish(first)
eq(Actions.busy(body, "logistics"), false, "once performed it is not busy")
finish(theirs)
eq(#timed.queue, 0, "the queue is empty")
local ignored = action()
ignored.ignoreAction = true
eq(Actions.queue(body, "logistics", ignored), nil, "an action the game refuses (ignoreAction) is nil")
eq(Actions.queue(nil, "m", first), nil, "no body, nothing queued")

-- watch records what the game does to an action -------------------------------------------------------------------------
local watched = action()
local order = {}
function watched:start() order[#order + 1] = "start" end
function watched:perform() order[#order + 1] = "perform"; Base.perform(self) end
Actions.watch(watched, { start = function(a) order[#order + 1] = "hook-start" end,
    perform = function() order[#order + 1] = "hook-perform" end })
check(Actions.state(watched) ~= nil, "a watched action has a state")
eq(Actions.state(watched).started, nil, "not started yet")
ISTimedActionQueue.add(watched)
eq(table.concat(order, ","), "hook-start,start", "the handler runs before the game's start")
eq(Actions.state(watched).started, true, "started is recorded")
eq(type(Actions.state(watched).startedAt), "number", "with its time")
watched:perform()
eq(table.concat(order, ","), "hook-start,start,hook-perform,perform", "and before perform")
eq(Actions.state(watched).performed, true, "performed is recorded")
local calls = 0
local once = action()
Actions.watch(once)
Actions.watch(once, { stop = function() calls = calls + 1 end })
Actions.watch(once)
ISTimedActionQueue.add(once)
once:stop()
eq(calls, 1, "watching twice wraps once and each handler runs once")
eq(Actions.state(once).stopped, true, "stopped is recorded")
-- A server turned the transfer down, or it was never sent.
local sent = action()
sent.transactionId = 7
Actions.watch(sent)
isClient = function() return true end
isItemTransactionRejected = function(id) return id == 7 end
eq(Actions.rejected(sent), true, "a rejected transaction")
sent:stop()
eq(Actions.state(sent).rejected, true, "stop records the rejection")
isItemTransactionRejected = function() return false end
eq(Actions.rejected(sent), false, "an accepted one")
isClient = function() return false end
eq(Actions.rejected(sent), false, "off a server nothing is rejected")
sent.transactionId = nil
eq(Actions.rejected(sent), false, "no transaction, none rejected")
isClient, isItemTransactionRejected = nil, nil
ISTimedActionQueue.resetQueue(timed)

-- own: everything a callback queues is the module's -------------------------------------------------------------------------
local add = ISTimedActionQueue.add
local stranger = D.player({ num = 1 })
local a1, a2, other = action(), action(), action(stranger)
local ok, owned = Actions.own(body, "autopilot", function()
    ISTimedActionQueue.add(a1)
    ISTimedActionQueue.add(a2)
    ISTimedActionQueue.add(other)
end, "care")
eq(ok, true, "the callback ran")
eq(#owned, 2, "two actions were claimed")
eq(owned[1], a1, "in order")
eq(a2.secondNatureOwner.tag, "care", "stamped with the tag")
eq(other.secondNatureOwner, nil, "another character's action is not ours")
eq(ISTimedActionQueue.add, add, "queue.add is put back")
eq(Actions.state(a1).started, true, "the first started inside the call that queued it, already watched")
ISTimedActionQueue.resetQueue(timed)
ISTimedActionQueue.resetQueue(ISTimedActionQueue.getTimedActionQueue(stranger))
-- An action that arrives another way (addAfter) is claimed by the queue diff.
local head, later = action(), action()
ISTimedActionQueue.add(head)
ok, owned = Actions.own(body, "autopilot", function() ISTimedActionQueue.addAfter(head, later) end)
eq(owned[1], later, "an action added after another is claimed too")
ISTimedActionQueue.resetQueue(timed)
-- An action somebody else already stamped stays theirs.
local stamped = action()
stamped.secondNatureOwner = { module = "logistics" }
ok, owned = Actions.own(body, "autopilot", function() ISTimedActionQueue.add(stamped) end)
eq(stamped.secondNatureOwner.module, "logistics", "an existing stamp is kept")
eq(#owned, 0, "and not claimed")
ISTimedActionQueue.resetQueue(timed)
ok = Actions.own(body, "autopilot", function() error("boom") end)
eq(ok, false, "a throwing callback is reported")
eq(ISTimedActionQueue.add, add, "and queue.add is still put back")

-- captured: what a game routine would queue, not queued ---------------------------------------------------------------------
local c1, c2 = action(), action()
local list = Actions.captured(function() ISTimedActionQueue.add(c1); ISTimedActionQueue.add(c2) end)
eq(#list, 2, "both actions were taken")
eq(list[2], c2, "in order")
eq(#timed.queue, 0, "none was queued")
eq(ISTimedActionQueue.add, add, "add is restored")
local failed, why = Actions.captured(function() error("no") end)
eq(failed, nil, "a routine that failed gives nil")
check(why ~= nil, "and why")
eq(ISTimedActionQueue.add, add, "add is restored after a failure")

-- seconds: ticks at the engine's 48 a second -------------------------------------------------------------------------------------
eq(Actions.seconds({ maxTime = 96 }), 2, "96 ticks are two seconds at 48 a second")
eq(Actions.seconds({ maxTime = 48 }), 1, "48 ticks are one")
eq(Actions.seconds({ maxTime = 100, adjustMaxTime = function(self, t) return t + 44 end }), 3, "the action's own adjustment, as the game applies it")
eq(Actions.seconds({ maxTime = 1, adjustMaxTime = function() error("x") end }), 1 / 48, "a one-tick action is not adjusted")
eq(Actions.seconds({ maxTime = 96, adjustMaxTime = function() error("x") end }), 2, "an adjustment that throws is skipped")
eq(Actions.seconds({}), 0, "no length is instant")
eq(Actions.seconds({ maxTime = -1 }), math.huge, "the game's until-finished (-1) has no length known")
eq(Actions.seconds(nil), 0, "no action, no time")

-- preview: a game function under a temporary environment ----------------------------------------------------------------------
local function game() return "stock" end
client = game
local temp = function() return "local" end
local r1, r2, r3 = Actions.preview(function() return client() end, { client = temp })
eq(r1, true, "the call worked")
eq(r2, "local", "the function saw the temporary global")
eq(client(), game(), "and the global is restored")
local ok2, err = Actions.preview(function() error("bad") end, { client = temp })
eq(ok2, false, "an error is returned")
eq(client, game, "and the environment restored after it")
local pass = { Actions.preview(function(a, b) return a, nil, b end, {}, 1, 2) }
eq(pass[2], 1, "arguments pass through")
eq(pass[4], 2, "and results keep their holes")
-- The original, not a wrapper: a hook on the owner is not in the preview's way.
local owner = { build = function() return client() end }
Hooks.wrap("tester", owner, "build", function(nextFn) return "wrapped" end)
eq(owner.build(), "wrapped", "the hook is installed")
eq(select(2, Actions.preview({ owner, "build" }, { client = temp })), "local", "preview {owner, name} runs the original under the hook")
eq(Actions.preview(nil, {}), false, "nothing to run")
client = nil

-- sharedActions --------------------------------------------------------------------------------------------------------------
eq(Actions.sharedActions(), true, "off a server the shared actions are the mod's own")
isClient = function() return true end
eq(Actions.sharedActions(), false, "on a server that does not list the mod")
getActivatedMods = function() return { contains = function(_, id) return id == "SecondNature" end } end
eq(Actions.sharedActions(), true, "on a server that lists the mod")
getActivatedMods = function() return { contains = function(_, id) return id == "Other" end } end
eq(Actions.sharedActions(), false, "not another mod's listing")
isClient, getActivatedMods = nil, nil

-- clearOwn: own actions only, unless the module holds the body for clearing ------------------------------------------------------
local function setup()
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    local mineHead, mineWait, foreignWait = action(), action(), action(nil, "Foreign")
    Actions.queue(body, "autopilot", mineHead)
    Actions.queue(body, "autopilot", mineWait)
    ISTimedActionQueue.add(foreignWait)
    return mineHead, mineWait, foreignWait
end
local mineHead, mineWait, foreignWait = setup()
eq(Actions.clearOwn(body, "autopilot"), true, "cleared")
eq(#timed.queue, 1, "one action left")
eq(timed.queue[1], foreignWait, "the player's own")
eq(foreignWait.cancelled, nil, "never cancelled")
eq(mineWait.cancelled, 1, "the module's waiter got forceCancel")
eq(foreignWait:isStarted(), true, "the successor then began (the stock queue starts the next head)")
-- With the body claimed for clearing, everything goes (Defense taking over).
mineHead, mineWait, foreignWait = setup()
Control.claim(body, "defense", "defense", "fighting", { clears = true })
eq(Actions.clearOwn(body, "defense"), true, "cleared")
eq(#timed.queue, 0, "everything is cleared")
eq(foreignWait.cancelled, 1, "the player's own waiter included")
Control.release(body, "defense")
-- A claim without the allowance clears only its own.
mineHead, mineWait, foreignWait = setup()
Control.claim(body, "defense", "defense", "fighting")
Actions.queue(body, "defense", action(), "d")
Actions.clearOwn(body, "defense")
eq(foreignWait.cancelled, nil, "the player's waiter survives a claim that does not allow clearing")
Control.release(body, "defense")
-- The head is somebody else's: only own waiters behind it go, the head is never touched.
ISTimedActionQueue.resetQueue(timed)
player.s.native = nil
local theirHead = action(nil, "Theirs")
ISTimedActionQueue.add(theirHead)
local behind = action()
Actions.queue(body, "autopilot", behind)
eq(Actions.clearOwn(body, "autopilot"), true, "done")
eq(timed.queue[1], theirHead, "their head stays")
eq(behind.cancelled, 1, "ours behind it was cancelled")
eq(theirHead.cancelled, nil, "theirs was not")

-- occupied -----------------------------------------------------------------------------------------------------------------------------
ISTimedActionQueue.resetQueue(timed)
player.s.native = nil
eq(Actions.occupied(body, "autopilot"), false, "idle: not occupied")
player.s.native = { lua = {} }
eq(Actions.occupied(body, "autopilot"), true, "the engine is busy with no head: occupied")
player.s.native = nil
local ours = action()
Actions.queue(body, "autopilot", ours)
eq(Actions.occupied(body, "autopilot"), false, "only our own action running: not occupied")
ISTimedActionQueue.add(action(nil, "Foreign"))
eq(Actions.occupied(body, "autopilot"), true, "a foreign action queued behind: occupied")
eq(Actions.occupied(body, "autopilot", true), false, "unless finishing our own care ignores the foreign queue")
player.s.native = { lua = {}, other = true }
eq(Actions.occupied(body, "autopilot", true), true, "an engine action that is not our head is occupied either way")

-- nativeBusy, canClear ------------------------------------------------------------------------------------------------------
ISTimedActionQueue.resetQueue(timed)
player.s.native = nil
eq(Actions.nativeBusy(body), false, "the engine runs nothing")
player.s.native = { lua = {} }
eq(Actions.nativeBusy(body), true, "the engine runs an action, whoever's")
player.s.native = nil
local running = action()
Actions.queue(body, "autopilot", running)
eq(Actions.canClear(body, running), true, "the running head and only its own engine action: a clear stops just it")
local behind = action()
ISTimedActionQueue.add(behind)
eq(Actions.canClear(body, behind), false, "a waiting action is not the running head")
player.s.native = { lua = {}, other = true }
eq(Actions.canClear(body, running), false, "an engine action that is not the head would be stopped with it")
player.s.native = nil
ISTimedActionQueue.resetQueue(timed)

-- claim, mine ---------------------------------------------------------------------------------------------------------------
do
    local mineToAdd = action()
    eq(Actions.claim(mineToAdd, "autopilot", "insert"), true, "an action the module adds itself is claimed first")
    eq(Actions.mine(mineToAdd, "autopilot"), true, "it is the module's")
    eq(Actions.mine(mineToAdd, "logistics"), false, "and nobody else's")
    eq(Actions.mine(mineToAdd), true, "it is a Second Nature module's")
    check(Actions.state(mineToAdd) ~= nil, "and watched")
    eq(Actions.claim(mineToAdd, "logistics"), false, "a stamped action keeps its owner")
    eq(mineToAdd.secondNatureOwner.module, "autopilot", "unchanged")
    eq(Actions.mine(action()), false, "an unstamped action is nobody's")
    ISTimedActionQueue.add(mineToAdd)
    eq(Actions.foreign(body, "autopilot"), nil, "added afterwards, it is not foreign to the module")
    ISTimedActionQueue.resetQueue(timed)
end

-- queue refuses another character's action -----------------------------------------------------------------------------
do
    local stranger = D.player({ num = 1 })
    local wrong = action(stranger)
    local result, why = Actions.queue(body, "logistics", wrong, "x")
    eq(result, nil, "an action of another character is not queued for this body")
    eq(why, "wrong character", "and says why")
    eq(wrong.secondNatureOwner, nil, "nor stamped")
    eq(#ISTimedActionQueue.getTimedActionQueue(stranger).queue, 0, "nor added to its queue")
end

-- own reports only what the game admitted -----------------------------------------------------------------------------------
do
    local refused, admitted = action(), action()
    refused.ignoreAction = true
    local ok, list = Actions.own(body, "autopilot", function()
        ISTimedActionQueue.add(refused)
        ISTimedActionQueue.add(admitted)
    end)
    eq(ok, true, "the callback ran")
    eq(#list, 1, "one action was admitted")
    eq(list[1], admitted, "the one the game queued")
    ISTimedActionQueue.resetQueue(timed)
end

-- own's `each` sees every action before the game does and may stamp it as another module ------------------------------------
do
    local first, kept = action(), action()
    local seen, wasQueued = {}, {}
    local ok, list = Actions.own(body, "autopilot", function()
        ISTimedActionQueue.add(first)
        ISTimedActionQueue.add(kept)
    end, "t", { each = function(a)
        seen[#seen + 1] = a
        wasQueued[#wasQueued + 1] = ISTimedActionQueue.hasAction(a)
        if a == kept then return "autopilot.keep" end
    end })
    eq(ok, true, "ran")
    eq(#seen, 2, "each saw both")
    eq(wasQueued[1] or wasQueued[2], false, "before either was queued")
    eq(first.secondNatureOwner.module, "autopilot", "the first is the module's")
    eq(kept.secondNatureOwner.module, "autopilot.keep", "the follow-up is stamped as the other module")
    eq(#list, 2, "both admitted")
    ISTimedActionQueue.resetQueue(timed)
end

-- the stock transfer merge must not move items between owners ---------------------------------------------------------------
do
    local T = Base.Transfer
    local src, dst = {}, {}
    -- A player's transfer queued behind ours is not merged into ours (and wiped).
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    local ours, theirs = T.new(player, { id = 1 }, src, dst), T.new(player, { id = 2 }, src, dst)
    Actions.queue(body, "logistics", ours)
    ISTimedActionQueue.add(theirs)
    ours:perform()
    eq(#ours.queueList, 1, "ours took nothing from the player's transfer")
    eq(theirs.item and theirs.item.id, 2, "the player's transfer was not wiped")
    eq(timed.queue[1], theirs, "it is the next head")
    -- Ours queued behind a player's transfer is not merged into theirs.
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    local head, mineBehind = T.new(player, { id = 3 }, src, dst), T.new(player, { id = 4 }, src, dst)
    ISTimedActionQueue.add(head)
    Actions.queue(body, "logistics", mineBehind)
    head:perform()
    eq(#head.queueList, 1, "the player's transfer took nothing of ours")
    eq(mineBehind.item and mineBehind.item.id, 4, "ours was not wiped")
    eq(Actions.state(mineBehind) ~= nil, true, "and is still watched")
    eq(Actions.busy(body, "logistics"), true, "so the module is still busy with it")
    -- Two of ours do not merge either; a stock transfer with nothing of ours still does (the stock behaviour stays).
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    local plainA, plainB = T.new(player, { id = 5 }, src, dst), T.new(player, { id = 6 }, src, dst)
    ISTimedActionQueue.add(plainA)
    ISTimedActionQueue.add(plainB)
    plainA:perform()
    eq(#plainA.queueList, 2, "stock merging of the player's own transfers is left alone")
    ISTimedActionQueue.resetQueue(timed)
end

-- opts.merge: a module's own batch merges like the game's, and still never with anyone else's transfer ---------------------
do
    local T = Base.Transfer
    local src, dst = {}, {}
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    local a, b, c = T.new(player, { id = 7 }, src, dst), T.new(player, { id = 8 }, src, dst), T.new(player, { id = 9 }, src, dst)
    Actions.queue(body, "logistics", a, "batch", { merge = true })
    Actions.queue(body, "logistics", b, "batch", { merge = true })
    ISTimedActionQueue.add(c)
    a:perform()
    eq(#a.queueList, 2, "two of the module's batch are one action")
    eq(c.item and c.item.id, 9, "the player's transfer behind them is not taken")
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    local d, e = T.new(player, { id = 10 }, src, dst), T.new(player, { id = 11 }, src, dst)
    Actions.queue(body, "logistics", d, "batch", { merge = true })
    Actions.queue(body, "logistics", e, "other", { merge = true })
    d:perform()
    eq(#d.queueList, 1, "another tag of the module does not merge")
    ISTimedActionQueue.resetQueue(timed)
    player.s.native = nil
    local theirHead, mineBehind = T.new(player, { id = 12 }, src, dst), T.new(player, { id = 13 }, src, dst)
    ISTimedActionQueue.add(theirHead)
    Actions.queue(body, "logistics", mineBehind, "batch", { merge = true })
    theirHead:perform()
    eq(#theirHead.queueList, 1, "a player's head does not take the module's batch")
    ISTimedActionQueue.resetQueue(timed)
end

-- watchers: a stable guard site per module, and performed once the game has taken the action out of the queue ------------
do
    local Log = require "SecondNature/Core/Runtime/Log"
    local bad, good = 0, 0
    for _ = 1, 12 do
        local a = action()
        Actions.watch(a, { stop = function() bad = bad + 1; error("watcher fault") end }, "alpha")
        ISTimedActionQueue.add(a)
        a:stop()
    end
    local healthy = action()
    Actions.watch(healthy, { stop = function() good = good + 1 end }, "beta")
    ISTimedActionQueue.add(healthy)
    healthy:stop()
    eq(good, 1, "one module's failing watcher does not rest another module's")
    check(bad >= 1 and bad < 12, "while the failing one is rested after repeated faults")
    ISTimedActionQueue.resetQueue(timed)
    -- performed: a transfer or grab performs once per item and stays queued until the last.
    local multi = action()
    multi.perform = function(self) end
    ISTimedActionQueue.add(multi)
    Actions.watch(multi)
    multi:perform()
    eq(Actions.state(multi).performed, nil, "an action still in the queue after perform is not yet performed")
    timed:removeFromQueue(multi)
    multi:perform()
    eq(Actions.state(multi).performed, true, "once it has left the queue it is")
    ISTimedActionQueue.resetQueue(timed)
    local failing = action()
    failing.perform = function() error("the game's perform failed") end
    ISTimedActionQueue.add(failing)
    Actions.watch(failing)
    pcall(failing.perform, failing)
    eq(Actions.state(failing).performed, nil, "performed is set after the game's perform ran, not before")
    ISTimedActionQueue.resetQueue(timed)
end

S.pass("core/body/actions")
