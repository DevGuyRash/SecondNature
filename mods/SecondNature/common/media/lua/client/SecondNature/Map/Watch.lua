-- Watches the native loot window and transfers, and turns what the player can
-- actually see into Memory observations. Nothing here opens, requests or moves
-- anything (it follows the game's own requests for contents: Watch.installAsking).
local Memory = require "SecondNature/Core/World/Memory"
local World = require "SecondNature/Core/World/Buildings"
local Kinds = require "SecondNature/Map/Kinds"
local Names = require "SecondNature/Map/Names"
local Log = require "SecondNature/Core/Runtime/Log"
local log = Log.module("map")
local Options = require "SecondNature/Map/Options"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"
local Sort = require "SecondNature/Core/Lang/Sort"
local Safe = require "SecondNature/Core/Lang/Safe"
local Work = require "SecondNature/Core/Runtime/Work"
local Vehicles = require "SecondNature/Map/Vehicles"
local Revisit = require "SecondNature/Map/Revisit"
local Others = require "SecondNature/Map/Others"
local Items = require "SecondNature/Map/Items"
local Watched = require "SecondNature/Map/Watched"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Body = require "SecondNature/Core/Body/Body"
local function pack(...) return { n = select("#", ...), ... } end
local Watch = { visit = nil, inside = nil }

function Watch.reset()
    Watch.visit, Watch.visits, Watch.inside, Watch.insides, Watch.recheck, Watch.was, Watch.asked, Watch.askedCount = nil, {}, nil, {}, nil, {}, {}, 0
end
-- Each local player's look into a container (split screen: players 1 to 3 have loot windows too), by player number;
-- Watch.visit is player 0's and Watch.inside the building player 0 is in, for the log. A function that works for one
-- player takes that player's body (Body.of(character), or one from Body.locals()).
Watch.visits, Watch.insides = {}, {}

-- A body, whether the caller holds the body or the character.
local function bodyOf(who)
    if type(who) == "table" and who.character ~= nil then return who end
    return Body.of(who)
end

-- Whether the character is one of the local players.
local function isLocal(character)
    local body = character ~= nil and Body.of(character) or nil
    return body ~= nil and body.isLocal == true
end

-- In multiplayer contents arrive a moment after the container is first shown.
local SETTLE_SP, SETTLE_MP = 150, 1200
-- Past this, a container whose contents have still not arrived is a gap in what could be seen.
local UNSYNC_MS = 6000

-- The containers this client has asked the server for, by container, with when (ms). On a server the game asks
-- for a container's contents the first time it is in reach or shown (ItemContainer:requestServerItemsForContainer,
-- from ISInventoryPage:selectContainer, checkExplored, ISOpenContainerTimedAction and ISObjectClickHandler) and
-- marks it explored on this client at once, before any reply (javap -c of RequestItemsForContainerPacket and
-- AddInventoryItemToContainerPacket, game 42.22.2): explored is not "here". The server answers a container it has
-- not explored with every item in one packet (AddInventoryItemToContainerPacket.processClient adds them in one loop
-- and fires no event), so a count above zero is the whole answer, and zero is "not here yet" until UNSYNC_MS after
-- the request; past that a request changes nothing and is let go. Kahlua has no weak tables: the expired go at each
-- request, and at ASK_MAX the oldest goes, so the newest request is always held. (The admin refill in
-- ISInventoryPage:onBackpackRightMouseDown asks again for a container already looked at: that look is counted, so
-- its record goes to 0 and then to what comes; not covered.)
Watch.asked, Watch.askedCount = {}, 0
local ASK_MAX = 64

local function dropAsked(c) Watch.asked[c] = nil Watch.askedCount = Watch.askedCount - 1 end

-- Notes that this client asked the server for `container`'s contents.
function Watch.noteAsked(container)
    local now = getTimestampMs()
    local oldest, oldestAt = nil, nil
    for c, at in pairs(Watch.asked) do
        if now - at >= UNSYNC_MS then dropAsked(c)
        elseif c ~= container and (oldestAt == nil or at < oldestAt) then oldest, oldestAt = c, at end
    end
    if Watch.asked[container] == nil then
        if Watch.askedCount >= ASK_MAX and oldest then
            dropAsked(oldest)
            log:detail("seen", { what = "too many requests at once; the oldest let go", limit = ASK_MAX, oldestMs = now - oldestAt })
        end
        Watch.askedCount = Watch.askedCount + 1
    end
    Watch.asked[container] = now
    log:detail("seen", { what = "asked the server for the contents", type = container:getType(), items = container:getItems():size(), held = Watch.askedCount })
end

-- When this client asked for `container`'s contents (ms), while that still matters.
function Watch.askedAt(container)
    local at = Watch.asked[container]
    if at and getTimestampMs() - at >= UNSYNC_MS then dropAsked(container) return nil end
    return at
end

function Watch.forget(container)
    if Watch.asked[container] ~= nil then dropAsked(container) end
end

-- Follows the game's requests for a container's contents (see Watch.asked). The method is the engine's
-- (ItemContainer), reached through its class's metatable by Hooks.wrapClass; the game's request runs first, unchanged.
function Watch.installAsking()
    local wrapped = Hooks.wrapClass("map", ItemContainer, "requestServerItemsForContainer", function(nextFn, self, ...)
        local result = pack(nextFn(self, ...))
        Log.guard("map.asked", Watch.noteAsked, self)
        return unpack(result, 1, result.n)
    end, { id = "map.asking" })
    if wrapped then log:event("seen", { what = "following the game's requests for contents" }) end
end

-- Only things that stay put can be remembered by position.
local function fixture(container)
    local parent = container:getParent()
    if not parent or container:getType() == "floor" then return nil, "no fixed parent" end
    if container:getContainingItem() then return nil, "inside an item" end
    if instanceof(parent, "IsoDeadBody") then return nil, "corpse" end
    if instanceof(parent, "IsoPlayer") or instanceof(parent, "IsoGameCharacter") then return nil, "character" end
    local sq = parent:getSquare()
    if not sq then return nil, "no square" end
    return parent, nil, sq
end

-- Position, type, and which one of that type on the square: survives restarts
-- and sprite changes, unlike object pointers and indexes.
function Watch.key(container)
    local part = container:getVehiclePart()
    if part then
        local vehicle = part:getVehicle()
        if not vehicle or container:getContainingItem() then return nil, "not cargo" end
        return "v" .. tostring(vehicle:getKeyId()) .. ":" .. part:getId()
    end
    local parent, why, sq = fixture(container)
    if not parent then return nil, why end
    local ctype, nth, objects = container:getType(), 0, sq:getObjects()
    for i = 0, objects:size() - 1 do
        local o = objects:get(i)
        for c = 0, o:getContainerCount() - 1 do
            local other = o:getContainerByIndex(c)
            if other == container then
                return tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. "," .. tostring(sq:getZ()) .. ":" .. ctype .. ":" .. tostring(nth), nil, sq, parent
            end
            if other:getType() == ctype then nth = nth + 1 end
        end
    end
    return nil, "not on its square"
end

function Watch.record(container)
    local key, _, sq = Watch.key(container)
    return key and sq and Memory.find(key, sq:getX(), sq:getY()) or nil, key
end

-- What is in a container by type, how many items, and what the game says some of it turns into by
-- itself: { [type] = type } for food with a ReplaceOnRotten (42.22.2: Food.updateRotting swaps a
-- rotten item for module.target in the same container, on the server or in single player only).
-- Looked at once per type, not per item.
local function contents(container)
    local items, counts, becomes = container:getItems(), {}, nil
    for i = 0, items:size() - 1 do
        local item = items:get(i)
        local t = item:getFullType()
        if counts[t] == nil and instanceof(item, "Food") then
            local to = item:getReplaceOnRotten()
            if to and to ~= "" then
                becomes = becomes or {}
                becomes[t] = string.find(to, ".", 1, true) and to or (item:getModule() .. "." .. to)
            end
        end
        counts[t] = (counts[t] or 0) + 1
    end
    return counts, items:size(), becomes
end

-- The container as a line says it, from what the look counted: where it is, how full and what is in it (the most of a kind
-- first, ties by name, at most SNAPSHOT_KINDS kinds). The list is not read a second time for the line.
local SNAPSHOT_KINDS = 12
local function snapshot(container, counts, n)
    local kinds = {}
    for kind in pairs(counts) do kinds[#kinds + 1] = kind end
    Sort.sort(kinds, function(a, b) if counts[a] ~= counts[b] then return counts[a] > counts[b] end return a < b end, nil)
    local shown = {}
    for i = 1, math.min(#kinds, SNAPSHOT_KINDS) do shown[i] = counts[kinds[i]] > 1 and (kinds[i] .. "x" .. counts[kinds[i]]) or kinds[i] end
    if #kinds > SNAPSHOT_KINDS then shown[#shown + 1] = "+more" end
    local out = { Log.describe.where(container) }
    if Safe.call(container, "isExplored") == false then out[#out + 1] = "unexplored" end
    out[#out + 1] = "load=" .. tostring(Safe.call(container, "getContentsWeight") or 0) .. "/" .. tostring(Safe.call(container, "getCapacity") or 0)
    out[#out + 1] = "items=" .. n
    if #shown > 0 then out[#out + 1] = "[" .. table.concat(shown, ", ") .. "]" end
    return "{" .. table.concat(out, " ") .. "}"
end

-- Only the server is told that something was taken.
local function looted(container)
    if container:isHasBeenLooted() then return true end
    if isClient() then return nil end
    return false
end

-- A room's identity in its building: the box and level of its RoomDef (javap: RoomDef has
-- getX/getY/getX2/getY2/getZ). Two bedrooms in one house are two rooms; the name alone is
-- not. RoomDef:getID() is a Java long, which Lua numbers do not keep exactly.
local function roomId(room)
    local def = room and room:getRoomDef()
    if not def then return nil end
    return tostring(def:getX()) .. "," .. tostring(def:getY()) .. "," .. tostring(def:getX2()) .. "," .. tostring(def:getY2()) .. "," .. tostring(def:getZ())
end
Watch.roomId = roomId

local function describe(container, key, sq, parent)
    local counts, n, becomes = contents(container)
    local room, building = sq:getRoom(), sq:getBuilding()
    local def = building and building:getDef() or nil
    local b = def and World.fromDef(def) or nil
    -- Looked into before the index has read the buildings (the first minute after the world loads): the building is still
    -- known, by its box, when it is above ground. Left out, the container would be recorded as outdoors (lab batch 5).
    local buildingId = b and b.id or nil
    if not buildingId and def and not World.ready then buildingId = World.groundId(def) end
    return { key = key, x = sq:getX(), y = sq:getY(), z = sq:getZ(), type = container:getType(),
        name = container:getCustomName() or nil, room = room and room:getName() or nil, rid = roomId(room), building = buildingId, items = counts, count = n, becomes = becomes, epoch = Revisit.worldEpoch > 0 and Revisit.worldEpoch or nil,
        rs = Revisit.rulesSerial > 0 and Revisit.rulesSerial or nil,
        at = getGameTime():getWorldAgeHours(), looted = looted(container), playerMade = instanceof(parent, "IsoThumpable") or instanceof(parent, "IsoCompost") or nil }
end

-- Counts the containers in a building so "4 of 9" means something, and notices which
-- remembered ones are no longer there. A room at a time in the background: a mall has
-- thousands of squares.
function Watch.survey(square, done)
    local building = square and square:getBuilding()
    local def = building and building:getDef()
    local b = World.fromDef(def)
    if not b or Work.busy("survey") then return b end
    local rooms, r, known, present, looked = def:getRooms(), 0, 0, {}, {}
    -- Only a count of every room, with all of it loaded from start to end, is the whole.
    local whole = def:isFullyStreamedIn() == true
    -- Rooms below ground that were not loaded: a basement is the likeliest part of a building
    -- never to have been loaded, and it is said so rather than counted as empty.
    local below = 0
    local squares, q = nil, 0
    Work.add("survey", function()
        if squares then
            for _ = 1, 25 do
                if q >= squares:size() then squares = nil return false end
                local sq = squares:get(q)
                q = q + 1
                local objects, types = sq:getObjects(), {}
                local where = tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. "," .. tostring(sq:getZ()) .. ":"
                looked[where] = true
                for o = 0, objects:size() - 1 do
                    local object = objects:get(o)
                    if not instanceof(object, "IsoWorldInventoryObject") then
                        for c = 0, object:getContainerCount() - 1 do
                            -- The same key Watch.key gives.
                            local ctype = object:getContainerByIndex(c):getType()
                            local nth = types[ctype] or 0
                            types[ctype] = nth + 1
                            present[where .. ctype .. ":" .. tostring(nth)] = true
                            known = known + 1
                        end
                    end
                end
            end
            return false
        end
        if r >= rooms:size() then return true end
        local def2 = rooms:get(r)
        local room = def2:getIsoRoom()
        r = r + 1
        -- IsoRoom.containers stays empty for loaded rooms, so look at the squares.
        if room then squares, q = room:getSquares(), 0 end
        if not room or squares:size() == 0 then
            whole = false
            if def2:getZ() < 0 then below = below + 1 end
        end
        return false
    end, function()
        local state = Memory.building(b.id)
        -- A half-loaded building may only raise the count, and is never a full count.
        local loaded = whole and def:isFullyStreamedIn() == true
        if loaded or known > ((state and state.known) or 0) then
            state = Memory.markBuilding(b.id, "known", known)
            Memory.markBuilding(b.id, "whole", loaded or nil)
            Memory.markBuilding(b.id, "below", (not loaded and below > 0) and below or nil)
        end
        local gone = 0
        if loaded then
            for _, record in ipairs(Memory.inBuilding(b)) do
                -- Only where its own square was looked at.
                if not present[record.key] and looked[string.sub(record.key, 1, string.find(record.key, ":", 1, true))] then
                    gone = gone + 1
                    Memory.setGone(record)
                end
            end
        end
        log:detail("building", { what = "counted", title = Kinds.title(b), id = b.id, known = known, seen = state and state.seen or 0, loaded = loaded, gone = gone })
        if done then done() end
    end)
    return b
end

-- A vehicle's trunk or seat, remembered with the vehicle wherever it ends up.
local function seeCargo(container, why, fresh)
    local part = container:getVehiclePart()
    local vehicle = part and part:getVehicle()
    if not vehicle or container:getContainingItem() then return nil, "not cargo" end
    local v = Memory.rememberVehicle(Vehicles.describe(vehicle))
    local counts, n = contents(container)
    local old = v.cargo and v.cargo[part:getId()]
    local change = nil
    if old and fresh then
        local added, removed = Memory.diff(Memory.itemsOf(old), counts)
        if not (Tables.isEmpty(added) and Tables.isEmpty(removed)) then change = { at = getGameTime():getWorldAgeHours(), since = old.at, added = added, removed = removed } end
    end
    local record = Memory.observeCargo(v, part:getId(), { key = "v" .. v.key .. ":" .. part:getId(), x = v.x, y = v.y, z = 0, type = container:getType(), vehicle = v.key,
        items = counts, count = n, at = getGameTime():getWorldAgeHours(), change = change or (old and old.change) or nil })
    -- The container's contents as counted just now go to the line: its list is not read a second time for it, nor at all
    -- for a line that would not be written.
    if (fresh or not old or old.count ~= n) and log:enabled("detailed") then log:detail("seen", { why = why, key = record.key, fresh = fresh, container = snapshot(container, counts, n), change = change }) end
    return record, change
end

local function see(container, why, fresh)
    if container:getVehiclePart() then return seeCargo(container, why, fresh) end
    local key, skip, sq, parent = Watch.key(container)
    if not key then return nil, skip end
    local seen = describe(container, key, sq, parent)
    -- What it holds as counted for this look (Memory.observe keeps it as a string and lets go of the table), for the log line below.
    local counts, n = seen.items, seen.count
    local record, change, old, rebased = Memory.observe(seen, fresh)
    -- In multiplayer, was another player seen in or near this building between the two visits (RSP-05)?
    -- "seen": the change may be theirs; "lost": what was seen then was let go; "unseen": not known (a
    -- player beyond this client's loaded area, or while it was away, cannot be ruled out). Not asked in
    -- single player, where nothing changes.
    local others, otherAt = nil, nil
    if fresh and old and not rebased and isClient() then
        others, otherAt = Others.near(record.x, record.y, record.building, old.at, record.at)
        if change then
            change.others = others
            -- What the record kept of the change is a copy (Memory.compact): it says it too.
            if record.change and record.change ~= change then record.change.others = others end
        end
    end
    -- What the journal and the revisits make of this look. Made from the same baseline before ("kept", "replaced", "again"):
    -- found again after a crash that kept them but not the container memory.
    local entered, again = nil, nil
    if change then
        local Options = require "SecondNature/Map/Options"
        entered, again = require("SecondNature/Map/Journal").add(record, change, getGameTime():getWorldAgeHours(), Options.get("journal"))
    end
    -- A revisit of loot that was taken from: evidence for the revisit model, whatever it found.
    -- Looted is known in single player; a multiplayer client is never told, and its
    -- revisits are kept in groups of their own.
    -- Not when the baseline is from another world generation, or from before the loot rules last changed:
    -- the whole interval would be put down to rules that were only in force for part of it.
    if fresh and old and not rebased and (old.rs or 0) == (record.rs or 0) and (old.looted == true or (isClient() and old.looted == nil)) and not record.mine and not record.playerMade and not old.gone then
        local Restock = require "SecondNature/Map/Restock"
        local Names = require "SecondNature/Map/Names"
        local cat = record.room and Names.category(record.room)
        local found = change ~= nil and not Tables.isEmpty(change.added)
        local key = Revisit.groupKey(Revisit.generation(Restock.rules()), isClient(), cat and cat.id, record.at - old.at)
        if others == "seen" or others == "lost" then
            -- Another player may have put things there or taken new loot first: not evidence of what a
            -- revisit finds, so neither counted nor pooled, nor weighed against the respawn interval.
            log:detail("revisit", { key = key, found = found, outcome = others == "seen" and "another player near" or "records let go", hours = Num.round(record.at - old.at),
                container = record.key, building = record.building, otherAt = otherAt })
        else
            local outcome = Revisit.observe(key, record.building, record.at, found, record.key, old.at)
            -- Only where the rules cannot be read is the interval guessed at.
            local rules = Restock.rules()
            if outcome == "counted" and (not rules or rules.interval == nil) then Revisit.weigh(old.at, record.at, found) end
            log:detail("revisit", { key = key, found = found, outcome = outcome, hours = Num.round(record.at - old.at), container = record.key, others = others })
        end
    end
    -- A look at one already on screen that found it as before says nothing; what the line says is only worked out when it is written.
    if log:enabled(change and "normal" or "detailed") then
        local sameAsBefore = not fresh and old and old.count == record.count and not change and Tables.isEmpty((Memory.diff(Memory.itemsOf(old), Memory.itemsOf(record))))
        if fresh or not sameAsBefore then
            local fields = { why = why, key = key, fresh = fresh, container = snapshot(container, counts, n), room = record.room, building = record.building,
                hoursSince = old and (record.at - old.at), change = change and { added = change.added, removed = change.removed, became = change.became } or nil, rebased = rebased or nil,
                others = others, otherAt = otherAt, journal = again, since = again and old and old.at or nil }
            if change then log:event("seen", fields) else log:detail("seen", fields) end
        end
    end
    return record, change
end
Watch.see = see

-- A container's object is leaving its square (RemoveTileObject, which the game runs for a piece of furniture picked
-- up, scrapped, burnt or broken, in single player and, when the server removes it, on a client; it fires
-- OnObjectAboutToBeRemoved with the object still on the square, then OnTileRemoved). Whatever is remembered of its
-- containers is not there any more, and whatever stands there next starts fresh (Memory.observe).
function Watch.removed(object)
    if not Options.get("remember") or not instanceof(object, "IsoObject") or instanceof(object, "IsoWorldInventoryObject") then return end
    Watch.wayRemoved(object)
    for c = 0, object:getContainerCount() - 1 do
        local key, _, sq = Watch.key(object:getContainerByIndex(c))
        local record = key and sq and Memory.find(key, sq:getX(), sq:getY())
        if record and not record.gone then
            Memory.setGone(record)
            log:event("move", { what = "removed from its square", key = key })
        end
    end
end

-- The containers of a piece of furniture: { { type, record or nil, items }, ... } in its order, or nil when any
-- of them cannot be told by position (then nothing is lined up, and nothing guessed).
local function partsOf(object)
    if not instanceof(object, "IsoObject") then return nil end
    local list = {}
    for c = 0, object:getContainerCount() - 1 do
        local container = object:getContainerByIndex(c)
        local key, _, sq = Watch.key(container)
        if not key then return nil end
        list[#list + 1] = { type = container:getType(), record = Memory.find(key, sq:getX(), sq:getY()), items = container:getItems():size() }
    end
    return #list > 0 and list or nil
end

-- A piece of furniture was taken up by the player: `item` is the Moveable the game made of it.
function Watch.lifted(item, parts)
    if not Options.get("remember") then return end
    local kept = Memory.lift(item, parts)
    local held = {}
    for _, part in ipairs(parts) do held[#held + 1] = { type = part.type, items = part.items, remembered = part.record ~= nil and part.record.key or nil } end
    log:event("move", { what = "picked up", carried = kept, containers = held })
end

-- A piece of furniture was put down by the player, as `object` on `square`, from the Moveable `item`.
function Watch.lowered(item, object)
    if not Options.get("remember") or not instanceof(object, "IsoObject") then return end
    local seens = {}
    for c = 0, object:getContainerCount() - 1 do
        local container = object:getContainerByIndex(c)
        local key, _, sq, parent = Watch.key(container)
        if not key then
            log:event("move", { what = "put down", why = "a container cannot be told by position", containers = object:getContainerCount() })
            return
        end
        seens[#seens + 1] = describe(container, key, sq, parent)
    end
    if #seens == 0 then return end
    local known = item ~= nil and Memory.carried[item] ~= nil
    local records, keys = Memory.lower(item, seens), {}
    for i, record in ipairs(records) do keys[i] = { key = record.key, first = record.first, followed = known and record.first < record.at or nil } end
    log:event("move", { what = "put down", lifted = known, containers = keys })
    -- The building has one container more than it was counted with.
    Watch.survey(object:getSquare())
end

-- Furniture is moved by ISMoveableSpriteProps. Picking up and putting down, one piece at a time, both go through
-- pickUpMoveableInternal and placeMoveableInternal (rotating a piece too), and each hands over the very item the
-- game makes or places, which is what says that a piece put down is the one that was lifted. Both run where the
-- action completes: in single player on this machine; on a server, not here, and there the old record is set gone
-- by the removal and the new place starts fresh. Pieces made one item for the whole piece and cut into several
-- (isForceSingleItem) are not followed either: the item put down is not the one made of each part.
-- Rotating a one-tile piece picks it up and puts down the first like it in the inventory
-- (ISMoveableSpriteProps:rotateMoveable, placeMoveable): when that is another piece carried, the two
-- trade what they carry, so the piece on the square keeps its own history.
Watch.rotating = {}
function Watch.installMoves()
    if not ISMoveableSpriteProps then return end
    Hooks.wrap("map", ISMoveableSpriteProps, "pickUpMoveableInternal", function(nextFn, self, character, square, object, sprInstance, spriteName, createItem, rotating)
        local parts = nil
        -- A child sprite (a mirror, a poster) leaves its object where it is.
        Log.guard("map.move", function() if isLocal(character) and sprInstance == nil then parts = partsOf(object) end end)
        local item = nextFn(self, character, square, object, sprInstance, spriteName, createItem, rotating)
        if not rotating then Watch.rotating = {} end
        if parts and item then
            Log.guard("map.move", Watch.lifted, item, parts)
            if rotating then Watch.rotating[#Watch.rotating + 1] = item end
        end
        return item
    end, { id = "map.moves.pickup" })
    Hooks.wrap("map", ISMoveableSpriteProps, "placeMoveableInternal", function(nextFn, self, character, square, item, spriteName)
        local object = nextFn(self, character, square, item, spriteName)
        -- Pieces lifted to rotate are matched by the put downs that follow them, and no others:
        -- once one is put down, a later put down is not part of the rotation.
        local lifted = Watch.rotating
        local found = false
        for i, it in ipairs(lifted) do
            if it == item then table.remove(lifted, i) found = true break end
        end
        if not found then Watch.rotating = {} end
        if object and isLocal(character) then
            Log.guard("map.move", function()
                -- One piece lifted to rotate, and another like it put down in its place: they trade.
                if not found and #lifted == 1 then
                    log:event("move", { what = "rotated onto another piece carried", swapped = true })
                    Memory.swapCarried(lifted[1], item)
                end
            end)
            Log.guard("map.move", Watch.lowered, item, object)
        end
        return object
    end, { id = "map.moves.place" })
end

-- "Remove all" on a container the game lets the player empty (ISInventoryPane:onConfirmDelete sends the server
-- command emptyTrash, which is not a transfer): after the player says yes, the container is looked at once it
-- is empty.
function Watch.installEmptying()
    if not ISInventoryPane then return end
    Hooks.wrap("map", ISInventoryPane, "onConfirmDelete", function(nextFn, self, button)
        local container = nil
        Log.guard("map.empty", function()
            if button and button.internal == "YES" and self.inventory and Watch.key(self.inventory) then container = self.inventory end
        end)
        local result = pack(nextFn(self, button))
        if container then
            Log.guard("map.empty", function()
                log:event("transfer", { what = "emptying", key = Watch.key(container), items = container:getItems():size() })
                Watch.expect(container, "emptied", function() return container:getItems():size() == 0 and "all" or "none" end, isClient() and 1000 or 300, 5000)
            end)
        end
        return unpack(result, 1, result.n)
    end, { id = "map.emptying" })
end

-- The container whose contents are on screen for this player, if any.
function Watch.shown(body)
    local page = body:loot()
    if not page or not page:isReallyVisible() or page.isCollapsed then return nil end
    local pane = page.inventoryPane
    return pane and pane.inventory, page
end

-- A container looked at whose contents never arrived: a gap from when it was last seen (or now,
-- when it never was) in the journal. Nothing is learned from it.
function Watch.unsynced(container, key)
    local sq = container:getSourceGrid()
    if not sq then return end
    local at = getGameTime():getWorldAgeHours()
    local old = Memory.find(key, sq:getX(), sq:getY())
    local Journal = require "SecondNature/Map/Journal"
    local e = Journal.gap({ why = "unsynced", since = old and old.at or at, at = at, key = key, x = sq:getX(), y = sq:getY(), z = sq:getZ(),
        name = old and (old.name or old.type) or container:getType() }, at, Options.get("journal"))
    log:event("seen", { why = "contents never arrived", key = key, container = Log.describe.container(container), since = old and old.at or nil, journal = e ~= nil })
end

-- What on the watch list (Watched) is in the container the player has just looked into, said once a
-- visit (`visit.told`: the visit ends when the container is closed or another is shown, so looking at
-- the same one later is another visit). Reads only what the look found (`Memory.itemsOf(record)`, the counts by
-- ID that Memory kept), once, and asks the list, never the container's items again. Said through
-- Watch.onWatched with the number of the player whose window it was (Game says it above that player's head).
function Watch.watchedHere(record, visit, pn)
    if visit.told then return end
    visit.told = true
    if Watched.count == 0 then return end
    local hits = Watched.hits(Memory.itemsOf(record), function(id)
        local group = Items.byType[id]
        return group and group.types or nil
    end)
    if #hits == 0 then
        log:detail("watched", { what = "nothing on the list here", key = record.key, listed = Watched.count })
        return
    end
    local told = Watch.onWatched ~= nil
    if told then Watch.onWatched(hits, record, pn) end
    log:event("watched", { what = "on the list, seen here", key = record.key, hits = hits, told = told, listed = Watched.count, player = pn })
end

-- A look that ended while it waited for the server's reply: nothing was learned from it, and that is said.
function Watch.heldBack(visit, now)
    if not visit or visit.counted or not visit.waiting then return end
    log:event("seen", { why = "closed before the server's reply came; nothing recorded", key = visit.key, askedMs = visit.asked and now - visit.asked or nil, ms = now - visit.began })
end

-- Called a few times a second.
function Watch.tick(who)
    local body = bodyOf(who)
    if not body then return end
    local player, pn = body.character, body.num
    local function setVisit(v) Watch.visits[pn] = v if pn == 0 then Watch.visit = v end end
    if not Options.get("remember") or player:isDead() or player:isAsleep() then setVisit(nil) return end
    local container = Watch.shown(body)
    local visit = Watch.visits[pn]
    local now = getTimestampMs()
    if not container then
        if visit and visit.counted then log:detail("visit", { what = "ended", key = visit.key, ms = now - visit.began, items = visit.items }) end
        Watch.heldBack(visit, now)
        setVisit(nil)
        return
    end
    if not visit or visit.container ~= container then
        if visit and visit.counted then log:detail("visit", { what = "ended", key = visit.key, ms = now - visit.began, items = visit.items }) end
        Watch.heldBack(visit, now)
        local key, skip = Watch.key(container)
        visit = { container = container, key = key, skip = skip, began = now, counted = false }
        setVisit(visit)
        log:detail("visit", { what = key and "started" or "not tracked", key = key, why = skip, type = container:getType(), explored = container:isExplored(), looted = container:isHasBeenLooted() })
    end
    if not visit.key then return end
    if now - visit.began < (isClient() and SETTLE_MP or SETTLE_SP) then return end
    if not container:isExplored() then
        -- On a server the contents are sent after the container is opened. Still not here after
        -- several seconds: this client could not see it, which the journal says rather than leave out.
        if isClient() and not visit.unsynced and now - visit.began > UNSYNC_MS then
            visit.unsynced = true
            Log.guard("map.unsynced", Watch.unsynced, container, visit.key)
        end
        return
    end
    local size = container:getItems():size()
    if not visit.counted then
        local at = Watch.askedAt(container)
        if at then visit.asked = at end
    end
    local asked = not visit.counted and visit.asked or nil
    if asked and size == 0 then
        -- Asked for and nothing yet: the reply is on its way (see Watch.asked).
        if now - asked < UNSYNC_MS then
            if not visit.waiting then
                visit.waiting = true
                log:detail("visit", { what = "waiting for the server's reply", key = visit.key, askedMs = now - asked })
            end
            return
        end
        -- An empty reply, a late one and none at all look the same here: it is taken as empty, and said (in the
        -- log's info when this look waited for it, else as detail: most such are empty containers).
        local fields = { why = "no items came within 6 s of asking the server; taken as empty (an empty reply, a later one or none at all look the same)", key = visit.key, askedMs = now - asked, waited = visit.waiting == true }
        if visit.waiting then log:event("seen", fields) else log:detail("seen", fields) end
    end
    if asked then Watch.forget(container) end
    if visit.counted and size == visit.items and now - visit.checked < 2000 then return end
    local first = not visit.counted
    local record, change = see(container, first and "opened" or "still open", first)
    visit.counted, visit.items, visit.checked = true, size, now
    if first and record then Log.guard("map.watched", Watch.watchedHere, record, visit, pn) end
    if first and record and record.building then
        Memory.markBuilding(record.building, "last", record.at)
        local state = Memory.building(record.building)
        if not (state and state.known) then Watch.survey(container:getSourceGrid()) end
    end
    if change and Watch.onChange then Watch.onChange(record, change) end
end

-- Marks buildings as entered.
function Watch.position(who)
    local body = bodyOf(who)
    if not body then return end
    local pn = body.num
    local sq = body:square()
    local building = sq and sq:getBuilding()
    local b = building and World.fromDef(building:getDef()) or nil
    local inside = Watch.insides[pn]
    local function set(v) Watch.insides[pn] = v if pn == 0 then Watch.inside = v end end
    if b == inside then return end
    if b then
        local state = Memory.building(b.id)
        local first = not (state and state.entered)
        Memory.markBuilding(b.id, "entered", (state and state.entered) or getGameTime():getWorldAgeHours())
        Watch.survey(sq)
        log:detail("building", { what = "entered", first = first, title = Kinds.title(b), id = b.id, rooms = World.roomTotal(b), known = state and state.known, seen = state and state.seen })
    elseif inside then
        log:detail("building", { what = "left", title = Kinds.title(inside), id = inside.id })
    end
    set(b)
end

local function moving(action)
    local group = action.queueList and action.queueList[1]
    local counts, n = {}, 0
    for _, item in ipairs(group and group.items or { action.item }) do
        local kind = item:getFullType()
        counts[kind] = (counts[kind] or 0) + 1
        n = n + 1
    end
    return counts, n
end

local function ends(action)
    local src, dest = action.srcContainer, action.destContainer
    return { from = { type = src:getType(), key = Watch.key(src), items = src:getItems():size() }, to = { type = dest:getType(), key = Watch.key(dest), items = dest:getItems():size() } }
end

-- Transfers can touch containers that are not on screen (looting mods, "put in"
-- options), so both ends are looked at again once the game says it is done. The
-- log follows each one from start to done or stopped. On a server the move may
-- already have happened when `perform` runs, so counts are "as of" each line.
local transferNumber = 0

local function stamp(action)
    if not action.mapTransfer then
        transferNumber = transferNumber + 1
        action.mapTransfer = "t" .. tostring(transferNumber)
    end
    return action.mapTransfer
end

local function mineTransfer(action)
    return action.srcContainer ~= nil and action.destContainer ~= nil and action.item ~= nil and isLocal(action.character)
end

local function transferLine(action, what, fields)
    fields.what, fields.id = what, action.mapTransfer
    for k, v in pairs(ends(action)) do fields[k] = v end
    log:detail("transfer", fields)
end

-- One method of the transfer action: `before(action)` (guarded) gives a note, the game's own method runs, then
-- `after(action, note)` (guarded). Only the local players' own transfers are looked at.
local function transferWrap(name, before, after)
    Hooks.wrap("map", ISInventoryTransferAction, name, function(nextFn, self, ...)
        local note = nil
        Log.guard("map.transfer", function() if mineTransfer(self) then note = before(self) end end)
        local result = pack(nextFn(self, ...))
        if note and after then Log.guard("map.transfer", after, self, note) end
        return unpack(result, 1, result.n)
    end, { id = "map.transfer." .. name })
end

function Watch.installTransfers()
    if not ISInventoryTransferAction then return end
    transferWrap("start", function(action)
        stamp(action)
        transferLine(action, "started", { items = moving(action), waiting = action.queueList and #action.queueList or 0, player = Log.describe.player(action.character) })
        return true
    end)
    transferWrap("stop", function(action)
        transferLine(action, "stopped", { items = moving(action), player = Log.describe.player(action.character) })
        return nil
    end)
    -- The game folds equal transfers waiting behind this one into it and wipes them.
    Hooks.wrap("map", ISInventoryTransferAction, "checkQueueList", function(nextFn, self, ...)
        local waiting = {}
        Log.guard("map.transfer", function()
            if not mineTransfer(self) then return end
            local queue = Body.of(self.character):queue()
            for _, action in ipairs(queue and queue.queue or {}) do
                if action ~= self and action.Type == "ISInventoryTransferAction" then waiting[#waiting + 1] = { action = action, id = stamp(action) } end
            end
        end)
        local result = pack(nextFn(self, ...))
        Log.guard("map.transfer", function()
            local queue = {}
            local body = Body.of(self.character)
            local current = body and body:queue()
            for _, action in ipairs(current and current.queue or {}) do queue[action] = true end
            local ids = {}
            for _, w in ipairs(waiting) do if not queue[w.action] then ids[#ids + 1] = w.id end end
            if #ids > 0 then log:detail("transfer", { id = self.mapTransfer, what = "merged", merged = ids }) end
            -- In singleplayer this runs inside perform, before the first group moves.
            if not isClient() and mineTransfer(self) then self.mapMoving = { items = moving(self), group = self.queueList and self.queueList[1] and self.queueList[1].items } end
        end)
        return unpack(result, 1, result.n)
    end, { id = "map.transfer.merge" })
    transferWrap("perform", function(action)
        action.mapMoving = nil
        return { src = action.srcContainer, dest = action.destContainer, items = moving(action), group = action.queueList and action.queueList[1] and action.queueList[1].items or { action.item } }
    end, function(action, note)
        local moved = action.mapMoving or note
        local arrived = 0
        for _, item in ipairs(moved.group or note.group) do if note.dest:contains(item) then arrived = arrived + 1 end end
        transferLine(action, "done", { items = moved.items, arrived = arrived, waiting = action.queueList and #action.queueList or 0, player = Log.describe.player(action.character) })
        -- Both ends are looked at again once the items are where they were sent (see Watch.expect).
        local group = moved.group or note.group
        local function ready() return Watch.arrival(note.dest, group) end
        local delay, wait = isClient() and 1000 or 300, isClient() and 5000 or 0
        Watch.expect(note.src, "transfer", ready, delay, wait)
        Watch.expect(note.dest, "transfer", ready, delay, wait)
    end)
end

-- How many of `items` are in `dest`: "all", "some" or "none".
function Watch.arrival(dest, items)
    local n = 0
    for _, item in ipairs(items) do if dest:contains(item) then n = n + 1 end end
    if n == #items then return "all" end
    return n > 0 and "some" or "none"
end

-- A container to look at again once something the player did to it is confirmed, not when the button was
-- pressed: `ready()` says "all", "some" or "none" of it has happened. All of it is looked at at once; after
-- `wait` ms more, some of it is taken as it stands, and none of it is nothing having happened (nothing is
-- remembered then). Until then the old baseline stands, so a half-arrived transfer is never taken for one.
function Watch.expect(container, why, ready, delay, wait)
    if not Watch.key(container) then return end
    local due = getTimestampMs() + delay
    Watch.recheck = Watch.recheck or {}
    Watch.recheck[container] = { due = due, deadline = due + wait, ready = ready, why = why }
end

function Watch.rechecks()
    if not Watch.recheck then return end
    local now, left = getTimestampMs(), {}
    for container, r in pairs(Watch.recheck) do
        if r.due > now then
            left[container] = r
        else
            local state = Log.guard("map.recheck", r.ready)
            if state == nil then
                log:event("seen", { why = r.why .. " could not be confirmed" })
            elseif state == "all" or (state == "some" and now >= r.deadline) then
                -- A container nobody has looked into yet may not have its contents here.
                if Options.get("remember") and container:isExplored() then see(container, r.why, false) end
                if state ~= "all" then log:event("seen", { why = r.why .. ": only some of it arrived", key = Watch.key(container) }) end
            elseif now < r.deadline then
                left[container] = r
            else
                log:event("seen", { why = r.why .. " was not confirmed; nothing taken", key = Watch.key(container) })
            end
        end
    end
    Watch.recheck = not Tables.isEmpty(left) and left or nil
end

-- Ways in (Access): the doors and windows on the outer walls of buildings, read from squares
-- that are loaded (IsoCell.getGridSquare gives nil for any other) and that the player can see
-- now (IsoGridSquare.isCanSee: the lighting's bCanSee for that player, what the game's foraging
-- uses; isSeen, "seen once", would let a change behind a wall be read). Found with javap -c in
-- 42.22.2: doors (IsoDoor, and IsoThumpable with isDoor) and windows (IsoWindow) are in the
-- square's special objects (the game's own HasDoor and getWindow look there), and isExterior()
-- is "one side in a building, the other outside". A door the player built has no isExterior:
-- it is a way in when one side is in a building and the other is not.
--
-- A window frame (IsoWindowFrame) is not a special object: CellLoader adds the map's frames with
-- AddObject, so they are only in getObjects(), where the game's own getWindowFrame and
-- hasWindowFrame look. One with no window in it (hasWindow: no IsoWindow on that edge of its
-- square) is a way the player sees and climbs through: IsoWindowFrame.canClimbThrough refuses a
-- barricade and otherwise only what it refuses for a window too (IsoWindow.canClimbThroughHelper:
-- a far side that cannot be stood on, a safehouse), none of it the frame's own state. So it is
-- read as a window open, or barricaded; one with a window is the window's, read from the window.
-- It has no isExterior: as IsoWindow.isExterior works it out, it is a way in when exactly one
-- side isInARoom.

-- The square on the other side of an edge: north is the square above (y - 1), west the one to
-- the left (x - 1), as IsoWindow.getIndoorSquare works it out.
local function across(cell, sq, north)
    if north then return cell:getGridSquare(sq:getX(), sq:getY() - 1, sq:getZ()) end
    return cell:getGridSquare(sq:getX() - 1, sq:getY(), sq:getZ())
end

-- The state of a door or window as Access codes it, or nil for anything else: only what a
-- player sees by looking (a barricade, open, broken, closed). Whether a closed one is locked is
-- not seen, so no lock is ever read (isLocked, isLockedByKey, CustomLock, isPermaLocked...).
-- The second value says how to tell a way in: "exterior" (the object's own isExterior),
-- "room" (exactly one side in a room) or "building" (one side in a building, the other not).
--
-- A window the player built is an IsoThumpable whose sprite has the WindowN or WindowW flag
-- (IsoObject.isWindow, javap -c), kept in the square's special objects (ISBuildIsoEntity looks
-- for it there): a frame in a wall. Its canClimbThrough refuses only a barricade (and what it
-- refuses for any window, IsoWindow.canClimbThroughHelper); its `open` is set only by the door
-- code (setOpen, ToggleDoorActual), and it has no broken state. So it is read as a window open,
-- or barricaded, as a built door is told (one side in a building); one with an IsoWindow fitted
-- on its edge (the game's "window in frame") is the window's, read from the window.
local function windowOn(sq, north)
    local list = sq and sq:getSpecialObjects()
    if not list then return nil end
    for i = 0, list:size() - 1 do
        local o = list:get(i)
        if instanceof(o, "IsoWindow") and o:isNorth() == north then return o end
    end
    return nil
end
local function wayCode(o)
    if instanceof(o, "IsoDoor") then
        if o:isBarricaded() then return "B", "exterior" end
        if o:isOpen() then return "O", "exterior" end
        return "C", "exterior"
    end
    if instanceof(o, "IsoWindow") then
        if o:isBarricaded() then return "b", "exterior" end
        if o:isSmashed() then return o:isGlassRemoved() and "g" or "s", "exterior" end
        if o:isOpen() then return "o", "exterior" end
        return "c", "exterior"
    end
    if instanceof(o, "IsoThumpable") and o:isDoor() then
        if o:isBarricaded() then return "B", "building" end
        if o:isOpen() then return "O", "building" end
        return "C", "building"
    end
    if instanceof(o, "IsoThumpable") and o:isWindow() then
        if windowOn(o:getSquare(), o:isNorth()) then return nil, nil end
        if o:isBarricaded() then return "b", "building" end
        return "o", "building"
    end
    if instanceof(o, "IsoWindowFrame") and not o:hasWindow() then
        if o:isBarricaded() then return "b", "room" end
        return "o", "room"
    end
    return nil, nil
end
Watch.wayCode = wayCode

-- The ways on a square: its special objects (doors, windows) and, only when it has one
-- (hasWindowFrame, one call), its window frames from getObjects. `each(o)` for every one.
local function eachWay(sq, each)
    local list = sq:getSpecialObjects()
    for i = 0, list:size() - 1 do each(list:get(i)) end
    if sq:hasWindowFrame() then
        local all = sq:getObjects()
        for i = 0, all:size() - 1 do
            local o = all:get(i)
            if instanceof(o, "IsoWindowFrame") then each(o) end
        end
    end
end

-- A part of a double door (IsoDoor.getDoubleDoorIndex, which covers IsoDoor and IsoThumpable;
-- -1 for anything else). The game opens and shuts one by taking its two middle leaves off their
-- squares (RemoveTileObject, which fires OnObjectAboutToBeRemoved) and putting a new door on the
-- square beside (IsoDoor.toggleDoubleDoorObject, from ToggleDoorActual and, on a client,
-- syncIsoObject), so a leaf leaving its edge is not a door taken away.
local function doubleDoor(o)
    return (instanceof(o, "IsoDoor") or instanceof(o, "IsoThumpable")) and IsoDoor.getDoubleDoorIndex(o) ~= -1
end

-- A way into a building, or nil: the building (World's) and { x, y, z, edge, code }. `pn` is
-- the player whose sight counts: the way's square or the one across it must have been seen (a nil
-- `pn` asks for no sight at all: the player is going through it, Watch.passage).
function Watch.wayOf(o, sq, cell, pn)
    local code, rule = wayCode(o)
    if not code then return nil, nil end
    local north = o:isNorth()
    local other = across(cell, sq, north)
    if pn ~= nil and not (sq:isCanSee(pn) or (other and other:isCanSee(pn))) then return nil, nil end
    local inside, outside = sq:getBuilding(), other and other:getBuilding()
    if rule == "exterior" then
        if not o:isExterior() then return nil, nil end
    elseif rule == "room" then
        if not other or sq:isInARoom() == other:isInARoom() then return nil, nil end
    elseif (inside == nil) == (outside == nil) then
        return nil, nil
    end
    local building = inside or outside
    local b = building and World.fromDef(building:getDef())
    if not b then return nil, nil end
    return b, { x = sq:getX(), y = sq:getY(), z = sq:getZ(), edge = north and "N" or "W", code = code }
end

-- The strongest evidence of a way in (Access.passed): the player went through it. Called for each
-- local player beside Watch.tick, in Game's fast tick (a quarter of a second); all it does while the player stays on their square is read
-- the square and compare three numbers. When the square has changed, the edges crossed from the last
-- square are worked out (Access.steps: one edge for a step, up to Access.JUMP for a run between two
-- looks, none for a diagonal, a level change or a longer jump, which is a teleport or a fall and
-- crossed nothing known), and for each, the doors, windows and empty frames on that edge of its square
-- (`eachWay`, the way the look round the player finds them: the game keeps an edge element on the square
-- with the greater coordinate, as IsoGridSquare.getEdgeElementTo takes it) that are a way into a building
-- (Watch.wayOf, with no sight asked for) are the one passed through. It counts only if the way was a way
-- through as the player crossed (open or broken, or an empty frame: a closed or barricaded one cannot
-- have been crossed, so the square change was something else); in a vehicle, nothing counts, and the first
-- look after leaving it has no square to compare with. Ground floor only, as the ways in are. In or out is
-- whether the square the player came to is in a building. Not found: a doorway whose door was taken off its
-- square (nothing is on its edge any more; the building reads open once the gap has been seen), and the
-- middle of an open double door (the game moves its leaves to the squares beside, IsoDoor.toggleDoubleDoorObject).
-- Found with javap -c in 42.22.2: IsoMovingObject.getCurrentSquare is a field read, and a climb through
-- a window is the character sliding across it (ClimbThroughWindowState.slideX and slideY), so the square
-- changes as it does for a step. Not yet run in the game.
Watch.was = {}
function Watch.passage(who)
    local body = bodyOf(who)
    if not body then return end
    local player, pn = body.character, body.num
    local sq = nil
    if Options.get("remember") and World.ready and not player:isDead() and not player:getVehicle() then sq = body:square() end
    local was = Watch.was[pn]
    if not sq then Watch.was[pn] = nil return end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    if was and was[1] == x and was[2] == y and was[3] == z then return end
    local fx, fy, fz = was and was[1], was and was[2], was and was[3]
    if not was then was = {} Watch.was[pn] = was end
    was[1], was[2], was[3] = x, y, z
    if not fx or z ~= 0 then return end
    local Access = require "SecondNature/Map/Access"
    local steps = Access.steps(fx, fy, fz, x, y, z)
    if not steps then
        if math.abs(x - fx) + math.abs(y - fy) > Access.JUMP and fz == z then
            log:detail("access", { what = "no way passed through counted", why = "moved too far between two looks", from = tostring(fx) .. "," .. tostring(fy), x = x, y = y, z = z })
        end
        return
    end
    local cell = getCell()
    for _, st in ipairs(steps) do
        local edge = cell:getGridSquare(st.ex, st.ey, z)
        local to = cell:getGridSquare(st.tx, st.ty, z)
        local done = false
        if edge then
            eachWay(edge, function(o)
                if done or not wayCode(o) or o:isNorth() ~= st.north then return end
                local b, way = Watch.wayOf(o, edge, cell, nil)
                if not b then return end
                done = true
                local door = instanceof(o, "IsoDoor") or (instanceof(o, "IsoThumpable") and o:isDoor())
                local fields = { id = b.id, title = Kinds.title(b), x = way.x, y = way.y, z = way.z, edge = way.edge, code = way.code, kind = door and "door" or "window" }
                if not to then
                    fields.what, fields.why = "went through a way in, not counted", "the square on the other side is not loaded, so in or out is not known"
                    log:detail("access", fields)
                elseif not Access.OPEN[way.code] then
                    fields.what, fields.why = "went through a way in, not counted", "it was seen closed or barricaded as the player crossed, so the square change was something else"
                    log:detail("access", fields)
                else
                    local before = Access.value(b.id)
                    local inward = to:getBuilding() ~= nil
                    if Access.passed(b.id, way, door and "d" or "w", inward and "i" or "o", getGameTime():getWorldAgeHours()) then
                        fields.what, fields.dir, fields.before, fields.after = "went through a way in", inward and "in" or "out", before, Access.value(b.id)
                        log:event("access", fields)
                    end
                end
            end)
        end
    end
end

-- One look round the player as a job: the ground floor's squares within REACH tiles (ways in
-- are on the ground floor; an upper window is reached only with a rope or a ladder), then the buildings kept whose box lies
-- within reach (NEAR entries of the map's grid a step), then each building found, a few stages at a time, then the ways found
-- handed to Access, and the ways kept for the buildings in reach (those found, and those kept in reach) that were not
-- found looked at again: one whose square is loaded and seen and has no door or window on that edge any more was removed (a
-- door broken down leaves its doorway). Cost grows with REACH, never with what is known.
--
-- A step is made of units and ends when it has had a millisecond (Work.slice, looked at after every unit; a step does at least
-- one) or has done its units (below). Lab batch 8 timed the look at 3, 4 and 1 ms for its dearest step, 40 steps of 7, 8 and 3 ms
-- in all, and could not say which; the units were a square with every way on it (up to a dozen calls into the game for the
-- square and about 25 for each way: the building and its def, the square across, two looks at what the player sees), a probe of
-- a way gone (up to 3 + 21 squares), and the stages of a building, each one parse of up to Access.WAYS ways (a table each) or
-- the look at all of them for the one to give way. Each is its own unit now:
--   a square                       asks the game for it and for its ways (getGridSquare, getSpecialObjects, size and get for each,
--                                  hasWindowFrame, and with a window frame getObjects with an instanceof for each object on it): at most
--                                  4 calls and 1 for each object on the square
--   a way found on it              Watch.wayOf: the state (2 to 5 calls), the square across (4), what the player sees (2), the buildings
--                                  (4): about 20 calls, and the square asked for again with the way's own (2)
--   an edge of a probe             3 cost, about 6 calls; each square of the band round a double door 2, about 4 calls
--   an entry of the map's grid     plain Lua (NEAR a step)
--   building, `open`/`ways`        Access.value (one parse, O(WAYS), once for each change of the building) / Access.ways (one parse and a table a way)
--   building, `begin`              Access.seeBegin: one parse, O(WAYS)
--   building, `apply`              one way found into the list, O(WAYS) at the most (the look for the shut one seen longest ago)
--   building, `end`                Access.seeEnd: one serialisation, O(WAYS), and the heap, O(log n)
--   building, `tally`, `say`       Access.value (one parse) / when the value changed, Access.summary (one more) and the log
-- A step is bounded by STEP of its units too (the scan's squares and the ways on them), by PROBES probes and by 2 * STEP - 46 of
-- the probes' cost (the cost of a probe is the squares it asks the game about: 3, and 2 each). PROBES, NEAR and the stages are
-- not timed in the game: a stage is plain Lua, the engine calls are the scan's and the probes'.
Watch.REACH, Watch.STEP, Watch.PROBES, Watch.NEAR = 20, 48, 16, 64
function Watch.waysJob(who)
    local Access = require "SecondNature/Map/Access"
    local body = bodyOf(who)
    local player = body.character
    local cell, pn = getCell(), body.num
    local cx, cy, z = math.floor(player:getX()), math.floor(player:getY()), 0
    local x0, y0, x1, y1 = cx - Watch.REACH, cy - Watch.REACH, cx + Watch.REACH, cy + Watch.REACH
    local x, y, found, order, squares, seen = x0, y0, {}, {}, 0, 0
    local b, stats = 1, { buildings = 0, ways = 0, changed = 0, removed = 0, let = 0 }
    local now = getGameTime():getWorldAgeHours()
    -- What had been written to ways when the look began: a way written after that is not written over by what the look saw before (Access.seeBegin).
    local began = Access.seq
    -- The ways on the last square read that are not taken yet (the objects, with the square's coordinates), and the next of them. A square of the
    -- game is not held from one step to the next (IsoGridSquare.discard returns a square to a cache that is used again): it is asked for again
    -- when a way is taken, and a way that is no longer on it is left out. Taking a way off a square (RemoveTileObject, removeFromSquare) does not clear the
    -- object's square field (javap, 42.22.2), but its index among the square's objects is -1 once it is removed (getObjectIndex), and a square handed back by
    -- the cache can be another's (its coordinates differ).
    local pending, pi, px, py = nil, 1, 0, 0
    local here -- the square asked for again, for the way being taken
    local function take(o)
        local building, way = Watch.wayOf(o, here, cell, pn)
        if building then
            local f = found[building.id]
            if not f then f = { b = building, ways = {}, keys = {} } found[building.id] = f order[#order + 1] = building.id end
            f.ways[#f.ways + 1] = way
            f.keys[tostring(way.x) .. "," .. tostring(way.y) .. "," .. tostring(way.z) .. way.edge] = true
            seen = seen + 1
        end
    end
    local function collect(o)
        pending = pending or {}
        pending[#pending + 1] = o
    end
    -- A square, or one way on the square last read, at a time.
    local function scan(over)
        for _ = 1, Watch.STEP do
            if pending then
                local o = pending[pi]
                pi = pi + 1
                if pi > #pending then pending = nil end
                local sq = cell:getGridSquare(px, py, z)
                if sq then
                    local on = o:getSquare()
                    if on and on:getX() == px and on:getY() == py and o:getObjectIndex() >= 0 then
                        here = sq
                        take(o)
                    end
                else
                    pending = nil
                end
            else
                if y > y1 then return true end
                local sq = cell:getGridSquare(x, y, z)
                if sq then
                    squares = squares + 1
                    pi, px, py = 1, x, y
                    eachWay(sq, collect)
                end
                x = x + 1
                if x > x1 then x, y = x0, y + 1 end
            end
            if over() then return false end
        end
        return false
    end
    -- Is there still a door or window (or an empty frame) on that edge of the square? A probe is made of two kinds of unit:
    -- the edge and, for a way that was a door, the squares of the band where a double door's leaves can be, one at a time
    -- (a call of stillStep). It gives finished and, when it is, the answer: true; false (it is gone); nil when it cannot be
    -- told: the square not loaded or not in sight, or, for a door, a part of a double door within 3 tiles (its leaves swing to
    -- the square beside, at most one tile each way, and the four parts span 4 tiles: IsoDoor's DoubleDoor*Offset tables),
    -- which is not "gone". `cost` is what it asked the game so far (3 for the edge, 2 for each square of the band).
    local function stillBegin(w) return { w = w, stage = "edge", cost = 0 } end
    local function stillStep(p, over)
        local w = p.w
        if p.stage == "edge" then
            p.cost = p.cost + 3
            local sq = cell:getGridSquare(w.x, w.y, w.z)
            if not sq then return true, nil end
            local north = w.edge == "N"
            local other = across(cell, sq, north)
            if not (sq:isCanSee(pn) or (other and other:isCanSee(pn))) then return true, nil end
            local there = false
            eachWay(sq, function(o) if not there and wayCode(o) and o:isNorth() == north then there = true end end)
            if there then return true, true end
            if not string.find("OCBX", w.code, 1, true) then return true, false end
            -- A double door's parts lie along its wall (4 tiles) and a leaf opened or shut moves
            -- one tile off it: a band 7 tiles along the wall and 3 across, not every square around.
            local along, beside = 3, 1
            p.rx, p.ry = north and along or beside, north and beside or along
            p.dx, p.dy, p.stage = -p.rx, -p.ry, "band"
            return false
        end
        repeat
            local near = cell:getGridSquare(w.x + p.dx, w.y + p.dy, w.z)
            p.cost = p.cost + 2
            if near then
                local list = near:getSpecialObjects()
                for i = 0, list:size() - 1 do
                    if doubleDoor(list:get(i)) then return true, nil end
                end
            end
            p.dx = p.dx + 1
            if p.dx > p.rx then p.dx, p.dy = -p.rx, p.dy + 1 end
            if p.dy > p.ry then return true, false end
        until over()
        return false
    end
    local scanned, nearStep, near = false, nil, false
    -- The building being looked at: its id, what was found of it, its stage, its value before, the ways
    -- kept for it, the next of them to look at again, the probe being made, those seen removed, and the
    -- look (Access.seeBegin) being made of it.
    local cur = nil
    return function()
        local over = Work.slice(1)
        if not scanned then
            scanned = scan(over)
            return false
        end
        if not near then
            -- Buildings kept in reach that this look found nothing of: their ways may all be gone.
            nearStep = nearStep or World.nearJob(cx, cy, Watch.REACH, Watch.NEAR, function(nb)
                local id = nb.id
                if not found[id] and Access.byId[id] then
                    found[id] = { b = nb, ways = {}, keys = {} }
                    order[#order + 1] = id
                end
            end)
            near = nearStep()
            return false
        end
        if not cur then
            local id = order[b]
            if not id then
                log:detail("access", { what = "ways in looked at", x = cx, y = cy, z = z, reach = Watch.REACH, squares = squares, ways = seen, buildings = stats.buildings,
                    changed = stats.changed, removed = stats.removed, let = stats.let, kept = Access.count })
                return true
            end
            b = b + 1
            cur = { id = id, f = found[id], stage = "open", w = 1, removed = {} }
        end
        local f, id = cur.f, cur.id
        if cur.stage == "open" then
            cur.before, cur.stage = Access.value(id), "ways"
        elseif cur.stage == "ways" then
            cur.ways, cur.stage = Access.ways(id), "probe"
        elseif cur.stage == "probe" then
            -- The ways kept for it that this look did not find, on this floor and within reach.
            local probes, work = 0, 0
            while true do
                local p = cur.probe
                if not p then
                    local w = cur.ways[cur.w]
                    if not w then cur.stage = "begin" break end
                    cur.w = cur.w + 1
                    local key = tostring(w.x) .. "," .. tostring(w.y) .. "," .. tostring(w.z) .. w.edge
                    if not f.keys[key] and w.z == z and w.x >= x0 and w.x <= x1 and w.y >= y0 and w.y <= y1 and w.code ~= "X" and w.code ~= "x" then
                        cur.probe = stillBegin(w)
                    end
                else
                    local was = p.cost
                    local finished, there = stillStep(p, over)
                    -- What each probe asked the game, counted against the same budget as a scan step
                    -- (2 * STEP calls): a probe of a door gone looks along its wall for a double door.
                    work = work + (p.cost - was)
                    if finished then
                        local w = p.w
                        if there == false then
                            local door = string.find("OCBX", w.code, 1, true) ~= nil
                            cur.removed[#cur.removed + 1] = { x = w.x, y = w.y, z = w.z, edge = w.edge, code = door and "X" or "x" }
                        end
                        cur.probe = nil
                        probes = probes + 1
                    end
                    if probes >= Watch.PROBES or work >= 2 * Watch.STEP - 46 then return false end
                end
                if over() then return false end
            end
        elseif cur.stage == "begin" then
            for _, w in ipairs(cur.removed) do f.ways[#f.ways + 1] = w end
            cur.look, cur.n, cur.stage = Access.seeBegin(id, f.ways, now, began), 1, "apply"
            if not cur.look then cur.changed, cur.let, cur.stage = 0, nil, "tally" end
        elseif cur.stage == "apply" then
            local look = cur.look
            while cur.n <= #look.ways do
                Access.seeSome(look, cur.n, cur.n)
                cur.n = cur.n + 1
                if over() then return false end
            end
            cur.stage = "end"
        elseif cur.stage == "end" then
            cur.changed, cur.let = Access.seeEnd(cur.look)
            -- Overtaken between the parts (nothing was written): the look is begun again from what is kept now and goes on a way at a time.
            if cur.changed == nil then
                cur.look, cur.n, cur.stage = Access.seeBegin(id, cur.look.ways, now, began), 1, "apply"
                if not cur.look then cur.changed, cur.let, cur.stage = 0, nil, "tally" end
            else
                cur.stage = "tally"
            end
        elseif cur.stage == "tally" then
            stats.buildings, stats.changed, stats.removed = stats.buildings + 1, stats.changed + cur.changed, stats.removed + #cur.removed
            if cur.let then stats.let = stats.let + 1 log:detail("access", { what = "let go to make room", id = cur.let, most = Access.MOST }) end
            cur.after, cur.stage = Access.value(id), "say"
        else
            if cur.before ~= cur.after then
                local removed, s = cur.removed, Access.summary(id)
                log:event("access", { what = "ways in changed", id = id, title = Kinds.title(f.b), before = cur.before, after = cur.after, ways = s and s.n, open = s and s.open, shut = s and s.shut,
                    removed = #removed > 0 and #removed or nil })
            end
            cur = nil
        end
        return false
    end
end


-- A door, window or empty frame leaving its square (RemoveTileObject fires OnObjectAboutToBeRemoved
-- with it still there; a destroyed door is removed this way): the way in is a gap now. In 42.22.2
-- only RemoveTileObject and the server's RemoveItemFromSquarePacket.removeItemFromMap fire the
-- event (javap -c); no chunk load or unload calls RemoveTileObject, and a client drops a removal
-- for a square it has not loaded (RemoveItemFromSquarePacket.processClient; GameClient.delayPacket
-- keeps it only while a split-screen player is loading that square). What does fire it without
-- taking a way away is a double door opened or shut (doubleDoor above): not taken as removed.
-- A window taken out of a frame that stays (the map's or one the player built) leaves an empty
-- frame, a way through.
local function frameOn(sq, north)
    local special = sq:getSpecialObjects()
    for i = 0, special:size() - 1 do
        local o = special:get(i)
        if instanceof(o, "IsoThumpable") and o:isWindow() and o:isNorth() == north then return o end
    end
    if not sq:hasWindowFrame() then return nil end
    local all = sq:getObjects()
    for i = 0, all:size() - 1 do
        local o = all:get(i)
        if instanceof(o, "IsoWindowFrame") and o:isNorth() == north then return o end
    end
    return nil
end
function Watch.wayRemoved(object)
    if not Options.get("remember") or not World.ready or not wayCode(object) then return end
    local sq = object:getSquare()
    if not sq then return end
    -- A removal is the world's: it counts when any local player could see the way.
    local b, way = nil, nil
    for body in Body.locals() do
        b, way = Watch.wayOf(object, sq, getCell(), body.num)
        if b then break end
    end
    if not b or way.z ~= 0 then return end
    if doubleDoor(object) then
        log:detail("access", { what = "way in not taken as removed", why = "a double door's leaf leaves its square when the door is opened or shut", id = b.id,
            x = way.x, y = way.y, z = way.z, edge = way.edge, code = way.code })
        return
    end
    local Access = require "SecondNature/Map/Access"
    local before = Access.value(b.id)
    local frame = instanceof(object, "IsoWindow") and frameOn(sq, way.edge == "N") or nil
    if frame then way.code = frame:isBarricaded() and "b" or "o"
    else way.code = string.find("OCBX", way.code, 1, true) and "X" or "x" end
    Access.see(b.id, { way }, getGameTime():getWorldAgeHours())
    log:event("access", { what = frame and "window taken out of its frame" or "way in removed", id = b.id, title = Kinds.title(b), x = way.x, y = way.y, z = way.z,
        edge = way.edge, code = way.code, before = before, after = Access.value(b.id) })
end

return Watch
