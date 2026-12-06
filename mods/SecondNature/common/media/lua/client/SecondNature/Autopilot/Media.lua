-- Media (plan 5.1): a tape or disc the survivor carries is played on a TV or radio within reach for the skill XP its lines carry,
-- only while that skill is below the server's LevelForMediaXPCutoff and only for lines the survivor has not heard; the device is
-- put back as it was after (on or off, channel, volume), as a generator is (GeneratorWork), and the tape comes back out.
--
-- The game, in short (shared/RadioCom/ISRadioInteractions.lua, ISRadioAction.lua, shared/TimedActions/ISDeviceMediaAction.lua,
-- zombie.radio.devices.DeviceData, zombie.radio.media.MediaData):
--   * A playing device sends each line (OnDeviceText) to every survivor awake within 5 tiles on its floor, inside if it is inside.
--     A line already heard (isKnownMediaLine) does nothing; otherwise it is marked heard and each of its codes ("COO+2": a
--     three-letter skill, an operator, an amount) pays 50 x the amount in that skill, unless the survivor's level is at or above
--     SandboxVars.LevelForMediaXPCutoff (3 by default). On a server the server pays it.
--   * A recorded item (isRecordedMedia) holds MediaData: getLineCount, getLine(i) with getTextGuid and getCodes. A device's
--     getMediaType says what it takes (0 discs, 1 tapes); ISDeviceMediaAction(character, remove, item, square) puts the item in
--     or (remove) back into the inventory; ISRadioAction(mode, character, device, value) does ToggleOnOff, SetVolume, SetChannel and
--     TogglePlayMedia; a device plays while isPlayingMedia, and stops by itself after the last line.
local Clock = require "SecondNature/Core/Runtime/Clock"
local Chores = require "SecondNature/Autopilot/Chores"
local Find = require "SecondNature/Core/Items/Find"
local Transfer = require "SecondNature/Core/Items/Transfer"
local Storage = require "SecondNature/Autopilot/Storage"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local Sort = require "SecondNature/Core/Lang/Sort"

local Media = {}
-- How far from the survivor a device counts (tiles, its floor), how long a look is kept (ms), the volume a silent device plays at,
-- and the ticks the watch allows a line (the longest takes 240) and the tape to start.
Media.reach, Media.lookMs, Media.volume, Media.lineTicks, Media.startTicks = 10, 2000, 0.5, 260, 600
-- The skill codes ISRadioInteractions pays, to the Perks they raise.
Media.codes = {SPR = "Sprinting", LFT = "Lightfoot", NIM = "Nimble", SNE = "Sneak", BAA = "Axe", BUA = "Blunt", CRP = "Woodwork",
    COO = "Cooking", FRM = "Farming", DOC = "Doctor", ELC = "Electricity", MTL = "MetalWelding", FKN = "FlintKnapping", CRV = "Carving",
    AIM = "Aiming", REL = "Reloading", FIS = "Fishing", TRA = "Trapping", FOR = "PlantScavenging", TAI = "Tailoring", MEC = "Mechanics",
    CMB = "Combat", SPE = "Spear", SBU = "SmallBlunt", LBA = "LongBlade", SBA = "SmallBlade", MAS = "Masonry", POT = "Pottery",
    BLA = "Blacksmith", GLA = "Glassmaking", HUS = "Husbandry", BUT = "Butchering", TRK = "Tracking"}

-- A tape from a bag is taken out by this chore and put back by its restore, by title (the recorded media index): the game makes a new
-- item when it ejects one, so the tape that comes out is not the item that went in.

-- The server's cutoff: no media XP at or above this level.
function Media.cutoff()
    local value = SandboxVars and Num.of(SandboxVars.LevelForMediaXPCutoff)
    return value or 3
end

-- The skills a recorded item would still raise for this survivor (lines not heard yet, with a skill it is below the cutoff in), as a
-- set of Perks names or nil, and how many lines it holds.
function Media.teaches(player, item)
    local data = Safe.call(item, "getMediaData")
    if not data then return nil, 0 end
    local skills, any, cutoff = {}, false, Media.cutoff()
    local lines = Num.of(Safe.call(data, "getLineCount"), 0)
    for index = 0, lines - 1 do
        local line = Safe.call(data, "getLine", index)
        local guid = line and Safe.call(line, "getTextGuid")
        if line and not (guid and guid ~= "" and Safe.call(player, "isKnownMediaLine", guid) == true) then
            for code in tostring(Safe.call(line, "getCodes") or ""):gmatch("[^,]+") do
                code = code:match("^%s*(.-)%s*$")
                local name = Media.codes[code:sub(1, 3)]
                local amount = tonumber(code:sub(5))
                local perk = name and Perks and Perks[name]
                if perk and code:sub(4, 4) ~= "-" and amount and amount > 0 and Num.of(Safe.call(player, "getPerkLevel", perk), 0) < cutoff then
                    skills[name] = true
                    any = true
                end
            end
        end
    end
    return any and skills or nil, lines
end

local function idOf(item) return tostring(Safe.call(Safe.call(item, "getMediaData"), "getId") or Chores.name(item)) end

-- The carried tapes and discs that would still teach something, not a favourite, not held and not played already in this plan: rows of
-- item, holder, id, skills and lines.
function Media.items(player, plan)
    local rows = {}
    local played = plan and plan.mediaPlayed or {}
    for _, entry in ipairs(Chores.carried(player).items) do
        local item = entry.item
        if Safe.call(item, "isRecordedMedia") == true and not Chores.inUse(item) and not played[idOf(item)] then
            local skills, lines = Media.teaches(player, item)
            if skills then rows[#rows + 1] = {item = item, holder = entry.holder, id = idOf(item), skills = skills, lines = lines} end
        end
    end
    return rows
end

local function powered(data)
    return (Safe.call(data, "getIsBatteryPowered") == true and Num.of(Safe.call(data, "getPower"), 0) > 0) or Safe.call(data, "canBePoweredHere") == true
end

-- TVs and radios within reach on the survivor's floor, inside if it is inside, empty and with power: rows of object, data, square,
-- x, y, z, takes (the media type) and tv, nearest first.
function Media.devices(player)
    local at = Clock.wallMs()
    local seen = Media.seen
    if seen and seen.player == player and at >= seen.at and at - seen.at < Media.lookMs then return seen.list end
    local list = {}
    local cell, here = getCell and getCell(), player:getSquare()
    if cell and here then
        local px, py, pz = here:getX(), here:getY(), here:getZ()
        local outside = Safe.call(here, "isOutside") == true
        for x = px - Media.reach, px + Media.reach do
            for y = py - Media.reach, py + Media.reach do
                local square = cell:getGridSquare(x, y, pz)
                if square and (Safe.call(square, "isOutside") == true) == outside and Find.permitted(player, square, "interact") then
                    local objects = Safe.call(square, "getObjects")
                    for index = 0, objects and Num.of(Safe.call(objects, "size"), 0) - 1 or -1 do
                        local object = objects:get(index)
                        local data = instanceof(object, "IsoWaveSignal") and Safe.call(object, "getDeviceData")
                        if data and Safe.call(data, "hasMedia") ~= true and Num.of(Safe.call(data, "getMediaType"), 0) >= 0 and powered(data) then
                            list[#list + 1] = {object = object, data = data, square = square, x = x, y = y, z = pz,
                                takes = Num.of(Safe.call(data, "getMediaType"), 0), tv = Safe.call(data, "getIsTelevision") == true, away = Geom.dist2(px, py, x, y)}
                            break
                        end
                    end
                end
            end
        end
    end
    Sort.sort(list, function(a, b) return a.away < b.away end)
    Media.seen = {player = player, at = at, list = list}
    return list
end

-- Each tape or disc with the nearest device that takes it.
local function pairs_(player, plan)
    local out = {}
    local devices = Media.devices(player)
    for _, row in ipairs(Media.items(player, plan)) do
        local takes = Num.of(Safe.call(row.item, "getMediaType"), 0)
        for _, device in ipairs(devices) do
            if device.takes == takes then out[#out + 1] = {media = row, device = device}; break end
        end
    end
    return out
end

function Media.count(ctx) return #pairs_(ctx.player, ctx.plan) end

function Media.nothing(player, state)
    local plan = state and state.plan
    if #Media.items(player, plan) == 0 then
        return "No tape or disc carried that teaches a skill below level " .. Media.cutoff() .. " (the server's media XP cutoff) in lines not heard yet"
    end
    return "No TV or radio within " .. Media.reach .. " tiles that has power, nothing in it, and takes the tapes or discs carried"
end

local function skillText(skills)
    local names = {}
    for name in pairs(skills) do
        local perk = Perks and Perks[name]
        names[#names + 1] = tostring(perk and Safe.call(perk, "getName") or name)
    end
    table.sort(names)
    return table.concat(names, ", ")
end

function Media.choose(ctx)
    local player = ctx.player
    local pair = pairs_(player, ctx.plan)[1]
    if not pair then return nil, Media.nothing(player, ctx.state) end
    local media, device = pair.media, pair.device
    local verb = device.tv and "Watch " or "Listen to "
    return {object = device.object, data = device.data, square = device.square, x = device.x, y = device.y, z = device.z,
        item = media.item, holder = media.holder, id = media.id, lines = media.lines, index = Num.of(Safe.call(media.item, "getRecordedMediaIndex"), 0),
        label = verb .. Chores.name(media.item) .. " on the " .. (device.tv and "TV" or "radio") .. " at " .. device.x .. ", " .. device.y
            .. " (" .. skillText(media.skills) .. ")"}
end

-- The wait while the tape plays: done when the device stops playing after it started (or when the tape's length has passed: on a
-- server the client may not hear that it stopped); given up when it never starts.
local Watch
function Media.watch(player, data, lines)
    if not Watch then
        Watch = ISBaseTimedAction:derive("SNWatchMedia")
        function Watch:new(character, deviceData, limit)
            local o = ISBaseTimedAction.new(self, character)
            o.deviceData, o.limit, o.ticks, o.maxTime = deviceData, limit, 0, -1
            o.stopOnWalk, o.stopOnRun = true, true
            return o
        end
        function Watch:isValid() return self.deviceData ~= nil end
        function Watch:update()
            self.ticks = self.ticks + 1
            local playing = Safe.call(self.deviceData, "isPlayingMedia") == true
            if playing then self.started = true end
            if (self.started and not playing) or self.ticks >= self.limit then
                self.finished = self.started == true
                self:forceComplete()
            elseif not self.started and self.ticks > Media.startTicks then
                self:forceStop()
            end
        end
    end
    return Watch:new(player, data, math.max(1, lines) * Media.lineTicks + Media.startTicks)
end

function Media.step(ctx, setup)
    local player, data, object, square = ctx.player, setup.data, setup.object, setup.square
    local watch
    local function heard() return watch ~= nil and watch.finished == true end
    -- What follows the insert asks first that the tape in the device is this one: another player's, put in while the survivor walked
    -- there, is never played, and the stock insert refuses ours then.
    local function mine(action)
        local valid = action.isValid
        action.isValid = function(self) return Media.holds(data, setup.index) and valid(self) end
        return action
    end
    return {phase = "media", message = setup.label .. ".", unitMs = 60000,
        queue = function()
            if Safe.call(data, "hasMedia") == true or not luautils.walkAdj(player, square, true) then return end
            local inventory = player:getInventory()
            if setup.holder and setup.holder ~= inventory then
                ISTimedActionQueue.add(Transfer.move(player, setup.item, setup.holder, inventory))
            end
            ISTimedActionQueue.add(ISDeviceMediaAction:new(player, false, setup.item, square))
            if Safe.call(data, "getIsTurnedOn") ~= true then ISTimedActionQueue.add(mine(ISRadioAction:new("ToggleOnOff", player, object))) end
            if Num.of(Safe.call(data, "getDeviceVolume"), 0) <= 0 then ISTimedActionQueue.add(mine(ISRadioAction:new("SetVolume", player, object, Media.volume))) end
            ISTimedActionQueue.add(mine(ISRadioAction:new("TogglePlayMedia", player, object)))
            watch = mine(Media.watch(player, data, setup.lines))
            ISTimedActionQueue.add(watch)
        end,
        -- Where the survivor is until the tape plays, then the ticks it has watched: a long tape never looks stalled.
        progress = function()
            return math.floor(Num.of(player:getX(), 0) * 2) * 100000 + math.floor(Num.of(player:getY(), 0) * 2) + (watch and watch.ticks or 0) * 1e7
        end,
        units = function() return heard() and 1 or 0 end,
        -- A tape played to its end (or one that would not play) is not tried again in this plan.
        done = function(cut)
            Media.seen = nil
            if (heard() or not cut) and ctx.plan then
                ctx.plan.mediaPlayed = ctx.plan.mediaPlayed or {}
                ctx.plan.mediaPlayed[setup.id] = true
            end
        end,
        settled = function()
            if not heard() then return false, "the tape did not play to its end" end
            return true
        end}
end

-- ------------------------------------------------------------------ putting the device back

-- How the device was, written before anything changes it (an older row still owed is kept: that is how it was).
-- index: the tape's title (its recorded media index); bag: the id of the bag it came from, which it goes back to.
function Media.capture(ctx, setup, previous)
    local holder = setup.holder ~= ctx.player:getInventory() and setup.holder or nil
    local bag = holder and Chores.idOf(Safe.call(holder, "getContainingItem")) or nil
    if previous and previous.x == setup.x and previous.y == setup.y and previous.z == setup.z then
        previous.index, previous.bag, previous.done = setup.index, bag or nil, nil
        return previous
    end
    local data = setup.data
    return {v = 1, startedAt = ctx.now or 0, x = setup.x, y = setup.y, z = setup.z, index = setup.index, bag = bag or nil,
        on = Safe.call(data, "getIsTurnedOn") == true, channel = Num.of(Safe.call(data, "getChannel"), 0), volume = Num.of(Safe.call(data, "getDeviceVolume"), 0)}
end

-- Whether the device holds the tape of this title.
function Media.holds(data, index)
    return index ~= nil and Safe.call(data, "hasMedia") == true and Num.of(Safe.call(data, "getMediaIndex"), 0) == index
end

local function deviceAt(record)
    local cell = getCell and getCell()
    local square = cell and Safe.call(cell, "getGridSquare", record.x, record.y, record.z)
    if not square then return nil, nil, nil end
    local objects = Safe.call(square, "getObjects")
    for index = 0, objects and Num.of(Safe.call(objects, "size"), 0) - 1 or -1 do
        local object = objects:get(index)
        local data = instanceof(object, "IsoWaveSignal") and Safe.call(object, "getDeviceData")
        if data then return object, data, square end
    end
    return nil, nil, square
end

-- What still differs from the receipt: this tape in it, the volume, the channel, on or off (in that order: volume and channel need
-- it on); the device is touched only once this tape went into it (another player's is never taken out or switched off). Nil when it
-- is as it was.
local function owed(record, data)
    if Media.holds(data, record.index) then record.inserted = true; return "eject" end
    if not record.inserted then return nil end
    local on = Safe.call(data, "getIsTurnedOn") == true
    if on and math.abs(Num.of(Safe.call(data, "getDeviceVolume"), 0) - Num.of(record.volume, 0)) > 0.001 then return "volume" end
    if on and Num.of(Safe.call(data, "getChannel"), 0) ~= Num.of(record.channel, 0) then return "channel" end
    if on ~= (record.on == true) then return "power" end
    return nil
end

-- The tape back into the bag it came from, by title: the carried tape of this index in the main inventory, and the bag by its id.
local function homeward(player, record)
    if not record.bag or (record.done and record.done.home) then return nil end
    local inventory, tape, bag = player:getInventory(), nil, nil
    for _, entry in ipairs(Chores.carried(player).items) do
        local item = entry.item
        if entry.holder == inventory and not tape and Safe.call(item, "isRecordedMedia") == true
                and Num.of(Safe.call(item, "getRecordedMediaIndex"), 0) == record.index then tape = item end
        if Chores.idOf(item) == record.bag and instanceof(item, "InventoryContainer") then bag = Safe.call(item, "getInventory") end
    end
    if not tape or not bag then return nil end
    return {phase = "media-restore", key = "home", kind = "home", once = true, message = "Putting the tape back in its bag.",
        queue = function() ISTimedActionQueue.add(Transfer.move(player, tape, inventory, bag)) end}
end

function Media.restore(ctx, record, options)
    if options and options.quick then return nil end
    local object, data, square = deviceAt(record)
    if not square then return {wait = true, message = "The TV or radio is out of the loaded world: it is put back as it was when it is in reach"} end
    local player = ctx.player
    local need = data and owed(record, data)
    if not need then return homeward(player, record) end
    local messages = {eject = "Taking the tape out.", volume = "Setting the volume back.", channel = "Setting the channel back.",
        power = record.on and "Switching the TV or radio back on." or "Switching the TV or radio off."}
    return {phase = "media-restore", key = need, kind = need, message = messages[need],
        queue = function()
            if not luautils.walkAdj(player, square, true) then return end
            if need == "eject" then ISTimedActionQueue.add(ISDeviceMediaAction:new(player, true, nil, square))
            elseif need == "volume" then ISTimedActionQueue.add(ISRadioAction:new("SetVolume", player, object, Num.of(record.volume, 0)))
            elseif need == "channel" then ISTimedActionQueue.add(ISRadioAction:new("SetChannel", player, object, Num.of(record.channel, 0)))
            else ISTimedActionQueue.add(ISRadioAction:new("ToggleOnOff", player, object)) end
        end}
end

function Media.liveState(_, record)
    local _, data = deviceAt(record)
    return {owed = data and owed(record, data) or nil}
end


function Media.differences(_, live)
    if live and live.owed then return {"The TV or radio could not be put back exactly as it was (" .. live.owed .. ")."} end
    return {}
end

return Media
