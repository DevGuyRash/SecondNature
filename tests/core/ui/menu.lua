-- UI/Menu over the context-menu double that behaves like the game's ISContextMenu (one object per player, a pool of
-- options wiped when reused, sub menus from a pool). What is checked is what a player meets: which options appear, the
-- icon of each, what choosing one calls and with whose player, and what a lazy submenu shows while it is worked out.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local clock = S.clock(5000)
local events = S.events({ "OnTickEvenPaused", "OnPostUIDraw" })
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
local Work = S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/Runtime/Hooks"
-- The runtime's boot wires Work.tick to the frame tick: the lazy submenus below finish through it, as in the game.
S.fresh("SecondNature/Core/Runtime/Features").boot({})
local function frame() clock.ms = clock.ms + 16; events.fire("OnTickEvenPaused"); events.fire("OnPostUIDraw") end
local Theme = S.fresh "SecondNature/Core/UI/Theme"
local Menu = S.fresh "SecondNature/Core/UI/Menu"
Log.module("core"):setLevel("detailed")

-- Two local players, as in split screen.
local function survivor(index)
    local p = { index = index }
    function p:getPlayerNum() return self.index end
    return p
end
local players = { [0] = survivor(0), [1] = survivor(1) }
function getSpecificPlayer(index) return players[index] end

local function textureName(option) return option.iconTexture and option.iconTexture:getName() or nil end

-- Every option of the menu and of the submenus below it, with the menu each is in.
local function walk(menu, visit)
    for _, option in ipairs(menu.options) do
        visit(menu, option)
        if option.subOption then walk(menu:getSubMenu(option.subOption), visit) end
    end
end
-- The rules about icons, checked over a whole opened menu: every option has one, no two in one menu share one.
local function iconsOk(menu, label)
    walk(menu, function(inside, option)
        check(option.iconTexture ~= nil, label .. ": '" .. tostring(option.name) .. "' carries an icon")
    end)
    local function unique(m)
        local seen = {}
        for _, option in ipairs(m.options) do
            local name = textureName(option)
            check(not seen[name], label .. ": '" .. tostring(option.name) .. "' shares icon " .. tostring(name) .. " with '" .. tostring(seen[name]) .. "'")
            seen[name] = option.name
            if option.subOption then unique(m:getSubMenu(option.subOption)) end
        end
    end
    unique(menu)
end
local function open(index, x, y) return ISContextMenu.get(index, x or 10, y or 10) end

-- A plain menu: labels, icons, run with the context ----------------------------------------------------------------------------------
local menu = open(1)
local ran = {}
local entries = {
    { id = "stop", label = "Stop", icon = "stop", run = function(ctx) ran[#ran + 1] = "stop:" .. ctx.player:getPlayerNum() end },
    { id = "dyn", label = function(ctx) return "For player " .. ctx.player:getPlayerNum() end, icon = "settings", run = function() end },
}
eq(Menu.fill(menu, entries, { playerIndex = 1 }), 2, "two entries apply")
eq(D.optionNames(menu)[1], "Stop", "label") eq(D.optionNames(menu)[2], "For player 1", "a label that is a function is called with the context")
eq(textureName(menu.options[1]), "Quest_Failed", "an icon named by its meaning resolves to the game's texture (Autopilot's MenuIcons.names)")
check(menu:select(menu.options[1]), "choosing runs the entry")
eq(ran[1], "stop:1", "the player is the menu event's player (index 1), not player 0")
iconsOk(menu, "plain")

-- The player comes from the menu itself when the context names none (ISContextMenu.get sets it).
menu = open(1)
local seen
Menu.fill(menu, { { label = "A", icon = "info", run = function(ctx) seen = ctx.player end } }, {})
menu:select(menu.options[1])
eq(seen, players[1], "no playerIndex in the context: the menu's own player, never 0")
menu = open(0)
Menu.fill(menu, { { label = "A", icon = "info", run = function(ctx) seen = ctx.player end } }, {})
menu:select(menu.options[1])
eq(seen, players[0], "and player 0 only when the menu is player 0's")
menu = open(7)
eq(Menu.fill(menu, { { label = "A", icon = "info", run = function() end } }, {}), 0, "no such player: nothing added, not an error")
eq(#menu.options, 0, "and nothing in the menu")

-- Entries that do not apply are hidden, not disabled --------------------------------------------------------------------------------
menu = open(0)
Menu.fill(menu, {
    { id = "a", label = "Shown", icon = "info", when = function() return true end, run = function() end },
    { id = "b", label = "Hidden by false", icon = "lock", when = function() return false, "no target" end, run = function() end },
    { id = "c", label = "Hidden by nil", icon = "fit", when = function() end, run = function() end },
    { id = "d", label = "Hidden by a throw", icon = "back", when = function() error("boom") end, run = function() end },
}, { playerIndex = 0 })
eq(#menu.options, 1, "only the entry that applies is there")
eq(menu.options[1].name, "Shown", "and it is the right one")
walk(menu, function(_, option) check(not option.notAvailable and not option.isDisabled, "nothing is shown disabled") end)
local lines = Log.module("core"):recent(50, "menu.fill")
check(#lines >= 1 and lines[#lines]:find("no target", 1, true), "the reason an entry was hidden reaches the log: " .. tostring(lines[#lines]))

-- Submenus: shown with what applies, hidden when nothing applies ----------------------------------------------------------------------
menu = open(0)
local childRan
Menu.fill(menu, {
    { id = "parent", label = "Parent", icon = "switch", children = function()
        return { { id = "x", label = "X", icon = "info", run = function() childRan = true end },
                 { id = "y", label = "Y", icon = "info", when = function() return false end, run = function() end } }
    end },
    { id = "empty", label = "Empty", icon = "walk", children = function()
        return { { id = "z", label = "Z", icon = "info", when = function() return false end, run = function() end } }
    end },
    { id = "none", label = "None", icon = "away", children = function() return {} end },
}, { playerIndex = 0 })
eq(#menu.options, 1, "a submenu with nothing inside is hidden, and so is one with an empty list")
local parent = menu.options[1]
check(parent.subOption ~= nil and parent.onSelect == nil, "a submenu option opens, it is not run")
local sub = menu:getSubMenu(parent.subOption)
eq(#sub.options, 1, "the submenu holds only what applies")
sub:select(sub.options[1])
check(childRan, "choosing inside the submenu runs it")
iconsOk(menu, "submenu")

-- Icons: unique within a menu and a submenu, the ladder when one is taken ---------------------------------------------------------------
D.missing["no-such-art"], D.missing["media/ui/Perks/no-such-art.png"] = true, true
menu = open(0)
Menu.fill(menu, {
    { id = "1", label = "First", icon = "info", run = function() end },
    { id = "2", label = "Second", icon = "info", run = function() end },
    { id = "3", label = "Third", icon = "info", run = function() end },
    { id = "4", label = "No icon at all", run = function() end },
    { id = "5", label = "Unknown icon", icon = "no-such-art", run = function() end },
    { id = "6", label = "Sub", icon = "info", children = function()
        return { { id = "a", label = "Inside", icon = "info", run = function() end }, { id = "b", label = "Inside too", icon = "info", run = function() end } }
    end },
}, { playerIndex = 0 })
eq(textureName(menu.options[1]), "Panel_info_button", "the first option keeps the icon it asked for")
eq(textureName(menu.options[2]), "QualityStar_0", "the second to ask for it takes the first free ladder step")
eq(textureName(menu.options[3]), "QualityStar_1", "the third the next")
eq(textureName(menu.options[4]), "QualityStar_2", "an option with no icon takes the next free step")
eq(textureName(menu.options[5]), "QualityStar_3", "an icon that is not found is replaced the same way")
eq(textureName(menu.options[6]), "QualityStar_4", "a submenu option is an option of the menu it is in")
local inner = menu:getSubMenu(menu.options[6].subOption)
eq(textureName(inner.options[1]), "Panel_info_button", "the same icon may appear again in another menu: it is a different list")
eq(textureName(inner.options[2]), "QualityStar_0", "but not twice inside the submenu itself")
iconsOk(menu, "ladder")
-- A step already taken by an explicit request is skipped.
menu = open(0)
Menu.fill(menu, { { id = "a", label = "A", icon = "QualityStar_0", run = function() end }, { id = "b", label = "B", run = function() end } }, { playerIndex = 0 })
eq(textureName(menu.options[1]), "QualityStar_0", "the stock texture by its own name")
eq(textureName(menu.options[2]), "QualityStar_1", "the ladder skips a step the menu already has")
-- A texture given directly counts too.
menu = open(0)
local pan = getTexture("Item_Pan")
Menu.fill(menu, { { id = "a", label = "A", icon = pan, run = function() end }, { id = "b", label = "B", icon = getTexture("Item_Pan"), run = function() end } }, { playerIndex = 0 })
eq(textureName(menu.options[1]), "Item_Pan", "a texture")
eq(textureName(menu.options[2]), "QualityStar_0", "two lookups of one texture compare equal: the second is a duplicate")
-- Two dozen options with no icon of their own: each one differs.
menu = open(0)
local many = {}
for i = 1, #Menu.ladder do many[i] = { id = "n" .. i, label = "Option " .. i, run = function() end } end
Menu.fill(menu, many, { playerIndex = 0 })
iconsOk(menu, "ladder in full")
-- Menus built over and over: the game reuses one options table and the pooled option objects, nothing of an earlier fill stays.
menu = open(0)
Menu.fill(menu, { { id = "a", label = "A", icon = "info", tooltip = "first time", checked = true, run = function() end } }, { playerIndex = 0 })
check(menu.options[1].toolTip ~= nil and menu.options[1].checkMark == true, "tooltip and check mark set")
menu = open(0)
Menu.fill(menu, { { id = "a", label = "A", icon = "info", run = function() end } }, { playerIndex = 0 })
eq(menu.options[1].toolTip, nil, "a reused option has no tooltip left from the last menu")
eq(menu.options[1].checkMark, nil, "nor a check mark")
eq(textureName(menu.options[1]), "Panel_info_button", "and takes its icon again from nothing (no step kept over)")
S.pass("menu: icons are unique in every menu and submenu, ladder fallback, hidden not disabled, player from the event")

-- Tooltips and check marks -------------------------------------------------------------------------------------------------------------
menu = open(0)
Menu.fill(menu, {
    { id = "t", label = "Tip", icon = "info", tooltip = "bold <b> & <i>\nsecond line", run = function() end },
    { id = "f", label = "Fn", icon = "lock", tooltip = function(ctx) return "for " .. ctx.player:getPlayerNum() end, run = function() end },
    { id = "c", label = "On", icon = "fit", checked = function() return true end, run = function() end },
    { id = "d", label = "Off", icon = "back", checked = false, run = function() end },
    { id = "e", label = "Absent", icon = "stop", run = function() end },
}, { playerIndex = 0 })
eq(menu.options[1].toolTip.description, "bold &lt;b&gt; & &lt;i&gt; <LINE> second line", "the tooltip is escaped for the rich-text panel")
eq(menu.options[1].toolTip.name, "Tip", "named after the option")
eq(menu.options[2].toolTip.description, "for 0", "a tooltip that is a function is called with the context")
eq(menu.options[3].checkMark, true, "checked by function") eq(menu.options[4].checkMark, false, "checked false") eq(menu.options[5].checkMark, nil, "no checked: no mark at all")
S.pass("menu: tooltips escaped, check marks")

-- A failure in a run never reaches the game ----------------------------------------------------------------------------------------------
menu = open(0)
Menu.fill(menu, { { id = "bad", label = "Bad", icon = "info", run = function() error("boom") end } }, { playerIndex = 0 })
local ok = pcall(function() menu:select(menu.options[1]) end)
check(ok, "a throwing run is caught")
check(#Log.module("core"):recent(50, "site=core.menu.run:bad") >= 1, "and logged against the entry")

-- Flatten and root -------------------------------------------------------------------------------------------------------------------------
menu = open(0)
Menu.fill(menu, {
    { id = "one", label = "Group", icon = "switch", flatten = true, single = "Do the one thing", children = function()
        return { { id = "only", label = "Inner", icon = "info", run = function() end },
                 { id = "hidden", label = "Gone", icon = "lock", when = function() return false end, run = function() end } }
    end },
    { id = "two", label = "Group two", icon = "walk", flatten = true, children = function()
        return { { id = "a", label = "A", icon = "info", run = function() end }, { id = "b", label = "B", icon = "lock", run = function() end } }
    end },
}, { playerIndex = 0 })
eq(menu.options[1].name, "Do the one thing", "one applicable entry shows as that entry with the group's single label")
eq(menu.options[1].subOption, nil, "with no submenu")
eq(menu.options[2].name, "Group two", "two entries stay a submenu")
check(menu.options[2].subOption ~= nil, "a submenu")
iconsOk(menu, "flatten")

menu = open(0)
local spec = { id = "mod", label = "Second Nature", icon = "switch" }
eq(Menu.root(menu, spec, { { id = "n", label = "Hidden", icon = "info", when = function() return false end, run = function() end } }, { playerIndex = 0 }), 0, "nothing applies")
eq(#menu.options, 0, "no empty root is made")
eq(Menu.root(menu, spec, { { id = "a", label = "From one", icon = "info", run = function() end } }, { playerIndex = 0 }), 1, "the first caller makes the root")
eq(Menu.root(menu, spec, { { id = "b", label = "From two", icon = "lock", run = function() end } }, { playerIndex = 0 }), 1, "another adds to it")
eq(#menu.options, 1, "one root option")
local root = menu:getSubMenu(menu.options[1].subOption)
eq(D.optionNames(root)[1], "From one", "first") eq(D.optionNames(root)[2], "From two", "second")
iconsOk(menu, "root")

-- Menu.open ---------------------------------------------------------------------------------------------------------------------------------
local opened = Menu.open(1, { { id = "a", label = "A", icon = "info", run = function() end } }, {}, 40, 50)
eq(opened, getPlayerContextMenu(1), "it is the game's menu for that player")
eq(opened.requestX, 40, "at the position asked") eq(opened.requestY, 50, "both ways")
eq(opened.player, 1, "for that player")
local none = Menu.open(1, { { label = "x", icon = "info", when = function() return false end, run = function() end } }, {}, 40, 50)
eq(none, nil, "nothing applies: no menu")
eq(Menu.open(9, { { label = "x", run = function() end } }, {}, 1, 1), nil, "no such player")
S.pass("menu: flatten, shared root, open")

-- Lazy job submenus run through Work ------------------------------------------------------------------------------------------------------------
menu = open(0)
local jobs, steps = 0, 0
local lazyEntry = { id = "lazy", label = "Nearby", icon = "walk",
    job = function(ctx)
        jobs = jobs + 1
        local out = { found = {} }
        return function()
            steps = steps + 1
            out.found[#out.found + 1] = "thing " .. steps
            clock.ms = clock.ms + 2
            return steps >= 3
        end, out
    end,
    children = function(ctx, out)
        local list = {}
        for i, name in ipairs(out.found) do list[i] = { id = "f" .. i, label = name, icon = "info", run = function() end } end
        return list
    end }
Menu.fill(menu, { lazyEntry }, { playerIndex = 0 })
local option = menu.options[1]
local lazySub = menu:getSubMenu(option.subOption)
eq(D.optionNames(lazySub)[1], "Working...", "until pointed at, the submenu says it is working")
eq(jobs, 0, "and no work has begun")
check(option.onSelect == nil, "a lazy entry is a submenu, not a run")
menu:highlight(option, false)
eq(jobs, 0, "moving off an entry starts nothing")
menu:highlight(option, true)
eq(jobs, 1, "pointing at it starts the job")
check(Work.busy(), "the job is queued under Work, not run in one go")
for _ = 1, 10 do frame() end
eq(steps, 3, "the step ran, through the runtime's frame tick, until it said it was finished")
eq(#lazySub.options, 3, "then the submenu holds what children(ctx, out) gave")
eq(lazySub.options[1].name, "thing 1", "in order")
iconsOk(menu, "lazy")
menu:highlight(option, true)
eq(jobs, 1, "pointing at a filled submenu does not work it out again")

-- Nothing found says so.
menu = open(0)
Menu.fill(menu, { { id = "e", label = "Empty one", icon = "walk", job = function() return function() return true end, {} end, children = function() return {} end } }, { playerIndex = 0 })
option = menu.options[1]
lazySub = menu:getSubMenu(option.subOption)
menu:highlight(option, true)
for _ = 1, 3 do frame() end
eq(D.optionNames(lazySub)[1], "Nothing to show", "an empty result is said, not left on 'working'")
iconsOk(menu, "lazy empty")

-- A menu closed and built again before the job finishes is not filled by the old job.
menu = open(0)
local pending
Menu.fill(menu, { { id = "s", label = "Slow", icon = "walk", job = function() local n = 0; return function() n = n + 1; clock.ms = clock.ms + 2; return n >= 3 end, {} end,
    children = function() return { { id = "late", label = "Late", icon = "info", run = function() end } } end } }, { playerIndex = 0 })
option = menu.options[1]
lazySub = menu:getSubMenu(option.subOption)
menu:highlight(option, true)
check(Work.busy(), "the slow job is still under way when the menu is built again")
menu = open(0)
Menu.fill(menu, { { id = "other", label = "Other", icon = "lock", run = function() end } }, { playerIndex = 0 })
for _ = 1, 10 do frame() end
eq(menu.options[1].name, "Other", "the new menu is as it was built")
for _, o in ipairs(lazySub.options) do check(o.name ~= "Late", "the old submenu is not filled for a menu that is gone") end

-- A job that throws leaves the submenu on its message and is retried at the next pointing, not lost.
menu = open(0)
local attempts = 0
Menu.fill(menu, { { id = "x", label = "Throws", icon = "walk", job = function() attempts = attempts + 1; error("no job") end, children = function() return {} end } }, { playerIndex = 0 })
option = menu.options[1]
menu:highlight(option, true)
menu:highlight(option, true)
eq(attempts, 2, "a job that could not start is asked for again")
S.pass("menu: lazy job submenus through Work (working, filled, empty, stale, failing)")

-- Split screen: every fill has a context of its own, the player resolved from the event ------------------------------------------------
do
    local shared, who = { note = "kept" }, {}
    local entries = { { id = "w", label = "Who", icon = "info", run = function(ctx) who[#who + 1] = ctx.player:getPlayerNum() .. ":" .. ctx.playerIndex end } }
    local m0 = open(0)
    Menu.fill(m0, entries, shared)
    local m1 = Menu.open(1, entries, shared, 5, 5)
    m1:select(m1.options[1])
    eq(who[1], "1:1", "a context first used for player 0 and handed to player 1's menu acts for player 1")
    eq(shared.player, nil, "the caller's own table is not written to")
    eq(shared.note, "kept", "its other fields reach the entries (a copy)")
    local p0 = open(0)
    Menu.fill(p0, entries, shared)
    p0:select(p0.options[1])
    eq(who[2], "0:0", "and back to player 0")
    -- The root builder too.
    local m = open(1)
    Menu.root(m, { id = "r", label = "R", icon = "switch" }, entries, shared)
    local rs = m:getSubMenu(m.options[1].subOption)
    rs:select(rs.options[1])
    eq(who[3], "1:1", "a shared root acts for the event's player")
end

-- An explicit greyed entry with its reason; hidden stays the default ------------------------------------------------------------------
do
    local ran = 0
    menu = open(0)
    Menu.fill(menu, {
        { id = "d", label = "Needs a tool", icon = "lock", disabled = "Carry a hammer first.", run = function() ran = ran + 1 end },
        { id = "f", label = "Dynamic", icon = "info", disabled = function() return nil end, run = function() ran = ran + 10 end },
        { id = "g", label = "Gone", icon = "fit", when = function() return false end, disabled = "never shown", run = function() end },
    }, { playerIndex = 0 })
    eq(#menu.options, 2, "a greyed entry is shown, a hidden one is not")
    check(menu.options[1].notAvailable == true, "greyed")
    eq(menu.options[1].toolTip.description, "Carry a hammer first.", "with its reason as the tooltip")
    check(menu.options[1].iconTexture ~= nil, "and an icon")
    eq(menu:select(menu.options[1]), false, "it cannot be chosen")
    eq(ran, 0, "and nothing runs")
    check(not menu.options[2].notAvailable, "a disabled function that gives no reason is a plain entry")
    menu:select(menu.options[2])
    eq(ran, 10, "which runs")
end

-- More options than there are unique icons: the overflow is a submenu, nothing is lost and no icon repeats ------------------------------
do
    for _, count in ipairs({ 24, 25, 30, 60 }) do
        menu = open(0)
        local list = {}
        for i = 1, count do list[i] = { id = "n" .. i, label = "Option " .. i, run = function() end } end
        Menu.fill(menu, list, { playerIndex = 0 })
        iconsOk(menu, count .. " entries")
        local labels = {}
        walk(menu, function(_, option) labels[option.name] = true end)
        for i = 1, count do check(labels["Option " .. i], "option " .. i .. " of " .. count .. " is reachable") end
        if count > #Menu.ladder then check(labels["More..."], "the overflow is a submenu called More at " .. count) end
        check(#menu.options <= #Menu.ladder + 1, "a menu holds no more options than it has icons for: " .. #menu.options)
    end
end

-- A controller player's menu takes the controller and gives it back ----------------------------------------------------------------------
do
    local list = { name = "the originating list" }
    D.controller(1)
    local fromList = Menu.open(1, { { id = "a", label = "A", icon = "info", run = function() end } }, { list = list }, 10, 10)
    eq(JoypadState.players[2].focus, fromList, "the opening player's own controller slot (not player 0's) is handed to the menu")
    eq(fromList.mouseOver, 1, "its first option is highlighted")
    eq(fromList.origin, list, "closing it gives the controller back to the list it was opened from")
    fromList:closeAll()
    eq(JoypadState.players[2].focus, list, "closed, the controller is the list's again")
    check(JoypadState.players[1] == nil, "there is no slot for player 0")
    local other = Menu.open(0, { { id = "a", label = "A", icon = "info", run = function() end } }, { list = list }, 10, 10)
    eq(other.origin, nil, "a menu for a player with no controller takes none and has no origin")
    D.mouseActive = true
    local byMouse = Menu.open(1, { { id = "a", label = "A", icon = "info", run = function() end } }, { list = list }, 10, 10)
    check(JoypadState.players[2].focus ~= byMouse, "a controller player who is using the mouse keeps the controller where it is")
    D.mouseActive = false
    -- A lazy submenu filled for a second player's controller highlights its first option, in that player's slot.
    D.reset_all()
    D.controller(1)
    menu = open(1)
    Menu.fill(menu, { { id = "z", label = "Lazy", icon = "walk", job = function() return function() return true end, { 1 } end,
        children = function() return { { id = "c", label = "Child", icon = "info", run = function() end } } end } }, { playerIndex = 1 })
    local lz = menu.options[1]
    local subMenu = menu:getSubMenu(lz.subOption)
    menu:highlight(lz, true)
    for _ = 1, 3 do frame() end
    eq(subMenu.mouseOver, 1, "a filled lazy submenu has its first option highlighted for player 1's controller")
end

-- Nothing applies: the menu is hidden the way the game hides one ----------------------------------------------------------------------------
do
    local none = Menu.open(0, { { label = "x", icon = "info", when = function() return false end, run = function() end } }, {}, 1, 1)
    eq(none, nil, "no menu")
    local game0 = getPlayerContextMenu(0)
    eq(game0.visibleCheck, false, "and it no longer counts as the open menu (visibleCheck)")
    eq(game0.forceVisible, false, "nor as forced visible")
    eq(game0:isVisible(), false, "and is not visible")
end

-- One module's failing handler never silences another's ----------------------------------------------------------------------------------------
do
    Log.module("alpha"); Log.module("beta")
    local betaRuns = 0
    local function entry(fail) return { id = "same", label = "Same id", icon = "info", run = function() if fail then error("boom") end; betaRuns = betaRuns + 1 end } end
    for _ = 1, 10 do
        menu = open(0)
        Menu.fill(menu, { entry(true) }, { playerIndex = 0, module = "alpha" })
        menu:select(menu.options[1])
    end
    check(Log.resting("alpha.menu.run:same"), "alpha's handler has failed enough to rest")
    menu = open(0)
    Menu.fill(menu, { entry(false) }, { playerIndex = 0, module = "beta" })
    menu:select(menu.options[1])
    eq(betaRuns, 1, "beta's entry with the same id still runs")
    check(#Log.module("alpha"):recent(100, "site=alpha.menu.run:same") >= 1, "alpha's faults are in alpha's log")
end

-- An entry that shows what it is about while it is pointed at: highlight(ctx, on), guarded ---------------------------------------------
do
    local m = open(0)
    local states = {}
    Menu.fill(m, {
        { id = "h", label = "H", icon = "info", highlight = function(ctx, on) states[#states + 1] = tostring(on) .. ":" .. ctx.player:getPlayerNum() end, run = function() end },
        { id = "bad", label = "Bad", icon = "lock", highlight = function() error("boom") end, run = function() end },
    }, { playerIndex = 0 })
    m:highlight(m.options[1], true)
    m:highlight(m.options[1], false)
    eq(table.concat(states, ","), "true:0,false:0", "the entry hears when it is pointed at and left, with the menu's player")
    m:highlight(m.options[2], true)
    S.check(true, "a failing highlight never reaches the game")
end

-- Editing a menu the game built: remove, resize, submenu, args, walk ------------------------------------------------------------------------
do
    local m = open(0)
    local seenSub
    Menu.fill(m, {
        { id = "p", label = "P", icon = "switch", children = function() return { { id = "q", label = "Q", icon = "info", run = function() end } } end },
        { id = "r", label = "R", icon = "walk", run = function() end },
    }, { playerIndex = 0 })
    local withSub = m.options[1]
    check(Menu.submenu(m, withSub) == m:getSubMenu(withSub.subOption), "submenu gives the submenu an option opens")
    eq(Menu.submenu(m, m.options[2]), nil, "and nil for a plain option")
    local fake = { target = "t", param1 = "a", param3 = "c" }
    local values = Menu.args(fake)
    eq(values[1], "t", "args starts with the target") eq(values[2], "a", "then param1") eq(values[4], "c", "param3 is the fourth") eq(values[3], nil, "a hole stays nil")
    local visited = {}
    Menu.walk(m, function(menu, index, option, depth) visited[#visited + 1] = option.name .. ":" .. index .. ":" .. depth end)
    eq(table.concat(visited, ","), "R:2:1,Q:1:2,P:1:1", "walk goes last option first, an option's submenu before the option")
    Menu.remove(m, 1)
    eq(#m.options, 1, "remove takes the option out") eq(m.options[1].name, "R", "the right one") eq(m.options[1].id, 1, "and renumbers the rest")
    Menu.resize(m)
end
-- Textures that are Java objects (userdata, methods through the metatable) are compared by their own name: one picture used twice in
-- a menu is kept by the first option and the next takes a free ladder step; distinct pictures are all kept.
if newproxy then
    local function picture(name)
        local u = newproxy(true)
        getmetatable(u).__index = { getName = function() return name end }
        return u
    end
    local m = open(0)
    Menu.fill(m, {
        { label = "One", icon = picture("Jar_A"), run = function() end },
        { label = "Two", icon = picture("Jar_B"), run = function() end },
        { label = "Again", icon = picture("Jar_A"), run = function() end },
    }, { playerIndex = 0 })
    eq(textureName(m.options[1]), "Jar_A", "the first keeps its picture")
    eq(textureName(m.options[2]), "Jar_B", "a different one keeps its own")
    check(textureName(m.options[3]) ~= "Jar_A" and textureName(m.options[3]) ~= nil, "a repeated one takes a free ladder step, not the picture again")
    iconsOk(m, "userdata textures")
end
-- The game's single-menu mode: a submenu has, on top of its own options, one to go back to each ancestor. The game adds them when it
-- first needs them, after the options here were given their icons, and gives them none: every option, ancestors included, must still
-- have an icon, and no two of one menu share one ----------------------------------------------------------------------------------
do
    -- What the game does when it draws or a controller moves in: every submenu asks for its default options.
    local function touch(m)
        for _, option in ipairs(m.options) do
            if option.subOption then
                local sub = m:getSubMenu(option.subOption)
                sub:getDefaultOptionCount()
                touch(sub)
            end
        end
    end
    local function defaults(m)
        local n = 0
        for _, option in ipairs(m.options) do if option.isDefaultOption then n = n + 1 end end
        return n
    end
    local function many(count, prefix)
        local list = {}
        for i = 1, count do list[i] = { id = prefix .. i, label = prefix .. " " .. i, run = function() end } end
        return list
    end
    D.singleMenu(true)
    -- Nested submenus, a child that asks for the icon the ancestors take, and enough entries to overflow.
    menu = open(0)
    Menu.fill(menu, {
        { id = "a", label = "A", icon = "walk", children = function() return {
            { id = "a1", label = "A1", icon = "back", run = function() end },
            { id = "a2", label = "A2", icon = "info", children = function() return many(3, "deep") end },
            { id = "a3", label = "A3", icon = "back", run = function() end } } end },
        { id = "b", label = "B", icon = "walk", run = function() end },
        { id = "c", label = "C", children = function() return many(60, "n") end },
    }, { playerIndex = 0 })
    touch(menu)
    iconsOk(menu, "single menu")
    local a = menu:getSubMenu(menu.options[1].subOption)
    eq(defaults(a), 1, "a submenu has its one ancestor option")
    local deep = a:getSubMenu(a.options[3].subOption)
    eq(defaults(deep), 2, "the one below has two")
    local labels = {}
    walk(menu, function(_, option) if not option.isDefaultOption then labels[option.name] = true end end)
    for i = 1, 60 do check(labels["n " .. i], "entry " .. i .. " of 60 in a submenu is reachable in single-menu mode") end
    check(labels["More..."], "and the overflow went into More")
    walk(menu, function(m, option) check(m.numOptions - 1 <= #Menu.ladder + 4, "a menu holds about as many options as it has icons") end)
    -- A lazily filled submenu: its ancestors are there while it works, and after it is filled.
    D.reset_all()
    D.singleMenu(true)
    menu = open(0)
    Menu.fill(menu, { { id = "z", label = "Lazy", icon = "walk", job = function() return function() return true end, { 1 } end,
        children = function() return many(30, "l") end } }, { playerIndex = 0 })
    local lazyOption = menu.options[1]
    local lazySub = menu:getSubMenu(lazyOption.subOption)
    touch(menu)
    iconsOk(menu, "lazy submenu before it is filled")
    menu:highlight(lazyOption, true)
    for _ = 1, 4 do frame() end
    touch(menu)
    iconsOk(menu, "lazy submenu filled")
    eq(defaults(lazySub), 1, "the filled submenu has its ancestor option")
    local seen = {}
    walk(menu, function(_, option) seen[option.name] = true end)
    for i = 1, 30 do check(seen["l " .. i], "lazy entry " .. i .. " is reachable") end
    -- A shared root (Menu.root) the same.
    D.reset_all()
    D.singleMenu(true)
    menu = open(0)
    Menu.root(menu, { id = "r", label = "Root", icon = "settings" }, many(40, "r"), { playerIndex = 0 })
    touch(menu)
    iconsOk(menu, "root")
    D.singleMenu(false)
end

-- `when` is asked before the label: a label that reads what only an applying entry can rely on never runs for one that does not ---------
do
    D.reset_all()
    local asked = {}
    menu = open(0)
    local list = {
        { id = "w", label = function(ctx) asked[#asked + 1] = "w" return ctx.target.name end, icon = "info",
            when = function(ctx) return ctx.target ~= nil end, run = function() end },
        { id = "p", label = function(ctx) asked[#asked + 1] = "p" return ctx.target.name end, icon = "walk",
            when = function(ctx) return ctx.target ~= nil end, children = function(ctx) return { { id = "q", label = "Q", icon = "stop", run = function() end } } end },
        { id = "ok", label = "Fine", icon = "settings", run = function() end },
    }
    eq(Menu.fill(menu, list, { playerIndex = 0 }), 1, "only the entry that applies is added")
    eq(#asked, 0, "the labels of entries that do not apply are not asked for")
    eq(#Log.module("core"):recent(100, "menu.value"), 0, "so no fault is logged for them")
    D.reset_all()
    menu = open(0)
    eq(Menu.fill(menu, list, { playerIndex = 0, target = { name = "Barrel" } }), 3, "with a target all three apply")
    eq(table.concat(asked, ","), "w,p", "and each label is asked for once")
    eq(D.optionNames(menu)[1], "Barrel", "the label is read from the target")
end

-- One picture in several tints is several icons (the tiers of a moodle); the same picture in the same tint is taken -------
do
    D.reset_all()
    menu = open(0)
    local mat = Theme.game("Mood_Bored")
    local red, blue = { r = 1, g = 0, b = 0 }, { r = 0, g = 0, b = 1 }
    Menu.fill(menu, {
        { id = "a", label = "Tier I", icon = mat, tint = red, run = function() end },
        { id = "b", label = "Tier II", icon = mat, tint = blue, run = function() end },
        { id = "c", label = "Tier II again", icon = mat, tint = function() return { r = 0, g = 0, b = 1 } end, run = function() end },
        { id = "d", label = "Plain", icon = mat, run = function() end },
    }, { playerIndex = 0 })
    local o = menu.options
    eq(textureName(o[1]), "Mood_Bored", "the picture") check(o[1].color == red, "in its tint")
    eq(textureName(o[2]), "Mood_Bored", "the same picture in another tint is another icon") check(o[2].color == blue, "drawn in that tint")
    check(textureName(o[3]) ~= "Mood_Bored" and o[3].color == nil, "the same picture in the same tint takes a ladder step, drawn as it is")
    eq(textureName(o[4]), "Mood_Bored", "untinted, the picture is not yet taken") check(o[4].color == nil, "and has no tint")
end

S.pass("menu: own context per fill, greyed entries, overflow, controller, hidden menu, per-module sites")
