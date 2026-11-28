-- Watches the native loot window and transfers, and turns what the player can
-- actually see into Memory observations. Nothing here opens, requests or moves
-- anything.
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Names = require "KnoxAtlas/Names"
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Options = require "KnoxAtlas/Options"
local Util = require "KnoxAtlas/Util"
local Work = require "KnoxAtlas/Work"
local Vehicles = require "KnoxAtlas/Vehicles"
local Revisit = require "KnoxAtlas/Revisit"
local Watch = { visit = nil }

function Watch.reset() Watch.visit, Watch.inside, Watch.recheck = nil, nil, nil end

-- In multiplayer contents arrive a moment after the container is first shown.
local SETTLE_SP, SETTLE_MP = 150, 1200
-- Past this, a container whose contents have still not arrived is a gap in what could be seen.
local UNSYNC_MS = 6000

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
    local b = building and World.fromDef(building:getDef()) or nil
    return { key = key, x = sq:getX(), y = sq:getY(), z = sq:getZ(), type = container:getType(),
        name = container:getCustomName() or nil, room = room and room:getName() or nil, rid = roomId(room), building = b and b.id or nil, items = counts, count = n, becomes = becomes, epoch = Revisit.worldEpoch > 0 and Revisit.worldEpoch or nil,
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
        Log.debug("building", { what = "counted", title = World.title(b), id = b.id, known = known, seen = state and state.seen or 0, loaded = loaded, gone = gone })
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
        local added, removed = Memory.diff(old.items, counts)
        if not (Util.isEmpty(added) and Util.isEmpty(removed)) then change = { at = getGameTime():getWorldAgeHours(), since = old.at, added = added, removed = removed } end
    end
    local record = Memory.observeCargo(v, part:getId(), { key = "v" .. v.key .. ":" .. part:getId(), x = v.x, y = v.y, z = 0, type = container:getType(), vehicle = v.key,
        items = counts, count = n, at = getGameTime():getWorldAgeHours(), change = change or (old and old.change) or nil })
    if fresh or not old or old.count ~= n then Log.debug("seen", { why = why, key = record.key, fresh = fresh, container = Snap.container(container), change = change }) end
    return record, change
end

local function see(container, why, fresh)
    if container:getVehiclePart() then return seeCargo(container, why, fresh) end
    local key, skip, sq, parent = Watch.key(container)
    if not key then return nil, skip end
    local record, change, old, rebased = Memory.observe(describe(container, key, sq, parent), fresh)
    if change then
        local Options = require "KnoxAtlas/Options"
        require("KnoxAtlas/Journal").add(record, change, getGameTime():getWorldAgeHours(), Options.get("journal"))
    end
    -- A revisit of loot that was taken from: evidence for the revisit model, whatever it found.
    -- Looted is known in single player; a multiplayer client is never told, and its
    -- revisits are kept in groups of their own.
    -- Not when the baseline is from another world generation, or from before the loot rules last changed:
    -- the whole interval would be put down to rules that were only in force for part of it.
    if fresh and old and not rebased and (old.rs or 0) == (record.rs or 0) and (old.looted == true or (isClient() and old.looted == nil)) and not record.mine and not record.playerMade and not old.gone then
        local Restock = require "KnoxAtlas/Restock"
        local Names = require "KnoxAtlas/Names"
        local cat = record.room and Names.category(record.room)
        local found = change ~= nil and not Util.isEmpty(change.added)
        local key = Revisit.groupKey(Revisit.generation(Restock.rules()), isClient(), cat and cat.id, record.at - old.at)
        local outcome = Revisit.observe(key, record.building, record.at, found)
        -- Only where the rules cannot be read is the interval guessed at.
        local rules = Restock.rules()
        if outcome == "counted" and (not rules or rules.interval == nil) then Revisit.weigh(record.at - old.at, found) end
        Log.debug("revisit", { key = key, found = found, outcome = outcome, hours = Util.round(record.at - old.at), container = record.key })
    end
    local sameAsBefore = old and old.count == record.count and not change and Util.isEmpty((Memory.diff(old.items, record.items)))
    if fresh or not sameAsBefore then
        Log.write(change and "I" or "D", "seen", { why = why, key = key, fresh = fresh, container = Snap.container(container), room = record.room, building = record.building,
            hoursSince = old and (record.at - old.at), change = change and { added = change.added, removed = change.removed, became = change.became } or nil, rebased = rebased or nil })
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
    for c = 0, object:getContainerCount() - 1 do
        local key, _, sq = Watch.key(object:getContainerByIndex(c))
        local record = key and sq and Memory.find(key, sq:getX(), sq:getY())
        if record and not record.gone then
            Memory.setGone(record)
            Log.info("move", { what = "removed from its square", key = key })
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
    Log.info("move", { what = "picked up", carried = kept, containers = held })
end

-- A piece of furniture was put down by the player, as `object` on `square`, from the Moveable `item`.
function Watch.lowered(item, object)
    if not Options.get("remember") or not instanceof(object, "IsoObject") then return end
    local seens = {}
    for c = 0, object:getContainerCount() - 1 do
        local container = object:getContainerByIndex(c)
        local key, _, sq, parent = Watch.key(container)
        if not key then
            Log.info("move", { what = "put down", why = "a container cannot be told by position", containers = object:getContainerCount() })
            return
        end
        seens[#seens + 1] = describe(container, key, sq, parent)
    end
    if #seens == 0 then return end
    local known = item ~= nil and Memory.carried[item] ~= nil
    local records, keys = Memory.lower(item, seens), {}
    for i, record in ipairs(records) do keys[i] = { key = record.key, first = record.first, followed = known and record.first < record.at or nil } end
    Log.info("move", { what = "put down", lifted = known, containers = keys })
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
    if Watch.moveHooked or not ISMoveableSpriteProps then return end
    local pick, place = ISMoveableSpriteProps.pickUpMoveableInternal, ISMoveableSpriteProps.placeMoveableInternal
    if not pick or not place then return end
    Watch.moveHooked = true
    local function mine(character) return character ~= nil and instanceof(character, "IsoPlayer") and character:isLocalPlayer() end
    ISMoveableSpriteProps.pickUpMoveableInternal = function(self, character, square, object, sprInstance, spriteName, createItem, rotating)
        local parts = nil
        -- A child sprite (a mirror, a poster) leaves its object where it is.
        Log.guard("move:before", function() if mine(character) and sprInstance == nil then parts = partsOf(object) end end)
        local item = pick(self, character, square, object, sprInstance, spriteName, createItem, rotating)
        if not rotating then Watch.rotating = {} end
        if parts and item then
            Log.guard("move:lift", Watch.lifted, item, parts)
            if rotating then Watch.rotating[#Watch.rotating + 1] = item end
        end
        return item
    end
    ISMoveableSpriteProps.placeMoveableInternal = function(self, character, square, item, spriteName)
        local object = place(self, character, square, item, spriteName)
        -- Pieces lifted to rotate are matched by the put downs that follow them, and no others:
        -- once one is put down, a later put down is not part of the rotation.
        local lifted = Watch.rotating
        local found = false
        for i, it in ipairs(lifted) do
            if it == item then table.remove(lifted, i) found = true break end
        end
        if not found then Watch.rotating = {} end
        if object and mine(character) then
            Log.guard("move:rotated", function()
                -- One piece lifted to rotate, and another like it put down in its place: they trade.
                if not found and #lifted == 1 then
                    Log.info("move", { what = "rotated onto another piece carried", swapped = true })
                    Memory.swapCarried(lifted[1], item)
                end
            end)
            Log.guard("move:lower", Watch.lowered, item, object)
        end
        return object
    end
end

-- "Remove all" on a container the game lets the player empty (ISInventoryPane:onConfirmDelete sends the server
-- command emptyTrash, which is not a transfer): after the player says yes, the container is looked at once it
-- is empty.
function Watch.installEmptying()
    if Watch.emptyingHooked or not ISInventoryPane or not ISInventoryPane.onConfirmDelete then return end
    Watch.emptyingHooked = true
    local original = ISInventoryPane.onConfirmDelete
    ISInventoryPane.onConfirmDelete = function(self, button)
        local container = nil
        Log.guard("empty:before", function()
            if button and button.internal == "YES" and self.inventory and Watch.key(self.inventory) then container = self.inventory end
        end)
        local result = original(self, button)
        if container then
            Log.guard("empty:after", function()
                Log.info("transfer", { what = "emptying", key = Watch.key(container), items = container:getItems():size() })
                Watch.expect(container, "emptied", function() return container:getItems():size() == 0 and "all" or "none" end, isClient() and 1000 or 300, 5000)
            end)
        end
        return result
    end
end

-- The container whose contents are on screen for this player, if any.
function Watch.shown(playerNum)
    local page = getPlayerLoot(playerNum)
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
    local Journal = require "KnoxAtlas/Journal"
    local e = Journal.gap({ why = "unsynced", since = old and old.at or at, at = at, key = key, x = sq:getX(), y = sq:getY(), z = sq:getZ(),
        name = old and (old.name or old.type) or container:getType() }, at, Options.get("journal"))
    Log.info("seen", { why = "contents never arrived", key = key, container = Snap.container(container), since = old and old.at or nil, journal = e ~= nil })
end

-- Called a few times a second.
function Watch.tick(player)
    if not Options.get("remember") or player:isDead() or player:isAsleep() then Watch.visit = nil return end
    local container = Watch.shown(player:getPlayerNum())
    local visit = Watch.visit
    local now = getTimestampMs()
    if not container then
        if visit and visit.counted then Log.debug("visit", { what = "ended", key = visit.key, ms = now - visit.began, items = visit.items }) end
        Watch.visit = nil
        return
    end
    if not visit or visit.container ~= container then
        if visit and visit.counted then Log.debug("visit", { what = "ended", key = visit.key, ms = now - visit.began, items = visit.items }) end
        local key, skip = Watch.key(container)
        visit = { container = container, key = key, skip = skip, began = now, counted = false }
        Watch.visit = visit
        Log.debug("visit", { what = key and "started" or "not tracked", key = key, why = skip, type = container:getType(), explored = container:isExplored(), looted = container:isHasBeenLooted() })
    end
    if not visit.key then return end
    if now - visit.began < (isClient() and SETTLE_MP or SETTLE_SP) then return end
    if not container:isExplored() then
        -- On a server the contents are sent after the container is opened. Still not here after
        -- several seconds: this client could not see it, which the journal says rather than leave out.
        if isClient() and not visit.unsynced and now - visit.began > UNSYNC_MS then
            visit.unsynced = true
            Log.guard("unsynced", Watch.unsynced, container, visit.key)
        end
        return
    end
    local size = container:getItems():size()
    if visit.counted and size == visit.items and now - visit.checked < 2000 then return end
    local first = not visit.counted
    local record, change = see(container, first and "opened" or "still open", first)
    visit.counted, visit.items, visit.checked = true, size, now
    if first and record and record.building then
        Memory.markBuilding(record.building, "last", record.at)
        local state = Memory.building(record.building)
        if not (state and state.known) then Watch.survey(container:getSourceGrid()) end
    end
    if change and Watch.onChange then Watch.onChange(record, change) end
end

-- Marks buildings as entered.
function Watch.position(player)
    local sq = player:getCurrentSquare()
    local building = sq and sq:getBuilding()
    local b = building and World.fromDef(building:getDef()) or nil
    if b == Watch.inside then return end
    if b then
        local state = Memory.building(b.id)
        local first = not (state and state.entered)
        Memory.markBuilding(b.id, "entered", (state and state.entered) or getGameTime():getWorldAgeHours())
        Watch.survey(sq)
        Log.info("building", { what = "entered", first = first, title = World.title(b), id = b.id, rooms = b.roomCount, known = state and state.known, seen = state and state.seen })
    elseif Watch.inside then
        Log.info("building", { what = "left", title = World.title(Watch.inside), id = Watch.inside.id })
    end
    Watch.inside = b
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
function Watch.installTransfers()
    if Watch.transferHooked or not ISInventoryTransferAction then return end
    Watch.transferHooked = true
    local number = 0
    local function mine(action)
        return action.srcContainer and action.destContainer and action.item and action.character and action.character:isLocalPlayer()
    end
    local function wrap(name, before, after)
        local original = ISInventoryTransferAction[name]
        ISInventoryTransferAction[name] = function(self, ...)
            local note
            Log.guard("transfer:" .. name, function() if mine(self) then note = before(self) end end)
            local result = original(self, ...)
            if note and after then Log.guard("transfer:" .. name .. ":after", after, self, note) end
            return result
        end
    end
    local function line(action, what, fields)
        fields.what, fields.id = what, action.atlasTransfer
        for k, v in pairs(ends(action)) do fields[k] = v end
        Log.debug("transfer", fields)
    end
    wrap("start", function(action)
        number = number + 1
        action.atlasTransfer = "t" .. tostring(number)
        line(action, "started", { items = moving(action), waiting = action.queueList and #action.queueList or 0, player = Snap.player(action.character) })
    end)
    wrap("stop", function(action) line(action, "stopped", { items = moving(action), player = Snap.player(action.character) }) end)
    -- The game folds equal transfers waiting behind this one into it and wipes them.
    local merge = ISInventoryTransferAction.checkQueueList
    ISInventoryTransferAction.checkQueueList = function(self, ...)
        local waiting = {}
        Log.guard("transfer:merge", function()
            if not mine(self) then return end
            for _, action in ipairs(ISTimedActionQueue.getTimedActionQueue(self.character).queue) do
                if action ~= self and action.atlasLog then waiting[#waiting + 1] = { action = action, id = action.atlasLog } end
            end
        end)
        merge(self, ...)
        Log.guard("transfer:merged", function()
            local ids = {}
            for _, w in ipairs(waiting) do if w.action.atlasLog ~= w.id then ids[#ids + 1] = w.id end end
            if #ids > 0 then Log.debug("action", { id = self.atlasLog, what = "merged", merged = ids }) end
            -- In singleplayer this runs inside perform, before the first group moves.
            if not isClient() and mine(self) then self.atlasMoving = { items = moving(self), group = self.queueList and self.queueList[1] and self.queueList[1].items } end
        end)
    end
    wrap("perform", function(action)
        action.atlasMoving = nil
        return { src = action.srcContainer, dest = action.destContainer, items = moving(action), group = action.queueList and action.queueList[1] and action.queueList[1].items or { action.item } }
    end, function(action, note)
        local moved = action.atlasMoving or note
        local arrived = 0
        for _, item in ipairs(moved.group or note.group) do if note.dest:contains(item) then arrived = arrived + 1 end end
        line(action, "done", { items = moved.items, arrived = arrived, waiting = action.queueList and #action.queueList or 0, player = Snap.player(action.character) })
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
            local ok, state = Log.guard("recheck:ready", r.ready)
            if not ok then
                Log.info("seen", { why = r.why .. " could not be confirmed" })
            elseif state == "all" or (state == "some" and now >= r.deadline) then
                -- A container nobody has looked into yet may not have its contents here.
                if Options.get("remember") and container:isExplored() then see(container, r.why, false) end
                if state ~= "all" then Log.info("seen", { why = r.why .. ": only some of it arrived", key = Watch.key(container) }) end
            elseif now < r.deadline then
                left[container] = r
            else
                Log.info("seen", { why = r.why .. " was not confirmed; nothing taken", key = Watch.key(container) })
            end
        end
    end
    Watch.recheck = not Util.isEmpty(left) and left or nil
end

return Watch
