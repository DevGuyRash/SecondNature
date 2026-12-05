-- Rejoin: back to the last server with the same account after a countdown.
-- What it remembers, when it waits, what stops it, and the two screens it
-- works from (the menu and the dropped server's screen). Expected values come
-- from the request (0 means at once, default 10 s) and the game's own flow.
package.path = "mods/SecondNature/common/media/lua/client/?.lua;" .. package.path

-- Files, in memory: what getFileWriter writes, getFileReader reads back.
local files = {}
function getFileWriter(name)
    local parts = {}
    return {write = function(_, text) parts[#parts + 1] = text end, close = function() files[name] = table.concat(parts) end}
end
function getFileReader(name)
    local text = files[name]
    if not text then return nil end
    local lines = {}
    for line in text:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    local index = 0
    return {readLine = function() index = index + 1; return lines[index] end, close = function() end}
end
local now = 1000
function getTimestampMs() return now end
local client = false
function isClient() return client end
local savedPlayer = true
function checkSavePlayerExists() return savedPlayer end
function getText(key) return ({UI_Policy_Kick = "You have been kicked from this server.", UI_btn_back = "Back"})[key] or key end
function getCore() return {getScreenWidth = function() return 1920 end, isDoingTextEntry = function() return false end} end
function getTextManager() return {getFontHeight = function() return 16 end, MeasureStringX = function(_, _, t) return #t * 7 end} end
UIFont = {Small = 1}
-- The game's Workshop event: whatever Rejoin registers last is what the game would call.
local workshopListener, connectionListener
Events = {OnFETick = {Add = function() end}, OnGameStart = {Add = function() end},
    OnConnectionStateChanged = {Add = function(fn) connectionListener = fn end},
    OnServerWorkshopItems = {Add = function(fn) workshopListener = fn end}}

local delayIndex, rejoinOn, intervalS, forMinutes, startOn = 3, true, 30, 60, true
local seconds = {0, 5, 10, 15, 30, 60}
package.loaded["SecondNature/Autopilot/Options"] = {autoRejoin = function() return rejoinOn end, rejoinInstallMods = function() return true end,
    rejoinStart = function() return startOn end,
    rejoinDelayMs = function() return seconds[delayIndex] * 1000 end,
    rejoinIntervalMs = function() return intervalS * 1000 end,
    rejoinForMs = function() return forMinutes * 60000 end,
    rejoinForLabel = function() return forMinutes == 0 and "Forever" or forMinutes .. " minutes" end}

-- The game's server list: one server with two accounts, one without its password saved.
local function account(name, saved) return {getUserName = function() return name end, isSavePwd = function() return saved end} end
local alice, bob = account("alice", true), account("bob", false)
local server = {getIp = function() return "10.0.0.5" end, getPort = function() return 16261 end, getName = function() return "Home" end,
    getAccounts = function() local list = {alice, bob} return {size = function() return #list end, get = function(_, i) return list[i + 1] end} end}
function getServerList() return {server} end

-- The game's screens.
local function panel(shown) return {shown = shown, getIsVisible = function(self) return self.shown end, setVisible = function(self, v) self.shown = v end} end
local joins = {}
local multiplayer = panel(false)
function multiplayer:connectToServer(srv, acc)
    joins[#joins + 1] = {server = srv, account = acc}
    ConnectToServer.instance:connect(self, srv:getName(), acc:getUserName(), "hashed", srv:getIp(), "", tostring(srv:getPort()), "", false, false, 1)
end
MainScreen = {instance = panel(true)}
MainScreen.instance.bottomPanel = panel(true)
MainScreen.instance.multiplayer = multiplayer
local connected = {}
ConnectToServer = {instance = panel(false)}
function ConnectToServer:connect(previous, name, user, password, ip, localIP, port) connected[#connected + 1] = {ip = ip, port = port, user = user} end
function ConnectToServer:OnConnected() end
function ConnectToServer:OnConnectionStateChanged() end
function ConnectToServer:OnConnectFailed() end
function ConnectToServer:onBackButton() self.shown = false end
ConnectToServer.instance.connect = function(self, ...) return ConnectToServer.connect(self, ...) end
ConnectToServer.instance.onBackButton = function(self, ...) return ConnectToServer.onBackButton(self, ...) end
ConnectToServer.instance.backBtn = {title = "Abort", getTitle = function(self) return self.title end}
ConnectToServer.instance.connectLabel = {name = ""}
-- The countdown panel: built from the game's panel and buttons, here records what it shows.
ISPanel = {derive = function() local class = {} function class:new() local o = setmetatable({}, {__index = class}) return o end return class end}
function ISPanel.render() end
local shown
ISButton = {new = function(_, _, _, _, _, title, target, onClick)
    return {title = title, onClick = onClick, initialise = function() end, setTitle = function(self, t) self.title = t end,
        setVisible = function(self, v) self.visible = v end, setX = function() end, setY = function() end}
end}
local function panelMethods(p)
    function p:initialise() end
    function p:addChild() end
    function p:setWidth() end
    function p:setHeight() end
    function p:setX() end
    function p:setY() end
    function p:addToUIManager() end
    function p:removeFromUIManager() end
    function p:setVisible(v) self.visibleNow = v end
    function p:bringToTop() shown = self end
end
local realDerive = ISPanel.derive
ISPanel.derive = function(...) local class = realDerive(...) local new = class.new class.new = function(...) local o = new(...) panelMethods(o) return o end return class end

-- Joining or leaving a server reloads all Lua: the game's screens come back
-- as they were (no hook of ours), and so does this module.
local originalConnect, originalOnConnected, originalBack = ConnectToServer.connect, ConnectToServer.OnConnected, ConnectToServer.onBackButton
local originalState, originalFailed = ConnectToServer.OnConnectionStateChanged, ConnectToServer.OnConnectFailed
local Rejoin
local function reload()
    ConnectToServer.connect, ConnectToServer.OnConnected, ConnectToServer.secondNatureRejoin = originalConnect, originalOnConnected, nil
    ConnectToServer.onBackButton = originalBack
    ConnectToServer.OnConnectionStateChanged, ConnectToServer.OnConnectFailed = originalState, originalFailed
    package.loaded["SecondNature/Autopilot/Rejoin"] = nil
    Rejoin = require "SecondNature/Autopilot/Rejoin"
    Rejoin.install()
end
reload()
local function text(line) local out = {} for _, span in ipairs(line or {}) do out[#out + 1] = span[1] end return table.concat(out) end

do
    -- The delay: the chosen one (10 s here, at once when 0); after a try that did
    -- not connect, the retry interval (30 s here), never less than the delay.
    assert(Rejoin.delayMs(0) == 10000 and Rejoin.delayMs(1) == 30000 and Rejoin.delayMs(9) == 30000)
    delayIndex = 1
    assert(Rejoin.delayMs(0) == 0, "0 seconds: at once")
    assert(Rejoin.delayMs(1) == 30000, "but a server that did not answer is not hammered")
    delayIndex, intervalS = 6, 10
    assert(Rejoin.delayMs(0) == 60000 and Rejoin.delayMs(1) == 10000, "Rejoin after first, then Retry every as chosen")
    delayIndex, intervalS = 3, 30
    -- Keep trying for an hour: a streak that began an hour ago is over; Forever never is.
    assert(Rejoin.outOfTime({tries = "4", since = "0"}, 3600000) and not Rejoin.outOfTime({tries = "4", since = "0"}, 3599999))
    forMinutes = 0
    assert(not Rejoin.outOfTime({tries = "400", since = "0"}, 10 ^ 12), "Forever")
    forMinutes = 60
    -- A kick or ban is never rejoined; a server that shut down is.
    assert(Rejoin.refused("You have been kicked from this server."))
    assert(Rejoin.refused("You are banned from this server"))
    assert(not Rejoin.refused("Server shut down safely. Players and map data saved.") and not Rejoin.refused(""))
end
print("PASS the wait: as chosen, 0 at once, longer after failed tries; kicks and bans are never rejoined")

do
    -- A join the player makes is remembered once it connects, though connecting
    -- reloads all Lua in between (only the file carries it across).
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    ConnectToServer.OnConnectionStateChanged(ConnectToServer.instance, "Connected")
    reload()
    Rejoin.connected()
    local data = Rejoin.load()
    assert(data.ip == "10.0.0.5" and data.port == "16261" and data.user == "alice" and data.name == "Home" and not data.pip)
    assert(not files["AutoMindful/rejoin.txt"]:find("x", 1, true) or not files["AutoMindful/rejoin.txt"]:find("=x\n", 1, true), "no password kept")
    -- What it names in the game's list: alice, whose password is saved.
    local target = Rejoin.target(data)
    assert(target and target.account == alice and target.server == server)
    -- Bob, without a saved password: not rejoined, and why.
    local none, why = Rejoin.target({ip = "10.0.0.5", port = "16261", user = "bob"})
    assert(none == nil and why:find("password", 1, true))
    assert(select(2, Rejoin.target({ip = "10.0.0.9", port = "1", user = "alice"})):find("no longer", 1, true))
end
print("PASS the server and account are remembered when a join connects, and found again in the game's list")

do
    -- On the main menu: a countdown, then the game's own connect through its server list.
    joins, connected, now = {}, {}, 1000
    Rejoin.tick()
    assert(text(shown.lines[1]) == "Rejoining Home as alice" and text(shown.lines[2]):find("In 10 s", 1, true), text(shown.lines[2]))
    now = now + 9000
    Rejoin.tick()
    assert(#joins == 0 and text(shown.lines[2]):find("In 1 s", 1, true))
    now = now + 1000
    Rejoin.tick()
    assert(#joins == 1 and joins[1].account == alice and not MainScreen.instance.bottomPanel.shown, "joined as the main menu's Join, then Connect")
    assert(Rejoin.load().tries == "1" and Rejoin.load().pauto == "1", "a try of ours, kept across the reload")
    -- It failed (the server is down): the connect screen waits on Back. Some
    -- failures set no message, but the button says Back: a countdown, longer now.
    ConnectToServer.instance.shown, ConnectToServer.instance.connecting = true, false
    ConnectToServer.instance.backBtn.title = "Back"
    Rejoin.tick()
    assert(text(shown.lines[2]):find("did not connect", 1, true) and text(shown.lines[2]):find("30 s", 1, true), text(shown.lines[2]))
    now = now + 30000
    Rejoin.tick()
    assert(#joins == 2 and not ConnectToServer.instance.shown, "Back pressed, then joined again")
    assert(Rejoin.load().tries == "2")
    -- In the game at last: the tries start again.
    client = true
    Rejoin.inGame()
    assert(Rejoin.load().tries == nil and Rejoin.load().user == "alice")
    client = false
end
print("PASS the menu counts down, joins through the game's list, and retries a failed connect with a longer wait")

do
    -- Cancel: no rejoin this time round. Off in the settings: none at all.
    reload()
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    joins, now = {}, 50000
    Rejoin.tick()
    Rejoin.cancel()
    now = now + 60000
    Rejoin.tick()
    assert(#joins == 0, "cancelled")
    -- Kept across the reload that leaving a server brings, until the player joins themselves.
    reload()
    MainScreen.instance.bottomPanel.shown = true
    Rejoin.tick(); now = now + 60000; Rejoin.tick()
    assert(#joins == 0 and Rejoin.load().held == "cancel", "still cancelled after a reload")
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    assert(Rejoin.load().held == nil, "joined by hand: rejoining is back")
    reload()
    rejoinOn = false
    now = now + 60000
    Rejoin.tick(); now = now + 60000; Rejoin.tick()
    assert(#joins == 0, "the setting is off")
    rejoinOn = true
    -- In the game's pause menu (the same screen, in game): never.
    MainScreen.instance.inGame = true
    Rejoin.tick(); now = now + 60000; Rejoin.tick()
    assert(#joins == 0, "not from the in-game menu")
    MainScreen.instance.inGame = nil
end
print("PASS cancel, the setting and the in-game menu stop it")

do
    -- Our try found no character (it died on the server): the game asks for a new
    -- one, and rejoining waits until the player joins once themselves.
    reload()
    joins, now = {}, 500000
    Rejoin.tick(); now = now + 10000; Rejoin.tick()
    assert(#joins == 1)
    savedPlayer = false
    Rejoin.connected()
    assert(Rejoin.load().newCharacter == "1")
    reload()
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    joins = {}
    Rejoin.tick(); now = now + 60000; Rejoin.tick()
    assert(#joins == 0 and text(shown.lines[2]):find("died", 1, true), "says why, does not join")
    -- The player joins themselves (and makes a character): rejoining is back.
    savedPlayer = true
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    assert(Rejoin.load().newCharacter == nil)
end
print("PASS a character that died stops rejoining until the player has joined again")

do
    -- The server went away: the game's screen in place of the world. The same
    -- countdown, then its own "Quit to menu"; the menu then joins without a second one.
    reload()
    now = 900000
    local quit = 0
    local ui = {update = function() end, onToMainMenu = function() quit = quit + 1 end}
    -- On this screen the game's server list cannot be read (its store is closed).
    local list = getServerList
    getServerList = function() error("stmt pointer is closed") end
    Rejoin.disconnectScreen(ui, "Server shut down safely. Players and map data saved.")
    getServerList = list
    ui:update()
    assert(text(shown.lines[2]):find("Back to the menu in 10 s", 1, true) and quit == 0, text(shown.lines[2]))
    now = now + 10000
    ui:update()
    assert(quit == 1 and Rejoin.load().goNow == "1")
    reload()
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    joins = {}
    Rejoin.tick()
    assert(#joins == 1 and Rejoin.load().goNow == nil, "at once, the countdown already ran")
    -- Kicked: the screen is left to the player.
    local kicked = {update = function() end, onToMainMenu = function() quit = quit + 1 end}
    Rejoin.disconnectScreen(kicked, "You have been kicked from this server.")
    kicked:update(); now = now + 60000; kicked:update()
    assert(quit == 1, "a kick is never rejoined")
end
print("PASS the dropped server's screen counts down and goes back to the menu, never after a kick")

do
    -- Our join connected, reloaded Lua, then failed (the server refused the mods, or
    -- was full): the flag that it was ours comes back from the file, so it retries.
    reload()
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    joins, now = {}, 2000000
    local data = Rejoin.load(); data.tries, data.goNow, data.held, data.told = nil, nil, nil, nil; Rejoin.save(data)
    Rejoin.tick(); now = now + 10000; Rejoin.tick()
    assert(#joins == 1 and Rejoin.load().pauto == "1")
    reload()
    ConnectToServer.instance.shown, ConnectToServer.instance.connecting, ConnectToServer.instance.backBtn.title = true, false, "Back"
    assert(Rejoin.failedTry(), "still ours after the reload")
    Rejoin.tick()
    assert(text(shown.lines[2]):find("did not connect", 1, true))
    ConnectToServer.instance.shown = false
end
print("PASS a join of ours that fails after the reload is still retried")

do
    -- Kicked: the dropped server's screen is left to the player, and the menu does
    -- not rejoin either, until the player joins again themselves.
    reload()
    local ui = {update = function() end, onToMainMenu = function() end}
    Rejoin.disconnectScreen(ui, "You have been kicked from this server.")
    assert(Rejoin.load().held == "kick")
    reload()
    MainScreen.instance.bottomPanel.shown = true
    joins, now = {}, 3000000
    Rejoin.tick(); now = now + 60000; Rejoin.tick()
    assert(#joins == 0 and text(shown.lines[2]):find("kicked or banned", 1, true))
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    assert(Rejoin.load().held == nil, "joined by hand: rejoining is back")
end
print("PASS a kick or ban holds rejoining until the player joins again")

do
    -- Second Nature logged off for zombies while nobody was there: the menu must not rejoin into them, whatever
    -- the delay, until the player joins again themselves.
    reload()
    local data = Rejoin.load(); data.held, data.told, data.tries, data.since, data.newCharacter = nil, nil, nil, nil, nil; Rejoin.save(data)
    Rejoin.holdDanger()
    assert(Rejoin.load().held == "danger")
    reload()
    MainScreen.instance.bottomPanel.shown = true
    joins, now = {}, 4000000
    Rejoin.tick(); now = now + 3600000; Rejoin.tick()
    assert(#joins == 0 and text(shown.lines[2]):find("zombies came close", 1, true), "no join, and it says why")
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    assert(Rejoin.load().held == nil, "joined by hand: rejoining is back")
end
print("PASS a log-off for danger holds rejoining until the player joins again")

do
    -- Died on the server, then the game's own Exit to the menu: no rejoin into
    -- character creation.
    reload()
    client = true
    Rejoin.died({isLocalPlayer = function() return true end})
    client = false
    assert(Rejoin.load().newCharacter == "1")
    reload()
    MainScreen.instance.bottomPanel.shown = true
    joins, now = {}, 4000000
    Rejoin.tick(); now = now + 60000; Rejoin.tick()
    assert(#joins == 0 and text(shown.lines[2]):find("died", 1, true))
end
print("PASS a death on the server holds rejoining")

do
    -- A server restarting for longer than "Keep trying for" (5 minutes here, a try every
    -- 30 s): it stops and says so; set to Forever it keeps going.
    reload()
    local data = Rejoin.load(); data.held, data.told, data.newCharacter, data.tries, data.since = nil, nil, nil, nil, nil; Rejoin.save(data)
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    forMinutes, joins, now = 5, {}, 6000000
    Rejoin.tick(); now = now + 10000; Rejoin.tick()
    assert(#joins == 1)
    local function fail()
        ConnectToServer.instance.shown, ConnectToServer.instance.connecting, ConnectToServer.instance.backBtn.title = true, false, "Back"
        Rejoin.auto = true
        Rejoin.tick(); now = now + 30000; Rejoin.tick()
    end
    for _ = 1, 9 do fail() end
    assert(#joins == 10, "a try every 30 s for the 5 minutes: " .. #joins)
    fail()
    Rejoin.tick()
    assert(#joins == 10 and Rejoin.load().held == "tries" and text(shown.lines[2]):find("No answer for 5 minutes", 1, true))
    -- Forever: the same streak carries on.
    data = Rejoin.load(); data.held, data.told = nil, nil; Rejoin.save(data)
    reload()
    forMinutes = 0
    for _ = 1, 30 do fail() end
    assert(#joins == 40 and Rejoin.load().held == nil, "forever: " .. #joins)
    forMinutes = 60
    ConnectToServer.instance.shown = false
end
print("PASS it keeps trying a restarting server at the set interval, for as long as set or for ever")

do
    -- What a retry will not change stops it: a wrong password, an unknown account, another version.
    reload()
    local data = Rejoin.load(); data.held, data.told, data.tries, data.since = nil, nil, nil, nil; Rejoin.save(data)
    assert(Rejoin.refusal("Wrong username or password given") == "login" and Rejoin.refusal("Client version (42.23) does not match server version (42.22)") == "login")
    assert(Rejoin.refusal("You have been kicked from this server.") == "kick" and Rejoin.refusal("Connection Failed") == nil)
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = false, true
    ConnectToServer.instance.connecting, ConnectToServer.instance.failMessage, Rejoin.auto = false, "Wrong username or password given", true
    Rejoin.tick()
    assert(Rejoin.load().held == "login" and text(shown.lines[2]):find("would not take this account", 1, true))
    -- Its note, closed, is not shown again on the next visit to the menu.
    Rejoin.close("login")
    reload()
    ConnectToServer.instance.shown, ConnectToServer.instance.failMessage = false, nil
    MainScreen.instance.bottomPanel.shown, shown = true, nil
    Rejoin.tick()
    assert(shown == nil or not shown.visibleNow, "closed: not shown again")
    -- The player joins themselves: back to normal.
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    assert(Rejoin.load().held == nil and Rejoin.load().told == nil)
end
print("PASS a refused login stops it, and a closed note stays closed")

do
    -- Abort while our try is connecting is a no, kept like Cancel; Back on a failed
    -- try of ours (pressed by Rejoin) is not.
    reload()
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    joins, now = {}, 9000000
    Rejoin.tick(); now = now + 10000; Rejoin.tick()
    assert(#joins == 1 and Rejoin.auto)
    ConnectToServer.instance.connecting = true
    ConnectToServer.onBackButton(ConnectToServer.instance)
    assert(Rejoin.load().held == "cancel" and not Rejoin.auto, "aborted: held")
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    ConnectToServer.instance.connecting = false
end
print("PASS Abort on our try holds rejoining like Cancel")

do
    -- The server list is read at most every two seconds, not every frame.
    reload()
    local reads, list = 0, getServerList
    getServerList = function() reads = reads + 1; return list() end
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    now = 12000000
    for _ = 1, 50 do Rejoin.tick(); now = now + 16 end
    assert(reads == 1, "once in 0.8 s: " .. reads)
    now = now + 2000
    Rejoin.tick()
    assert(reads == 2)
    getServerList = list
    -- "Join at once" from the dropped server's screen is read once, whatever follows.
    local data = Rejoin.load(); data.goNow, data.ip = "1", "10.9.9.9"; Rejoin.save(data)
    reload()
    Rejoin.tick()
    assert(Rejoin.load().goNow == nil, "read once, though that server is not in the list")
    data = Rejoin.load(); data.ip = "10.0.0.5"; Rejoin.save(data)
end
print("PASS the server list is not read every frame, and a join-at-once is read once")

do
    -- A server that does not list Second Nature: none of it runs there, so the join is
    -- settled when the menu's Lua starts again (a connect that fails does not reload Lua).
    local data = Rejoin.load()
    data.pip, data.pport, data.pname, data.puser, data.pauto, data.pat = "10.0.0.7", "16300", "Other", "alice", nil, tostring(now)
    Rejoin.save(data)
    ConnectToServer.OnConnectionStateChanged(ConnectToServer.instance, "Connected")
    reload()
    data = Rejoin.load()
    assert(data.ip == "10.0.0.7" and data.port == "16300" and data.name == "Other" and not data.pip, "the server last joined, though it ran none of this mod")
    -- A connect that failed (then the game restarted) is not remembered, and lifts no hold.
    data.held = "kick"
    Rejoin.save(data)
    ConnectToServer.instance:connect(multiplayer, "Third", "alice", "x", "10.0.0.8", "", "16400")
    ConnectToServer.OnConnectFailed(ConnectToServer.instance, "Connection Failed")
    reload()
    data = Rejoin.load()
    assert(data.ip == "10.0.0.7" and data.held == "kick" and not data.pip, "a failed connect changes nothing")
    -- Nor is one the game never said connected (closed while connecting).
    ConnectToServer.instance:connect(multiplayer, "Third", "alice", "x", "10.0.0.8", "", "16400")
    reload()
    data = Rejoin.load()
    assert(data.ip == "10.0.0.7" and not data.pip)
end
print("PASS a server without the mod is still the one remembered")


do
    -- The server's own password changed: a retry will not fix it. A kick that says the
    -- server is restarting (restart tools kick everyone first) is a restart, retried.
    assert(Rejoin.refusal("Wrong server password given") == "login" and Rejoin.refusal("An account password is required") == "login")
    assert(Rejoin.refusal("You have been kicked from this server for the following reason: Server restart in progress") == nil)
    -- Respawned on the server after a death: rejoining is back.
    client = true
    local data = Rejoin.load(); data.newCharacter = "1"; Rejoin.save(data)
    Rejoin.playerCreated(0, {isDead = function() return false end})
    client = false
    assert(Rejoin.load().newCharacter == nil)
end
print("PASS a changed server password stops it, a restart kick does not, a respawn lifts the death hold")

do
    -- Tries left over from a launch long ago (the game closed while the server was
    -- down) start again; recent ones (Lua starting between tries) carry on.
    local data = Rejoin.load()
    data.held, data.told, data.pip, data.tries, data.since, data.last = nil, nil, nil, "12", "0", tostring(now - 3 * 3600000)
    Rejoin.save(data)
    reload()
    assert(Rejoin.load().tries == nil and Rejoin.load().since == nil, "a cold streak starts again")
    -- Also when the game was closed in the middle of a try (a join with no word it connected).
    data = Rejoin.load()
    data.tries, data.since, data.last, data.pip, data.puser, data.pauto = "3", "0", tostring(now - 3 * 3600000), "10.0.0.5", "alice", "1"
    Rejoin.save(data)
    reload()
    assert(Rejoin.load().tries == nil and Rejoin.load().pip == nil, "dropped, and the cold streak starts again")
    data = Rejoin.load(); data.tries, data.since, data.last = "3", tostring(now - 60000), tostring(now - 20000); Rejoin.save(data)
    reload()
    assert(Rejoin.load().tries == "3", "a warm one carries on")
    data = Rejoin.load(); data.tries, data.since, data.last = nil, nil, nil; Rejoin.save(data)
    -- With "Retry every" as long as "Keep trying for", one retry still happens.
    intervalS, forMinutes = 300, 5
    assert(not Rejoin.outOfTime({tries = "1", since = "0"}, 300000) and Rejoin.outOfTime({tries = "2", since = "0"}, 600000))
    intervalS, forMinutes = 30, 60
    -- A join-at-once unused because the menu stayed busy (Options open) lapses after a
    -- few seconds; a menu that is busy only for its first moment still gets it.
    reload()
    data = Rejoin.load(); data.goNow = "1"; Rejoin.save(data)
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = false, false
    Rejoin.tick()
    assert(Rejoin.goNow and Rejoin.load().goNow == nil, "kept a moment")
    now = now + 16000
    Rejoin.tick()
    assert(not Rejoin.goNow, "lapsed")
    -- A server that needs a mod the player lacks: a retry will not install it.
    assert(Rejoin.refusal('Mod "Hydrocraft" is not installed [ModID: Hydrocraft, WorkshopID: 1]') == "login")
    -- Abort while connecting drops the join under way; a co-op join does too.
    ConnectToServer.instance:connect(multiplayer, "Third", "alice", "x", "10.0.0.8", "", "16400")
    ConnectToServer.instance.connecting = true
    ConnectToServer.onBackButton(ConnectToServer.instance)
    ConnectToServer.instance.connecting = false
    assert(Rejoin.load().pip == nil, "aborted: not remembered")
end
print("PASS a cold streak starts again, one retry always happens, an unused join-at-once is dropped")
do
    -- The game a rejoin loads hears once that the join was automatic, so
    -- Autopilot can take over; a join the player made says nothing.
    local data = Rejoin.load()
    -- The join when the game starts (no server went away): the player is right there.
    data.pip, data.pport, data.pname, data.puser, data.pauto = "10.0.0.9", "16261", "Auto", "alice", "1"
    Rejoin.save(data)
    client = false
    Rejoin.connected()
    client = true
    assert(Rejoin.takeAutomaticJoin() == false, "a launch-time join is not one nobody is there for")
    -- After the server went away (the disconnect screen marks it): told once.
    data = Rejoin.load()
    data.pip, data.pport, data.pname, data.puser, data.pauto, data.dropped = "10.0.0.9", "16261", "Auto", "alice", "1", "1"
    Rejoin.save(data)
    client = false
    Rejoin.connected()
    client = true
    assert(Rejoin.takeAutomaticJoin() == true and Rejoin.takeAutomaticJoin() == false, "told once")
    -- A rejoin that finds the character dead: the new one is the player's to make.
    data = Rejoin.load()
    data.pip, data.pport, data.pname, data.puser, data.pauto, data.dropped = "10.0.0.9", "16261", "Auto", "alice", "1", "1"
    Rejoin.save(data)
    savedPlayer = false
    client = false
    Rejoin.connected()
    client = true
    savedPlayer = true
    assert(Rejoin.takeAutomaticJoin() == false, "no Autopilot on a character that is not there")
    data = Rejoin.load(); data.newCharacter = nil; Rejoin.save(data)
    data = Rejoin.load()
    data.pip, data.pport, data.pname, data.puser, data.pauto = "10.0.0.9", "16261", "Mine", "alice", nil
    Rejoin.save(data)
    Rejoin.connected()
    assert(Rejoin.takeAutomaticJoin() == false, "the player's own join")
    -- Single player is never a rejoin.
    data = Rejoin.load(); data.joinedAuto = "1"; Rejoin.save(data)
    client = false
    assert(Rejoin.takeAutomaticJoin() == false)
end
print("PASS a rejoin tells the game it loads, once, that it was automatic")

do
    -- The server's mods changed: the game's Workshop screen asks to install them
    -- before the join can go on. A join of ours presses Install once the game
    -- enables it; a failed download goes back with Disconnect; the player's own
    -- join is left alone.
    local pressed, left = 0, 0
    local screen = {visibleNow = true, label = {name = "UI_ServerWorkshopItemScreen_Prompt"}, installButton = {enable = false}}
    function screen:getIsVisible() return self.visibleNow end
    function screen:onButtonInstall() pressed = pressed + 1; self.installButton.enable = false end
    function screen:onButtonDisconnect() left = left + 1; self.visibleNow = false end
    ServerWorkshopItemScreen = {instance = screen}
    client = false
    Rejoin.auto = true
    assert(Rejoin.workshop() == true and pressed == 0, "waits for the game to have the items' details")
    screen.installButton.enable = true
    Rejoin.workshop(); Rejoin.workshop()
    assert(pressed == 1, "Install pressed once")
    screen.label.name = "Download failed"
    Rejoin.workshop(); Rejoin.workshop()
    assert(left == 1, "a failed download goes back for the next try")
    assert(Rejoin.workshop() == false, "screen gone")
    -- An error before Install was ever pressed (the item list could not be read): the same.
    screen.visibleNow, screen.label.name, screen.installButton.enable = true, "Could not read the item list", false
    Rejoin.workshop()
    assert(left == 2 and pressed == 1, "an error before Install goes back too")
    assert(Rejoin.workshop() == false, "screen gone (a frame without it, as the game ticks)")
    -- A download that does not move for five minutes goes back too.
    screen.visibleNow, screen.label.name, screen.installButton.enable = true, "UI_ServerWorkshopItemScreen_Prompt", true
    screen.listbox = {items = {{item = {details = true, downloaded = 100}}}}
    Rejoin.workshop()
    assert(pressed == 2 and Rejoin.load().since == tostring(now), "a download under way restarts Keep trying for")
    now = now + 299000; Rejoin.workshop()
    assert(left == 2, "still moving within five minutes")
    now = now + 2000; Rejoin.workshop()
    assert(left == 3, "stalled for five minutes: a failed try")
    screen.listbox = nil
    -- The game answers a Disconnect there by pressing Back on its connect screen
    -- while it still says connecting: that is not the player's Abort, so
    -- rejoining is not cancelled and the next try comes round.
    Rejoin.workshop() -- hidden a frame: a new screen
    screen.visibleNow, screen.label.name = true, "Download failed"
    local connect = ConnectToServer.instance
    function screen:onButtonDisconnect()
        left = left + 1; self.visibleNow = false
        connect.connecting = true
        connect:onBackButton()
        connect.connecting = false
    end
    Rejoin.cancelled = nil
    Rejoin.workshop()
    local held = Rejoin.load().held
    assert(left == 4 and not Rejoin.cancelled and held ~= "cancel", "a failed download is a failed try, not a cancel")
    Rejoin.workshop()
    Rejoin.auto = true
    -- The player's own join: nothing pressed.
    screen.visibleNow, screen.label.name, screen.installButton.enable = true, "UI_ServerWorkshopItemScreen_Prompt", true
    Rejoin.auto = false
    Rejoin.workshop()
    assert(pressed == 2, "the player's own join is left to them")
    -- Closing the note hides it; the join (and rejoining) goes on.
    Rejoin.auto = true
    local data = Rejoin.load(); data.told = "installing"; Rejoin.save(data); Rejoin.data = data
    assert(Rejoin.workshop() == true and not Rejoin.cancelled)
    data.told = nil; Rejoin.save(data)
    ServerWorkshopItemScreen = nil
    Rejoin.auto = nil
end
print("PASS a rejoin installs the server's mod updates the game asks for")

do
    -- A mod that is a different version here than on the server: the game
    -- greys out Install (pressing it again only repeats the error) and says so.
    -- The try ends with Disconnect, which the game answers by pressing Back on
    -- its connect screen itself; the menu's countdown then names the mod and
    -- why, after a reload too, and the tries go on.
    local left = 0
    local connect = ConnectToServer.instance
    local screen = {visibleNow = true, label = {name = "UI_ServerWorkshopItemScreen_Prompt"}, installButton = {enable = true},
        listbox = {items = {{item = {id = "1", details = {getTitle = function() return "Other mod" end}}},
            {item = {id = "2981463710", details = {getTitle = function() return "CH Status HUD" end}}}}}}
    function screen:getIsVisible() return self.visibleNow end
    function screen:onButtonInstall() self.installButton.enable = false end
    -- As the game does: the screen goes, then OnConnectFailed("ServerWorkshopItemsCancelled")
    -- presses Back on the connect screen while it still says connecting.
    function screen:onButtonDisconnect()
        left = left + 1; self.visibleNow = false
        connect.shown, connect.connecting = true, true
        connect:onBackButton()
        connect.connecting = false
    end
    ServerWorkshopItemScreen = {instance = screen}
    client = false
    Rejoin.auto = true
    local data = Rejoin.load()
    data.ip, data.port, data.name, data.user, data.held, data.told, data.tries = "10.0.0.5", "16261", "Home", "alice", nil, nil, "1"
    data.pauto, data.last, data.since = "1", tostring(now), "777" -- the try under way is ours, as Rejoin.join leaves it
    Rejoin.save(data); Rejoin.data = data
    Rejoin.workshop()
    -- As the game sends it: its event with the item (a Java long) and the error, then its label.
    workshopListener("Error", 2981463710, "VersionMismatch")
    screen.label.name = "UI_ServerWorkshopItemError_VersionMismatch"
    Rejoin.workshop()
    data = Rejoin.load()
    assert(left == 1 and data.wfail == "mismatch" and data.wmod == "CH Status HUD", tostring(data.wfail) .. " " .. tostring(data.wmod))
    assert(data.since == "777", "a mismatch does not restart Keep trying for")
    assert(Rejoin.workshop() == false and not connect.shown and not Rejoin.cancelled and Rejoin.load().held ~= "cancel")
    ServerWorkshopItemScreen = nil
    reload()
    MainScreen.instance.bottomPanel.shown = true
    joins = {}
    Rejoin.tick()
    local line = text(shown.lines[2])
    assert(line:find("CH Status HUD is a different version here than on the server (one side has not updated yet).", 1, true)
        and line:find("Trying again in 30 s", 1, true), line)
    -- The next try clears it.
    now = now + 60000
    Rejoin.tick()
    assert(#joins == 1 and Rejoin.load().wfail == nil and Rejoin.load().wmod == nil)
    -- The label alone (no event, so no name): still a version the server differs on.
    Rejoin.auto = true
    left = 0
    screen.visibleNow, screen.label.name, screen.installButton.enable = true, "UI_ServerWorkshopItemScreen_Prompt", true
    ServerWorkshopItemScreen = {instance = screen}
    Rejoin.workshop()
    screen.label.name = "UI_ServerWorkshopItemError_VersionMismatch"
    Rejoin.workshop()
    assert(left == 1 and Rejoin.load().wfail == "mismatch" and Rejoin.load().wmod == nil)
    assert(text(Rejoin.workshopLine(Rejoin.load(), 5)) == "A mod is a different version here than on the server (one side has not updated yet). Trying again in 5 s")
    Rejoin.workshop()
    -- Every mod looked installed, so the game never showed its screen and fails
    -- the connect itself: the reason is kept all the same.
    screen.visibleNow = false
    local data2 = Rejoin.load(); data2.wfail = nil; Rejoin.save(data2); Rejoin.data = data2
    Rejoin.auto = true -- a join of ours under way
    workshopListener("Error", 5, "VersionMismatch")
    Rejoin.workshop()
    assert(Rejoin.load().wfail == "mismatch", "kept with no screen up")
    -- The player's own join: nothing kept.
    data2 = Rejoin.load(); data2.wfail = nil; Rejoin.save(data2); Rejoin.data = data2
    Rejoin.auto = false
    workshopListener("Error", 5, "VersionMismatch")
    assert(Rejoin.load().wfail == nil)
    ServerWorkshopItemScreen = nil
    assert(text(Rejoin.workshopLine({wfail = "error", wmod = "Mod A"}, 5)) == "Getting Mod A from the Workshop failed. Trying again in 5 s")
    assert(text(Rejoin.workshopLine({wfail = "stalled"}, 5)) == "Getting the server's mods stopped moving. Trying again in 5 s")
    -- "Keep trying for" ran out with the versions still different: the note says what will change it.
    data2 = Rejoin.load(); data2.held, data2.told, data2.wfail, data2.wmod = "tries", nil, "mismatch", "CH Status HUD"; Rejoin.save(data2); Rejoin.data = data2
    MainScreen.instance.bottomPanel.shown, ConnectToServer.instance.shown = true, false
    Rejoin.tick()
    local held = text(shown.lines[2])
    assert(held:find("CH Status HUD still differs from the server's", 1, true) and held:find("restarting Steam", 1, true), held)
    data2 = Rejoin.load(); data2.held = nil; Rejoin.save(data2); Rejoin.data = data2
    -- Back in the game: nothing left over.
    data = Rejoin.load(); data.wfail, data.wmod = "mismatch", "X"; Rejoin.save(data)
    client = true
    Rejoin.inGame()
    client = false
    assert(Rejoin.load().wfail == nil)
    ConnectToServer.instance.shown = false
    Rejoin.auto = nil
end
print("PASS a mod update the server has not loaded ends the try, names the mod, and the tries go on")

do
    -- With LuaBuddy: our try back to the same character asks it to go past
    -- Click to Start (for up to ten minutes); a join by hand, a new character,
    -- the setting off, or no LuaBuddy at all: nothing asked, nothing broken.
    local asked, cancels = {}, 0
    LuaBuddy = {skipClickToStart = function(seconds)
        if seconds == false then cancels = cancels + 1 else asked[#asked + 1] = seconds end
        return true
    end}
    reload()
    -- Back on the menu (the join cancelled in its queue, or failed): any request still waiting is withdrawn.
    cancels = 0
    Rejoin.menuStart()
    assert(cancels == 1, "the menu withdraws a waiting request")
    joins, now = {}, 9000000
    savedPlayer = true
    Rejoin.tick(); now = now + 10000; Rejoin.tick()
    assert(#joins == 1)
    Rejoin.connected()
    assert(#asked == 1 and asked[1] == 600, "asked once, for ten minutes: " .. #asked)
    -- With the connection-scoped API, the old menu can request the click before
    -- Lua resets. If this mod runs after reset too, it renews the same scope.
    local scoped = {}
    LuaBuddy.skipClickToStartForExistingPlayer = function(seconds)
        if seconds ~= false then scoped[#scoped + 1] = seconds end
        return true
    end
    reload()
    joins, now = {}, now + 600000
    Rejoin.join({server = server, account = alice}, Rejoin.load())
    connectionListener("Message")
    connectionListener("Connected")
    assert(#scoped == 1 and scoped[1] == 600, "scoped request before Lua resets")
    Rejoin.connected()
    assert(#scoped == 2 and #asked == 1, "the late caller preserves the scope")
    -- By hand.
    asked = {}
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    connectionListener("Connected")
    Rejoin.connected()
    assert(#asked == 0 and #scoped == 2, "a join by hand is the player's")
    -- A new character (ours, but it died there).
    reload()
    joins, now = {}, now + 600000
    Rejoin.join({server = server, account = alice}, Rejoin.load())
    savedPlayer = false
    Rejoin.connected()
    assert(#asked == 0 and #scoped == 2, "a new character is the player's to make")
    savedPlayer = true
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    -- The setting off.
    startOn = false
    reload()
    joins, now = {}, now + 600000
    Rejoin.join({server = server, account = alice}, Rejoin.load())
    connectionListener("Connected")
    Rejoin.connected()
    assert(#asked == 0 and #scoped == 2, "the setting is off")
    startOn = true
    -- Restarted during an earlier automatic attempt; a manual Host connection
    -- does not pass through the delegated server list's connect wrapper.
    local stale = Rejoin.load()
    stale.pip, stale.puser, stale.pauto, stale.pok = "10.0.0.5", "alice", "1", nil
    Rejoin.save(stale)
    reload()
    Rejoin.cancel()
    connectionListener("Connected")
    assert(#scoped == 2, "a cancelled old attempt cannot click a manual Host connection")
    -- No LuaBuddy, or one without the call: the join goes on as before.
    LuaBuddy = nil
    assert(Rejoin.skipClickToStart() == false)
    LuaBuddy = {}
    assert(Rejoin.skipClickToStart() == false)
    LuaBuddy = {skipClickToStart = function() error("boom") end}
    assert(Rejoin.skipClickToStart() == false, "a failing call is no request")
    LuaBuddy = nil
end
print("PASS an automatic rejoin asks LuaBuddy to go past Click to Start, and nothing else does")

do
    local Log = require "SecondNature/Autopilot/Log"
    Log.flush()
    Log.event(nil, "fixture.preDisconnect")
    assert(not (files[Log.fileName()] or ""):find("fixture.preDisconnect", 1, true))
    rejoinOn = false
    Rejoin.disconnectScreen({}, "Connection lost")
    assert((files[Log.fileName()] or ""):find("fixture.preDisconnect", 1, true), "disconnect persists buffered diagnostics even with rejoin disabled")
end
print("Rejoin PASS")
