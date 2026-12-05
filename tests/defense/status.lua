local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
Keyboard = Keyboard or { KEY_INSERT = 210 }
function getKeyName(key) return key == 210 and "INSERT" or ("KEY" .. tostring(key)) end
local Status = require "SecondNature/Defense/Status"

local function len(text) return #text end   -- one unit per character

T.case("fit keeps everything when there is room", function()
    T.eq(Status.fit({ "head", "a", "hint" }, true, 100, len), "head | a | hint", "text")
end)

T.case("fit drops details but keeps the headline and the release hint", function()
    -- "head | detail one | detail two | hint" is 37 wide; at 20 only "head | hint" fits.
    T.eq(Status.fit({ "head", "detail one", "detail two", "hint" }, true, 20, len), "head | hint", "text")
end)

T.case("fit cuts characters as a last resort", function()
    local text = Status.fit({ "a very long headline", "hint" }, true, 10, len)
    T.truthy(#text <= 10, "fits in 10, got '" .. text .. "'")
    T.eq(string.sub(text, -3), "...", "ellipsis")
end)

T.case("release hint follows the options in effect", function()
    T.eq(Status.releaseHint({ holdRelease = 1.5, aimRelease = true }, 0), "hold a move key, press INSERT, aim to take over", "all")
    T.eq(Status.releaseHint({ holdRelease = 0, aimRelease = false }, 0), "press INSERT to take over", "key only")
end)

T.case("other split-screen players are not told to use the keyboard key", function()
    T.eq(Status.releaseHint({ holdRelease = 1.5, aimRelease = false }, 1), "hold a move key to take over", "player 2")
    T.eq(Status.releaseHint({ holdRelease = 0, aimRelease = false }, 1), nil, "nothing to offer")
end)

local player = { getPlayerNum = function() return 0 end }
local function fighting(kills, killsAtEngage)
    return {
        mode = "engaged", tactic = "fight", moving = false, opts = { holdRelease = 1.5, aimRelease = false },
        summary = { engaged = { {}, {} }, nearestEngaged = 2.5 },
        fight = { kills = kills, killsAtEngage = killsAtEngage },
    }
end

T.case("fighting shows kills of this takeover, headline first and hint last", function()
    local parts, _, keepLast = Status.parts(fighting(5, 2), player)
    T.eq(keepLast, true, "the hint is marked to keep")
    T.eq(parts[1], "Defense: fighting", "headline")
    T.eq(parts[#parts - 1], "3 killed", "kills since taking control")
    T.eq(parts[#parts], "hold a move key, press INSERT to take over", "hint last")
end)

T.case("no kill part before the first kill of a takeover", function()
    for _, part in ipairs(Status.parts(fighting(4, 4), player)) do
        T.truthy(not part:find("killed"), "no kills part, got '" .. part .. "'")
    end
    for _, part in ipairs(Status.parts(fighting(nil, nil), player)) do
        T.truthy(not part:find("killed"), "no kills part")
    end
end)

T.case("a narrow strip drops the kill count before the pursuit details", function()
    -- Full text is 106 wide; without "3 killed" (8 + separator 3) it is 95, so 100 drops
    -- exactly the kill count.
    local text = Status.fit(Status.parts(fighting(3, 0), player), true, 100, len)
    T.truthy(not text:find("killed"), "kills dropped: " .. text)
    T.truthy(text:find("chasing"), "pursuit kept: " .. text)
    T.truthy(text:find("to take over$"), "hint kept: " .. text)
end)

T.case("when even headline and hint overflow, the headline is cut, not the hint", function()
    local hint = "hold a move key, press INSERT, aim to take over"
    local text = Status.fit({ "Defense: escaping through a window", "detail", hint }, true, 60, len)
    T.truthy(#text <= 60, "fits: " .. text)
    T.eq(string.sub(text, -#hint), hint, "hint kept whole")
    -- 47-wide hint + "... | " leaves 7 characters of the headline at width 60.
    T.eq(string.sub(text, 1, 10), "Defense...", "headline start kept")
end)

T.case("every tactic has a word; the climb label follows its phase", function()
    local function headline(tactic, extra)
        local ctl = fighting(0, 0)
        ctl.tactic = tactic
        for k, v in pairs(extra or {}) do ctl[k] = v end
        return Status.parts(ctl, player)[1]
    end
    for _, tactic in ipairs({ "evade", "hide", "lurk", "standby", "window", "organize", "shelter", "fight",
        "rest", "recover", "arm", "treat", "climb", "throw", "car" }) do
        T.truthy(headline(tactic) ~= "Defense: " .. tactic, "raw tactic name for " .. tactic)
    end
    T.eq(headline("climb"), "Defense: climbing", "on the rope")
    T.eq(headline("car"), "Defense: in the car", "seated in a car")
    T.eq(headline("throw"), "Defense: throwing", "throwing")
    T.eq(headline("climb", { tie = {} }), "Defense: tying an escape rope", "tying")
    T.eq(headline("climb", { climb = { stage = "approach", opt = { kind = "ladder" } } }), "Defense: heading for a ladder", "approach")
end)

print("PASS defense/status")
