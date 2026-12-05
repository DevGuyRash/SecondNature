-- UI/Toast: queueing per player, the four-second life by the wall clock, what is drawn and where, and that nothing runs at
-- load. Times and fades come from the former CompletionHUD's constants (4 s life, 150 ms fade in, 550 ms fade out).
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local clock = S.clock(100000)
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
local events = S.events({ "OnPostUIDraw", "OnGameStart", "OnDisconnect" })
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/UI/Theme"

local function survivor(index) return { index = index, getPlayerNum = function(self) return self.index end } end
local players = { [0] = survivor(0), [1] = survivor(1) }
function getSpecificPlayer(index) return players[index] end

-- Nothing at load.
local Toast = S.fresh "SecondNature/Core/UI/Toast"
eq(events.count("OnPostUIDraw"), 0, "requiring the module subscribes to nothing")
eq(events.count("OnGameStart"), 0, "nor clears on start")
eq(#D.ui, 0, "and puts no UI element in the manager")
eq(#Toast.queue(0), 0, "an empty queue")

-- Duration text.
eq(Toast.duration(384.9), "6m 24s", "6m 24s") eq(Toast.duration(18), "18s", "seconds") eq(Toast.duration(-1), "0s", "never negative")
eq(Toast.duration(3720), "1h 2m", "hours and minutes") eq(Toast.duration("x"), "0s", "not a number")

-- Showing installs once, per player queues.
eq(Toast.show(0, { brand = "A", title = "First" }), true, "queued")
eq(events.count("OnPostUIDraw"), 1, "the first card put the draw in")
eq(Toast.show(0, { brand = "A", title = "Second" }), true, "queued again")
eq(events.count("OnPostUIDraw"), 1, "and only once, however many cards")
eq(events.count("OnGameStart"), 1, "the clearing came with it")
eq(Toast.show(1, { brand = "B", title = "Other player" }), true, "a second local player has a queue of their own")
eq(#Toast.queue(0), 2, "two waiting for player 0") eq(#Toast.queue(1), 1, "one for player 1")
eq(Toast.show(5, { title = "nobody" }), false, "no such player")
eq(Toast.show(0, "text"), false, "not a card")
eq(Toast.install(), true, "installing again is harmless")
eq(events.count("OnPostUIDraw"), 1, "still one draw")

-- A pass of drawing.
local function paint(ms)
    if ms then clock.ms = ms end
    D.reset()
    events.fire("OnPostUIDraw")
end
local function strings() local out = {}; for _, e in ipairs(D.drawn) do if e.kind == "string" then out[#out + 1] = e.text end end; return out end
local function has(text) for _, s in ipairs(strings()) do if s == text then return true end end return false end
local start = clock.ms
paint(start + 1)
check(has("First") and has("A"), "the first card is showing, with its brand")
check(has("Other player"), "player 1's card shows at once, beside player 0's")
check(not has("Second"), "the second card of player 0 waits")
eq(Toast.queue(0)[1].title, "First", "the queue keeps the showing card first")

-- Expiry: 4 s by the wall clock, then the next card, then none.
paint(start + 3999)
check(has("First") and not has("Second"), "still the first card just before four seconds")
paint(start + 4000)
check(has("Second") and not has("First"), "at four seconds the next card")
eq(#Toast.queue(0), 1, "the first is gone from the queue")
paint(start + 7999)
check(has("Second"), "the second card shows its own four seconds (from when it began)")
paint(start + 8000)
check(not has("Second"), "and then nothing")
eq(#Toast.queue(0), 0, "the queue of a finished player is dropped")
eq(#Toast.queue(1), 0, "player 1's card expired too, by its own start")

-- A pause does not hold a card up: the wall clock moves on.
Toast.show(0, { brand = "A", title = "During a pause" })
clock.paused = true
local began = clock.ms
paint(began + 5000)
check(not has("During a pause"), "a card is gone after four seconds even while the game is paused")
clock.paused = false

-- Fade: in over 150 ms, out over the last 550 ms (the former card's constants).
Toast.show(0, { brand = "A", title = "Fade" })
began = clock.ms
paint(began + 75)
local shadow = D.drawn[1]
local function near(a, b) return math.abs(a - b) < 1e-6 end
check(near(shadow.color.a, 0.48 * 0.5), "75 ms in: half faded in (0.48 * 0.5), got " .. shadow.color.a)
paint(began + 2000)
check(near(D.drawn[1].color.a, 0.48), "mid-life: fully shown")
paint(began + 3725)
check(near(D.drawn[1].color.a, 0.48 * 0.5), "275 ms before the end: half faded out")
paint(began + 4000)
Toast.clear()

-- Where it is drawn: inside the screen, centred, text inside the card, at every font size and at both text sizes.
local Theme = require "SecondNature/Core/UI/Theme"
for _, size in ipairs({ { 5, 13 }, { 7, 16 }, { 10, 22 }, { 14, 30 } }) do
    for _, mode in ipairs({ "normal", "large" }) do
        D.font(size[1], size[2])
        Theme.forget()
        Theme.apply(mode, "normal")
        Toast.clear()
        Toast.show(0, { brand = "SECOND NATURE", title = "A very long title that has to wrap across more than the two lines it is given room for here",
            detail = "an_enormous_unbroken_detail_token_that_cannot_wrap_anywhere_at_all_because_it_has_no_spaces", note = "short note", status = "done" })
        paint(clock.ms + 1000)
        local rects, found = {}, {}
        for _, e in ipairs(D.drawn) do
            if e.kind == "screenrect" then rects[#rects + 1] = e end
            if e.kind == "string" then found[#found + 1] = e end
        end
        local card = rects[2] -- shadow, border, fill
        check(card, "the card is drawn")
        check(card.x >= 0 and card.x + card.w <= D.screen.width and card.y >= 0 and card.y + card.h <= D.screen.height, "inside the screen at font " .. size[2] .. " " .. mode)
        check(math.abs(card.x + card.w / 2 - D.screen.width / 2) <= 1, "centred")
        check(card.y > D.screen.height / 2, "in the bottom half")
        for _, s in ipairs(found) do
            check(s.x >= card.x and s.x + s.w <= card.x + card.w, "'" .. s.text .. "' stays inside the card at font " .. size[2] .. " " .. mode .. ": " .. s.x .. ".." .. (s.x + s.w) .. " of " .. card.x .. ".." .. (card.x + card.w))
            check(s.y >= card.y and s.y + s.h <= card.y + card.h, "'" .. s.text .. "' stays inside the card vertically")
        end
        local titles = 0
        for _, s in ipairs(found) do if s.font == Theme.metrics().medium then titles = titles + 1 end end
        eq(titles, 2, "a long title takes two lines and no more")
    end
end
D.font(7, 16)
Theme.forget()
Theme.apply("normal", "normal")
Toast.clear()

-- A narrow viewport (split screen) still keeps the text inside.
D.screen.width = 330
Toast.show(0, { brand = "B", title = "Narrow viewport title", detail = "detail text that wraps" })
paint(clock.ms + 1000)
local fill
for _, e in ipairs(D.drawn) do if e.kind == "screenrect" and not fill and e.w < D.screen.width then fill = e end end
check(fill == nil or fill.x >= 0, "no card starts left of the screen")
for _, e in ipairs(D.drawn) do if e.kind == "string" then check(e.x >= 0 and e.x + e.w <= D.screen.width, "text inside a narrow screen: " .. e.text) end end
D.screen.width = 1920
Toast.clear()

-- A badge: check mark by default, a square when stopped, custom segments when given.
local function lines() local n = 0; for _, e in ipairs(D.drawn) do if e.kind == "screenline" then n = n + 1 end end; return n end
Toast.show(0, { brand = "A", title = "Done" }); paint(clock.ms + 1000)
eq(lines(), 2, "a check mark is two strokes")
Toast.clear(); Toast.show(0, { brand = "A", title = "Stopped", status = "stopped" }); paint(clock.ms + 1000)
eq(lines(), 0, "a stopped card draws a square, not strokes")
do
    -- The square is filled and centred in the badge, smaller than it, brighter than it (the former card's stop mark).
    local rects = {}
    for _, e in ipairs(D.drawn) do if e.kind == "screenrect" then rects[#rects + 1] = e end end
    local badge, square = rects[5], rects[6] -- shadow, border, fill, accent bar, badge, square
    check(badge and square and badge.w == badge.h and square.w == square.h and square.w >= 6 and square.w < badge.w, "a square inside a square badge")
    check(math.abs(square.x + square.w / 2 - (badge.x + badge.w / 2)) <= 0.5 and math.abs(square.y + square.h / 2 - (badge.y + badge.h / 2)) <= 0.5,
        "centred in the badge")
    check(square.color.r > badge.color.r and square.color.g > badge.color.g, "brighter than the badge")
end
Toast.clear(); Toast.show(0, { brand = "A", title = "Custom", mark = { { 0, -8, 0, 8 }, { -8, 0, 8, 0 }, { -6, -6, 6, 6 } } }); paint(clock.ms + 1000)
eq(lines(), 3, "a module's own mark")
-- The theme: a palette name, an accent id, else good.
Toast.clear(); Toast.show(0, { brand = "A", title = "W", theme = "warn" }); paint(clock.ms + 1000)
local bar
for _, e in ipairs(D.drawn) do if e.kind == "screenrect" and e.w == 3 then bar = e end end
check(near(bar.color.r, Theme.colors.warn.r), "the accent bar takes the theme's colour")
Theme.setAccent("custom", { r = 0.1, g = 0.2, b = 0.3 })
Toast.clear(); Toast.show(0, { brand = "A", title = "W", theme = "custom" }); paint(clock.ms + 1000)
for _, e in ipairs(D.drawn) do if e.kind == "screenrect" and e.w == 3 then bar = e end end
check(near(bar.color.g, 0.2), "a module's accent by id")

-- The queue is bounded; a new character replaces the old queue; the world ends them.
Toast.clear()
for i = 1, Toast.MAX + 5 do Toast.show(0, { brand = "A", title = "n" .. i }) end
eq(#Toast.queue(0), Toast.MAX, "no more than MAX wait")
eq(Toast.queue(0)[1].title, "n1", "the one showing is kept")
eq(Toast.queue(0)[2].title, "n7", "the oldest waiting ones were dropped")
local before = #D.ui
players[0] = survivor(0)
paint(clock.ms + 10)
eq(#Toast.queue(0), 0, "a new character does not inherit the last one's cards")
Toast.show(1, { brand = "A", title = "x" })
events.fire("OnGameStart")
eq(#Toast.queue(1), 0, "a new world clears them")
Toast.show(1, { brand = "A", title = "y" })
events.fire("OnDisconnect")
eq(#Toast.queue(1), 0, "and a disconnect")
eq(#D.ui, before, "all through: no UI element ever, so a card cannot take a click or a key")
S.pass("toast: lazy install, queues per player, four-second wall-clock life, fades, placement at every font size")
