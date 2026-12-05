-- Nothing in the module's UI pauses the game or changes its speed: "having open windows should NOT be cause for pause". The map, the
-- dock, the search field, a dialog and a menu are ordinary elements in the UI manager. The sources of MAP/UI/*.lua (and the rest of the
-- module) are read for the calls that would: the game's own modal dialogs and text boxes reset the game speed when they close and show
-- the paused message, so the module asks its questions with the core's dialogs (Kit.ask, confirm, choose, tell), which touch nothing.
-- (What the UI does when it runs is checked in ui_menus: no speed control is reached and no paused message is shown.)
--   lua5.1 tests/map/ui_no_pause.lua
local T = loadTest and loadTest("map/lib.lua") or dofile("tests/map/lib.lua")
if T.plain("reads the module's source files") == false then return end
local test, eq = T.test, T.eq

local ROOT = "mods/SecondNature/common/media/lua/client/SecondNature/Map/"
-- Calls and classes that pause the game, change its speed, show its paused message, or open the game's modal dialogs (which do).
local BANNED = { "SetCurrentGameSpeed", "setShowPausedMessage", "getSpeedControls", "setPaused", "setMultiplier", "ISModalDialog", "ISTextBox",
    "setGameSpeed", "pauseGame", "togglePause" }

local function files(dir)
    local out = {}
    local list = assert(io.popen('ls "' .. ROOT .. dir .. '"*.lua'))
    for path in list:lines() do out[#out + 1] = path end
    list:close()
    return out
end
-- The code of a file without its comments and strings' content: a mention in a comment is not a call.
local function code(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    return (string.gsub(source, "%-%-[^\n]*", ""))
end

local function scan(paths)
    for _, path in ipairs(paths) do
        local text = code(path)
        for _, word in ipairs(BANNED) do
            assert(not string.find(text, word, 1, true), path .. " must not use " .. word .. ": no UI element is a cause for pause")
        end
    end
end

test("no file of the module's UI pauses the game or changes its speed", function()
    local paths = files("UI/")
    assert(#paths >= 10, "the UI files were found: " .. #paths)
    scan(paths)
end)

test("nor does any other file of the module", function()
    local paths = files("")
    for _, path in ipairs(files("Game/")) do paths[#paths + 1] = path end
    assert(#paths >= 30, "the module's files were found: " .. #paths)
    scan(paths)
end)

test("the scan finds what it looks for", function()
    local path = os.tmpname()
    local file = assert(io.open(path, "w"))
    file:write("local x = 1 -- SetCurrentGameSpeed(0) only in a comment\nUIManager.getSpeedControls():SetCurrentGameSpeed(1)\n")
    file:close()
    local ok = pcall(scan, { path })
    os.remove(path)
    eq(ok, false, "a call to the game's speed controls is found")
    path = os.tmpname()
    file = assert(io.open(path, "w"))
    file:write("local x = 1 -- SetCurrentGameSpeed(0) only in a comment\n")
    file:close()
    ok = pcall(scan, { path })
    os.remove(path)
    eq(ok, true, "a comment is not a call")
end)

T.finish()
