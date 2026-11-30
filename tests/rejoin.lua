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
Events = {OnFETick = {Add = function() end}, OnGameStart = {Add = function() end}}

local delayIndex, rejoinOn = 3, true
local seconds = {0, 5, 10, 15, 30, 60}
package.loaded["AutoMindful/Options"] = {autoRejoin = function() return rejoinOn end,
    rejoinDelayMs = function() return seconds[delayIndex] * 1000 end}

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
function ConnectToServer.instance:onBackButton() self.shown = false end
ConnectToServer.instance.connect = function(self, ...) return ConnectToServer.connect(self, ...) end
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
local originalConnect, originalOnConnected = ConnectToServer.connect, ConnectToServer.OnConnected
local Rejoin
local function reload()
    ConnectToServer.connect, ConnectToServer.OnConnected, ConnectToServer.secondNatureRejoin = originalConnect, originalOnConnected, nil
    package.loaded["AutoMindful/Rejoin"] = nil
    Rejoin = require "AutoMindful/Rejoin"
    Rejoin.install()
end
reload()
local function text(line) local out = {} for _, span in ipairs(line or {}) do out[#out + 1] = span[1] end return table.concat(out) end

do
    -- The delay: the chosen one (10 s here, at once when 0), longer after tries
    -- that did not reach the game, never over a minute.
    assert(Rejoin.delayMs(0) == 10000 and Rejoin.delayMs(1) == 10000 and Rejoin.delayMs(2) == 20000 and Rejoin.delayMs(9) == 60000)
    delayIndex = 1
    assert(Rejoin.delayMs(0) == 0, "0 seconds: at once")
    assert(Rejoin.delayMs(1) == 10000, "but a server that did not answer is not hammered")
    delayIndex = 3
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
    assert(text(shown.lines[2]):find("did not connect", 1, true) and text(shown.lines[2]):find("10 s", 1, true), text(shown.lines[2]))
    now = now + 10000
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
    local data = Rejoin.load(); data.tries, data.goNow, data.refused = nil, nil, nil; Rejoin.save(data)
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
    assert(Rejoin.load().refused == "1")
    reload()
    MainScreen.instance.bottomPanel.shown = true
    joins, now = {}, 3000000
    Rejoin.tick(); now = now + 60000; Rejoin.tick()
    assert(#joins == 0 and text(shown.lines[2]):find("kicked or banned", 1, true))
    ConnectToServer.instance:connect(multiplayer, "Home", "alice", "x", "10.0.0.5", "", "16261")
    Rejoin.connected()
    assert(Rejoin.load().refused == nil, "joined by hand: rejoining is back")
end
print("PASS a kick or ban holds rejoining until the player joins again")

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
print("Rejoin PASS")
