-- The review window's answer, over Kit and the ISUI doubles: the way to start, the "don't ask again" tick that turns its setting
-- off once the job has started, a job that cannot start, and the trash-can check. Review, PlanList, Options and Settings are
-- real; the module's UI (its message line) is a double. Expected values are what the former window did, from its own cases.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local P = S.load("core/data/pzapi.lua")
local check, eq = S.check, S.eq
P.install(game)
S.clock(100000)
S.events({ "OnTickEvenPaused", "OnPostUIDraw", "OnKeyPressed" })
S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/Runtime/Hooks"
local Theme = S.fresh "SecondNature/Core/UI/Theme"
local Rows = S.fresh "SecondNature/Core/UI/Kit/Rows"
S.fresh "SecondNature/Core/UI/Kit"
S.fresh "SecondNature/Core/UI/Kit/Window"
local Settings = S.fresh "SecondNature/Core/Data/Settings"
local Options = S.fresh "SecondNature/Logistics/Options"
local said
package.loaded["SecondNature/Logistics/UI"] = { say = function(_, text) said = text end }
function getItemNameFromFullType(value) return value end
function getTextOrNull() return nil end
function getSpecificPlayer() return nil end
local Review = S.fresh "SecondNature/Logistics/Review"

local function reset()
    D.reset_all()
    Theme.forget()
    Theme.apply("normal", "normal")
    Rows.focused = nil
    said = nil
    Review.closeAll()
    Settings.override("logistics.confirmQuickMoves", nil)
end
local function plan() return { moves = { { itemName = "Axe", to = "Crate", from = "Floor" }, { itemName = "Axe", to = "Crate", from = "Floor" } },
    skipped = {}, warnings = {}, pending = 0, records = {} } end
local function show(extra)
    local options = { kind = "plan", plan = plan(), title = "Logistics", heading = "Take what I want", preference = "confirmQuickMoves",
        start = function() return true end }
    for key, value in pairs(extra or {}) do options[key] = value end
    return Review.show(0, options)
end
local function click(widget) D.click(widget, 3, 3) end

-- The window shows what would happen and the ways out ------------------------------------------------------------------------------
reset()
local window = show()
local view = window.review
eq(window.title, "Logistics", "the window is titled by the caller (the module's name)")
eq(view.heading.shown, "Take what I want", "the heading names the job")
check(view.sub.content:find("2 items", 1, true), "the summary counts what would move: " .. view.sub.content)
eq(view.rows.layout[1].row.text, "To Crate", "the rows group what moves by where it goes")
eq(view.go.title, "Start", "Start") eq(view.cancel.title, "Cancel", "Cancel")
check(not view.other:getIsVisible(), "no other way: no Change button")
check(Review.open[0] == window, "the window is the one open for this player")
local second = show()
check(window.closed and Review.open[0] == second, "a second review replaces the first")
eq(D.speedTouched, nil, "no review touches the game's speed")

-- Don't ask again: turned off once the job has started ----------------------------------------------------------------------------------
reset()
Options.set("confirmQuickMoves", true)
local started
window = show({ start = function(skip) started = skip; return true end })
view = window.review
eq(view.skip.caption, "Don't ask before moving items", "the tick says what it turns off")
click(view.skip)
click(view.go)
eq(started, true, "the job is started with the tick's answer")
eq(Options.get("confirmQuickMoves"), false, "and the setting is off, which is the module's option on the core page")
check(window.closed and said == nil, "the window closes and says nothing")

-- A setting that could not be saved is told, and the job still runs ------------------------------------------------------------------------
reset()
Options.set("confirmQuickMoves", true)
Settings.override("logistics.confirmQuickMoves", true) -- what the player is shown stays on whatever is chosen
window = show()
click(window.review.skip)
click(window.review.go)
check(window.closed, "the job started and the window is gone")
eq(said, "Started, but the setting could not be saved", "and the player is told the window will ask again")

-- A job that cannot start changes no setting ---------------------------------------------------------------------------------------------------
reset()
Options.set("confirmQuickMoves", true)
window = show({ start = function() return nil, "Get out of the vehicle first" end })
click(window.review.skip)
click(window.review.go)
check(not window.closed, "the window stays")
eq(window.review.sub.content, "Get out of the vehicle first", "and says why")
eq(Options.get("confirmQuickMoves"), true, "the setting is untouched")

-- Without the tick the setting stays ---------------------------------------------------------------------------------------------------------------
reset()
Options.set("confirmQuickMoves", true)
window = show()
click(window.review.go)
eq(Options.get("confirmQuickMoves"), true, "starting without the tick leaves the question on")

-- Throwing away: the button says so, and the way that skips the can checks starts it its own way -----------------------------------------------------
reset()
local which
window = show({ request = { destination = { kind = "trash" } }, preference = "confirmQuickCleanup",
    start = function() which = "ask"; return true end, startWithoutBins = function() which = "skip"; return true end })
view = window.review
eq(view.go.title, "Throw away", "the button names what happens")
eq(view.withoutBins.title, "Throw away, skip can checks", "and there is a way to skip the can checks")
check(view.sub.content:find("gone for good", 1, true), "it says thrown away items are gone for good")
click(view.withoutBins)
eq(which, "skip", "that button starts it without the checks")
check(window.closed, "and closes")

-- Nothing to do: Start waits ------------------------------------------------------------------------------------------------------------------------------
reset()
window = show({ plan = { moves = {}, skipped = {}, warnings = {}, pending = 0 } })
check(not window.review.go.enable, "an empty plan cannot be started")
eq(window.review.rows.emptyText, "Nothing here can be moved.", "and says so")

-- The trash-can check -------------------------------------------------------------------------------------------------------------------------------
reset()
local approved
window = show({ kind = "bin", preference = "confirmBinReviews", plan = { moves = {}, skipped = {}, warnings = {}, pending = 0, canApprove = true,
    bin = { capacity = 50, used = 12.5 } }, start = function() approved = true; return true end, other = function() return true end })
view = window.review
eq(view.heading.shown, "Empty this trash can?", "the can's question")
check(view.sub.content:find("12.5 of 50.0 full.", 1, true), "with how full it is")
eq(view.go.title, "Empty and continue", "the answer") eq(view.cancel.title, "Not now", "or not now")
eq(view.other.title, "Use another can", "or another can")
check(view.go.enable, "an approvable can can be emptied")
click(view.other)
check(window.closed, "choosing another can closes the check")
reset()
window = show({ kind = "bin", plan = { moves = {}, skipped = { { itemName = "Axe", reason = "Favourite" } }, warnings = {}, pending = 0, canApprove = false,
    bin = {} }, preference = "confirmBinReviews" })
check(not window.review.go.enable, "a can holding protected items cannot be emptied")
check(window.review.sub.content:find("protected items", 1, true), "and says why")

-- A controller reaches the answers: they are the first rows of the list, and A on one answers ------------------------------------------------------------
reset()
local pad = { getJoypadBind = function() return 0 end }
getSpecificPlayer = function() return pad end
local answered
window = show({ other = function() answered = "other"; return true end, start = function() answered = "start"; return true end })
view = window.review
check(window.list == view.rows, "the controller works in the review's list")
eq(Rows.focused, nil, "and the review does not take the keyboard, which another player may be using: it takes this player's controller")
eq(view.rows.layout[1].row.title, "Start", "the first answer is Start")
local titles = {}
for _, entry in ipairs(view.rows.layout) do titles[#titles + 1] = entry.row.title or entry.row.text or "" end
check(titles[2] == "Change..." and titles[3] == "Cancel", "then Change and Cancel: " .. table.concat(titles, "|"))
view.rows.layout[1].row.run(view.rows.layout[1].row, view.rows)
eq(answered, "start", "A on Start starts the job")
check(window.closed, "and the window closes")
reset()
window = show({ kind = "bin", preference = "confirmBinReviews", plan = { moves = {}, skipped = {}, warnings = {}, pending = 0, canApprove = true,
    bin = { capacity = 50, used = 12.5 } }, start = function() return true end, other = function() answered = "another"; return true end })
local rows = window.review.rows.layout
eq(rows[1].row.title, "Empty and continue", "a trash-can check offers Empty and continue first")
eq(rows[2].row.title, "Use another can", "then another can")
rows[2].row.run(rows[2].row, window.review.rows)
eq(answered, "another", "A on it answers")
check(window.opts.closeOnDeath == true, "a review closes when its survivor dies")
getSpecificPlayer = function() return nil end
S.pass("logistics review")
