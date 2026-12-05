-- The rows "Around here" offers, in words: smallest first, each only when it covers more than the one before. What a room, a
-- floor and a building are is the core's (Core/World/Places.around); this is how Logistics' menus and plan page name them.
local Around = {}

-- "Basement 2", "Ground floor", "Floor 3".
function Around.floorName(z)
    if z < 0 then return z == -1 and "Basement" or "Basement " .. -z end
    return z == 0 and "Ground floor" or "Floor " .. (z + 1)
end

-- "5 floors and 2 basements, 212 rooms"
function Around.size(value)
    local up, down = 0, 0
    for _, z in ipairs(value.floors) do if z < 0 then down = down + 1 else up = up + 1 end end
    local parts = {}
    if up > 0 then parts[#parts + 1] = up == 1 and "1 floor" or up .. " floors" end
    if down > 0 then parts[#parts + 1] = down == 1 and "a basement" or down .. " basements" end
    return table.concat(parts, " and ") .. ", " .. (value.count == 1 and "1 room" or value.count .. " rooms")
end

-- {scope, title, tip, place} for each row. Out in the yard or up on the roof there is no room or floor of one's own.
function Around.rows(here)
    local rows, last = {}, 0
    local function add(scope, title, value)
        if not value or value.count <= last then return end
        last = value.count
        -- A room of several of the game's rooms is one space; its size in floors says nothing.
        local tip = scope ~= "room" and Around.size(value) or value.count > 1 and value.count .. " rooms open to each other" or nil
        rows[#rows + 1] = {scope = scope, title = value.name and title .. " (" .. value.name .. ")" or title, tip = tip, place = value}
    end
    if here.where == "inside" then
        add("room", "This room", here.room)
        if #here.building.floors > 1 then
            add("floor", "This floor", here.floor)
            -- Which floor it is says more than the kind of room on it.
            if rows[#rows] and rows[#rows].scope == "floor" then
                rows[#rows].title = "This floor (" .. Around.floorName(here.z) .. ")"
            end
        end
    end
    add("building", here.where == "outside" and "The building here" or here.where == "above" and "The building below" or "This building", here.building)
    return rows
end

return Around
