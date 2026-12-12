-- Use the game's per-survivor tally. Seeing a dead zombie or hitting one does not assign its kill.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Owner = require "SecondNature/Core/Data/Owner"
local Schema = require "SecondNature/Core/Data/Schema"
local Num = require "SecondNature/Core/Lang/Num"
local Safe = require "SecondNature/Core/Lang/Safe"
local Log = require "SecondNature/Core/Runtime/Log"

local KillHistory = {}
local schema = {version = 1}
local seats = {}
local GAP, PAGE = 60, 128
local function seconds() return math.floor(Clock.wallMs() / 1000) end

-- One entry per second with kills, and cumulative counts for interval queries.
local function append(s, at, count)
    local n = #s.times
    local last = s.times[n]
    if not last or at - last > GAP then s.fight = 0 end
    s.fight, s.total = s.fight + count, s.total + count
    if not last or at > last then n = n + 1 end
    s.times[n], s.sums[n] = math.max(last or at, at), s.total
end

local function empty()
    return {times = {}, sums = {}, session = 0, fight = 0, total = 0}
end

-- Only the open page changes in ordinary play. A full page is copied before
-- advancing the head, so an interrupted write cannot count its kills twice.
local function readPage(history, data)
    if type(data) ~= "table" or #data % 2 ~= 0 or #data > PAGE * 2 then return false end
    for i = 1, #data, 2 do
        local at, count = data[i], data[i + 1]
        if not Num.integer(at, 0, Num.LIMIT) or not Num.integer(count, 1, Num.INT_MAX) then return false end
        append(history, at, count)
    end
    return true
end

local function failed(s)
    s.loading, s.unavailable = nil, true
    Log.module("defense"):warn("kills.unavailable", {}, s.player)
end

-- Decode one page per update. Counts during loading are added only after the
-- last page is checked, so a damaged file is never overwritten by a partial read.
local function attach(s)
    if not s.loading then
        local world, key = Owner.world(), Owner.player(s.player)
        if not world or not key then return end
        local path = "defense/" .. world .. "/kills/" .. key
        local data, info = Schema.load(path, schema)
        if info.readOnly or info.error or info.damaged and not data then return failed(s) end
        if data == nil then data = {pages = 0, tail = {}} end
        if type(data) ~= "table" or not Num.integer(data.pages, 0, 100000) then return failed(s) end
        s.loading = {path = path, head = data, next = 1, history = empty()}
    end
    local load = s.loading
    local history = load.history
    if load.next <= load.head.pages then
        local prior, meta = Schema.load(load.path .. "-" .. load.next, schema)
        if meta.readOnly or not readPage(history, prior) or #prior ~= 2 * PAGE then return failed(s) end
        load.next = load.next + 1
        return
    end
    if not readPage(history, load.head.tail) then return failed(s) end
    for i, at in ipairs(s.times) do append(history, at, s.sums[i] - (s.sums[i - 1] or 0)) end
    s.pages, s.loading = load.head.pages, nil
    s.path, s.times, s.sums = load.path, history.times, history.sums
    s.fight, s.total = history.fight, history.total
end

local function pageData(s, page)
    local data = {}
    for i = page * PAGE + 1, math.min(#s.times, (page + 1) * PAGE) do
        data[#data + 1] = s.times[i]
        data[#data + 1] = s.sums[i] - (s.sums[i - 1] or 0)
    end
    return data
end

local function save(s)
    if not s.dirty then return end
    if not s.path and not s.unavailable then
        repeat attach(s) until not s.loading
    end
    if not s.path then return end
    local pages = s.pages
    while #s.times > (pages + 1) * PAGE do
        local ok, why = Schema.save(s.path .. "-" .. (pages + 1), pageData(s, pages), schema)
        if not ok then Log.module("defense"):warn("kills.save", {reason = why}); return end
        pages = pages + 1
    end
    local ok, why = Schema.save(s.path, {pages = pages, tail = pageData(s, pages)}, schema)
    if ok then s.pages, s.dirty = pages, nil
    else Log.module("defense"):warn("kills.save", {reason = why}) end
end

local function current(player)
    local slot = Num.of(Safe.call(player, "getPlayerNum"))
    if slot == nil or not Safe.call(player, "isLocalPlayer") or getSpecificPlayer(slot) ~= player then return end
    local s = seats[slot]
    if not s or s.player ~= player then
        if s then save(s) end
        s = empty()
        s.player, seats[slot] = player, s
    end
    return s
end

local function update(player)
    local s = current(player)
    if not s then return end
    local now = seconds()
    local kills = Num.of(Safe.call(player, "getZombieKills"))
    if kills then
        if s.last and kills > s.last then
            local delta = kills - s.last
            append(s, now, delta)
            s.session = s.session + delta
            s.dirty = s.dirty or now
        end
        s.last = kills
    end
    if not s.path and not s.unavailable and (s.loading or not s.retry or now >= s.retry) then
        s.retry = now + 5
        attach(s)
    end
    if s.path and s.dirty and now - s.dirty >= 5 then
        save(s)
        if s.dirty then s.dirty = now end
    end
end

local function through(s, at)
    local low, high = 1, #s.times
    while low <= high do
        local mid = math.floor((low + high) / 2)
        if s.times[mid] <= at then low = mid + 1 else high = mid - 1 end
    end
    return s.sums[high] or 0
end

function KillHistory.count(player, from, to)
    local s = current(player)
    if not s or to < from then return 0 end
    return through(s, to) - through(s, math.ceil(from) - 1)
end

function KillHistory.session(player)
    local s = current(player)
    return s and s.session or 0
end

function KillHistory.fights(player, limit)
    local s, result, now = current(player), {}, seconds()
    if not s then return result end
    local i = #s.times
    while i > 0 and #result < limit do
        local last, total = s.times[i], s.sums[i]
        repeat i = i - 1 until i == 0 or s.times[i + 1] - s.times[i] > GAP
        result[#result + 1] = {count = total - (s.sums[i] or 0), minutesAgo = math.max(0, math.floor((now - last) / 60))}
    end
    return result
end

function KillHistory.summary(player, minutes)
    local s, now = current(player) or empty(), seconds()
    local last = s.times[#s.times]
    local function window(span) return s.total - through(s, now - span) end
    return {unsaved = not s.path, session = s.session, total = s.total, fight = s.fight,
        streak = last and now - last <= GAP and s.fight or 0,
        halfHour = window(1800), day = window(86400), week = window(604800),
        custom = window((minutes or 30) * 60)}
end

local function flush()
    for _, s in pairs(seats) do save(s) end
end

local function clear()
    flush()
    seats = {}
end

function KillHistory.install()
    Hooks.on("defense", "OnPlayerUpdate", update, "kills.observe")
    Hooks.on("defense", "OnSave", flush, "kills.save")
    Hooks.on("defense", "OnDisconnect", clear, "kills.disconnect")
    Hooks.on("defense", "OnMainMenuEnter", clear, "kills.menu")
    Hooks.lifecycle("defense", "kills", clear)
end

return KillHistory
