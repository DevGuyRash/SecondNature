-- Bottom-centre cards for when something finishes or stops. One queue per local player number: the first card shows
-- for four seconds (by the wall clock: a pause does not hold a card up), then the next. Cards are drawn straight to the
-- screen in OnPostUIDraw: no UI element, focus, input handler or hit rectangle, so a card never takes a click or a key
-- and nothing waits for it.
--
-- A card: { brand, title, detail?, note?, theme?, status?, mark? }
--   theme   a palette colour name (`good`, `warn`, ...) or an accent id of `Theme.accent`; default `good`
--   status  "stopped" draws a square in the badge instead of a mark
--   mark    "check" (default) or a list of line segments {x1, y1, x2, y2} on a 32-unit grid centred on the badge
-- Nothing runs at load: `Toast.install()` (the first `Toast.show` calls it; the runtime may too) puts the draw and the
-- clearing in through Hooks.
-- Built from Autopilot's and the former Logistics' identical CompletionHUD.
local Theme = require "SecondNature/Core/UI/Theme"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Clock = require "SecondNature/Core/Runtime/Clock"

local Toast = {}
Toast.lifetime = 4000
Toast.MAX = 8 -- cards waiting for one player; the oldest waiting card goes first

local floor, min, max = math.floor, math.min, math.max
local queues = {}
local installed = false

local CHECK = { { -8, 0, -3, 5 }, { -3, 5, 8, -7 } }

-- "6m 24s", "18s", "1h 2m": a length of time as a card says it.
function Toast.duration(seconds)
    local n = max(0, floor(tonumber(seconds) or 0))
    if n >= 3600 then return string.format("%dh %dm", floor(n / 3600), floor(n / 60) % 60) end
    if n >= 60 then return string.format("%dm %ds", floor(n / 60), n % 60) end
    return tostring(n) .. "s"
end

local function colorOf(card)
    local name = card.theme
    return Theme.colors[name or "good"] or Theme.accent(name) or Theme.colors.good
end

-- Whole lines of the room a card's text has, at most `lines`, the last cut with dots.
local function layout(card, sw, m)
    local pad = max(8, floor(m.smallH * 0.6))
    local width = min(sw - pad * 2, max(320, m.smallH * 25))
    local badge = width >= 310 and m.smallH * 2 or 0
    local inset = pad * 2 + badge + (badge > 0 and pad or 0)
    local room = width - inset - pad
    local title = Theme.lines(card.title, room, m.medium, 2)
    local detail = Theme.lines(card.detail, room, m.small, 2)
    local note = Theme.lines(card.note, room, m.small, 2)
    return { sw = sw, version = Theme.version, pad = pad, width = width, inset = inset, badge = badge,
        title = title, detail = detail, note = note,
        height = pad * 2 + m.smallH + #title * m.mediumH + (#detail + #note) * m.smallH + 8 }
end

local function drawCard(num, card, age)
    local sw, sh = getPlayerScreenWidth(num), getPlayerScreenHeight(num)
    if sw < 160 or sh < 100 then return end
    local m = Theme.metrics()
    local tm, sr = getTextManager(), getRenderer()
    local l = card.layout
    if not l or sw ~= l.sw or l.version ~= Theme.version then
        l = layout(card, sw, m)
        card.layout = l
    end
    if l.height + l.pad * 2 > sh then return end
    local x = floor(getPlayerScreenLeft(num) + (sw - l.width) / 2)
    -- Clear the hotbar without drawing over the character in a short split-screen viewport.
    local bottomPad = min(max(l.pad, floor(sh * 0.10)), m.smallH * 5, sh - l.height - l.pad)
    local y = floor(getPlayerScreenTop(num) + sh - l.height - bottomPad)
    local a = min(1, age / 150, (Toast.lifetime - age) / 550)
    local c, w, h = colorOf(card), l.width, l.height
    local window, border, text, dim = Theme.colors.window, Theme.colors.border, Theme.colors.text, Theme.colors.dim
    sr:renderRect(x + 2, y + 3, w, h, 0, 0, 0, 0.48 * a)
    sr:renderRect(x, y, w, h, border.r, border.g, border.b, a)
    sr:renderRect(x + 1, y + 1, w - 2, h - 2, window.r, window.g, window.b, a)
    sr:renderRect(x, y + 4, 3, h - 8, c.r, c.g, c.b, a)
    if l.badge > 0 then
        local size = l.badge
        local bx, by = x + l.pad + 3, y + floor((h - size) / 2)
        sr:renderRect(bx, by, size, size, c.r * 0.3, c.g * 0.3, c.b * 0.3, a)
        if card.status == "stopped" then
            local edge = max(6, floor(size * 0.375))
            sr:renderRect(bx + floor((size - edge) / 2), by + floor((size - edge) / 2), edge, edge, c.r, c.g, c.b, a)
        else
            local cx, cy, scale = bx + size / 2, by + size / 2, size / 32
            for _, v in ipairs(type(card.mark) == "table" and card.mark or CHECK) do
                sr:renderline(nil, floor(cx + v[1] * scale), floor(cy + v[2] * scale),
                    floor(cx + v[3] * scale), floor(cy + v[4] * scale), c.r, c.g, c.b, a, max(2, scale * 2))
            end
        end
    end
    local tx, ty = x + l.inset, y + l.pad
    tm:DrawString(m.small, tx, ty, tostring(card.brand or Theme.brandMark), c.r, c.g, c.b, a)
    ty = ty + m.smallH + 2
    for _, s in ipairs(l.title) do
        tm:DrawString(m.medium, tx, ty, s, text.r, text.g, text.b, a)
        ty = ty + m.mediumH
    end
    ty = ty + 2
    for _, lines in ipairs({ l.detail, l.note }) do
        for _, s in ipairs(lines) do
            tm:DrawString(m.small, tx, ty, s, dim.r, dim.g, dim.b, a)
            ty = ty + m.smallH
        end
    end
    local bar = min(54, floor(w / 5))
    sr:renderRect(x + w - l.pad - bar, y + h - 5, bar, 2, border.r, border.g, border.b, a)
    local remaining = floor(bar * (1 - age / Toast.lifetime))
    if remaining > 0 then sr:renderRect(x + w - l.pad - bar, y + h - 5, remaining, 2, c.r, c.g, c.b, a) end
end

local function draw()
    for num, queue in pairs(queues) do
        if getSpecificPlayer(num) ~= queue.player then
            queues[num] = nil
        else
            local now = Clock.wallMs()
            if now - queue.start >= Toast.lifetime then
                table.remove(queue, 1)
                queue.start = now
            end
            if queue[1] then drawCard(num, queue[1], max(0, now - queue.start))
            else queues[num] = nil end
        end
    end
end

-- Every card of every player goes (a new world, a disconnect).
function Toast.clear() queues = {} end

-- Puts the draw and the clearing in through Hooks (module "core"); again is harmless. True once the draw is in.
function Toast.install()
    if installed then return true end
    local drawn = Hooks.on("core", "OnPostUIDraw", draw, "toast.draw")
    if not drawn then return false end
    Hooks.on("core", "OnGameStart", Toast.clear, "toast.start")
    Hooks.on("core", "OnDisconnect", Toast.clear, "toast.disconnect")
    installed = true
    return true
end

-- Queues a card for the local player number `num`. Returns true when it was queued: there is such a player and the
-- draw is installed.
function Toast.show(num, card)
    if type(card) ~= "table" or not Toast.install() then return false end
    local player = getSpecificPlayer(num)
    if not player then return false end
    local queue = queues[num]
    if not queue or queue.player ~= player then
        queue = { player = player, start = Clock.wallMs() }
        queues[num] = queue
    end
    queue[#queue + 1] = card
    if #queue > Toast.MAX then table.remove(queue, 2) end
    return true
end

-- The cards waiting for a player, the one showing first (a copy of the list, not of the cards).
function Toast.queue(num)
    local out = {}
    for i, card in ipairs(queues[num] or {}) do out[i] = card end
    return out
end

return Toast
