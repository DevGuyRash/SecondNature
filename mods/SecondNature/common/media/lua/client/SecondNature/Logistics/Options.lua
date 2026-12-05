-- Logistics' settings, written once: the groups the Logistics window's Settings page shows, and the schema for the core
-- page (Core/Data/Settings, page `SecondNature`, option ids `logistics.<name>`; Feature.lua hands the schema over).
-- Every switch is a tick box with its default here; the window and Options > Mods show the same options. Nothing here
-- touches the game until a value is read.
local Settings = require "SecondNature/Core/Data/Settings"

local Options = {}
local PREFIX = "logistics."

Options.about = "The same switches are in the Logistics window, under Settings. Closing the window does not stop the current job."

-- { title, { { name, label, default[, tooltip] }, ... } } per group, in the order the window shows them.
Options.groups = {
    { "Right-click menus", {
        { "contextMenus", "Show Logistics in right-click menus", true },
        { "inventoryShortcuts", "On items and containers", true },
        { "worldShortcuts", "In the world", true },
        { "vehicleShortcuts", "On vehicles", true },
        { "categoryShortcuts", "Rows for whole categories", true },
        { "savedShortcuts", "Presets", true } } },
    { "Inventory buttons", {
        { "matchingTransferButtons", "Smart Take and Match buttons", true, "Shown only while there is something for them to do." },
        { "smartTakeAllContainers", "Smart Take uses every open container", true, "Off takes only from the selected one." },
        { "putAwayButton", "Put Away button", true, "Shown while you carry something that belongs in storage nearby." },
        { "condenseButton", "Condense button", true } } },
    { "Storage", {
        { "storageTitles", "Show what belongs in a container on its title and icon", true },
        { "storageTips", "Show where an item goes in its tooltip", true },
        { "itemCard", "Show an item's stats beside its tooltip", true, "What it does for you, and what changes from what it would replace. Hold Shift for every stat." },
        { "itemCardOnly", "Show the item card instead of the game's tooltip", true, "The game's tooltip still shows wherever the card cannot show every line of it. Off shows the card beside it." },
        { "autoPutAway", "Put away what I bring home by myself", false, "Once you are home, standing still and safe. Only what you did not leave with, and it stops when you move or act." } } },
    { "While a job runs", {
        { "jobBar", "Show the job strip", true, "Off shows it only when a job needs you. The job key always brings it back." },
        { "confirmQuickMoves", "Ask before moving items", false },
        { "confirmQuickCleanup", "Ask before throwing things away", false },
        { "confirmBinReviews", "Ask at each trash can", false },
        { "rememberLastSetup", "Reopen the planner with my last job", true } } },
    { "Condense", {
        { "condenseRebalance", "Also rearrange what is already in bags", false, "Looks for swaps between bags that lower your encumbrance." },
        { "condenseUseUnequipped", "Use bags I am not wearing", false, "Also for loot that goes into your bags." },
        { "condenseNested", "Use bags inside bags", false, "Also for loot that goes into your bags." } } },
    { "Eating and drinking", {
        { "tillFullEnabled", "Til Full in the Eat and Drink menus", true },
        { "tillFullBothNeeds", "Til Full satisfies hunger and thirst together", false },
        { "autoDrinkEquipped", "Drink from worn and held bottles by myself", false, "Needs the game's own Auto-Drink option." },
        { "autoConsumeCarried", "Eat and drink carried supplies by myself", false },
        { "autoConsumeNested", "Also from bags inside bags", false },
        { "autoConsumeRiskyOpen", "Open cans with a blade if there is no opener", false, "Can damage the blade and cut your hand." } } },
    { "Pouring", {
        { "pourLootToLoot", "Pour between two vessels in the same open container", false },
        { "pourMostRoomFirst", "Pour into all: emptiest first", false, "Off fills the nearly full ones first." },
        { "pourEquippedFirst", "Pour into all: worn and held first", false, "Off starts with main inventory." },
        { "pourMainOnly", "Pour into all: main inventory only", false } } },
    { "Game controls", {
        { "escapeLeavesGameWindows", "Escape leaves crafting, building and station windows from their search box", true, "Escape outside the box closes them either way." },
        { "escapeClosesMenus", "Escape closes a right-click menu", true, "Off, Escape opens the pause menu over it, as in the base game." },
        { "rightClickWhileMoving", "Right-click while walking, running or sprinting", true, "Opens the menu even when the view moves under the cursor." } } },
    { "Troubleshooting", {
        { "detailedLog", "Keep a detailed log", true, "Records what you asked for, your state, the containers involved and every step, in Zomboid/Lua/SecondNature/log/logistics." } } },
}

local schema = {}
Options.schema = schema
local defaults = {}
Options.defaults = defaults

for _, group in ipairs(Options.groups) do
    for _, entry in ipairs(group[2]) do
        defaults[entry[1]] = entry[3]
        schema[#schema + 1] = { id = entry[1], kind = "tick", default = entry[3], label = entry[2], tooltip = entry[4] }
    end
end

-- Clicking a container's icon in an inventory pane makes it the one the pane works on (the Mod Options tick box).
defaults.activateClickedContainer = true
schema[#schema + 1] = { id = "activateClickedContainer", kind = "tick", default = true,
    label = "Click a container to use it",
    tooltip = "Clicking a container's icon in an inventory pane makes it the container the pane works on." }

-- Key bindings. The codes are the game's own key numbers (Keyboard.KEY_*), read when the schema is made at load.
local function code(name, fallback) return Keyboard and Keyboard[name] or fallback end
Options.keys = {
    { "currentJob", "Current job", code("KEY_F7", 65), "Shows the job in progress, or opens the planner." },
    { "scrollTop", "Hovered inventory: scroll to top", code("KEY_HOME", 199) },
    { "scrollBottom", "Hovered inventory: scroll to bottom", code("KEY_END", 207) },
    { "scrollPageUp", "Hovered inventory: previous page", code("KEY_PRIOR", 201) },
    { "scrollPageDown", "Hovered inventory: next page", code("KEY_NEXT", 209) },
}
for _, entry in ipairs(Options.keys) do
    schema[#schema + 1] = { id = entry[1], kind = "key", default = entry[3], label = entry[2], tooltip = entry[4] }
end

-- Buttons that open the module's window pages (the window is required when one is pressed, not at load).
function Options.button(id, label, tooltip, page)
    schema[#schema + 1] = { id = id, kind = "button", label = label, tooltip = tooltip,
        action = function()
            -- The player at the controls (these pages work on the main menu too, where there is no survivor: player 0), and
            -- nothing while the module is off, whether it has been switched off in this session or on the page.
            local Hooks = require "SecondNature/Core/Runtime/Hooks"
            if Hooks.isOff("logistics") or Settings.get("modules.logistics") == false then return end
            local body = require("SecondNature/Core/Body/Body").fromInput()
            require("SecondNature/Logistics/UI").open(body and body.num or 0, page)
        end }
end
Options.button("openSettings", "Settings", "Menus, buttons, reviews and automatic eating.", "settings")
Options.button("openCategories", "Categories", "Make your own item groups.", "categories")
Options.button("openHelp", "Help", "How to loot, sort, haul and clean.", "help")

-- The core page is built from Feature.lua's declaration at OnGameBoot; reading a setting before that (a test, a loader
-- that brings the mod in late) declares it the same way, once.
local declared
local function ready()
    if not declared then
        declared = true
        Settings.register({ { id = "logistics", title = "Logistics", about = Options.about, settings = schema } })
    end
end

function Options.get(name) ready(); return Settings.get(PREFIX .. name) end

-- A player's own choice, from the window; false when the value does not fit.
function Options.set(name, value) ready(); return Settings.set(PREFIX .. name, value) end

function Options.key(name) ready(); return Settings.key(PREFIX .. name) end

return Options
