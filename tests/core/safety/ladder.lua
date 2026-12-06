-- Safety/Ladder: rungs registered by modules, tried in order, one at a time; the countdown for a player who may be there;
-- letting go when it is clear; a rung that holds the body through Body/Control (the registration point for Defense's
-- fight-or-flee rung, exercised here with a fake). The danger comes from the game's three counts (Safety/Danger), who is
-- there from Body/Presence. Expected values are worked by hand from the contract: 15 s of countdown, a chase gap of 1.5 s,
-- Control's priorities (input 400 > defense 300 > care 200 > jobs 100).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/safety/double.lua")) or assert(loadfile("tests/core/safety/double.lua"))()
local eq, check = S.eq, S.check

local game = S.game()
isGamePaused = function() return false end
S.fresh "SecondNature/Core/Runtime/Log"
local Hooks = S.fresh "SecondNature/Core/Runtime/Hooks"
local Body = S.fresh "SecondNature/Core/Body/Body"
local Presence = S.fresh "SecondNature/Core/Body/Presence"
local Control = S.fresh "SecondNature/Core/Body/Control"
S.fresh "SecondNature/Core/Safety/Danger"
local Ladder = S.fresh "SecondNature/Core/Safety/Ladder"

-- The banner, recorded (its drawing is tests/core/ui/banner.lua).
local shown, hidden = nil, 0
package.loaded["SecondNature/Core/UI/Banner"] = {
    show = function(spec) shown = spec end,
    hide = function() shown, hidden = nil, hidden + 1 end,
}

-- A rung that records what it was asked. opts: order, ask, control, act (a result or a function), applies (a flag or a
-- function), holding.
local calls
local function rung(id, opts)
    local spec = { id = id, order = opts.order, ask = opts.ask, control = opts.control, words = opts.words }
    spec.applies = function(r)
        if type(opts.applies) == "function" then return opts.applies(r) end
        return opts.applies ~= false
    end
    spec.act = function(r)
        calls[#calls + 1] = id .. ".act"
        spec.last = r
        if type(opts.act) == "function" then return opts.act(r) end
        return opts.act
    end
    spec.release = function(_, why) calls[#calls + 1] = id .. ".release." .. why end
    spec.warn = function(_, seconds) calls[#calls + 1] = id .. ".warn." .. seconds end
    if opts.holding then spec.holding = opts.holding end
    Ladder.rung(spec)
    return spec
end

local function clearAll()
    for _, id in ipairs({ "test.pause", "test.hide", "test.logoff", "defense.fight", "test.only" }) do Ladder.unrung(id) end
    calls = {}
end

local function scene()
    local w = D.world()
    w.stats = D.stats(0, 0, 0)
    local body = Body.of(w.player)
    return w, body
end

-- Order, "keep", and the next rung tried when one cannot act ---------------------------------------------------------
do
    clearAll()
    local w, body = scene()
    Presence.pin(body, true) -- away
    local pause = rung("test.pause", { order = 100, act = "keep", applies = function(r) return r.level == "wary" end })
    rung("test.hide", { order = 300, act = false, applies = function(r) return r.level == "engaged" end })
    rung("test.logoff", { order = 400, act = true, applies = function(r) return r.level == "engaged" end })
    local t = game.now
    eq(Ladder.tick(body, t), false, "nothing about: nothing taken")
    eq(#calls, 0, "and no rung asked to act")
    w.stats = D.stats(0, 0, 1)
    local took, id = Ladder.tick(body, t + 100)
    eq(took, false, "a rung that keeps the survivor leaves the update to the caller")
    eq(id, "test.pause", "the first rung that applies")
    eq(pause.last.level, "wary", "reads the danger")
    eq(pause.last.reason, "zombies are nearby", "with the reason")
    eq(pause.last.presence, "away", "and who is there")
    eq(Ladder.current(body), "test.pause", "it holds the survivor")
    calls = {}
    w.stats = D.stats(1, 0, 0)
    took, id = Ladder.tick(body, t + 200)
    eq(took, true, "log off takes the update")
    eq(id, "test.logoff", "hiding could not: the next rung that applies")
    eq(table.concat(calls, " "), "test.hide.act test.logoff.act test.pause.release.changed",
        "tried in order; the pause is let go once log off holds")
    calls = {}
    w.stats = D.stats(0, 0, 0)
    eq(Ladder.tick(body, t + 300), false, "clear again")
    eq(Ladder.current(body), nil, "nothing holds the survivor")
    eq(table.concat(calls, " "), "test.pause.release.clear test.logoff.release.clear",
        "every rung used since the last clear reading is told, once, in order")
    calls = {}
    Ladder.tick(body, t + 400)
    eq(#calls, 0, "and only once")
    S.pass("order, keep, escalation and letting go")
end

-- A chase reads engaged on one tick and clear on the next: engagedMs counts across gaps under 1.5 s ---------------------
do
    clearAll()
    local w, body = scene()
    Presence.pin(body, true)
    local only = rung("test.only", { order = 100, act = "keep" })
    local t = game.now + 10000
    w.stats = D.stats(1, 0, 0)
    Ladder.tick(body, t)
    eq(only.last.engagedMs, 0, "engaged just now")
    w.stats = D.stats(0, 0, 1)
    Ladder.tick(body, t + 1000)
    w.stats = D.stats(1, 0, 0)
    Ladder.tick(body, t + 2400)
    eq(only.last.engagedMs, 2400, "read clear 1 s after the last engaged reading: the same chase")
    w.stats = D.stats(0, 0, 1)
    Ladder.tick(body, t + 3000)
    Ladder.tick(body, t + 3900)
    w.stats = D.stats(1, 0, 0)
    Ladder.tick(body, t + 4000)
    eq(only.last.engagedMs, 4000, "clear 1.5 s after the last engaged reading is still the same chase")
    w.stats = D.stats(0, 0, 1)
    Ladder.tick(body, t + 5000)
    Ladder.tick(body, t + 5501)
    w.stats = D.stats(1, 0, 0)
    Ladder.tick(body, t + 5600)
    eq(only.last.engagedMs, 0, "clear 1.501 s after it: a new chase")
    Ladder.tick(body, t + 7200)
    eq(only.last.engagedMs, 0, "1.6 s nobody read it is a gap too")
    S.pass("engaged time across chase gaps")
end

-- The countdown: a player who may be there is asked before a rung that asks; a key ends it; no key, the rung acts -------
do
    clearAll()
    local w, body = scene()
    local t = game.now + 100000
    game.now = t
    Presence.observe(body, "key")
    rung("test.pause", { order = 100, act = "keep", applies = function(r) return r.presence == "present" end })
    local logoff = rung("test.logoff", { order = 400, ask = true, words = "log off", act = true,
        applies = function(r) return r.presence ~= "present" end })
    w.stats = D.stats(1, 0, 0)
    game.now = t + 12000 -- 12 s without input: unsure
    eq(Ladder.tick(body, game.now), false, "unsure: nothing drastic yet")
    eq(table.concat(calls, " "), "test.logoff.warn.15", "the rung's own warning, once, with the seconds")
    check(shown and shown.kind == "countdown", "the banner counts down")
    check(shown.text:find("within 15 seconds or Second Nature will log off", 1, true) ~= nil, shown.text)
    eq(shown.fraction, 1, "all of it left")
    eq(Ladder.counting(body).rung, "test.logoff", "counting for log off")
    game.now = t + 12000 + 14000
    Ladder.tick(body, game.now)
    check(shown.text:find("within 1 second ", 1, true) ~= nil, "one second: " .. shown.text)
    eq(#calls, 1, "no act and no second warning")
    game.now = t + 12000 + 14500
    shown.onButton() -- "I am here"
    eq(Ladder.tick(body, game.now), false, "somebody is there")
    eq(Ladder.current(body), "test.pause", "the present rung")
    eq(Ladder.counting(body), nil, "the countdown is over")
    eq(shown, nil, "and the banner gone")
    -- Unsure again, and nobody presses anything: the rung acts at 15 s, not before. The away time passing meanwhile does not
    -- skip it.
    calls = {}
    local start = game.now + 10000
    game.now = start
    Ladder.tick(body, game.now)
    eq(table.concat(calls, " "), "test.logoff.warn.15", "a new countdown (the pause holds meanwhile)")
    game.now = start + 14999
    eq(Ladder.tick(body, game.now), false, "14.999 s of the 15")
    game.now = start + 15000
    local took, id = Ladder.tick(body, game.now)
    eq(took, true, "no key: as if away")
    eq(id, "test.logoff", "the rung acts")
    eq(logoff.last.presence, "away", "for an absent player")
    eq(logoff.last.countdown, true, "and knows the countdown ran out")
    eq(shown, nil, "the banner gone")
    -- Away from the start (an AFK pin): no countdown at all.
    calls = {}
    local w2, other = scene()
    Presence.pin(other, true)
    w2.stats = D.stats(1, 0, 0)
    eq(Ladder.tick(other, game.now), true, "away: it acts at once")
    eq(table.concat(calls, " "), "test.logoff.act", "without a countdown")
    S.pass("the countdown")
end

-- The caller may give its own presence; holding keeps the survivor whatever the reading --------------------------------
do
    clearAll()
    local w, body = scene()
    local leaving = false
    local logoff = rung("test.logoff", { order = 400, ask = true, act = function() leaving = true; return true end,
        holding = function() return leaving end })
    w.stats = D.stats(1, 0, 0)
    local here = 0
    eq(Ladder.tick(body, game.now, { presence = "unsure", here = function() here = here + 1 end }), false, "given unsure: a countdown")
    Ladder.here(body)
    eq(here, 1, "the caller's own record is told someone is there")
    eq(Ladder.tick(body, game.now, { presence = "away", pinned = true }), true, "given away and pinned: it acts")
    calls = {}
    w.stats = D.stats(0, 0, 0)
    eq(Ladder.tick(body, game.now), true, "a log-off under way holds even when it is clear")
    eq(#calls, 0, "nothing else is asked")
    leaving = false
    eq(Ladder.tick(body, game.now), false, "it lets go once it no longer holds")
    eq(logoff.last ~= nil, true)
    S.pass("given presence and holding")
end

-- The registration point for Defense's fight-or-flee rung: a rung that holds the body through Control -------------------
do
    clearAll()
    local w, body = scene()
    Presence.pin(body, true)
    local fighting, canFight = false, true
    rung("test.pause", { order = 100, act = "keep", applies = function(r) return r.level == "wary" end })
    local fight = rung("defense.fight", { order = 200, control = "defense",
        applies = function(r) return r.level == "engaged" and r.presence ~= "present" and canFight end,
        act = function() fighting = true; return true end,
        holding = function() return fighting end })
    rung("test.logoff", { order = 400, act = true, applies = function(r) return r.level == "engaged" end })
    eq(fight.owner, "defense", "the owner is the id's module")
    -- Autopilot's care holds the body below it.
    check(Control.claim(body, "autopilot", "care", "eating"), "care has the body")
    w.stats = D.stats(1, 0, 0)
    local took, id = Ladder.tick(body, game.now)
    eq(took, true, "the fight takes the update: jobs stop instead of logging off")
    eq(id, "defense.fight", "before the log-off rung")
    eq(Control.owner(body).module, "defense", "the ladder claimed the body for Defense")
    eq(Control.owner(body).priority, Control.PRIORITY.defense, "at the defense priority")
    eq(Control.claim(body, "autopilot", "jobs", "a job"), false, "a job cannot take it back meanwhile")
    eq(table.concat(calls, " "), "defense.fight.act", "the log-off rung is not asked")
    calls = {}
    w.stats = D.stats(0, 0, 0)
    eq(Ladder.tick(body, game.now + 100), true, "the fight holds through a clear reading")
    eq(#calls, 0, "the ladder yields to it")
    -- The fight is over and it is clear: the ladder takes the body back.
    fighting = false
    eq(Ladder.tick(body, game.now + 200), false, "clear: back to the work")
    eq(Control.owner(body), nil, "the claim the ladder made is released")
    eq(table.concat(calls, " "), "defense.fight.release.clear", "and the rung told")
    -- Overwhelmed: Defense cannot fight; the ladder goes on to the next rung and takes the body back first.
    calls = {}
    w.stats = D.stats(1, 0, 0)
    Ladder.tick(body, game.now + 300)
    fighting, canFight = false, false
    took, id = Ladder.tick(body, game.now + 400)
    eq(id, "test.logoff", "the next rung")
    eq(Control.owner(body), nil, "Defense's claim released")
    eq(table.concat(calls, " "), "defense.fight.act test.logoff.act defense.fight.release.changed",
        "overwhelmed, the fight is not asked again; let go once log off holds")
    -- The player's own input holds the body: the claim is refused and the rung counts as unable.
    calls, canFight = {}, true
    w.stats = D.stats(0, 0, 0)
    Ladder.tick(body, game.now + 500)
    calls = {}
    check(Control.claim(body, "player", "input", "the player"), "the player has the body")
    w.stats = D.stats(1, 0, 0)
    took, id = Ladder.tick(body, game.now + 600)
    eq(id, "test.logoff", "a refused claim: the next rung")
    eq(Control.owner(body).module, "player", "the player's claim untouched")
    eq(table.concat(calls, " "), "test.logoff.act", "the fight was not asked to act")
    Control.release(body, "player")
    -- A module that already held the body keeps its own claim when the ladder lets go.
    calls = {}
    w.stats = D.stats(0, 0, 0)
    Ladder.tick(body, game.now + 700)
    check(Control.claim(body, "defense", "defense", "Defense's own"), "Defense holds the body itself")
    w.stats = D.stats(1, 0, 0)
    eq(select(2, Ladder.tick(body, game.now + 800)), "defense.fight", "the fight")
    fighting = false
    w.stats = D.stats(0, 0, 0)
    Ladder.tick(body, game.now + 900)
    eq(Control.owner(body) and Control.owner(body).reason, "Defense's own", "its own claim is not the ladder's to release")
    Control.release(body, "defense")
    -- A module switched off: its rungs are passed over.
    calls = {}
    Hooks.off("defense")
    w.stats = D.stats(1, 0, 0)
    eq(select(2, Ladder.tick(body, game.now + 1000)), "test.logoff", "Defense off: straight to the next rung")
    Hooks.enable("defense")
    S.pass("a rung that holds the body through Control")
end

-- forget, and a rung registered again ----------------------------------------------------------------------------------
do
    clearAll()
    local w, body = scene()
    Presence.pin(body, true)
    rung("test.only", { order = 100, act = "keep" })
    w.stats = D.stats(0, 0, 1)
    Ladder.tick(body, game.now)
    Ladder.forget(body, "other")
    eq(Ladder.current(body), "test.only", "another module's forget leaves it")
    Ladder.forget(body, "test")
    eq(Ladder.current(body), nil, "its owner's forget lets go")
    eq(table.concat(calls, " "), "test.only.act test.only.release.forget", "with forget")
    calls = {}
    rung("test.only", { order = 100, act = true })
    eq(Ladder.tick(body, game.now + 100), true, "the same id registered again replaces the rung")
    eq(#calls, 1, "one rung, not two")
    S.pass("forget and registering again")
end

-- The work's own word (given.defend) reaches the rungs; available() says whether a rung of an order is there ----------------
do
    clearAll()
    local w, body = scene()
    Presence.pin(body, true)
    eq(Ladder.available(Ladder.FIGHT), false, "nothing registered at the fight order")
    local seen
    rung("defense.fight", { order = Ladder.FIGHT, act = true, applies = function(r) seen = r.defend; return r.defend ~= false end })
    eq(Ladder.FIGHT, 200, "the fight-or-flee order the docs give")
    eq(Ladder.available(Ladder.FIGHT), true, "registered")
    Hooks.off("defense")
    eq(Ladder.available(Ladder.FIGHT), false, "a module switched off offers nothing")
    Hooks.enable("defense")
    rung("test.logoff", { order = 400, act = true })
    w.stats = D.stats(1, 0, 0)
    eq(select(2, Ladder.tick(body, game.now)), "defense.fight", "no word from the work: wanted")
    eq(seen, nil, "(the reading carries none)")
    Ladder.forget(body)
    eq(select(2, Ladder.tick(body, game.now + 100, { defend = false })), "test.logoff", "the work does not want it: passed over")
    eq(seen, false, "the rung read the work's word")
    Ladder.forget(body)
    -- A rung that took the survivor outside the tick says so: it is the rung holding it, and is told when it is clear.
    clearAll()
    rung("defense.fight", { order = 200, act = true, holding = function() return false end })
    eq(Ladder.hold(body, "nobody.here"), false, "no such rung")
    eq(Ladder.hold(body, "defense.fight"), true, "the rung that took it")
    eq(Ladder.current(body), "defense.fight", "holds it")
    w.stats = D.stats(0, 0, 0)
    calls = {}
    eq(Ladder.tick(body, game.now + 200), false, "clear: back to the work")
    eq(Ladder.current(body), nil, "no rung holds it")
    eq(table.concat(calls, " "), "defense.fight.release.clear", "and the rung is told it is clear")
    rung("test.logoff", { order = 400, act = true })
    Ladder.hold(body, "test.logoff")
    calls = {}
    eq(Ladder.hold(body, "defense.fight"), true, "a rung that holds no claim gives way to it")
    eq(table.concat(calls, " "), "test.logoff.release.changed", "and is told")
    rung("test.claim", { order = 150, act = true, control = "care" })
    Ladder.unrung("defense.fight"); rung("defense.fight", { order = 200, act = true })
    Ladder.forget(body)
    w.stats = D.stats(1, 0, 0)
    Ladder.tick(body, game.now + 300)
    eq(Ladder.current(body), "test.claim", "a rung that holds the survivor through a claim")
    eq(Ladder.hold(body, "defense.fight"), false, "is not given way")
    Ladder.unrung("test.claim")
    Ladder.forget(body)
    S.pass("the work's word and available")
end

-- The chase's count goes on while a rung holds the survivor (the ladder reads nothing else then) ---------------------------------
do
    clearAll()
    local w, body = scene()
    Presence.pin(body, true)
    local holds = true
    rung("defense.fight", { order = 200, act = true, holding = function() return holds end })
    local seen
    rung("test.logoff", { order = 400, act = true, applies = function(r) seen = r.engagedMs return true end })
    w.stats = D.stats(1, 0, 0)
    local t = game.now
    Ladder.tick(body, t)
    for ms = 500, 5000, 500 do Ladder.tick(body, t + ms) end
    holds = false
    -- The rung still applies and acts, so ask for the next one by making it unable.
    Ladder.unrung("defense.fight")
    rung("defense.fight", { order = 200, act = false })
    Ladder.tick(body, t + 5500)
    eq(seen, 5500, "engaged for the whole chase, not since the rung let go")
    Ladder.forget(body)
    S.pass("the chase's count goes on while a rung holds")
end

S.pass("core/safety/ladder")
