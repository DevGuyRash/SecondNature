-- Labels where the player is already looking: container titles and icons, "Goes to Kitchen crate" under an item's
-- tooltip (a section of the item card), and a marker that leads there ("Show me", the core's Marker).
local App = require "SecondNature/Logistics/App"
local Describe = require "SecondNature/Logistics/Describe"
local Facts = require "SecondNature/Logistics/Facts"
local Labels = require "SecondNature/Logistics/Labels"
local Options = require "SecondNature/Logistics/Options"
local Spotted = require "SecondNature/Logistics/Spotted"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Theme = require "SecondNature/Core/UI/Theme"
local Tooltip = require "SecondNature/Core/UI/Tooltip"
local Marker = require "SecondNature/Core/UI/Marker"
local Body = require "SecondNature/Core/Body/Body"

local View = {}
local MARK = 8
local orders = { first = "Filled before others", last = "Filled when others are full" }

-- Containers ---------------------------------------------------------------

local function describe(app, container)
    if container:getType() == "floor" or container == app.player:getInventory() then return nil end
    local labels, details = app:labels(container), app:storageDetails(container)
    if #labels == 0 and not details.name and not details.order then return nil end
    return labels, details
end

-- "Crate: Nails, Tools +2"
function View.title(name, labels)
    return #labels > 0 and name .. ": " .. Describe.labels(labels, App.category, 2) or name
end

local function drawMark(button)
    if not button.logisticsLabelled then return end
    local c = Theme.colors.accent
    button:drawRect(3, button.height - MARK - 3, MARK, MARK, 1, 0, 0, 0)
    button:drawRect(4, button.height - MARK - 2, MARK - 2, MARK - 2, 1, c.r, c.g, c.b)
end

-- The icon draws its own mark after what it drew before. One wrapper, put on an icon once however often it is decorated.
local function markWrapper(nextFn, button, ...)
    local result = { n = 0 }
    local function keep(...) result = { n = select("#", ...), ... } end
    keep(nextFn(button, ...))
    drawMark(button)
    return unpack(result, 1, result.n)
end

-- The window names its icons anew at every refresh, so this starts from its own text.
local function decorate(page, button, app, titles)
    local container = button.inventory
    if Spotted.owns(container) then return end
    local labels, details = nil, nil
    if container then labels, details = describe(app, container) end
    button.logisticsLabelled = titles and labels ~= nil and #labels > 0
    if not labels or not titles then return end
    local given = app.world:givenName(container)
    local name = given or button.name or Describe.container(container)
    -- The game compares a bag's icon with the bag's own name.
    if not container:getContainingItem() then button.name = Theme.fit(View.title(name, labels), math.max(80, page.width * 0.5)) end
    local tip = { given or button.tooltip or name }
    if #labels > 0 then tip[#tip + 1] = "Belongs here: " .. Describe.labels(labels, App.category, 8) end
    if details.order then tip[#tip + 1] = orders[details.order] end
    button.tooltip = table.concat(tip, "\n")
    Hooks.wrap("logistics", button, "render", markWrapper, { instance = true, id = "storage.mark" })
end

-- A bag keeps its own name on its icon, so only the window that shows it can say more.
local function titleBag(page, app)
    local container = page.inventoryPane and page.inventoryPane.inventory
    if not page.title or not container or not container:getContainingItem() or not Options.get("storageTitles") then return end
    local labels = app:labels(container)
    if #labels > 0 then page.title = Theme.fit(View.title(page.title, labels), math.max(80, page.width * 0.5)) end
end

-- Once every icon is there and before the window, or another mod, reads their names.
function View.refreshContainers(page, phase)
    if phase == "end" then
        local app = App.peek(page.player)
        if app then titleBag(page, app) end
        return
    end
    if phase ~= "buttonsAdded" then return end
    local app = App.get(page.player)
    if not app then return end
    local titles = Options.get("storageTitles")
    app.world:pass(function()
        for _, button in ipairs(page.backpacks or {}) do decorate(page, button, app, titles) end
    end)
end

-- Labels change what the windows say, so they are drawn again.
function View.refresh(playerIndex)
    for _, page in ipairs({ getPlayerInventory(playerIndex) or false, getPlayerLoot(playerIndex) or false }) do
        if page and page.refreshBackpacks then page:refreshBackpacks() end
    end
end

-- Items --------------------------------------------------------------------

function View.where(storage)
    if storage.carried then return storage.name .. " (carried)" end
    if storage.tiles == math.huge or storage.container and storage.tiles <= 2 then return storage.name end
    return storage.name .. " (" .. Facts.awayText(storage.tiles) .. ")"
end

local function lines(app, item)
    local result = {}
    local function add(text, tone) result[#result + 1] = { text = text, tone = tone } end
    local inside = item.getInventory and item:getInventory()
    if inside then
        local labels = app:labels(inside)
        if #labels > 0 then add("Belongs inside: " .. Describe.labels(labels, App.category, 4), "accent") end
    end
    local home, placed, full = app.world:home(item)
    if home then add("Goes to " .. View.where(home), "accent")
    elseif full then add("Goes to " .. full.name .. ", which is full", "warn")
    elseif placed then add("In its place", "good") end
    if app:isKept(item) or app:isTypeKept(tostring(item:getFullType())) then add("Keep", "info") end
    if not app.world:owns(item:getContainer()) and app.world.graph
        and app.world.graph:matchesFilter(app:getChecklist(), app.world:describe(item)) then add("On your loot list", "info") end
    return result
end

-- What the item's tooltip says about storage for this player: { { text, tone }, ... }.
function View.lines(item, playerIndex)
    if not item or playerIndex == nil or not instanceof(item, "InventoryItem") or Options.get("storageTips") == false then return {} end
    local app = App.peek(playerIndex)
    if not app then return {} end
    return Log.guard("logistics.storage.lines", lines, app, item) or {}
end

-- The section of the item card (the card asks at most twice a second for one item).
function View.section(item, character)
    -- Whose labels these are is the card's character: with none, nothing is said (never another player's).
    local index = character and character.getPlayerNum and character:getPlayerNum() or nil
    local rows = {}
    for _, line in ipairs(View.lines(item, index)) do rows[#rows + 1] = { note = line.text, tone = line.tone } end
    if #rows == 0 then return nil end
    return rows
end

-- Show me ------------------------------------------------------------------

-- storage comes from world:storages(). Returns what to tell the player.
function View.show(playerIndex, storage)
    local player = getSpecificPlayer(playerIndex)
    if player then Marker.clear(player, "show") end
    if storage.carried then return true, "You are carrying " .. storage.name end
    local point = storage.point
    if not player or not point then return nil, "Where " .. storage.name .. " is now is not known" end
    local parent = storage.container and storage.container:getParent()
    Marker.show(player, { point = point, object = parent, arrive = 1 })
    local floors = point.z - player:getCurrentSquare():getZ()
    return true, View.where(storage) .. (floors > 0 and ", upstairs" or floors < 0 and ", downstairs" or "")
end

-- Takes every "show me" marker away (a new world, the windows closing).
function View.closeAll()
    for body in Body.locals() do Marker.clear(body.character, "show") end
    Tooltip.forget()
end

-- Container icons and the tooltip section. The tooltip itself (and putting it outermost) is the core's: Feature installs it.
function View.install()
    Hooks.on("logistics", "OnRefreshInventoryWindowContainers", View.refreshContainers, "storage.containers")
    Tooltip.section("logistics", "storage", View.section, { order = 200, mode = "below" })
    Marker.install()
end

return View
