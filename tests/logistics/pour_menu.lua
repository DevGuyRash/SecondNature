-- Item Pour Into and Fill From from the native right-click selection, with the real selection, snapshot, plan and row
-- modules. Panes, items and the game's menu are doubles (the core's ISContextMenu double behaves like the game's).
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
S.clock(1000)
for _, name in ipairs({ 'TimedActions/ISTimedActionQueue', 'TimedActions/ISInventoryTransferUtil' }) do package.loaded[name] = package.loaded[name] or true end
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/UI/Theme"
S.fresh "SecondNature/Core/UI/Menu"
function isClient() return false end
function isServer() return false end
function instanceof(object, class) return type(object) == "table" and object.physical == true and class == "InventoryItem" end
local f
function getActivatedMods() return { contains = function(_, id) return f.legacy and id == "PourIntoContainer" end } end
function getSpecificPlayer() return f.player end
function getPlayerInventory() return f.inventoryPage end
function getPlayerLoot() return f.lootPage end
package.loaded["SecondNature/Logistics/App"] = { get = function() return f.app end }
package.loaded["SecondNature/Logistics/Options"] = { get = function(name) return f.preferences[name] end }
local MenuRoot = require "SecondNature/Logistics/MenuRoot"
local PourMenu = require "SecondNature/Logistics/PourMenu"
-- The pictures the rows spread over are mounted, as in the game.
D.files[require("SecondNature/Logistics/FluidRows").MORE] = true
D.files["media/ui/Entity/fluid_drop_icon.png"] = true
local PourStacks = require "SecondNature/Logistics/PourStacks"

-- A game menu for player 0 with everything under it linked (`option.child`) so rows can be walked by path.
local function link(menu)
    for _, option in ipairs(menu.options) do
        if option.subOption then option.child = menu:getSubMenu(option.subOption); link(option.child) end
    end
    return menu
end
local function newMenu() return ISContextMenu.get(0, 1, 1) end
local function tip(row) return row and row.toolTip and row.toolTip.description end

local function container(kind, bag)
    local c = { kind = kind, contents = {} }
    function c:getType() return self.kind end
    function c:getContainingItem() return bag end
    function c:isLockedToCharacter() return false end
    function c:getItems() return { size = function() return #c.contents end, get = function(_, i) return c.contents[i + 1] end } end
    function c:contains(candidate)
        for _, entry in ipairs(self.contents) do if entry == candidate then return true end end
        return false
    end
    return c
end
local nextId
local function item(c, kind, name)
    nextId = nextId + 1
    local i = { physical = true, source = c, id = nextId, name = name }
    function i:getID() return self.id end
    function i:getName() return self.name end
    function i:getFullType() return kind end
    function i:getContainer() return self.source end
    function i:isSealed() return self.sealed == true end
    function i:isFavorite() return self.favorite == true end
    function i:getInventory() return self.bag end
    -- The game's textures are Java objects: userdata whose methods are reached through the metatable (plain tables where the
    -- interpreter has no userdata of its own).
    local texture
    if newproxy then
        texture = newproxy(true)
        getmetatable(texture).__index = { getName = function() return "Icon" .. i.id end }
    else
        texture = { getName = function() return "Icon" .. i.id end }
    end
    function i:getTexture() return texture end
    c.contents[#c.contents + 1] = i
    return i
end
local milk = {}
local function vessel(c, kind, name, capacity, amount)
    local i = item(c, kind, name)
    local fluid = { amount = amount, capacity = capacity }
    function fluid:getAmount() return self.amount end
    function fluid:getCapacity() return self.capacity end
    function fluid:getFreeCapacity() return self.capacity - self.amount end
    function fluid:getOwner() return i end
    function fluid:canPlayerEmpty() return true end
    function fluid:createFluidSample()
        self.sampled = (self.sampled or 0) + 1
        if self.unreadable then return nil end
        return { size = function() return self.amount > 0 and 1 or 0 end, getFluid = function() return milk end,
            getPercentage = function() return 1 end, release = function() end }
    end
    function i:getFluidContainer() return fluid end
    return i, fluid
end
local function pane(page, holder)
    page.inventoryPane = { inventory = holder, player = 0, itemindex = {}, collapsed = {}, itemslist = {}, items = {},
        getIsVisible = page.getIsVisible }
    page.inventoryPane.inventoryPage = page
end
local function fixture()
    nextId = 10
    f = { preferences = {}, calls = {} }
    f.main, f.crate = container("inventory"), container("crate")
    local square = {}
    f.player = { getInventory = function() return f.main end, getSquare = function() return square end,
        getPrimaryHandItem = function() return f.pack end, getSecondaryHandItem = function() end }
    f.pack = item(f.main, "Base.Bag", "Field Bag")
    f.pouch = container("bag", f.pack)
    f.pack.bag = f.pouch
    f.lootPage = { getIsVisible = function() return f.visible ~= false end }
    f.inventoryPage = { getIsVisible = function() return true end }
    pane(f.inventoryPage, f.main); pane(f.lootPage, f.crate)
    f.app = { world = {
        protected = function() return false end,
        name = function(_, c) return c == f.crate and "Kitchen Shelf" or nil end,
        consumptionSource = function(_, i, c) return f.sourceDenied ~= true and c == f.crate and i.source == c end, } }
    function f.app:startPour(source, targets, id)
        f.calls[#f.calls + 1] = { source = source, targets = targets, id = id }
        return not f.refuse, f.refuse
    end
    FluidContainer = { CanTransfer = function(from, to) return from ~= to end }
    FluidUtil = { roundTransfer = function(n) return n end }
    f.source = vessel(f.main, "Base.Milk", "Milk", 2, 1.5)
    f.bottle = vessel(f.main, "Base.Bottle", "Bottle", 1, 0)
    f.bagged = vessel(f.pouch, "Base.Bottle", "Bottle", 2, 0)
    f.shelf = vessel(f.crate, "Base.Milk", "Shelf Milk", 2, 1)
    f.shelfTarget = vessel(f.crate, "Base.Bottle", "Shelf Bottle", .5, 0)
    return f
end
local function open(items, parent)
    parent = parent or newMenu()
    local mctx = { module = "logistics", playerIndex = 0 }
    local added = PourMenu.add({ playerIndex = 0, parent = parent, items = items, app = f.app, menuContext = mctx,
        branded = function(entries) return MenuRoot.add(parent, entries, mctx) end })
    f.branded = MenuRoot.sub(parent)
    link(parent)
    if f.branded then link(f.branded) end
    return parent, added
end
local function option(menu, name)
    for _, candidate in ipairs(menu.options) do if candidate.name == name then return candidate end end
end
local function needed(menu, name) return assert(option(menu, name), "Missing menu action: " .. name) end
local function click(row) return row.onSelect(row.target, row.param1) end
local function names(menu)
    local out = {}
    for index, row in ipairs(menu.options) do out[index] = row.name end
    return table.concat(out, "|")
end
local function icon(row) return row.iconTexture ~= nil end
-- The icon rules over a whole menu: every option has one, and no two options of one menu or submenu share one.
local function iconsOk(menu, label)
    local seen = {}
    for _, row in ipairs(menu.options) do
        assert(row.iconTexture, label .. ": '" .. tostring(row.name) .. "' has no icon")
        local name = row.iconTexture:getName()
        assert(not seen[name], label .. ": '" .. tostring(row.name) .. "' shares its icon with '" .. tostring(seen[name]) .. "'")
        seen[name] = row.name
        if row.child then iconsOk(row.child, label) end
    end
end
local function stack(pane_, key, representative, ...)
    local row = { invPanel = pane_, name = key, items = { representative, ... } }
    pane_.itemindex[key], pane_.collapsed[key] = row, true
    pane_.itemslist[#pane_.itemslist + 1] = row
    pane_.items[#pane_.items + 1] = row
    return row
end
local tests = 0
local function test(name, fn)
    fixture()
    local ok, err = pcall(fn)
    if not ok then error(name .. ": " .. tostring(err), 0) end
    tests = tests + 1
    print("PASS " .. name)
end

test("one Pour Into after the native Fluid entry dispatches one frozen batch in the player's order", function()
    f.preferences.pourEquippedFirst, f.preferences.pourMostRoomFirst = true, true
    local parent = newMenu()
    local native = ISContextMenu:getNew(parent)
    parent:addSubMenu(parent:addOption("ContextMenu_Fluid"), native)
    parent:addOption("Drop")
    local rows = { f.source }
    local _, added = open(rows, parent)
    assert(added and not f.branded and names(parent) == "ContextMenu_Fluid|Pour Into|Drop" and #native.options == 0)
    local root = needed(parent, "Pour Into")
    assert(root.iconTexture:getName() == "Item_WaterDrop" and tip(root):find("Milk, 1.5 / 2 L", 1, true))
    assert(names(root.child) == "Pour into all (2)|Bottle, 0 / 1 L|Bottle, 0 / 2 L")
    local one, two = needed(root.child, "Bottle, 0 / 1 L"), needed(root.child, "Bottle, 0 / 2 L")
    assert(one.iconTexture == f.bottle:getTexture() and two.iconTexture == f.bagged:getTexture(), "each vessel row shows its vessel")
    assert(tip(one):find("Main inventory", 1, true) and tip(two):find("Field Bag", 1, true))
    for _, row in ipairs(root.child.options) do assert(icon(row)) end
    iconsOk(root.child, "pour into")
    rows[1] = f.bottle -- callbacks must not re-flatten new UI rows
    local all = needed(root.child, "Pour into all (2)")
    click(all); click(all); click(one)
    assert(#f.calls == 1 and f.calls[1].source.item == f.source and #f.calls[1].targets == 2)
    assert(f.calls[1].targets[1].item == f.bagged and f.calls[1].targets[2].item == f.bottle)
    assert(#Log.module("logistics"):recent(20, "ask=\"Pour Into > Pour into all (2)\"") == 1, "one click is one logged line, with what it asked for")
    assert(not package.loaded["Fluids/ISFluidTransferAction"], "native actions must remain lazy at menu render")
    local again
    _, again = open({ f.source }, parent)
    assert(not again and #parent.options == 3)
end)

test("a refused start tells the player and frees nothing to click twice", function()
    local said
    HaloTextHelper = { addBadText = function(_, text) said = text end }
    f.refuse = "Pour settings changed."
    local parent = open({ f.source })
    local row = needed(needed(parent, "Pour Into").child, "Bottle, 0 / 1 L")
    local ok, reason = click(row)
    HaloTextHelper = nil
    assert(not ok and reason == f.refuse and said == "Pour Into: Pour settings changed.")
end)

test("identical vessels share a row per place and every row keeps its exact vessel", function()
    local a = vessel(f.main, "Base.Canteen", "Canteen", 1, .6)
    local b = vessel(f.pouch, "Base.Canteen", "Canteen", 1, .6)
    local c = vessel(f.main, "Base.Canteen", "Canteen", 1, .6)
    local function child() return needed(open({ f.source }), "Pour Into").child end
    assert(names(child()) == "Pour into all (5)|Canteen, 0.6 / 1 L - Main inventory (2)|Canteen, 0.6 / 1 L - Field Bag"
        .. "|Bottle, 0 / 1 L|Bottle, 0 / 2 L", names(child()))
    iconsOk(child(), "five vessels with the same picture")
    local group = needed(child(), "Canteen, 0.6 / 1 L - Main inventory (2)")
    assert(names(group.child) == "All (2)|One" and group.iconTexture == a:getTexture())
    click(needed(group.child, "All (2)"))
    assert(#f.calls[1].targets == 2 and f.calls[1].targets[1].item == a and f.calls[1].targets[2].item == c)
    click(needed(needed(child(), "Canteen, 0.6 / 1 L - Main inventory (2)").child, "One"))
    assert(#f.calls[2].targets == 1 and f.calls[2].targets[1].item == a)
    click(needed(child(), "Canteen, 0.6 / 1 L - Field Bag"))
    assert(f.calls[3].targets[1].item == b)
end)

test("third-party entries keep their place and ours moves into the Logistics entry with a fallback icon", function()
    f.noDropIcon = true
    D.missing["Item_WaterDrop"] = true
    for _, mode in ipairs({ "legacy", "foreign", "ellipsis" }) do
        local parent, foreignRan = newMenu(), false
        f.legacy = mode == "legacy"
        local foreign = mode ~= "legacy" and parent:addOption(mode == "ellipsis" and "Pour into ..." or "Pour Into", nil, function() foreignRan = true end)
        open({ f.source }, parent)
        if foreign then click(foreign); assert(foreignRan and #parent.options == 2 and parent.options[1] == foreign, "the other mod's entry keeps its place")
        else assert(names(parent) == "Logistics", "nothing of ours in the game's own menu") end
        local root = needed(f.branded, "Pour Into")
        assert(root.iconTexture == f.source:getTexture(), "without the drop picture it shows the vessel")
        click(needed(root.child, "Bottle, 0 / 1 L"))
        assert(f.calls[#f.calls].targets[1].item == f.bottle)
    end
    f.legacy, f.noDropIcon = nil, nil
    D.missing["Item_WaterDrop"] = nil
end)

test("two selections, hidden loot and loot-to-loot stay exact, and nothing is shown without an action", function()
    local function root(items) return option(open(items), "Pour Into") end
    assert(not root({ { items = { f.source, f.source, f.bottle } } }))
    assert(not root({ f.source, f.bottle }))
    f.visible = false; assert(not root({ f.shelf })); f.visible = true
    assert(not option(root({ f.shelf }).child, "Shelf Bottle, 0 / 0.5 L"))
    f.preferences.pourLootToLoot = true
    click(needed(root({ f.shelf }).child, "Shelf Bottle, 0 / 0.5 L"))
    assert(f.calls[1].source.item == f.shelf and f.calls[1].targets[1].item == f.shelfTarget)
    f.preferences.pourLootToLoot = nil
    for _, v in ipairs({ f.source, f.bottle, f.bagged }) do v:getFluidContainer().amount = v:getFluidContainer().capacity end
    assert(not root({ f.shelf }))
    f.bottle:getFluidContainer().amount = 0
    assert(needed(root({ f.shelf }).child, "Bottle, 0 / 1 L"))
    f.sourceDenied = true; assert(not root({ f.shelf }))
end)

test("loot Fill From on one exact receiver lists allowed donors and one frozen click", function()
    f.preferences.pourMainOnly = true -- a batch policy cannot hide an explicit bagged donor
    f.bagged:getFluidContainer().amount = .75
    local items = { f.shelfTarget }
    local parent = open(items)
    assert(not option(parent, "Pour Into"))
    local root = needed(parent, "Fill From")
    assert(names(root.child) == "Milk, 1.5 / 2 L|Bottle, 0.75 / 2 L" and tip(root):find("Shelf Bottle, 0 / 0.5 L", 1, true))
    items[1] = f.bottle
    assert(click(needed(root.child, "Bottle, 0.75 / 2 L")))
    click(needed(root.child, "Milk, 1.5 / 2 L"))
    assert(#f.calls == 1 and f.calls[1].source.item == f.bagged and #f.calls[1].targets == 1
        and f.calls[1].targets[1].item == f.shelfTarget)
    f.preferences.pourLootToLoot = true
    f.shelfTarget:getFluidContainer().amount = .1
    click(needed(needed(open({ f.shelfTarget }), "Fill From").child, "Shelf Milk, 1 / 2 L"))
    assert(f.calls[2].source.item == f.shelf)
    f.preferences.pourLootToLoot = nil
    assert(not option(open({ f.shelfTarget, f.shelf }), "Fill From"), "a mixed selection cannot fill a guessed receiver")
    assert(not option(open({ stack(f.lootPage.inventoryPane, "Shelf stack", f.shelfTarget, f.shelfTarget, f.shelf) }), "Fill From"))
    f.shelfTarget:getFluidContainer().amount = .5; assert(not option(open({ f.shelfTarget }), "Fill From"))
    f.shelfTarget:getFluidContainer().amount = 0
    parent = newMenu(); parent:addOption("Fill from ...")
    open({ f.shelfTarget }, parent)
    assert(#parent.options == 2 and parent.options[1].name == "Fill from ..." and needed(f.branded, "Fill From"))
    f.visible = false; assert(not option(open({ f.shelfTarget }), "Fill From")); f.visible = true
end)

test("carried receivers: one fills from any carried donor, a stack fills all or one", function()
    click(needed(needed(open({ f.bottle }), "Fill From").child, "Milk, 1.5 / 2 L"))
    assert(f.calls[1].source.item == f.source and f.calls[1].targets[1].item == f.bottle)
    click(needed(needed(open({ f.bagged }), "Fill From").child, "Milk, 1.5 / 2 L"))
    assert(f.calls[2].targets[1].item == f.bagged)
    local second = vessel(f.main, "Base.Bottle", "Bottle", 1, .2)
    local row = stack(f.inventoryPage.inventoryPane, "Bottle", f.bottle, f.bottle, second)
    local child = needed(needed(open({ row }), "Fill From").child, "Milk, 1.5 / 2 L").child
    assert(names(child) == "Fill all (2)|Fill one")
    click(needed(child, "Fill all (2)"))
    assert(#f.calls[3].targets == 2)
    f.source:getFluidContainer().amount, second:getFluidContainer().amount = 0, 0
    f.preferences.pourLootToLoot = true
    assert(not option(open({ f.bottle }), "Fill From"), "a shelf is never searched for a carried receiver")
end)

test("a visible composite loot section authorizes only the actual clicked holder", function()
    local page, oven = f.lootPage, f.crate
    local pane_ = page.inventoryPane
    pane_.inventory = f.main -- UI retains an unrelated backing holder
    local button = { inventory = oven }
    page.backpacks = { button }
    local row = stack(pane_, "Milk", f.shelf, f.shelf)
    pane_.itemindex.Milk = {} -- overwritten by the last rendered group
    local function root(items) return option(open(items), "Pour Into") end
    assert(needed(root({ row }).child, "Bottle, 0 / 1 L"))
    local section = { index = 1, container = oven, button = button, folded = false }
    pane_.ninvSections, pane_.ninvSectionOf, pane_.ninvCombinedBuilt = { section }, { [oven] = section }, false
    pane_.items = {}
    assert(PourStacks.displayedLoot(0, oven) == oven, "a retained section allows restoration after its last item is borrowed")
    assert(not root({ row }), "stale row not currently rendered")
    pane_.items = { row }
    click(needed(root({ row }).child, "Bottle, 0 / 1 L"))
    assert(f.calls[1].source.container == oven)
    row.items = { f.shelf, f.shelf, f.source }
    assert(not root({ row }), "a merged cross-holder row is not a single stack")
    row.items = { f.shelf, f.shelf }
    section.folded = true
    pane_.items = {}
    assert(not root({ row }) and not root({ f.shelf }) and PourStacks.displayedLoot(0, oven) == nil)
    section.folded = false
    pane_.items = { row }
    page.backpacks = {}
    assert(not root({ row }) and not root({ f.shelf }), "view cannot authorize a detached native holder")
end)

test("a collapsed source picks the least filled eligible exact vessel and freezes it", function()
    local pane_ = f.inventoryPage.inventoryPane
    local small = vessel(f.main, "Base.Milk", "Milk", 1, .4)
    local winner, winnerFluid = vessel(f.main, "Base.Milk", "Milk", 10, 2)
    local higherId = vessel(f.main, "Base.Milk", "Milk", 10, 2)
    local sealed = vessel(f.main, "Base.Milk", "Milk", 10, .01); sealed.sealed = true
    local empty = vessel(f.main, "Base.Milk", "Milk", 1, 0)
    local odd, oddFluid = vessel(f.main, "Base.Milk", "Milk", 10, .02)
    FluidContainer.CanTransfer = function(from, to) return from ~= to and from ~= oddFluid end
    local row = stack(pane_, "Milk", f.bottle, empty, sealed, odd, higherId, small, winner, f.source)
    local function root(items) return option(open(items), "Pour Into") end
    assert(not root({ row, f.bottle }), "mixed selection is not a single stack")
    assert(not root({ { name = row.name, invPanel = pane_, items = row.items } }), "unregistered row is not native")
    pane_.collapsed.Milk = false
    assert(not root({ row }), "expanded group is not permission to pick a sibling")
    assert(not root({ empty }), "expanded singleton must stay exact")
    assert(tip(root({ small })):find("0.4 / 1 L", 1, true))
    pane_.collapsed.Milk = true
    local top = root({ row })
    assert(tip(top):find("2 / 10 L", 1, true) and tip(top):find("least filled", 1, true))
    local all = top.child.options[1]
    assert(all.name:find("^Pour into all %("))
    winnerFluid.amount = 0
    row.items = { f.bottle, small }
    click(all)
    assert(#f.calls == 1 and f.calls[1].source.item == winner, "click must retain exact preview even after change")
end)

test("each mixture is sampled once per menu, unreadable ones are skipped and never substituted later", function()
    local bad, badFluid = vessel(f.main, "Base.Milk", "Milk", 2, .1); badFluid.unreadable = true
    local winner, fluid = vessel(f.main, "Base.Milk", "Milk", 2, .5)
    local row = stack(f.inventoryPage.inventoryPane, "Milk", bad, bad, winner, f.source)
    local root = needed(open({ row }), "Pour Into")
    assert(tip(root):find("0.5 / 2 L", 1, true))
    assert(fluid.sampled == 1 and badFluid.sampled == 1 and f.source:getFluidContainer().sampled == 1)
    local direct = needed(root.child, "Bottle, 0 / 1 L")
    fluid.unreadable = true
    click(direct)
    assert(f.calls[1].source.item == winner and fluid.sampled == 1, "the click must not rebuild the captured plan")
end)

test("a collapsed source moves past targets whose mixtures cannot be captured", function()
    local first, firstFluid = vessel(f.main, "Base.Milk", "Milk", 2, .1)
    local second, secondFluid = vessel(f.main, "Base.Milk", "Milk", 2, .2)
    local badTarget, targetFluid = vessel(f.main, "Base.Jar", "Jar", 2, .25); targetFluid.unreadable = true
    local sourceFluid, bottleFluid = f.source:getFluidContainer(), f.bottle:getFluidContainer()
    FluidContainer.CanTransfer = function(from, to)
        if from == firstFluid or from == secondFluid then return to == targetFluid end
        return from == sourceFluid and to == bottleFluid
    end
    local row = stack(f.inventoryPage.inventoryPane, "Milk", first, first, second, f.source)
    local root = needed(open({ row }), "Pour Into")
    assert(tip(root):find("1.5 / 2 L", 1, true) and targetFluid.sampled == 1)
    assert(names(root.child) == "Bottle, 0 / 1 L")
    click(root.child.options[1])
    assert(f.calls[1].source.item == f.source and f.calls[1].targets[1].item == f.bottle and badTarget)
end)

test("cargo without liquid costs no selection, no snapshot and no row", function()
    local nails = item(f.main, "Base.Nails", "Nails")
    local scans = 0
    local items = f.main.getItems
    function f.main:getItems() scans = scans + 1; return items(self) end
    local parent, added = open({ nails })
    assert(not added and #parent.options == 0 and scans == 0)
    parent, added = open({ stack(f.inventoryPage.inventoryPane, "Nails", nails, nails, item(f.main, "Base.Nails", "Nails")) })
    assert(not added and scans == 0)
    open({ f.source })
    assert(scans == 1, "one right click reads the inventory once, not " .. scans)
end)
print("PASS " .. tests .. " pour menu scenarios")
