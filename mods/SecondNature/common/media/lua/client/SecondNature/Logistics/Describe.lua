-- Plain-language names shared by menus, windows, the job bar and the log.
local Labels = require "SecondNature/Logistics/Labels"
local Log = require "SecondNature/Core/Runtime/Log"
local Safe = require "SecondNature/Core/Lang/Safe"

local Describe = {}

local call = Safe.call

local function translated(key)
    local text = getTextOrNull and getTextOrNull(key)
    if text and text ~= "" and text ~= key then return text end
end

function Describe.category(id, definition)
    if definition then return definition.name end
    if id == Labels.REST then return "Anything else" end
    local fullType = Labels.typeOf(id)
    if fullType then return Describe.type(fullType) end
    local _, single = Labels.itemOf(id)
    if single then return Describe.type(single) .. " (one of them)" end
    local raw = id:match("^native:(.+)$")
    return raw and (translated("IGUI_ItemCat_" .. raw) or raw) or "Removed category"
end

function Describe.type(fullType)
    return getItemNameFromFullType and getItemNameFromFullType(fullType) or fullType
end

-- "Nails, Tools +2": the first few names of a list of labels.
function Describe.labels(ids, category, limit)
    local names = {}
    limit = limit or 2
    for index = 1, math.min(limit, #ids) do names[index] = Describe.category(ids[index], category and category(ids[index])) end
    return table.concat(names, ", ") .. (#ids > limit and " +" .. (#ids - limit) or "")
end

-- The name the player gave a container. The app answers this once there is one.
function Describe.given() end

function Describe.container(container)
    if not container then return "a container" end
    local given = Describe.given(container)
    if given then return given end
    local item = call(container, "getContainingItem")
    if item then return tostring(call(item, "getName") or "bag") end
    local part = call(container, "getVehiclePart")
    if part then
        local id = tostring(call(part, "getId") or "vehicle storage")
        return translated("IGUI_VehiclePart" .. id) or id
    end
    local parent = call(container, "getParent")
    if parent and instanceof(parent, "IsoPlayer") then return "main inventory" end
    if parent and instanceof(parent, "IsoDeadBody") then return "corpse" end
    local custom = parent and call(container, "getCustomName") -- the game throws without an owner
    if type(custom) == "string" and custom ~= "" then return custom end
    local raw = tostring(call(container, "getType") or "container")
    if raw == "floor" then return "the ground" end
    return translated("IGUI_ContainerTitle_" .. raw) or (raw:sub(1, 1):upper() .. raw:sub(2))
end

function Describe.vehicle(vehicle)
    if not vehicle then return "my vehicle" end
    if ISVehicleMenu and ISVehicleMenu.getVehicleDisplayName then
        local name = Safe.try(ISVehicleMenu.getVehicleDisplayName, vehicle)
        if name then return tostring(name) end
    end
    return tostring(call(call(vehicle, "getScript"), "getName") or "vehicle")
end

-- A container picked as one specific place: a vehicle's storage says whose it is ("Trunk of Pickup Truck"), so two cars'
-- trunks are told apart. Any other container is named as Describe.container names it.
function Describe.storage(container)
    local name = Describe.container(container)
    local vehicle = call(call(container, "getVehiclePart"), "getVehicle")
    return vehicle and (name .. " of " .. Describe.vehicle(vehicle)) or name
end

function Describe.texture(fullType)
    local script = getScriptManager and call(getScriptManager(), "getItem", fullType)
    return script and call(script, "getNormalTexture") or nil
end

-- A search the player typed, on one line and no longer than `limit` characters (cut on a character, never inside one).
function Describe.query(text, limit)
    text = (tostring(text or ""):gsub("%s+", " "))
    limit = limit or 32
    if #text <= limit then return text end
    local cut = math.max(1, limit - 3)
    while cut > 1 do
        local byte = text:byte(cut + 1)
        if not byte or byte < 128 or byte >= 192 then break end
        cut = cut - 1
    end
    return text:sub(1, cut) .. "..."
end

function Describe.what(filter, category)
    filter = filter or {}
    if filter.all then return "everything" end
    local names = {}
    if type(filter.query) == "string" and filter.query ~= "" then
        names[#names + 1] = 'items matching "' .. Describe.query(filter.query) .. '"'
    end
    for _, id in ipairs(filter.ids or {}) do names[#names + 1] = Describe.category(id, category and category(id)) end
    for _, fullType in ipairs(filter.types or {}) do names[#names + 1] = Describe.type(fullType) end
    if #names == 0 then return "nothing yet" end
    if #names <= 2 then return table.concat(names, " and ") end
    return names[1] .. ", " .. names[2] .. " +" .. tostring(#names - 2)
end

local scopes = { inventory = "what I carry", reach = "within reach", room = "this room", floor = "this floor", building = "this building",
    area = "the marked area", labeled = "labelled containers", lootPane = "the open containers" }

function Describe.from(request)
    if request.scope == "container" then return request.sourceContainer and Describe.container(request.sourceContainer) or "the clicked container" end
    -- Around the survivor on this floor: "within 10 tiles of me", or only its outdoor tiles.
    if request.scope == "radius" or request.scope == "outside" then
        local tiles = tonumber(request.radius)
        local around = tiles and ("within " .. tiles .. (tiles == 1 and " tile" or " tiles") .. " of me") or "near me"
        return request.scope == "outside" and ("outdoors " .. around) or around
    end
    return scopes[request.scope] or "a chosen place"
end

-- `category` (optional) turns a custom label's id into its name, as in Describe.what.
function Describe.to(request, category)
    local destination = request.destination or {}
    local kind = destination.kind
    if kind == "inventory" then return "my bags" end
    if kind == "floor" then return "the floor" end
    if kind == "container" then return destination.ref and Describe.storage(destination.ref) or "the clicked container" end
    if kind == "vehicle" then return Describe.vehicle(destination.ref) end
    if kind == "labels" then
        if #(destination.labels or {}) > 0 then return "storage for " .. Describe.labels(destination.labels, category) end
        return "where it belongs"
    end
    if kind == "matching" then return destination.mode == "displayed" and "the open container" or "matching containers" end
    if kind == "trash" then return "a trash can" end
    return "a destination"
end

-- A short job title: verb first, then what makes this job different.
function Describe.title(request, category)
    if request.title then return request.title end
    local kind = request.destination and request.destination.kind
    local what, from = Describe.what(request.filter, category), Describe.from(request)
    if kind == "condense" or request.shortcutIntent == "condense" then return "Condense bags" end
    if kind == "trash" then return "Throw away " .. what .. " from " .. from end
    if kind == "inventory" then return "Take " .. what .. " from " .. from end
    if kind == "labels" then return "Put away " .. what .. " from " .. from end
    return "Move " .. what .. " from " .. from .. " to " .. Describe.to(request, category)
end

-- A value in a log line: bare when it is one word, else in quotes.
local function quote(value)
    local text = tostring(value):gsub("[\r\n]+", " / ")
    if text == "" then return '""' end
    if text:find("^[%w_%.%-%+:#/,@%%%[%]%(%)<>]+$") then return text end
    return '"' .. text:gsub('"', "'") .. '"'
end

-- A request as one braced log value: what, from where, to where, and the options that matter.
function Describe.request(request)
    if type(request) ~= "table" then return "{none}" end
    local ok, text = pcall(function()
        local filter, destination = request.filter or {}, request.destination or {}
        local what = filter.all and "everything" or (table.concat(filter.ids or {}, "+") .. " types:" .. table.concat(filter.types or {}, "+"))
        if type(filter.query) == "string" and filter.query ~= "" then what = what .. " search:" .. filter.query end
        local out = { "what=" .. quote(#what > 400 and (what:sub(1, 400) .. "...") or what), "from=" .. tostring(request.scope) }
        if request.radius then out[#out + 1] = "radius=" .. tostring(request.radius) end
        if request.sourceContainer then out[#out + 1] = Log.describe.where(request.sourceContainer) end
        if request.sourceContainers then out[#out + 1] = "sources=" .. #request.sourceContainers end
        if request.area then
            out[#out + 1] = "area=" .. request.area.x1 .. "," .. request.area.y1 .. ".." .. request.area.x2 .. "," .. request.area.y2 .. "@" .. request.area.z
        end
        out[#out + 1] = "to=" .. tostring(destination.kind)
        if destination.mode then out[#out + 1] = "mode=" .. tostring(destination.mode) end
        if destination.kind == "container" then out[#out + 1] = Log.describe.where(destination.ref)
        elseif destination.kind == "floor" then out[#out + 1] = Log.describe.point(destination.ref)
        elseif destination.kind == "vehicle" then out[#out + 1] = destination.ref and Log.describe.vehicle(destination.ref) or "remembered" end
        if destination.labels and #destination.labels > 0 then out[#out + 1] = "labels=" .. table.concat(destination.labels, "+") end
        out[#out + 1] = "bags=" .. tostring(request.includeBags ~= false)
        if request.only then
            local count = 0
            for _ in pairs(request.only) do count = count + 1 end
            out[#out + 1] = "only=" .. count
        end
        if request.includeInventory then out[#out + 1] = "carried=true" end
        return "{" .. table.concat(out, " ") .. "}"
    end)
    return ok and text or "{unreadable}"
end

return Describe
