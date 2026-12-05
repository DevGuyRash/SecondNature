-- World markers and "show me" highlights, each owned by the character it was made for and removed explicitly (or when its
-- life is up, or its character is gone). The game's markers are global objects that nothing frees by itself; this keeps the
-- record of who made which, so one character's markers never remove another's.
--
--   Marker.homing(character, x, y, opts)    an arrow at the edge of that character's screen pointing at (x, y)
--   Marker.square(character, square, opts)  a ring on a grid square (the game draws it for every player)
--   Marker.outline(character, object, opts) the outline of a world object, for that character's player only
--   Marker.remove(marker)                   one marker; true when it was still there
--   Marker.clear(character[, tag])          every marker of the character (or those with this tag)
--   Marker.list(character[, tag])           the character's live markers
--   Marker.show(character, spec)            "show me": a homing arrow to spec.point { x, y, z }, and the outline of spec.object when
--                                           there is one; one at a time for a character (a new one replaces the last). The arrow goes
--                                           when the character stands within spec.arrive tiles (default 1) of the point on its floor
--                                           (the outline stays spec.linger ms, default 5000, to tell the thing from its neighbours),
--                                           and everything goes after spec.ms (default 20000)
--   Marker.tick()                           ends what is over; `Marker.install()` calls it about four times a second
--   Marker.install()                        the tick, and clearing a character's markers when they die (through Hooks, module "core")
-- opts: color { r, g, b } (default the palette's accent), tag (text, to clear a kind together), ms (a life; default none),
-- radius (a square's, default 0.6 tiles). A marker is { kind, character, tag, since, till, raw } where `raw` is the game's own
-- marker. A game call that fails leaves no marker (the call returns nil), never an error.
-- Built from the former "show me" (homing point and outline highlight, one at a time, ended on arrival or after 20 s) and the
-- markers on the ground where a broken weapon's parts fell.
local Theme = require "SecondNature/Core/UI/Theme"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Body = require "SecondNature/Core/Body/Body"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Marker = {}

Marker.MAX = 64            -- live markers one character may have; past it the oldest goes
Marker.SHOW_MS = 20000
Marker.LINGER_MS = 5000
Marker.TICK_MS = 250

local byNum = {}           -- player number -> its markers, oldest first
local installed = false

local function now() return getTimestampMs and getTimestampMs() or 0 end

local function numOf(character)
    local body = Body.of(character)
    return body and body.num or nil
end

local function colorOf(opts)
    local c = opts and opts.color or Theme.colors.accent
    return Num.of(c.r, 1), Num.of(c.g, 1), Num.of(c.b, 1)
end

local function lifeOf(opts, since)
    local ms = opts and Num.of(opts.ms, nil)
    return ms and since + ms or nil
end

local function add(character, kind, raw, opts, extra)
    local num = numOf(character)
    if raw == nil or num == nil then return nil end
    local since = now()
    local marker = { kind = kind, character = character, num = num, tag = opts and opts.tag, since = since,
        till = lifeOf(opts, since), raw = raw }
    for key, value in pairs(extra or {}) do marker[key] = value end
    local list = byNum[num]
    if not list then
        list = {}
        byNum[num] = list
    end
    list[#list + 1] = marker
    if #list > Marker.MAX then Marker.remove(list[1]) end
    return marker
end

function Marker.homing(character, x, y, opts)
    x, y = Num.of(x, nil), Num.of(y, nil)
    -- The owner first: a game marker is never made for a character the record cannot hold it for.
    if not x or not y or not getWorldMarkers or numOf(character) == nil then return nil end
    local r, g, b = colorOf(opts)
    local raw = Safe.try(function() return getWorldMarkers():addPlayerHomingPoint(character, x, y, r, g, b, 1) end)
    return add(character, "homing", raw, opts)
end

function Marker.square(character, square, opts)
    if square == nil or not getWorldMarkers or numOf(character) == nil then return nil end
    local r, g, b = colorOf(opts)
    local radius = Num.of(opts and opts.radius, 0.6)
    local raw = Safe.try(function() return getWorldMarkers():addGridSquareMarker(square, r, g, b, true, radius) end)
    return add(character, "square", raw, opts)
end

function Marker.outline(character, object, opts)
    local num = numOf(character)
    if object == nil or num == nil or type(object.setOutlineHighlight) ~= "function" then return nil end
    -- A player is never outlined (the game draws a world object's outline, not a survivor's).
    if instanceof and Safe.try(instanceof, object, "IsoPlayer") == true then return nil end
    local r, g, b = colorOf(opts)
    -- The colour first: a highlight that is switched on is always one that is recorded (nothing is left on if either call fails).
    local ok = pcall(function()
        object:setOutlineHighlightCol(num, r, g, b, 1)
        object:setOutlineHighlight(num, true)
    end)
    if not ok then return nil end
    return add(character, "outline", object, opts)
end

-- Takes the game's marker out; whatever the game says, ours is gone from the record.
local function release(marker)
    local raw, character = marker.raw, marker.character
    if marker.kind == "homing" then
        local removed = Safe.try(function() return getWorldMarkers():removePlayerHomingPoint(character, raw) end)
        if removed == nil then Safe.call(raw, "remove") end
    elseif marker.kind == "square" then
        local removed = Safe.try(function() return getWorldMarkers():removeGridSquareMarker(raw) end)
        if removed == nil then Safe.call(raw, "remove") end
    elseif marker.kind == "outline" then
        -- The highlight is one per object and player: it stays on while another record of it is left.
        for _, other in ipairs(byNum[marker.num] or {}) do
            if other.kind == "outline" and other.raw == raw then return end
        end
        Safe.call(raw, "setOutlineHighlight", marker.num, false)
    end
end

function Marker.remove(marker)
    if type(marker) ~= "table" then return false end
    local list = byNum[marker.num]
    for i, other in ipairs(list or {}) do
        if other == marker then
            table.remove(list, i)
            release(marker)
            return true
        end
    end
    return false
end

function Marker.list(character, tag)
    local num = numOf(character)
    local out = {}
    for _, marker in ipairs(byNum[num] or {}) do
        if marker.character == character and (tag == nil or marker.tag == tag) then out[#out + 1] = marker end
    end
    return out
end

function Marker.clear(character, tag)
    local removed = 0
    for _, marker in ipairs(Marker.list(character, tag)) do
        if Marker.remove(marker) then removed = removed + 1 end
    end
    return removed
end

-- The game started a new world: its markers are gone with it, so the record is too.
function Marker.reset() byNum = {} end

local SHOW = "show"

function Marker.show(character, spec)
    if type(spec) ~= "table" then return false end
    Marker.clear(character, SHOW)
    local point = spec.point
    if type(point) ~= "table" or Num.of(point.x, nil) == nil or Num.of(point.y, nil) == nil then return false end
    local ms = Num.of(spec.ms, Marker.SHOW_MS)
    local color = spec.color
    local arrow = Marker.homing(character, point.x, point.y, { color = color, tag = SHOW, ms = ms })
    local outline = spec.object and Marker.outline(character, spec.object, { color = color, tag = SHOW, ms = ms })
    if arrow then
        arrow.arrive = Num.of(spec.arrive, 1)
        arrow.target = { x = point.x, y = point.y, z = Num.of(point.z, 0) }
        arrow.linger = Num.of(spec.linger, Marker.LINGER_MS)
        arrow.outline = outline or nil
    end
    return arrow ~= nil or outline ~= nil
end

local function standing(character)
    local square = Safe.call(character, "getCurrentSquare")
    if not square then return nil end
    return Num.of(Safe.call(square, "getX"), nil), Num.of(Safe.call(square, "getY"), nil), Num.of(Safe.call(square, "getZ"), nil)
end

-- Ends what is over: a life that is up, a character no longer in its slot, an arrow whose character has come to the place.
function Marker.tick()
    local t = now()
    for num, list in pairs(byNum) do
        local live = {}
        for i = 1, #list do live[i] = list[i] end
        for _, marker in ipairs(live) do
            local present = getSpecificPlayer and getSpecificPlayer(num) == marker.character
            if not present or (marker.till and (t >= marker.till or t < marker.since)) then
                Marker.remove(marker)
            elseif marker.target then
                local x, y, z = standing(marker.character)
                local target = marker.target
                if x and z == target.z and math.abs(x - target.x) <= marker.arrive and math.abs(y - target.y) <= marker.arrive then
                    -- Once there, the outline alone still tells it from its neighbours for a moment.
                    if marker.outline then marker.outline.till = t + marker.linger end
                    Marker.remove(marker)
                end
            end
        end
    end
end

function Marker.install()
    if installed then return true end
    installed = true
    Hooks.on("core", "OnPlayerDeath", function(character) Marker.clear(character) end, "marker.died")
    Hooks.on("core", "OnGameStart", Marker.reset, "marker.start")
    local last = 0
    Hooks.on("core", "OnTick", function()
        local t = now()
        if t - last >= Marker.TICK_MS or t < last then
            last = t
            Marker.tick()
        end
    end, "marker.tick", { rest = false })
    return true
end

return Marker
