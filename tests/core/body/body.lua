-- Body/Body against doubles that answer as the game does: Java Integers for the player number and the player count,
-- getSpecificPlayer by index, JoypadState.players behind getJoypadData. Expected values are worked out by hand.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local D = (loadTest and loadTest("core/body/double.lua")) or assert(loadfile("tests/core/body/double.lua"))()
local eq, check = S.eq, S.check

local Body = S.fresh "SecondNature/Core/Body/Body"

-- of: one record per character object, with the facts read once -----------------------------------------------------
eq(Body.of(nil), nil, "no character, no body")
local alice = D.player({ num = 2 })
local body = Body.of(alice)
eq(body.character, alice, "the body keeps its character")
eq(body.num, 2, "a Java Integer player number becomes a Lua number")
eq(type(body.num), "number", "and is a number")
eq(body.isLocal, true, "a local player is local")
eq(Body.of(alice), body, "the same character gets the same record")
check(Body.of(D.player({ num = 3 })) ~= body, "a different character object gets its own record")
eq(Body.of(D.player({ localPlayer = false })).isLocal, false, "a remote player is not local")
body.presence = { input = 5 }
eq(Body.of(alice).presence.input, 5, "per-character state hung on the body stays")

-- Kahlua's weak tables are not weak, so records are dropped on purpose --------------------------------------------------
local died = D.player({ num = 1 })
local diedBody = Body.of(died)
Body.forget(died)
check(Body.of(died) ~= diedBody, "a forgotten character gets a fresh record if it is asked for again")
local respawn = D.player({ num = 1 })
local respawnBody = Body.of(respawn)
check(respawnBody ~= diedBody, "a new character on the same local player number is its own body")
eq(Body.of(respawn), respawnBody, "and keeps its record")
Body.of(died)
check(Body.of(respawn) ~= respawnBody, "a character that takes a local player number drops the one that held it")
local remoteA, remoteB = D.player({ num = 9, localPlayer = false }), D.player({ num = 9, localPlayer = false })
check(Body.of(remoteA) ~= Body.of(remoteB), "remote players are not replaced by number")
eq(Body.of(remoteA), Body.of(remoteA), "and keep their own record")
local kept = Body.of(alice)
Body.clear()
check(Body.of(alice) ~= kept, "clear drops every record (world teardown)")
body = Body.of(alice)

-- the character's parts -------------------------------------------------------------------------------------------
local pack = { id = "inventory" }
alice.s.inventory = pack
eq(body:inventory(), pack, "inventory is the character's")
check(body:square() ~= nil, "square is the character's current square")
eq(Body.of(D.player({ noSquare = true })):square(), nil, "no square is nil, not an error")
eq(body:loot(), nil, "no loot pane before the game builds it")
local seen
function getPlayerLoot(index) seen = index; return { pane = index } end
eq(body:loot().pane, 2, "the loot pane is the game's for this player number")
eq(seen, 2, "asked with a Lua number")
getPlayerLoot = nil
eq(body:queue(), nil, "no queue before the game's queue class exists")
D.stockQueue()
eq(body:queue(), ISTimedActionQueue.getTimedActionQueue(alice), "the queue is the game's queue of this character")

-- owner keys come from Data/Owner when it is wired ----------------------------------------------------------------
eq(body:keys(), nil, "no resolver, no keys")
Body.keys(function(character) return { world = "w", character = character == alice and "a" or "?" } end)
eq(body:keys().character, "a", "the resolver is asked with the character")
local first = body:keys()
Body.keys(function() return { other = true } end)
eq(body:keys(), first, "found once, kept")
Body.keys(nil)

-- locals ---------------------------------------------------------------------------------------------------------
local players = { [0] = D.player({ num = 0 }), [1] = nil, [2] = D.player({ num = 2 }) }
getNumActivePlayers = function() return D.int(3) end
getSpecificPlayer = function(index) return players[index] end
local nums = {}
for each in Body.locals() do nums[#nums + 1] = each.num end
eq(table.concat(nums, ","), "0,2", "locals walks 0..count-1 and skips a missing player")
getNumActivePlayers = function() return D.int(0) end
local count = 0
for _ in Body.locals() do count = count + 1 end
eq(count, 0, "no active players, nothing to walk")
getNumActivePlayers = nil
for _ in Body.locals() do count = count + 1 end
eq(count, 0, "no game call, nothing to walk")

-- fromInput: the keyboard belongs to the first player no controller steers -------------------------------------------
getNumActivePlayers = function() return D.int(2) end
players = { [0] = D.player({ num = 0, pad = 0 }), [1] = D.player({ num = 1 }) }
eq(Body.fromInput().num, 1, "player 0 holds a controller: the keyboard is the next player's")
players = { [0] = D.player({ num = 0 }), [1] = D.player({ num = 1 }) }
eq(Body.fromInput().num, 0, "nobody on a controller: player 0 has the keyboard")
players = { [0] = D.player({ num = 0, pad = 1 }), [1] = D.player({ num = 1, pad = 2 }) }
eq(Body.fromInput().num, 0, "everybody on a controller: player 0, whose screen the mouse is over")
-- JoypadState.players, read through getJoypadData, is what the game itself consults.
players = { [0] = D.player({ num = 0 }), [1] = D.player({ num = 1 }) }
getJoypadData = function(index) if index == 0 then return { id = 0 } end end
eq(Body.fromInput().num, 1, "a joypad record for player 0 hands the keyboard on, even if the character does not say")
getJoypadData = nil
players = {}
eq(Body.fromInput(), nil, "no players, no body")
-- onPad: the character's own pad, or a joypad record, says a player is on a controller.
players = { [0] = D.player({ num = 0 }), [1] = D.player({ num = 1, pad = 2 }) }
eq(Body.onPad(players[0], 0), false, "no pad, no record: the keyboard player")
eq(Body.onPad(players[1], 1), true, "a character with a pad is on a controller")
getJoypadData = function(index) if index == 0 then return { id = 0 } end end
eq(Body.onPad(players[0], 0), true, "a joypad record says so too")
getJoypadData = nil
players = {}
getNumActivePlayers, getSpecificPlayer = nil, nil
eq(Body.fromInput(), nil, "no game, no body")

S.pass("core/body/body")
