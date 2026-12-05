-- Shared helpers for the core suites. Runs in lua5.1 from the repo root and in the game's Kahlua
-- (KahluaCheck provides loadTest and require). A suite starts with:
--   local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local S = {}
local realPrint = print

if package and package.path and package.path ~= "" then
    package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path
end

-- A failed check stops the suite with the message: the exit status (plain Lua) or the exception (Kahlua) says so.
function S.check(condition, message)
    if not condition then error(message or "check failed", 2) end
end

function S.eq(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

-- Lists equal element by element, same length.
function S.same(actual, expected, message)
    S.eq(#actual, #expected, tostring(message) .. " (length)")
    for i = 1, #expected do S.eq(actual[i], expected[i], tostring(message) .. " [" .. i .. "]") end
end

function S.pass(text) realPrint("PASS " .. text) end

-- A fresh copy of a module, so module-level state starts empty.
function S.fresh(name)
    package.loaded[name] = nil
    return require(name)
end

-- The game's file API as the game behaves at the boundary, read from its Java (LuaManager.GlobalObject):
-- a name with ".." or an extension outside a short list is refused (nil); a writer that is not
-- appending truncates the file when it opens; a reader returns nil from readLine at the end; a
-- reader of a missing file is nil. Option fields add the failures the game does not announce:
--   game.silent: writers open but nothing reaches the disk (a full disk)
--   game.refuse: getFileWriter returns nil
--   game.broken: names with this prefix are refused
function S.game()
    local game = { files = {}, opens = 0, console = {}, now = 1000 }
    local allowed = { txt = true, ini = true }
    local function usable(name)
        if type(name) ~= "string" or name:find("..", 1, true) then return false end
        if game.refuse then return false end
        if game.broken and name:sub(1, #game.broken) == game.broken then return false end
        return allowed[name:match("%.([%w]+)$") or ""] == true
    end
    function getFileWriter(name, createFolders, append)
        if not usable(name) then return nil end
        game.opens = game.opens + 1
        if not append or game.files[name] == nil then
            if not game.silent then game.files[name] = "" end
        end
        local open = true
        return {
            write = function(_, text)
                S.check(open, "write after close")
                if not game.silent then game.files[name] = game.files[name] .. text end
            end,
            close = function() open = false end,
        }
    end
    function getFileReader(name, createIfNull)
        if not usable(name) or game.files[name] == nil then return nil end
        local position, text = 1, game.files[name]
        return {
            readLine = function()
                if position > #text then return nil end
                local stop = text:find("\n", position, true)
                local line = text:sub(position, (stop or #text + 1) - 1)
                position = (stop or #text) + 1
                return line
            end,
            close = function() end,
        }
    end
    function getTimestampMs() return game.now end
    print = function(line) game.console[#game.console + 1] = tostring(line) end
    function game.lines(name)
        local out = {}
        for line in (game.files[name] or ""):gmatch("[^\n]+") do out[#out + 1] = line end
        return out
    end
    return game
end

return S
