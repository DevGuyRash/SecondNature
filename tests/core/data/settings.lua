-- Data/Settings over the game's own Mod Options code (client/PZAPI/ModOptions.lua, given as the game's media folder; a port
-- of its save and load without it) and the real Hooks and Body. Expected lines are what the game's own save writes; expected
-- values are worked by hand from the contract (docs/core/index.md, Data).
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = S.load("core/body/double.lua")
local P = S.load("core/data/pzapi.lua")
local eq, check = S.eq, S.check
local game = S.game()
local stock = P.install(game)
local events = S.events({ "OnKeyPressed" })

S.fresh "SecondNature/Core/Runtime/Log"
S.fresh "SecondNature/Core/Runtime/Hooks"
S.fresh "SecondNature/Core/Body/Body"
local Settings = S.fresh "SecondNature/Core/Data/Settings"

local function lines() return game.lines("ModOptions.ini") end
local function stored(line) for _, l in ipairs(lines()) do if l:find(line, 1, true) then return true end end return false end

local fired = {}
local decls = {
    { id = "alpha", title = "Alpha", about = "About alpha.", settings = {
        { id = "enabled", kind = "tick", default = true, label = "Enabled", tooltip = "Whether." },
        { id = "off", kind = "tick", default = false, label = "Off by default" },
        { id = "radius", kind = "slider", default = 10, range = { 2, 30, 1 }, label = "Radius", tooltip = "Tiles." },
        { id = "mode", kind = "combo", default = "mid", label = "Mode", tooltip = "How.", choices = {
            { name = "low", label = "Low one" }, { name = "mid", label = "Middle one", text = "Middle 50 percent" }, "high" } },
        { id = "open", kind = "key", default = 0, label = "Open", tooltip = "A key." },
        { id = "note", kind = "text", default = "hello", label = "Note" },
        { id = "go", kind = "button", label = "Go", tooltip = "Does it.", action = function() fired[#fired + 1] = "go" end },
    } },
    { id = "beta", title = "Beta" },
}
Settings.register(decls)

-- The page ------------------------------------------------------------------------------------------------------------
local pages = PZAPI.ModOptions.Data
eq(#pages, 1, "one page")
local page = pages[1]
eq(page.modOptionsID, "SecondNature", "its id")
eq(page.name, "Second Nature", "its title")
local kinds = {}
for _, item in ipairs(page.data) do kinds[#kinds + 1] = item.type .. ":" .. tostring(item.id or item.name or item.text and "d") end
eq(table.concat(kinds, ","), table.concat({ "description:d", "tickbox:modules.alpha", "tickbox:modules.beta", "title:Alpha",
    "description:d", "tickbox:alpha.enabled", "tickbox:alpha.off", "slider:alpha.radius", "combobox:alpha.mode", "keybind:alpha.open",
    "textentry:alpha.note", "button:alpha.go", "title:Beta" }, ","), "switches first, then a titled section per module")
local alpha = page.dict["modules.alpha"]
eq(alpha.name, "Alpha", "a switch is labelled by the module's title")
eq(alpha.value, true, "on by default")
check(alpha.tooltip:find("next world", 1, true), "and says the change applies to the next world loaded")
eq(page.dict["alpha.radius"].min, 2, "slider range")
eq(page.dict["alpha.radius"].max, 30, "slider range")
eq(page.dict["alpha.radius"].step, 1, "slider step")
eq(table.concat(page.dict["alpha.mode"].values, "|"), "Low one|Middle 50 percent|high", "a combo lists its texts in order")
eq(page.dict["alpha.mode"].selected, 2, "its default is a position")
eq(page.dict["alpha.note"].value, "hello", "text default")
page.dict["alpha.go"].onclick()
eq(fired[1], "go", "a button runs its action")
Settings.register(decls)
eq(#page.data, 13, "registering again adds nothing")
Settings.register({ { id = "gamma", title = "Gamma", settings = { { id = "x", kind = "tick", default = true, label = "X" } } } })
eq(page.dict["modules.gamma"].name, "Gamma", "a module declared later is added")
eq(page.data[#page.data].id, "gamma.x", "after the others")

-- Values --------------------------------------------------------------------------------------------------------------
eq(Settings.get("modules.alpha"), true, "a module is on by default")
eq(Settings.get("alpha.enabled"), true, "defaults")
eq(Settings.get("alpha.off"), false, "defaults")
eq(Settings.get("alpha.radius"), 10, "defaults")
eq(Settings.get("alpha.mode"), "mid", "a combo is its choice name, not a position")
eq(Settings.index("alpha.mode"), 2, "and its position is there for a window's menu")
eq(Settings.get("alpha.open"), 0, "no key")
eq(Settings.get("alpha.note"), "hello", "text")
eq(Settings.get("alpha.go"), nil, "a button has no value")
eq(Settings.get("alpha.nothing"), nil, "an id that is not there is nil")
eq(Settings.choices("alpha.mode")[3].name, "high", "a plain string is its own name")
eq(Settings.choices("alpha.mode")[1].label, "Low one", "choices keep their labels")

check(Settings.set("alpha.mode", "high"), "a combo is set by name")
eq(Settings.get("alpha.mode"), "high", "read back by name")
eq(page.dict["alpha.mode"].selected, 3, "the game stores the position")
check(stored("combobox|SecondNature|alpha.mode|3"), "and saved it so (the game's own save line)")
eq(Settings.set("alpha.mode", "high"), false, "the same value changes nothing")
eq(Settings.set("alpha.mode", "nope"), false, "a name that is not a choice is refused")
eq(Settings.set("alpha.mode", 2), false, "a position is not a name")
eq(Settings.set("alpha.radius", 31), false, "a slider outside its range is refused")
eq(Settings.set("alpha.radius", "5"), false, "and a string")
check(Settings.set("alpha.radius", 12), "a slider in range")
check(stored("slider|SecondNature|alpha.radius|12"), "saved")
check(Settings.set("modules.beta", false), "a module is switched off")
eq(Settings.get("modules.beta"), false, "read back")
check(stored("tickbox|SecondNature|modules.beta|false"), "saved")
eq(Settings.set("alpha.open", -1), false, "a key code below 0")
eq(Settings.set("alpha.open", 1.5), false, "or not whole")
check(Settings.set("alpha.open", 57), "a key")
check(stored("keybind|SecondNature|alpha.open|57"), "saved")
check(Settings.set("alpha.note", "bye"), "text")
eq(Settings.set("alpha.go", 1), false, "a button takes nothing")
page.dict["alpha.off"].isEnabled = false
eq(Settings.set("alpha.off", true), false, "a disabled option is left alone")
page.dict["alpha.off"].isEnabled = true

-- What is stored that does not fit gives the default (and a combo's index says so).
page.dict["alpha.mode"]:setValue(9)
eq(Settings.get("alpha.mode"), "mid", "an out of range position gives the default")
eq(Settings.index("alpha.mode"), nil, "and has no position")
page.dict["alpha.mode"]:setValue(1.5)
eq(Settings.get("alpha.mode"), "mid", "a fractional position")
page.dict["alpha.mode"]:setValue("x")
eq(Settings.get("alpha.mode"), "mid", "text")
page.dict["alpha.mode"]:setValue(3)
page.dict["alpha.radius"]:setValue(500)
eq(Settings.get("alpha.radius"), 30, "a slider value past its range is held to it")
page.dict["alpha.radius"]:setValue(12)
page.dict["alpha.enabled"]:setValue(nil)
eq(Settings.get("alpha.enabled"), true, "a tick box that holds nothing gives its default")
page.dict["alpha.enabled"]:setValue(true)

-- Overrides -----------------------------------------------------------------------------------------------------------
check(Settings.override("alpha.mode", "low"), "override by name")
eq(Settings.get("alpha.mode"), "low", "an override wins")
eq(page.dict["alpha.mode"].selected, 3, "and stores nothing")
eq(Settings.override("alpha.mode", "none"), false, "an override must fit")
eq(Settings.get("alpha.mode"), "low", "a refused one changes nothing")
check(Settings.override("alpha.mode", nil), "nil takes it away")
eq(Settings.get("alpha.mode"), "high", "back to what is stored")
check(Settings.override("alpha.off", true), "a tick box")
eq(Settings.get("alpha.off"), true, "wins")
check(Settings.override("alpha.off", nil), "cleared")
eq(Settings.override("alpha.go", true), false, "a button has none")
eq(Settings.override("alpha.unknown", true), false, "nor an id that is not there")
check(Settings.override("alpha.open", 30), "a key")
eq(Settings.key("alpha.open"), 30, "key honours it")
Settings.override("alpha.open", nil)

-- A round trip through the game's own save and load -------------------------------------------------------------------
page.dict["alpha.mode"]:setValue(1)
page.dict["alpha.radius"]:setValue(3)
page.dict["alpha.open"]:setValue(0)
PZAPI.ModOptions:load()
eq(Settings.get("alpha.mode"), "high", "the game's load brings the saved values back: combo")
eq(Settings.get("alpha.radius"), 12, "slider")
eq(Settings.key("alpha.open"), 57, "key")
eq(Settings.get("alpha.note"), "bye", "text")
eq(Settings.get("modules.beta"), false, "switch")
check(Settings.save(), "saving again")

-- A page the game does not know is written back with its line breaks ----------------------------------------------------
game.files["ModOptions.ini"] = "tickbox|OtherMod|a|true\r\ncombobox|OtherMod|b|2\r\n" .. game.files["ModOptions.ini"]
PZAPI.ModOptions:load()
eq(#PZAPI.ModOptions.OtherOptions, 2, "the game keeps another page's lines apart")
check(Settings.save(), "save")
local text = game.files["ModOptions.ini"]
check(text:find("tickbox|OtherMod|a|true\r\ncombobox|OtherMod|b|2\r\n", 1, true), "they are written back whole, one to a line")
eq(PZAPI.ModOptions.OtherOptions[1], "tickbox|OtherMod|a|true", "and the registry is left as it was")

-- Keys: dispatch per player, through Hooks ----------------------------------------------------------------------------
local pressed = {}
local Hooks = require "SecondNature/Core/Runtime/Hooks"
check(Settings.onKey("alpha.open", function(body, key) pressed[#pressed + 1] = { body.num, key } end), "a key handler")
eq(Settings.onKey("alpha.radius", function() end), false, "only a key option takes one")
local players = { [0] = D.player({ num = 0, pad = 0 }), [1] = D.player({ num = 1 }) }
getNumActivePlayers = function() return D.int(2) end
getSpecificPlayer = function(n) return players[n] end
events.fire("OnKeyPressed", 57)
eq(#pressed, 1, "the key fires it")
eq(pressed[1][1], 1, "with the body of the player the keyboard belongs to: player 0 holds a controller")
eq(pressed[1][2], 57, "and the key")
events.fire("OnKeyPressed", 58)
events.fire("OnKeyPressed", 0)
eq(#pressed, 1, "another key, and key 0, do nothing")
players = { [0] = D.player({ num = 0 }), [1] = D.player({ num = 1 }) }
events.fire("OnKeyPressed", 57)
eq(pressed[2][1], 0, "with nobody on a controller, player 0")
getCore = function() return { isDoingTextEntry = function() return true end } end
events.fire("OnKeyPressed", 57)
eq(#pressed, 2, "nothing while typing")
getCore = nil
Settings.set("alpha.open", 0)
events.fire("OnKeyPressed", 57)
events.fire("OnKeyPressed", 0)
eq(#pressed, 2, "a key that is no longer set does nothing, and the unset key never fires")
local custom = 0
Settings.onKey("alpha.open", function() custom = custom + 1 end, { key = function() return 41 end })
events.fire("OnKeyPressed", 41)
eq(custom, 1, "a module that resolves its own key supplies it")
Hooks.off("alpha")
events.fire("OnKeyPressed", 41)
eq(custom, 1, "a module that is off gets no key")

-- What is on the disk -------------------------------------------------------------------------------------------------------
Settings.set("alpha.radius", 13)
local disk = Settings.onDisk({ "alpha.radius", "alpha.mode", "alpha.open" })
check(disk["alpha.radius"] and disk["alpha.mode"], "an option whose value the file holds says so")
page.dict["alpha.radius"]:setValue(14)
eq(Settings.onDisk({ "alpha.radius" })["alpha.radius"], false, "a value that is only in memory is not on the disk")
game.broken = "ModOptions"
Settings.set("alpha.radius", 15)
eq(Settings.onDisk({ "alpha.radius" })["alpha.radius"], false, "nor one the game could not write")
game.broken = nil
Settings.save()
eq(Settings.onDisk({ "alpha.radius" })["alpha.radius"], true, "until it is")
eq(Settings.index("alpha.mode"), 3, "(the position in force)")
Settings.override("alpha.mode", "low")
eq(Settings.index("alpha.mode"), 1, "an override is the position in force too")
Settings.override("alpha.mode", nil)

-- A key binding carried over keeps its alternate key and modifiers ------------------------------------------------------------
check(Settings.setExtra("alpha.open", { alt = 34, ctrl = true }), "extras are stored")
Settings.set("alpha.open", 33)
local seenKeys, ctrlDown = {}, false
function isCtrlKeyDown() return ctrlDown end
Hooks.enable("alpha")
Settings.onKey("alpha.open", function(_, key) seenKeys[#seenKeys + 1] = key end)
players = { [0] = D.player({ num = 0 }) }
events.fire("OnKeyPressed", 33)
eq(#seenKeys, 0, "the binding asks for Ctrl: the key alone is not it")
ctrlDown = true
events.fire("OnKeyPressed", 33)
events.fire("OnKeyPressed", 34)
eq(table.concat(seenKeys, ","), "33,34", "with Ctrl, the key and its alternate are")
Settings.set("alpha.open", 0)
events.fire("OnKeyPressed", 34)
eq(#seenKeys, 3, "unbound (0) with an alternate: the alternate still works")
check(Settings.setExtra("alpha.open", nil), "and are taken away")
events.fire("OnKeyPressed", 34)
eq(#seenKeys, 3, "unbound is unbound")
isCtrlKeyDown = nil

-- A module that is switched off, or whose former mod is enabled, has no section and no keys on the page ------------------------
PZAPI.ModOptions.Data, PZAPI.ModOptions.Dict, PZAPI.ModOptions.OtherOptions = {}, {}, {}
game.files["ModOptions.ini"] = "tickbox|SecondNature|modules.beta|false\r\ntickbox|SecondNature|beta.on|false\r\n"
    .. "keybind|SecondNature|beta.key|44\r\ntickbox|SecondNature|modules.alpha|true\r\n"
package.loaded["SecondNature/Core/Data/Settings"] = nil
Settings = require "SecondNature/Core/Data/Settings"
local both = { { id = "alpha", title = "Alpha", settings = { { id = "x", kind = "tick", default = true, label = "X" } } },
    { id = "beta", title = "Beta", settings = { { id = "on", kind = "tick", default = true, label = "On" },
        { id = "key", kind = "key", default = 0, label = "Key" } } },
    { id = "gamma", title = "Gamma", settings = { { id = "g", kind = "key", default = 0, label = "G" } } } }
Settings.register(both, { conflict = function(id) if id == "gamma" then return "FormerGamma" end end })
local hiddenPage = PZAPI.ModOptions:getOptions("SecondNature")
check(hiddenPage.dict["modules.beta"] and hiddenPage.dict["modules.gamma"], "every module keeps its switch")
eq(hiddenPage.dict["beta.on"], nil, "a module switched off in the file has no options on the page")
eq(hiddenPage.dict["beta.key"], nil, "and its key is not among the game's keys")
eq(hiddenPage.dict["gamma.g"], nil, "nor is one whose former mod is enabled")
check(hiddenPage.dict["alpha.x"], "a module that is on does")
local titles = {}
for _, item in ipairs(hiddenPage.data) do if item.type == "title" then titles[#titles + 1] = item.name end end
eq(table.concat(titles, ","), "Alpha", "only its section is titled")
PZAPI.ModOptions:load()
eq(Settings.get("modules.beta"), false, "the switch is read from the file")
-- The game's own save (not ours) keeps the hidden module's saved lines, each on a line of its own.
PZAPI.ModOptions:save()
local saved = game.files["ModOptions.ini"]
check(saved:find("tickbox|SecondNature|beta.on|false\r\n", 1, true) and saved:find("keybind|SecondNature|beta.key|44\r\n", 1, true),
    "the saved values of a module that is off are still in the file, whole")

-- Without the page (a build without Mod Options): values live in memory ---------------------------------------------------
PZAPI = nil
package.loaded["SecondNature/Core/Data/Settings"] = nil
local Plain = require "SecondNature/Core/Data/Settings"
Plain.register({ { id = "solo", title = "Solo", settings = { { id = "n", kind = "slider", default = 5, range = { 1, 9, 1 } },
    { id = "m", kind = "combo", choices = { "a", "b" } } } } })
eq(Plain.get("solo.n"), 5, "no page: the default")
check(Plain.set("solo.n", 7), "can be set")
eq(Plain.get("solo.n"), 7, "and is kept for the session")
eq(Plain.get("solo.m"), "a", "a combo with no default is its first choice")
Plain.set("solo.m", "b")
eq(Plain.index("solo.m"), 2, "position")
eq(Plain.get("modules.solo"), true, "a switch is on")

S.pass("core/data/settings" .. (stock and " (the game's own Mod Options code)" or ""))
