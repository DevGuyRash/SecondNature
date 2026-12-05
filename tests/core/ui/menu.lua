-- UI/Menu over the context-menu double that behaves like the game's ISContextMenu (one object per player, a pool of
-- options wiped when reused, sub menus from a pool). What is checked is what a player meets: which options appear, the
-- icon of each, what choosing one calls and with whose player, and what a lazy submenu shows while it is worked out.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local game = S.game()
local D = S.load("core/ui/doubles.lua")
local check, eq = S.check, S.eq
local clock = S.clock(5000)
local Log = S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Clock"
local Work = S.fresh "SecondNature/Core/Runtime/Work"
S.fresh "SecondNature/Core/UI/Theme"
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
for _ = 1, 10 do Work.tick(15, 4) end
eq(steps, 3, "the step ran until it said it was finished")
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
for _ = 1, 3 do Work.tick(15, 4) end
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
for _ = 1, 10 do Work.tick(15, 4) end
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
