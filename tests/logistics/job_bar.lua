-- The job strip over Kit and the ISUI doubles: when it shows (a job that lasts, one that needs the player, gear needing
-- recovery), what it says, its buttons, hiding it and bringing it back, and its notes. The app (its status and controls) and the
-- module's UI are doubles; the strip, Kit, Theme and Rows are real. The recovery label does not assume a transfer succeeded.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local clock = S.clock(100000)
S.events({ "OnTickEvenPaused", "OnPostUIDraw", "OnKeyPressed" })
S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/Runtime/Hooks"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
local Rows = S.fresh "SecondNature/Core/UI/Kit/Rows"
S.fresh "SecondNature/Core/UI/Kit"

local f
local opened = {}
package.loaded["SecondNature/Logistics/UI"] = { open = function(index) opened[#opened + 1] = index end,
    showBinReview = function(index) f.review = index end }
package.loaded["SecondNature/Logistics/App"] = { peek = function(index) return index == 0 and f.app or nil end }
local JobBar = S.fresh "SecondNature/Logistics/JobBar"

local function fixture()
    D.reset_all()
    Theme.forget()
    Theme.apply("normal", "normal")
    Rows.focused = nil
    JobBar.closeAll()
    clock.ms = 100000
    f = { status = { state = "running", label = "Loot the kitchen", done = 2, total = 8, itemName = "Axe", hasJob = true, canPause = true,
        carried = 0 }, active = true, recovery = { blocking = false } }
    f.app = { calls = {}, jobs = {} }
    function f.app:status() return f.status end
    function f.app:active() return f.active end
    function f.app:recoveryStatus() return f.recovery end
    function f.app.jobs:status() return f.status end
    function f.app:pause() f.app.calls[#f.app.calls + 1] = "pause"; return true end
    function f.app:resume() f.app.calls[#f.app.calls + 1] = "resume"; return true end
    function f.app:cancel() f.app.calls[#f.app.calls + 1] = "cancel"; return true end
    function f.app:recoverPersonalGear() f.app.calls[#f.app.calls + 1] = "recover"; return true end
    function f.app:forgetPersonalGear() f.app.calls[#f.app.calls + 1] = "forget"; return true end
end
local function tick(enabled) JobBar.tick(0, f.app, enabled ~= false, f.status) end
local function bar() return JobBar.bars[0] end
local function drawn(b)
    D.reset()
    b:prerender()
    local out = {}
    for _, e in ipairs(D.texts_of(b)) do out[#out + 1] = e.text end
    return table.concat(out, "|")
end
local function press(button) D.click(button, 3, 3) end

-- It waits before it shows: a quick job needs no strip ------------------------------------------------------------------------------
fixture()
tick()
eq(bar(), nil, "a job that has only just begun shows no strip")
clock.ms = clock.ms + 1300
tick()
check(bar() and bar():isVisible(), "once it lasts the strip appears")
local b = bar()
local text = drawn(b)
check(text:find("Loot the kitchen", 1, true), "the strip names the job: " .. text)
check(text:find("2 / 8", 1, true), "counts its progress")
check(text:find("Axe", 1, true), "and says what it is doing")
check(b.fraction == 0.25, "the bar is a quarter full")
eq(b.pauseButton.title, "Pause", "Pause is offered") check(b.pauseButton:isVisible(), "visible")
check(not b.actionButton:isVisible() and not b.forgetButton:isVisible(), "the can-check and forget buttons are not")
eq(D.speedTouched, nil, "a strip never touches the game's speed")

-- Its buttons act on the job ---------------------------------------------------------------------------------------------------------------
press(b.pauseButton)
eq(f.app.calls[#f.app.calls], "pause", "Pause pauses the job")
f.status = { state = "paused", reason = "Paused by aiming. Choose Resume to continue.", label = "Loot the kitchen", done = 2, total = 8, hasJob = true, canResume = true }
b.drawnAt = nil
text = drawn(b)
check(text:find("Paused by aiming.", 1, true) and not text:find("Choose Resume", 1, true), "a pause says why, without repeating the button: " .. text)
eq(b.pauseButton.title, "Resume", "the button becomes Resume")
press(b.pauseButton)
eq(f.app.calls[#f.app.calls], "resume", "and resumes")
press(b.stopButton)
eq(f.app.calls[#f.app.calls], "cancel", "Stop stops it for good")
press(b.menuButton)
eq(opened[1], 0, "Menu opens the window for this player")

-- Hide: gone, and it stays gone while this job runs ----------------------------------------------------------------------------------------------
fixture()
tick()
clock.ms = clock.ms + 1300
tick()
b = bar()
press(b.hideButton)
check(not b:isVisible() and b.dismissed, "Hide hides it")
clock.ms = clock.ms + 5000
tick()
check(not b:isVisible(), "and it stays hidden while the job runs")
f.active = false
tick()
check(b.dismissed == false, "when the job ends it may come back for the next one")

-- A job that needs the player shows at once -------------------------------------------------------------------------------------------------------
fixture()
f.status = { state = "needs_review", label = "Clean up", done = 1, total = 3, hasJob = true }
tick()
b = bar()
check(b and b:isVisible(), "a can check shows the strip at once")
text = drawn(b)
check(text:find("Check the trash can to continue", 1, true), "and says what it needs: " .. text)
check(b.actionButton:isVisible() and b.actionButton.title == "Check trash can", "with its button")
press(b.actionButton)
eq(f.review, 0, "which opens the can review for this player")
-- Even with the strip switched off in settings.
fixture()
f.status = { state = "needs_review", label = "Clean up", done = 1, total = 3, hasJob = true }
tick(false)
check(bar() and bar():isVisible(), "a can check shows with the strip turned off")
fixture()
tick(false)
clock.ms = clock.ms + 1300
tick(false)
eq(bar(), nil, "an ordinary job shows nothing with the strip turned off")

-- Gear recovery ------------------------------------------------------------------------------------------------------------------------------
fixture()
f.active = false
f.status = { state = "idle", recovery = { blocking = true, count = 2, location = "the crate" } }
f.recovery = { blocking = true }
tick()
b = bar()
check(b and b:isVisible(), "a pending receipt shows the strip")
text = drawn(b)
check(text:find("Gear recovery pending", 1, true) and text:find("Staging spot: the crate", 1, true), "names the target, not a confirmed move: " .. text)
f.status.recovery.reason = "Cancelled"
b.drawnAt = nil
text = drawn(b)
check(text:find("Gear recovery pending", 1, true) and text:find("Cancelled", 1, true) and not text:find("in storage", 1, true),
    "cancellation does not claim the item moved: " .. text)
check(b.actionButton:isVisible() and b.actionButton.title == "Fetch my gear" and b.forgetButton:isVisible(), "with the way to fetch it, or forget it")
check(not b.stopButton:isVisible(), "there is nothing to stop")
press(b.actionButton)
eq(f.app.calls[#f.app.calls], "recover", "fetching asks the app")
press(b.forgetButton)
eq(f.app.calls[#f.app.calls], "forget", "forgetting too")

-- Notes: a click opens them ----------------------------------------------------------------------------------------------------------------------------------
fixture()
f.status.reasons = { { itemName = "Axe", reason = "Too heavy" }, { itemName = "Saw", reason = "Too heavy" } }
tick()
clock.ms = clock.ms + 1300
tick()
b = bar()
drawn(b)
check(not b.notes:isVisible(), "the notes are folded")
b:onMouseDown(5, 5)
b:onMouseUp(5, 5)
check(b.open == true, "a click unfolds them")
drawn(b)
check(b.notes:isVisible() and #b.notes.layout == 1, "reasons are grouped: one row for two items")
eq(b.notes.layout[1].row.title, "Axe, Saw", "naming both")
eq(b.notes.layout[1].row.right, "2", "and counting them")
b:onRightMouseUp(5, 5)
check(b.open == false, "a right click folds them again")

-- Dragging it moves it and a click does not ----------------------------------------------------------------------------------------------------------------------
D.mouse.x, D.mouse.y = 100, 100
b:onMouseDown(100, 100)
local x = b.x
D.mouse.x, D.mouse.y = 60, 100
b:onMouseMove()
b:onMouseUp(60, 100)
eq(b.x, x - 40, "dragging moves the strip")
check(b.open == false, "and a drag is not a click")
JobBar.closeAll()
S.pass("logistics job bar")
