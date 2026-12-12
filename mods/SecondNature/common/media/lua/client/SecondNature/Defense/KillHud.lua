-- The kill counter: one small piece of the core's HUD (Core/UI/Hud) per local survivor. It is only a view of Defense/KillHistory,
-- which counts the kills; this file draws a number and says what a click, a hover and the right-click menu do. Hiding it
-- (its setting, or "Hide this panel") never stops the counting, which is installed by the module whatever this says.
--
-- It shows the session's kills until the player chooses another window, with no setup:
--   * a click flips through the windows (session, past 30 minutes, past day, past week, this fight, the player's own lookback
--     once set, and the count since tracking began for this survivor in this world);
--   * hovering lists every window at once, then the earlier fights (newest first, how many kills and how long ago), says when the
--     history could not be saved (so only this session is counted), and says how to flip and where the menu is;
--   * the right-click menu (the frame adds lock, hide and reset) picks a window, sets the lookback in minutes in the core's own
--     dialog (Kit.ask), and turns the streak on or off (the streak is off by default).
-- Under the number: the window's name, and when a fight has kills, "Fight n" (or "Last fight n" once a minute has passed
-- without a kill); with the streak on and running at two or more, "Streak n" takes that line's place, since it is the same count.
-- All of it takes its fonts and colours from the frame's look, so the text size and contrast settings and a split-screen
-- player's own part of the screen are the core's.
--
-- What each survivor chose is kept in the frame's own settings (`Hud.get/set`, keys `defense.kills.show` and
-- `defense.kills.custom`), so each local player has their own and they come back with the HUD. Nothing runs at load.
local Theme = require "SecondNature/Core/UI/Theme"
local Hud = require "SecondNature/Core/UI/Hud"
local Body = require "SecondNature/Core/Body/Body"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Log = require "SecondNature/Core/Runtime/Log"
local Num = require "SecondNature/Core/Lang/Num"
local Text = require "SecondNature/Core/Lang/Text"
local Options = require "SecondNature/Defense/Options"

local KillHud = {}

local KEY = "defense.kills"            -- the piece's frame key: Hud.piece("defense", "kills")
local SHOW, CUSTOM = KEY .. ".show", KEY .. ".custom"
local PAD = 8
local MIN_WIDTH = 84
local TOP = 48                         -- as the status line: below the top-docked inventory and loot window title bars
local RIGHT = 80                       -- clear of the game's moodles along the right edge
local REFRESH_MS = 500                 -- the history is read at most this often per survivor: the frame asks every frame
local MAX_LOOKBACK = 10080             -- the player's own lookback: at most a week, in minutes
local STREAK_FROM = 2                  -- a streak of one is just a kill
local FIGHTS_SHOWN = 5                 -- earlier fights listed on the hover

-- The text is the translation file's: UI_SecondNature_defense_<id>.
local function say(id, ...) return Theme.t("defense_" .. id, ...) end

-- The windows, in the order a click flips through them. `field` is the counter KillHistory.summary gives.
local WINDOWS = {
    { id = "session", field = "session", label = "killsSession" },
    { id = "halfHour", field = "halfHour", label = "killsHalfHour" },
    { id = "day", field = "day", label = "killsDay" },
    { id = "week", field = "week", label = "killsWeek" },
    { id = "fight", field = "fight", label = "killsFightAny" },
    { id = "custom", field = "custom", label = "killsCustom" },
    { id = "total", field = "total", label = "killsTotal" },
}
local byId = {}
for _, window in ipairs(WINDOWS) do byId[window.id] = window end

-- History ----------------------------------------------------------------------------------------------------------------------

-- Found when first needed: the counting is another file's, and this one defines only tables at load.
local function history() return require "SecondNature/Defense/KillHistory" end

-- The player's own lookback in whole minutes, or nil until they have set one (the history then reads its default).
local function customMinutes(num)
    local minutes = Num.of(Hud.get(num, CUSTOM), nil)
    if minutes and minutes >= 1 and minutes == math.floor(minutes) then return minutes end
    return nil
end

local function whole(n) return Text.decimal(n, 0) end

-- "90 min", "3 h", "2 d": the lookback as the player would say it.
local function span(minutes)
    if minutes >= 1440 and minutes % 1440 == 0 then return say("killsDayUnit", whole(minutes / 1440)) end
    if minutes >= 120 and minutes % 60 == 0 then return say("killsHour", whole(minutes / 60)) end
    return say("killsMin", whole(minutes))
end

-- The window shown for a survivor: their choice, the session when they have not chosen (or chose their own lookback and have none).
local function chosen(num)
    local window = byId[Hud.get(num, SHOW)] or byId.session
    if window.id == "custom" and not customMinutes(num) then return byId.session end
    return window
end

-- What a survivor's history says, read at most every REFRESH_MS: `size`, `draw` and `tip` all ask every frame. A failure is logged
-- once by the guard and the piece goes until it works again (a counter with no numbers shows nothing, not zeros).
local kept = {}
local function read(character, num)
    local minutes = customMinutes(num)
    local at = Clock.wallMs()
    local last = kept[num]
    if last and last.character == character and last.minutes == minutes and at >= last.at and at - last.at < REFRESH_MS then return last.data or nil end
    local data = Log.guard("defense.killhud.read", function() return history().summary(character, minutes) end)
    if type(data) ~= "table" then data = false end
    kept[num] = { character = character, minutes = minutes, at = at, data = data }
    return data or nil
end

-- A change the player made: the next frame reads the history afresh.
local function forget(num) kept[num] = nil end

local function count(data, field)
    return math.max(0, Num.round(Num.of(data[field], 0)))
end

-- A fight is current while the streak runs (it is zero after a minute without a kill) and the last one after that.
local function fighting(data) return count(data, "streak") > 0 end

local function labelOf(window, data, minutes)
    if window.id == "fight" then return say(fighting(data) and "killsFight" or "killsLastFight") end
    if window.id == "custom" then return say("killsCustom", span(minutes)) end
    return say(window.label)
end

-- What the piece says for one reading of the history, worked out again only when the reading, the window, the text size or the
-- streak switch changes (the frame draws every frame). `w` and `h` are the content's size.
local function said(frame, character)
    local num = frame.num
    local data = read(character, num)
    if not data then return nil end
    local window, minutes, streak = chosen(num), customMinutes(num), Options.killStreak()
    local last = frame.killSaid
    if last and last.data == data and last.window == window and last.minutes == minutes and last.streak == streak and last.theme == Theme.version then return last end
    local m = Theme.metrics()
    local font = frame.font or m.small
    local active = fighting(data)
    local fight, run = count(data, "fight"), count(data, "streak")
    -- One line, never two for the same count: a running streak is the fight's own count, so it replaces the fight line, and
    -- neither is drawn under the window that already is that fight.
    local extra
    if window.id ~= "fight" then
        if streak and run >= STREAK_FROM then extra = say("killsStreakLine", whole(run))
        elseif fight > 0 then extra = say(active and "killsFightLine" or "killsLastFightLine", whole(fight)) end
    end
    local view = {
        data = data, window = window, minutes = minutes, streak = streak, theme = Theme.version, font = font, active = active,
        main = whole(count(data, window.field)), label = labelOf(window, data, minutes), extra = extra,
    }
    local widest = math.max(Theme.width(view.main, m.medium), Theme.width(view.label, font), view.extra and Theme.width(view.extra, font) or 0)
    view.w = math.max(MIN_WIDTH, widest + 2 * PAD)
    view.h = m.mediumH + Theme.line(font) * (view.extra and 2 or 1) + 8
    frame.killSaid = view
    return view
end

-- The fights before the current or last one, newest first, as { kills, minutes } (whole minutes ago), at most FIGHTS_SHOWN. The
-- history lists the current or last fight first; the hover already shows its count, so it is left out here, and so is any fight
-- without kills. Read only when the hover is built, never every frame.
local function earlier(character, data)
    local list = Log.guard("defense.killhud.fights", function() return history().fights(character, FIGHTS_SHOWN + 1) end)
    local found = {}
    if type(list) ~= "table" then return found end
    local shown = count(data, "fight")
    for i, fight in ipairs(list) do
        local kills = type(fight) == "table" and Num.of(fight.count, nil) or nil
        local ago = type(fight) == "table" and Num.of(fight.minutesAgo, nil) or nil
        kills = kills and math.max(0, Num.round(kills)) or 0
        if kills > 0 and ago and not (i == 1 and kills == shown) and #found < FIGHTS_SHOWN then
            found[#found + 1] = { kills = kills, minutes = math.max(0, math.floor(ago)) }
        end
    end
    return found
end

-- Every window at once, then the earlier fights, for the hover.
local function tipText(frame, character)
    local num = frame.num
    local data = read(character, num)
    if not data then return nil end
    local minutes, streak = customMinutes(num), Options.killStreak()
    local last = frame.killTip
    if last and last.data == data and last.minutes == minutes and last.streak == streak and last.text then return last.text end
    local run = count(data, "streak")
    local lines = {}
    for _, window in ipairs(WINDOWS) do
        if window.id ~= "custom" or minutes then
            -- A running streak is this fight's count under its other name: one row, not two.
            local label = window.id == "fight" and streak and run >= STREAK_FROM and say("killsStreakTip") or labelOf(window, data, minutes)
            lines[#lines + 1] = label .. ": " .. whole(count(data, window.field))
        end
    end
    local fights = earlier(character, data)
    if #fights > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = say("killsEarlier")
        for _, fight in ipairs(fights) do lines[#lines + 1] = say("killsEarlierLine", span(fight.minutes), whole(fight.kills)) end
    end
    if data.unsaved == true then
        lines[#lines + 1] = ""
        lines[#lines + 1] = say("killsUnsaved")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = say("killsTipHint")
    local text = Text.escapeRich(table.concat(lines, "\n"))
    frame.killTip = { data = data, minutes = minutes, streak = streak, text = text }
    return text
end

-- The piece -------------------------------------------------------------------------------------------------------------------

-- The content's size: it grows at once when its text does not fit and is made narrower only when 12 pixels or more too wide, so
-- the counter does not shiver as numbers change.
local function size(frame, character)
    local m = Theme.metrics()
    local view = said(frame, character)
    if not view then return frame.killWidth or MIN_WIDTH, m.mediumH + Theme.line(frame.font or m.small) + 8 end
    local screenW = select(3, Hud.screen(frame.num))
    local target = Num.clamp(view.w, MIN_WIDTH, math.max(MIN_WIDTH, (screenW or 1920) * 0.4))
    local width = frame.killWidth
    if not width or target > width or width - target >= 12 then width = target; frame.killWidth = width end
    return width, view.h
end

local function draw(frame, character, x, y, w, h)
    local view = said(frame, character)
    if not view then return end
    local m = Theme.metrics()
    local look = frame.look
    local room = w - 2 * PAD
    local font, line = view.font, Theme.line(view.font)
    local text, muted, accent = look.text, look.muted, look.accent
    frame:drawText(Theme.fit(view.main, room, m.medium), x + PAD, y + 3, text.r, text.g, text.b, 1, m.medium)
    local top = y + 4 + m.mediumH
    frame:drawText(Theme.fit(view.label, room, font), x + PAD, top, muted.r, muted.g, muted.b, 1, font)
    if view.extra then
        local c = view.active and accent or muted
        frame:drawText(Theme.fit(view.extra, room, font), x + PAD, top + line, c.r, c.g, c.b, 1, font)
    end
end

-- Shown while the setting is on and the history answers. Counting does not depend on this.
local function wanted(character)
    if not Options.killHud() then return false end
    local body = Body.of(character)
    if not (body and body.num ~= nil) then return false end
    return read(character, body.num) ~= nil
end

-- Top right of the survivor's own screen, where no other piece starts (the status line is top centre, the vitals left, the map
-- strip bottom centre), until the player moves it.
local function home(num, screen, w, h)
    return math.max(screen.left, screen.left + screen.width - w - RIGHT), screen.top + math.min(TOP, math.max(0, screen.height - h))
end

-- A window picked (by a click or the menu).
local function choose(frame, window)
    Hud.set(frame.num, SHOW, window.id)
    forget(frame.num)
    frame.killSaid, frame.killTip = nil, nil
end

-- A click that was not a drag: the next window (the player's own lookback only once they have set one).
local function click(frame)
    local num = frame.num
    local now, minutes = chosen(num), customMinutes(num)
    local list = {}
    for _, window in ipairs(WINDOWS) do
        if window.id ~= "custom" or minutes then list[#list + 1] = window end
    end
    for i, window in ipairs(list) do
        if window == now then return choose(frame, list[i % #list + 1]) end
    end
    choose(frame, list[1])
end

-- The lookback in minutes, asked in the core's own dialog (it never pauses or changes the game's speed). An answer that is not whole
-- minutes, 1 to a week, asks again.
local function ask(frame, again)
    local Kit = require "SecondNature/Core/UI/Kit"
    local num = frame.num
    Kit.ask({
        text = say(again and "killsAskAgain" or "killsAsk", whole(MAX_LOOKBACK)), player = num, intent = "defense.killhud.lookback", module = "defense",
        default = customMinutes(num) or 30, longest = #tostring(MAX_LOOKBACK),
        ok = function(value)
            local minutes = Num.of(value, nil)
            if not (minutes and Num.integer(minutes, 1, MAX_LOOKBACK)) then return ask(frame, true) end
            Hud.set(num, CUSTOM, minutes)
            choose(frame, byId.custom)
        end,
    })
end

-- The right-click menu (the frame adds lock, hide, separate and reset): one submenu.
local function menu(character, frame)
    local num = frame.num
    return {
        { id = "kills", label = say("killsMenu"), icon = "info", children = function()
            local entries = {}
            for _, window in ipairs(WINDOWS) do
                entries[#entries + 1] = {
                    id = "show." .. window.id,
                    label = function() return window.id == "custom" and say("killsCustom", span(customMinutes(num) or 30)) or say(window.label) end,
                    when = function() return window.id ~= "custom" or customMinutes(num) ~= nil end,
                    checked = function() return chosen(num) == window end,
                    run = function() choose(frame, window) end,
                }
            end
            entries[#entries + 1] = { id = "lookback", label = say("killsSetLookback"), icon = "settings", run = function() ask(frame, false) end }
            entries[#entries + 1] = { id = "streak", label = say("killsStreakToggle"), icon = "switch",
                checked = function() return Options.killStreak() end,
                run = function()
                    Options.set("killStreak", not Options.killStreak())
                    frame.killSaid, frame.killTip = nil, nil
                end }
            return entries
        end },
    }
end

-- "Hide this panel" turns the setting off, as the page's own tick does (counting goes on); it comes back with the tick.
local function hide() return Options.set("killHud", false) end

function KillHud.piece()
    return {
        title = function() return say("killsTitle") end,
        size = size, home = home, draw = draw, click = click, menu = menu, hide = hide, wanted = wanted, tip = tipText,
    }
end

-- Puts the counter among the core HUD's pieces (the HUD's events, and where each piece was left, are the core's).
function KillHud.install()
    Hud.piece("defense", "kills", KillHud.piece())
    Hud.install()
end

return KillHud
