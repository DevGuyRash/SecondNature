-- Readable names for the room ids the map is built from, and the place
-- categories offered in menus. Unknown ids (mod maps) are still readable and
-- searchable through the generic splitter; nothing depends on this list.
local Sort = require "SecondNature/Core/Lang/Sort"

local Names = {}

local WORDS = { "bedroom", "bathroom", "stockroom", "storeroom", "elementary", "university", "secondary", "restaurant", "electronics", "gardening", "clothing", "factory", "furniture", "optometrist",
    "hospital", "library", "pharmacy", "grocery", "kitchen", "storage", "classroom", "shipping", "workshop", "medical", "surplus", "clothes", "leather",
    "general", "bakery", "dining", "police", "prison", "school", "barber", "garage", "burger", "chicken", "detective", "captain", "fashion",
    "office", "locker", "theatre", "liquor", "corner", "jewelry", "camping", "fishing", "hunting", "sewing", "laundry", "dressing", "logging", "toy",
    "store", "room", "house", "shop", "motel", "gun", "gas", "tool", "book", "music", "gift", "candy", "comic", "pawn", "army", "bank", "bar", "hall",
    "cafe", "farm", "fire", "golf", "gym", "lab", "party", "pizza", "post", "radio", "shoe", "soda", "spiffo", "sport", "sushi", "taco", "whiskey", "ice", "cream",
    "food", "court", "deposit", "boxes", "evidence", "server", "control", "waiting", "meeting", "change", "break", "bed", "bath", "living", "kids" }
Sort.sort(WORDS, function(a, b) if #a ~= #b then return #a > #b end return a < b end, nil)

local FIXED = {
    all = "Anywhere", gasstore = "Gas station", gas2go = "Gas 2 Go", fossoil = "Fossoil", zippeestore = "Zippee Market", gigamart = "Gigamart",
    gunstore = "Gun store", armysurplus = "Army surplus", pharmacy = "Pharmacy", medical = "Medical office", medclinic = "Medical clinic",
    policegunstorage = "Police armory", policestorage = "Police storage", prisonarmory = "Prison armory", toolstore = "Hardware store",
    electronicsstore = "Electronics store", electronicstore = "Electronics store", clothesstore = "Clothing store", clothingstore = "Clothing store",
    conveniencestore = "Convenience store", generalstore = "General store", bookstore = "Book store", grocery = "Grocery store", cornerstore = "Corner store",
    storageunit = "Storage unit", mechanic = "Mechanic", carsupply = "Car supply", movierental = "Movie rental", post = "Post office", pawnshop = "Pawn shop",
    spiffo_dining = "Spiffo's", spiffoskitchen = "Spiffo's kitchen", jayschicken_dining = "Jay's Chicken", jayschicken_kitchen = "Jay's Chicken kitchen",
    pizzawhirled = "Pizza Whirled", armytent = "Army tent", farmstorage = "Farm storage", garagestorage = "Garage", agriworkerdorm = "Farm worker dorm",
    gardenstore = "Garden store", sportstore = "Sports store", fishingstorage = "Fishing storage", loggingtruck = "Logging truck", traincar = "Train car",
    ww_bedroom = "Old West bedroom", kidsbedroom = "Kid's bedroom", livingroom = "Living room", diningroom = "Dining room", breakroom = "Break room",
    derelict = "Derelict", classroom = "Classroom", church = "Church", bar = "Bar", library = "Library", laboratory = "Laboratory", barn = "Barn",
}

local cache = {}

local function splitWords(id)
    local out, rest = {}, string.lower(id)
    while #rest > 0 do
        local found = nil
        for i = 1, #WORDS do
            if string.sub(rest, 1, #WORDS[i]) == WORDS[i] then found = WORDS[i] break end
        end
        if not found then return nil end
        out[#out + 1] = found
        rest = string.sub(rest, #found + 1)
    end
    return out
end

function Names.room(id)
    if not id or id == "" then return "Unknown room" end
    if cache[id] then return cache[id] end
    local name = FIXED[id]
    if not name then
        local parts = {}
        for piece in string.gmatch(string.gsub(id, "_", " "), "%S+") do
            local words = splitWords(piece)
            parts[#parts + 1] = words and table.concat(words, " ") or string.lower(piece)
        end
        name = table.concat(parts, " ")
        name = string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)
    end
    cache[id] = name
    return name
end

-- Categories for "Nearest". A room id belongs to the first category with a
-- matching pattern. `icon` is one of the game's own map symbols.
Names.categories = {
    { id = "fuel", icon = "map_fuel", rooms = { "gasstore", "gas2go", "fossoil", "gasstorage" } },
    { id = "groceries", icon = "map_apple", rooms = { "grocery", "grocerystorage", "gigamart", "zippeestore", "zippeestorage", "cornerstore", "conveniencestore", "generalstore", "producestorage" } },
    { id = "medical", icon = "map_medcross", rooms = { "pharmacy", "pharmacystorage", "medical", "medicalstorage", "medclinic", "clinic", "medicaloffice", "hospitalroom", "hospitalstorage", "dentist" } },
    { id = "guns", icon = "map_gun", rooms = { "gunstore", "gunstorestorage", "armysurplus", "armysurplusguns", "gunstorage", "policegunstorage", "armystorage", "prisonarmory", "hunting" } },
    { id = "police", icon = "map_police", rooms = { "policegunstorage", "policeoffice", "policelocker", "policestorage", "policehall", "policearchive" } },
    { id = "tools", icon = "map_hammer", rooms = { "toolstore", "toolstorage", "toolstorestorage", "workshop", "metalshop", "weldingworkshop", "warehouse" } },
    { id = "cars", icon = "map_wrench", rooms = { "mechanic", "carsupply", "cardealershipoffice", "carsupplysport", "racetrackmechanic" } },
    { id = "books", icon = "map_book", rooms = { "bookstore", "bookstorage", "library", "universitylibrary", "comicstore", "bookstorestorage" } },
    { id = "clothes", icon = "map_shirt", rooms = { "clothesstore", "clothingstore", "clothesstorage", "clothingstorage", "shoestore", "leatherclothesstore", "sportstore" } },
    { id = "electronics", icon = "map_lightning", rooms = { "electronicsstore", "electronicsstorage", "electronicstore" } },
    { id = "outdoors", icon = "map_tent", rooms = { "camping", "campingstorage", "fishing", "fishingstorage", "hunting", "sportstorage", "hunterstorage" } },
    { id = "farming", icon = "map_leaf", rooms = { "gardenstore", "gardeningstorage", "farmstorage", "greenhouse", "barn" } },
    { id = "food", icon = "map_knifefork", rooms = { "restaurant", "restaurantkitchen", "restaurantdining", "diner", "dinerkitchen", "cafe", "cafekitchen", "spiffo_dining", "spiffoskitchen", "pizzakitchen", "burgerkitchen", "bakery", "bar" } },
    { id = "storage", icon = "map_lock", rooms = { "storageunit", "warehouse", "factorystorage" } },
    { id = "church", icon = "map_cross", rooms = { "church" } },
    { id = "school", icon = "map_columns", rooms = { "classroom", "elementaryclassroom", "secondaryclassroom", "universityclassroom" } },
}

local roomCategory = {}
for i = 1, #Names.categories do
    for _, room in ipairs(Names.categories[i].rooms) do
        if not roomCategory[room] then roomCategory[room] = Names.categories[i] end
    end
end
function Names.category(room) return roomCategory[room] end

-- Rooms that say nothing about what a building is for.
Names.generic = { bathroom = true, kitchen = true, livingroom = true, bedroom = true, closet = true, hall = true, hallway = true, laundry = true, empty = true,
    diningroom = true, garage = true, garagestorage = true, storage = true, janitor = true, breakroom = true, lobby = true, elevator = true, stairwell = true,
    kidsbedroom = true, office = true, officestorage = true, corridor = true, foyer = true, balcony = true, attic = true, security = true, changeroom = true,
    Bathroom = true, Empty = true, Office = true, Breakroom = true, bedroom4 = true, guestbedroom = true, porch = true, patio = true, basement = true,
    meetingroom = true, lockerroom = true, showers = true, roofaccess = true, derelict = true, garbage = true, dining = true, shed = true, vacated = true }

-- Container type names come from the game's own translations.
function Names.container(type)
    if not type then return "?" end
    if getTextOrNull then
        local text = getTextOrNull("IGUI_ContainerTitle_" .. type)
        if text then return text end
    end
    return type
end

return Names
