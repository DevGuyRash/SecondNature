local LootSearch = require "SecondNature/Logistics/LootSearch"
local Find = require "SecondNature/Core/Items/Find"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Sort = require "SecondNature/Core/Lang/Sort"
local Places = require "SecondNature/Core/World/Places"

-- The part of a building or marked area that still has to be searched, in small pieces, nearest first.
local Survey = {}
Survey.__index = Survey

local function integer(value) return Num.integer(value, Num.INT_MIN, Num.INT_MAX) end

local function new(fields)
    fields.sections, fields.left, fields.roomsDone, fields.complete = {}, {}, 0, false
    fields.sectionsSearched, fields.sectionsUnsearched, fields.failures, fields.failureOrder = 0, 0, {}, {}
    return setmetatable(fields, Survey)
end

function Survey:failure(room, reason)
    local record = self.failures[room.roomId]
    if not record then
        record = {roomId = room.roomId, roomName = room.roomName, z = room.z, sections = 0, reason = reason}
        self.failures[room.roomId] = record
        self.failureOrder[#self.failureOrder + 1] = record
    end
    record.sections = record.sections + 1
    self.sectionsUnsearched = self.sectionsUnsearched + 1
end

function Survey:rectangle(room, x1, y1, x2, y2)
    Places.slice(x1, y1, x2, y2, function(x, y, ex, ey)
        self.sections[#self.sections + 1] = {building = room.building, room = room.room, roomId = room.roomId, roomName = room.roomName,
            z = room.z, x1 = x, y1 = y, x2 = ex, y2 = ey}
        self.left[room.roomId] = (self.left[room.roomId] or 0) + 1
    end)
end

function Survey:addRoom(native, index)
    local id, name, z, rects = Safe.call(native, "getIDString"), Safe.call(native, "getName"), Safe.call(native, "getZ"), Safe.call(native, "getRects")
    local known, count = type(id) == "string" and id ~= "", Safe.call(rects, "size")
    local building = Safe.call(native, "getBuilding")
    local room = {building = building, room = native, roomId = known and id or "room:" .. index,
        roomName = type(name) == "string" and name or "Room " .. (index + 1), z = integer(z) and z or nil}
    if not known or not integer(z) or not integer(count) or count < 0 or not building or not self.buildings[building] then
        self:failure(room, "Room metadata is missing or no longer belongs to this building")
    elseif count == 0 then self:failure(room, "Room metadata has no searchable geometry")
    else
        for at = 0, count - 1 do
            local rect = Safe.call(rects, "get", at)
            local x1, y1, x2, y2 = Safe.call(rect, "getX"), Safe.call(rect, "getY"), Safe.call(rect, "getX2"), Safe.call(rect, "getY2")
            if integer(x1) and integer(y1) and integer(x2) and integer(y2) and x2 > x1 and y2 > y1 then self:rectangle(room, x1, y1, x2, y2)
            else self:failure(room, "Room metadata has invalid rectangle coordinates") end
        end
    end
    if not self.left[room.roomId] then self.roomsDone = self.roomsDone + 1 end
end

-- place: a room, floor or building from Places, made of rooms of one or more building records.
function Survey.ofPlace(place)
    if type(place) ~= "table" or type(place.rooms) ~= "table" or #place.rooms == 0 then
        return nil, "This place has no usable room metadata"
    end
    local self = new({buildings = place.buildings, place = place, roomsTotal = #place.rooms})
    for index, native in ipairs(place.rooms) do self:addRoom(native, index - 1) end
    self.complete = #self.sections == 0
    return self
end

function Survey.ofArea(area, limit)
    if type(area) ~= "table" then return nil, "Choose an area first" end
    for _, name in ipairs({"x1", "x2", "y1", "y2", "z"}) do
        if not integer(area[name]) then return nil, "Area coordinates must be whole numbers within the native integer range" end
    end
    local x1, x2 = math.min(area.x1, area.x2), math.max(area.x1, area.x2)
    local y1, y2 = math.min(area.y1, area.y2), math.max(area.y1, area.y2)
    if (x2 - x1 + 1) * (y2 - y1 + 1) > limit then return nil, "Area is too large; choose at most " .. limit .. " tiles" end
    local self = new({roomsTotal = 1})
    self:rectangle({roomId = "area", roomName = "the marked area", z = area.z}, x1, y1, x2 + 1, y2 + 1)
    return self
end

-- Freeze the centre at preview. Group the core disc's contiguous columns into the same
-- bounded sections used by marked areas so a walk never moves the search radius.
function Survey.ofRadius(point, radius, outside)
    if not point or not Num.integer(radius, LootSearch.radius.min, LootSearch.radius.max) then return nil, "Choose a valid search radius" end
    local self = new({roomsTotal = 1})
    local room = {roomId = "radius", roomName = outside and "outdoors" or "nearby", z = point.z}
    local column, top, bottom
    local function finish()
        if column then self:rectangle(room, column, top, column + 1, bottom + 1) end
    end
    for x, y in Find.disc(point.x, point.y, point.z, radius) do
        if x ~= column then finish(); column, top = x, y end
        bottom = y
    end
    finish()
    if outside then
        for _, section in ipairs(self.sections) do section.outside = true end
    end
    return self
end

local function apart(section, point) return Places.apart(section, point.x, point.y, point.z) end

function Survey:nearest(point)
    local result = {}
    for index, section in ipairs(self.sections) do result[index] = section end
    return Sort.sortBy(result, function(section) return point and apart(section, point) or 0 end)
end

function Survey:next(point)
    local best, bestApart
    for _, section in ipairs(self.sections) do
        local value = point and apart(section, point) or 0
        if not best or value < bestApart then best, bestApart = section, value end
    end
    return best
end

function Survey:report(section, ok, reason)
    for index, value in ipairs(self.sections) do
        if value == section then
            table.remove(self.sections, index)
            self.left[section.roomId] = self.left[section.roomId] - 1
            if self.left[section.roomId] == 0 then self.roomsDone = self.roomsDone + 1 end
            self.complete = #self.sections == 0
            if ok then self.sectionsSearched = self.sectionsSearched + 1
            else
                self:failure(section, tostring(reason or "Section could not be searched") .. " at "
                    .. section.x1 .. ", " .. section.y1 .. " on floor " .. section.z)
            end
            return
        end
    end
end

function Survey:status()
    local failures = {}
    for _, record in ipairs(self.failureOrder) do
        failures[#failures + 1] = {roomId = record.roomId, roomName = record.roomName,
            z = record.z, sections = record.sections, reason = record.reason}
    end
    return {roomsTotal = self.roomsTotal, roomsDone = self.roomsDone, sectionsSearched = self.sectionsSearched,
        sectionsUnsearched = self.sectionsUnsearched, unsearchedRooms = failures, complete = self.complete}
end

return Survey
