-- Rejoin: back on the main menu or the server list, join the server last
-- played on with the same account after a countdown the player can cancel.
-- On a server each account has one character, so the same account is the
-- same character (ConnectToServer:OnConnected loads it when it exists).
--
-- What is remembered is the server's address, port and name and the account's
-- name, in Zomboid/Lua/AutoMindful/rejoin.txt; never a password. The join goes
-- through the game's own server list (MultiplayerUI:connectToServer), so the
-- account must have its password saved there; otherwise it says so and waits.
--
-- Joining and leaving a server both reload all Lua, so what must outlast that
-- (the server, the join under way, tries in a row, a dead character) is in the
-- file; the countdown is not.
local Log = require "SecondNature/Autopilot/Log"
local Options = require "SecondNature/Autopilot/Options"
local Theme = require "SecondNature/Autopilot/Theme"
local colors = Theme.colors

local Rejoin = {}
local FILE = "AutoMindful/rejoin.txt"
-- ip..user: the last server joined; pip..pauto: the join under way (connecting
-- reloads all Lua with the server's mods before it connects, so it is kept here).
-- goNow: we left a dropped server's screen for the menu ourselves after a
-- countdown, so the menu joins without a second one.
-- held: why rejoining waits until the player joins again themselves (kick:
-- kicked or banned; login: the server would not take the account; tries: no
-- answer after many tries; cancel: the player said no; danger: Second Nature
-- logged off because zombies came close while nobody was there). newCharacter: the
-- character there died. told: the note already shown (Close), so it is not
-- shown on every visit to the menu. pat: when the join under way began.
-- since: when the first of the tries in a row began (for "Keep trying for").
-- pok: the game said the join under way connected (the evidence menuStart needs).
-- last: when the last try began (a streak long cold starts again).
-- wfail, wmod: why the last try stopped on the game's Workshop screen
-- (mismatch: the server has not loaded a mod's update; stalled; error) and
-- which mod, for the note until the next try.
local KEYS = {"ip", "port", "name", "user", "tries", "since", "last", "newCharacter", "held", "told", "goNow", "pip", "pport", "pname", "puser", "pauto", "pat", "pok", "joinedAuto", "dropped", "wfail", "wmod"}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

-- The file: one key=value a line. Values never hold a line break.
function Rejoin.load()
    local data = {}
    pcall(function()
        local reader = getFileReader(FILE, false)
        if not reader then return end
        local line = reader:readLine()
        while line do
            local key, value = line:match("^(%w+)=(.*)$")
            if key then data[key] = value end
            line = reader:readLine()
        end
        reader:close()
    end)
    return data
end

function Rejoin.save(data)
    pcall(function()
        local writer = getFileWriter(FILE, true, false)
        if not writer then return end
        for _, key in ipairs(KEYS) do
            local value = data[key]
            if value ~= nil and value ~= "" then writer:write(key .. "=" .. tostring(value):gsub("[\r\n]", " ") .. "\n") end
        end
        writer:close()
    end)
end

-- The saved server and account it names, or nil and why not ("password",
-- "missing"). Read from the game's list at most every two seconds.
function Rejoin.target(data)
    local now = getTimestampMs()
    local cache = Rejoin.targetCache
    if cache and cache.key == tostring(data.ip) .. tostring(data.port) .. tostring(data.user) and now >= cache.at and now - cache.at < 2000 then
        return cache.target, cache.why, cache.whyKey
    end
    local target, why, whyKey = Rejoin.lookup(data)
    Rejoin.targetCache = {key = tostring(data.ip) .. tostring(data.port) .. tostring(data.user), at = now, target = target, why = why, whyKey = whyKey}
    return target, why, whyKey
end

function Rejoin.lookup(data)
    if not data.ip or not data.port or not data.user then return nil end
    for _, server in ipairs(read(function() return getServerList() end, {}) or {}) do
        if read(function() return server:getIp() end, nil) == data.ip and tostring(read(function() return server:getPort() end, "")) == data.port then
            local accounts = read(function() return server:getAccounts() end, nil)
            for index = 0, accounts and accounts:size() - 1 or -1 do
                local account = accounts:get(index)
                if read(function() return account:getUserName() end, nil) == data.user then
                    if not read(function() return account:isSavePwd() end, false) then
                        return nil, "its password is not saved in the server list", "password"
                    end
                    return {server = server, account = account, name = read(function() return server:getName() end, data.name or data.ip), user = data.user}
                end
            end
        end
    end
    return nil, "it is no longer in the server list", "missing"
end

-- What the server said that a retry will not change: "kick" (kicked or
-- banned: its say), "login" (wrong password, unknown account, another game
-- version), else nil. The game's own words (translated), else the English ones.
local refusalKinds = {"kick", "login"}
local refusals = {
    kick = {keys = {"UI_Policy_Ban", "UI_Policy_BanReason", "UI_Policy_Kick", "UI_Policy_KickReason", "UI_GameLoad_KickChecksum",
        "UI_OnConnectFailed_Banned", "UI_OnConnectFailed_BannedReason", "UI_servers_SteamIDBanned"}, words = {"kicked", "banned"}},
    login = {keys = {"UI_OnConnectFailed_InvalidUsernamePassword", "UI_OnConnectFailed_UnknownUsername", "UI_OnConnectFailed_ClientVersionMismatch",
        "UI_OnConnectFailed_InvalidServerPassword", "UI_servers_InvalidServerPassword", "UI_OnConnectFailed_UserPasswordRequired",
        "UI_OnConnectFailed_InvalidUsername", "UI_OnConnectFailed_ModRequired", "UI_OnConnectFailed_DebugNotAllowed"},
        words = {"wrong username or password", "unknown account", "does not match server version", "wrong server password",
            "account password is required", "invalid username", "debug connection is not allowed", "is not installed"}},
}
-- A kick for a restart (restart tools kick everyone first) is a restart, not the server's say.
local restartWords = {"restart", "reboot", "shut down", "shutdown", "maintenance", "update"}
function Rejoin.refusal(reason)
    reason = tostring(reason or "")
    if reason == "" then return nil end
    local lower = reason:lower()
    for _, word in ipairs(restartWords) do if lower:find(word, 1, true) then return nil end end
    for _, kind in ipairs(refusalKinds) do
        local set = refusals[kind]
        for _, word in ipairs(set.words) do if lower:find(word, 1, true) then return kind end end
        for _, key in ipairs(set.keys) do
            local text = read(function() return getText(key) end, nil)
            -- Up to a reason, a name or a version the text carries ("%1", ":", "(").
            local stem = text and text ~= key and text:match("^([^%%:%(]+)")
            if stem and #stem > 8 and reason:find(stem, 1, true) then return kind end
        end
    end
    return nil
end
function Rejoin.refused(reason) return Rejoin.refusal(reason) ~= nil end

-- Held until the player joins again themselves.
local function hold(data, why)
    if data.held ~= why then data.held, data.told = why, nil; Rejoin.save(data) end
end
Rejoin.hold = hold

-- Second Nature logged off because zombies came close while nobody was there (Shelter.lua): a rejoin would put
-- the survivor straight back into it, so it waits for the player to join again themselves.
function Rejoin.holdDanger()
    hold(Rejoin.load(), "danger")
end

-- The wait: "Rejoin after" at first; after a try that did not connect, "Retry
-- every" (never "at once": a server that is restarting is not hammered).
function Rejoin.delayMs(tries)
    if tries <= 0 then return Options.rejoinDelayMs() end
    return Options.rejoinIntervalMs()
end

-- Whether tries in a row have gone on longer than "Keep trying for" allows.
function Rejoin.outOfTime(data, now)
    local limit = Options.rejoinForMs()
    local since = tonumber(data.since)
    -- At least one retry, whatever the two settings.
    return limit > 0 and (tonumber(data.tries) or 0) >= 2 and since ~= nil and now - since >= limit
end

-- ------------------------------------------------------------ where we are

local function visible(panel) return panel ~= nil and read(function() return panel:getIsVisible() end, false) end

-- The main menu (not the in-game pause menu) or the server list, with nothing
-- open over it and no text being typed.
function Rejoin.onMenu()
    local main = MainScreen and MainScreen.instance
    if not main or main.inGame or not visible(main) then return false end
    if visible(ConnectToServer and ConnectToServer.instance) then return false end
    local list = main.multiplayer
    if list and list.modal then return false end
    if read(function() return getCore():isDoingTextEntry() end, false) then return false end
    return visible(main.bottomPanel) or visible(list)
end

-- The connect screen showing a failed try of ours, waiting for its Back
-- button. Some failures only change its label (no failMessage), but its button
-- always turns from Abort to Back.
function Rejoin.failedTry()
    local connect = ConnectToServer and ConnectToServer.instance
    if Rejoin.auto ~= true or not visible(connect) or connect.connecting then return false end
    if connect.failMessage ~= nil then return true end
    local title = read(function() return connect.backBtn:getTitle() end, nil) or (connect.backBtn and connect.backBtn.title)
    return title ~= nil and title == read(function() return getText("UI_btn_back") end, "Back")
end

-- ------------------------------------------------------------------ the join

function Rejoin.join(target, data)
    local main = MainScreen.instance
    local list = main.multiplayer
    local tries = tonumber(data.tries) or 0
    if tries == 0 or not data.since then data.since = tostring(getTimestampMs()) end
    data.tries, data.last = tostring(tries + 1), tostring(getTimestampMs())
    data.wfail, data.wmod = nil, nil
    Rejoin.save(data)
    Rejoin.joining = true
    Rejoin.deadline, Rejoin.goNow = nil, nil
    Rejoin.hide()
    -- As the main menu's Join opens the server list, then its Connect button.
    if visible(main.bottomPanel) then main.bottomPanel:setVisible(false) end
    list:connectToServer(target.server, target.account)
end

-- The game's connect: what is being joined, kept until it connects.
-- OnConnected: remembered, or (our try, no character any more) stop.
function Rejoin.hook()
    if not ConnectToServer or ConnectToServer.secondNatureRejoin then return end
    ConnectToServer.secondNatureRejoin = true
    local connect = ConnectToServer.connect
    ConnectToServer.connect = function(self, previousScreen, serverName, userName, password, ip, localIP, port, ...)
        -- Ours only when this connect is the one our join started; the player's own otherwise.
        Rejoin.auto, Rejoin.joining = Rejoin.joining == true, nil
        local data = Rejoin.load()
        data.pip, data.pport, data.pname, data.puser = tostring(ip or ""), tostring(port or ""), tostring(serverName or ""), tostring(userName or "")
        data.pauto = Rejoin.auto and "1" or nil
        data.pat, data.pok = tostring(getTimestampMs()), nil
        Rejoin.save(data)
        return connect(self, previousScreen, serverName, userName, password, ip, localIP, port, ...)
    end
    -- Back (or Abort): ours when Rejoin presses it on a failed try; the player
    -- aborting our try while it connects is a no, kept like Cancel.
    local back = ConnectToServer.onBackButton
    if back then ConnectToServer.onBackButton = function(self, ...)
        if Rejoin.auto and self.connecting and not Rejoin.pressingBack and not Rejoin.workshopQuit then pcall(Rejoin.cancel) end
        Rejoin.workshopQuit = nil
        -- A join given up on is not the server to remember.
        if self.connecting then pcall(Rejoin.dropPending) end
        Rejoin.auto = false
        return back(self, ...)
    end end
    -- The game's word on the join under way: connected (evidence for menuStart),
    -- or failed (it is dropped; whether it was ours stays, for the retry).
    local stateChanged = ConnectToServer.OnConnectionStateChanged
    if stateChanged then ConnectToServer.OnConnectionStateChanged = function(self, state, ...)
        if state == "Connected" then pcall(function()
            local data = Rejoin.load()
            if data.pip then data.pok = "1"; Rejoin.save(data) end
        end) end
        return stateChanged(self, state, ...)
    end end
    local failed = ConnectToServer.OnConnectFailed
    if failed then ConnectToServer.OnConnectFailed = function(self, ...)
        pcall(Rejoin.dropPending)
        return failed(self, ...)
    end end
    -- A co-op join (a Steam host) is not a server to rejoin: whatever was under way is not it.
    local coop = ConnectToServer.connectCoop
    if coop then ConnectToServer.connectCoop = function(self, ...)
        Rejoin.auto, Rejoin.joining = false, nil
        pcall(Rejoin.dropPending)
        pcall(function() local data = Rejoin.load(); data.joinedAuto, data.dropped = nil, nil; Rejoin.save(data) end)
        return coop(self, ...)
    end end
    local onConnected = ConnectToServer.OnConnected
    ConnectToServer.OnConnected = function(self, ...)
        pcall(Rejoin.connected)
        return onConnected(self, ...)
    end
end

-- A join that did not connect: not the server to remember.
function Rejoin.dropPending()
    local data = Rejoin.load()
    if not data.pip then return end
    data.pip, data.pport, data.pname, data.puser, data.pat, data.pok = nil, nil, nil, nil, nil, nil
    Rejoin.save(data)
end

-- The join under way connected: it becomes the server to rejoin.
local function promote(data)
    if not data.pip or data.pip == "" or not data.puser or data.puser == "" then return false end
    data.ip, data.port, data.name, data.user = data.pip, data.pport, data.pname, data.puser
    local auto = data.pauto == "1"
    -- Kept for the game about to load: its Lua starts afresh, so it reads this
    -- back once (Rejoin.takeAutomaticJoin) to carry on with Autopilot. Only a
    -- rejoin after the server went away counts: the join when the game starts
    -- has the player right there.
    data.joinedAuto = (auto and data.dropped == "1") and "1" or nil
    data.dropped = nil
    data.pip, data.pport, data.pname, data.puser, data.pauto, data.pat, data.pok = nil, nil, nil, nil, nil, nil, nil
    -- A join the player made themselves: a fresh start, whatever held it.
    if not auto then data.tries, data.since, data.last, data.held, data.told = nil, nil, nil, nil, nil end
    return true, auto
end
Rejoin.promote = promote

function Rejoin.connected()
    local data = Rejoin.load()
    local promoted, auto = promote(data)
    if not promoted then return end
    -- Our try found no character (it died): the game asks for a new one, and
    -- rejoining waits until the player has joined again themselves.
    local exists = read(function() return checkSavePlayerExists() end, true)
    data.newCharacter = (auto and not exists) and "1" or nil
    -- A new character is the player's to make: no Autopilot on it.
    if data.newCharacter then data.joinedAuto = nil end
    Rejoin.save(data)
    -- Our try, back to the same character: with LuaBuddy, the world starts
    -- once loaded, without waiting for a click on Click to Start (its request
    -- ends with that loading screen, or after ten minutes).
    if auto and exists and Rejoin.wantsStart() then Rejoin.skipClickToStart() end
end

function Rejoin.wantsStart()
    local Options = read(function() return require "SecondNature/Autopilot/Options" end, nil)
    return not (Options and Options.rejoinStart) or Options.rejoinStart()
end

-- True when LuaBuddy took the request; false withdraws one still waiting.
function Rejoin.skipClickToStart(want)
    local skip = LuaBuddy and (LuaBuddy.skipClickToStartForExistingPlayer or LuaBuddy.skipClickToStart)
    if not skip then return false end
    local seconds = 600
    if want == false then seconds = false end
    local ok, accepted = pcall(skip, seconds)
    return ok and accepted == true
end

-- In a game on a server: the join worked (and is remembered, should the
-- connect have been missed), the tries start again.
function Rejoin.inGame()
    if not isClient() then return end
    local data = Rejoin.load()
    promote(data)
    data.tries, data.since, data.last, data.newCharacter, data.held, data.told = nil, nil, nil, nil, nil, nil
    data.wfail, data.wmod = nil, nil
    Rejoin.save(data)
end

-- Lua starting on the menu with a join the game said connected: on a server
-- that may not list Second Nature (none of it ran there to say so), it is the
-- server to rejoin; one that held five minutes or more counts as having worked.
-- A join with no such word (the game closed while connecting) is dropped.
function Rejoin.menuStart()
    if isClient() then return end
    -- Back on the menu, any join is over (cancelled in its queue, failed, or
    -- left): a request to go past Click to Start must not wait for a later one.
    Rejoin.skipClickToStart(false)
    local data = Rejoin.load()
    -- A join with no word that it connected (the game closed while connecting): dropped.
    if data.pip and data.pok ~= "1" then Rejoin.dropPending(); data = Rejoin.load() end
    if not data.pip then
        -- A streak of tries long cold (the game was closed while a server was down)
        -- starts again rather than being counted against "Keep trying for".
        local last = tonumber(data.last)
        if data.tries and (not last or getTimestampMs() - last > Options.rejoinIntervalMs() + 120000) then
            data.tries, data.since, data.last = nil, nil, nil
            Rejoin.save(data)
        end
        return
    end
    local began = tonumber(data.pat)
    local promoted, auto = promote(data)
    if promoted and auto and began and getTimestampMs() - began >= 300000 then data.tries, data.since, data.last = nil, nil, nil end
    Rejoin.save(data)
end

-- Whether the game just loaded came from an automatic rejoin. Read once: a
-- later respawn or load in the same session is not a rejoin.
function Rejoin.takeAutomaticJoin()
    if not isClient() then return false end
    local data = Rejoin.load()
    if data.joinedAuto ~= "1" then return false end
    data.joinedAuto = nil
    Rejoin.save(data)
    return true
end

-- The character died on the server: the game's own Exit leads to the menu,
-- where a new character is the player's to make, not a rejoin's.
function Rejoin.died(player)
    if not isClient() then return end
    if player and read(function() return player:isLocalPlayer() end, true) == false then return end
    local data = Rejoin.load()
    if not data.ip then return end
    data.newCharacter = "1"
    Rejoin.save(data)
end

-- A new character on the server (respawned there after a death): rejoining is back.
function Rejoin.playerCreated(index, player)
    if not isClient() then return end
    if player and read(function() return player:isDead() end, false) then return end
    local data = Rejoin.load()
    if data.newCharacter then data.newCharacter = nil; Rejoin.save(data) end
end

-- ------------------------------------------------------------------ the tick

Rejoin.workshopStallMs = 300000

-- The game's Workshop screen says what went wrong only in its label; its
-- event says which mod and why. Kept for the screen it came from. With no
-- screen up (every mod looked installed, so the game never showed it) the game
-- fails the connect itself: the reason is kept for the note straight away.
function Rejoin.workshopEvent(flag, id, why)
    if flag ~= "Error" then return end
    Rejoin.workshopError = {id = tostring(id), why = tostring(why or "")}
    local screen = ServerWorkshopItemScreen and ServerWorkshopItemScreen.instance
    if Rejoin.auto == true and not visible(screen) then
        local data = Rejoin.data or Rejoin.load()
        data.wfail, data.wmod = why == "VersionMismatch" and "mismatch" or "error", nil
        Rejoin.save(data)
        Rejoin.data = data
    end
end

-- Why a Workshop screen ended a try, and the mod's name when the game said
-- which (its title from the screen's own list).
function Rejoin.workshopFailure(screen, label, stalled)
    if stalled then return "stalled", nil end
    local err = Rejoin.workshopError
    local title
    for _, entry in ipairs(screen.listbox and screen.listbox.items or {}) do
        local item = entry.item or {}
        if err and item.details and tostring(item.id) == err.id then
            title = read(function() return item.details:getTitle() end, nil)
        end
    end
    local mismatchText = read(function() return getText("UI_ServerWorkshopItemError_VersionMismatch") end, nil)
    local mismatch = (err and err.why == "VersionMismatch") or (mismatchText ~= nil and label == mismatchText)
    return mismatch and "mismatch" or "error", title
end

-- The note's second line after a try the Workshop screen ended.
function Rejoin.workshopLine(data, seconds)
    local mod = (data.wmod and data.wmod ~= "") and Theme.fit(data.wmod, 260) or nil
    local again = {{"Trying again in ", colors.muted}, {seconds .. " s", colors.text}}
    local first
    if data.wfail == "mismatch" then
        -- The game's own words: either side may be the one not updated yet
        -- (a server not restarted since, or Steam not fetched it here).
        first = {(mod or "A mod") .. " is a different version here than on the server (one side has not updated yet). ", colors.warn}
    elseif data.wfail == "stalled" then
        first = {"Getting the server's mods stopped moving. ", colors.warn}
    else
        first = {"Getting " .. (mod or "the server's mods") .. " from the Workshop failed. ", colors.warn}
    end
    table.insert(again, 1, first)
    return again
end

-- A server whose mods changed, or that needs ones not installed yet, shows the
-- game's Workshop screen before the join can go on. A join of ours presses its
-- Install as soon as the game allows it (once it has the items' details), as
-- the player would. A download that fails, or a mod the server has not loaded
-- the update to (Install stays off: there is nothing to install), goes back to
-- the connect screen with Disconnect, so the next try comes round as for any
-- failed try, saying why. Returns true while that screen is up.
function Rejoin.workshop()
    local screen = ServerWorkshopItemScreen and ServerWorkshopItemScreen.instance
    if not visible(screen) then
        Rejoin.installPressed, Rejoin.installGaveUp, Rejoin.workshopMoved = nil, nil, nil
        Rejoin.workshopError, Rejoin.downloadSeen = nil, nil
        return false
    end
    if Rejoin.auto ~= true or not Options.rejoinInstallMods() then return true end
    local prompt = read(function() return getText("UI_ServerWorkshopItemScreen_Prompt") end, nil)
    local label = screen.label and screen.label.name
    -- A download that has not moved for five minutes (Steam offline, or the
    -- server gone meanwhile) is a failed try too.
    local moved, downloaded = 0, 0
    for _, entry in ipairs(screen.listbox and screen.listbox.items or {}) do
        local item = entry.item or {}
        downloaded = downloaded + (tonumber(item.downloaded) or 0)
        moved = moved + (tonumber(item.downloaded) or 0) + (item.details and 1 or 0)
    end
    if downloaded > 0 and not Rejoin.downloadSeen then
        -- A download under way: "Keep trying for" (time without getting in)
        -- starts again, so a long download does not use it up. A server that
        -- only answers with a mismatch does not: those tries end in time.
        Rejoin.downloadSeen = true
        local data = Rejoin.load()
        data.since = tostring(getTimestampMs())
        Rejoin.save(data)
        Rejoin.data = data
    end
    local now = getTimestampMs()
    if not Rejoin.workshopMoved or Rejoin.workshopMoved.amount ~= moved then Rejoin.workshopMoved = {amount = moved, at = now} end
    local stalled = now - Rejoin.workshopMoved.at > Rejoin.workshopStallMs
    if (prompt and label and label ~= prompt) or stalled then
        -- The game put an error where its prompt was (before or after Install):
        -- this try failed. Its Disconnect ends it like a failed connect, not a
        -- player's Abort, so the next try comes round.
        if not Rejoin.installGaveUp then
            local data = Rejoin.data or Rejoin.load()
            data.wfail, data.wmod = Rejoin.workshopFailure(screen, label, stalled)
            Rejoin.save(data)
            Rejoin.data = data
            Rejoin.installGaveUp, Rejoin.workshopQuit, Rejoin.pressingBack = true, true, true
            pcall(function() screen:onButtonDisconnect() end)
            Rejoin.pressingBack = nil
        end
        return true
    end
    local button = screen.installButton
    local ready = button and (button.enable == true or read(function() return button:isEnabled() end, false) == true)
    if ready and not Rejoin.installPressed then
        Rejoin.installPressed = true
        pcall(function() screen:onButtonInstall() end)
    end
    local data = Rejoin.data or Rejoin.load()
    Rejoin.data = data
    local name = (data.name and data.name ~= "") and data.name or data.ip or "the server"
    -- A note the player may close: closing it hides it, the join goes on.
    if data.told ~= "installing" then
        Rejoin.show({{"Rejoining ", colors.muted}, {name, colors.text}},
            {{Rejoin.installPressed and "Installing the mods the server needs first." or "Waiting for the list of mods the server needs.", colors.muted}}, false, "installing")
    end
    return true
end

function Rejoin.tick()
    if not Options.autoRejoin() or Rejoin.cancelled then Rejoin.hide(); return end
    if Rejoin.workshop() then return end
    local failed = Rejoin.failedTry()
    local data = Rejoin.data or Rejoin.load()
    Rejoin.data = data
    if data.goNow then
        -- The countdown already ran on the dropped server's screen: the first
        -- try at once. Read once, whatever happens next.
        Rejoin.goNow, Rejoin.goNowAt, data.goNow = true, getTimestampMs(), nil
        Rejoin.save(data)
    end
    if failed then
        local kind = Rejoin.refusal(ConnectToServer.instance.failMessage or read(function() return ConnectToServer.instance.connectLabel.name end, nil))
        if kind then hold(data, kind) end
    end
    if not failed and not Rejoin.onMenu() then
        -- A join-at-once not used within a few seconds (the menu stayed busy) lapses.
        if Rejoin.goNow and getTimestampMs() - (Rejoin.goNowAt or 0) > 15000 then Rejoin.goNow = nil end
        Rejoin.deadline = nil; Rejoin.hide(); return
    end
    local name = (data.name and data.name ~= "") and data.name or data.ip or "the server"
    -- A note, once (until its reason changes), with nothing to join.
    local function note(key, line, color)
        if data.told == key then Rejoin.hide(); return end
        Rejoin.show({{"Not rejoining ", colors.muted}, {name, colors.text}}, {{line, color}}, false, key)
    end
    if data.held == "cancel" then Rejoin.hide(); return end
    if data.held == "kick" then return note("kick", "The server kicked or banned this account: join yourself when you mean to.", colors.bad) end
    if data.held == "login" then return note("login", "The server would not take this account (password, account or game version).", colors.bad) end
    if data.held == "danger" then return note("danger", "Second Nature logged off because zombies came close while you were away: join yourself when you are back.", colors.warn) end
    if data.held == "tries" and data.wfail == "mismatch" then
        return note("tries", ((data.wmod and data.wmod ~= "") and data.wmod or "A mod") .. " still differs from the server's after "
            .. Options.rejoinForLabel() .. ": restarting Steam fetches the newest copy; or join yourself once the server has updated.", colors.warn)
    end
    if data.held == "tries" then return note("tries", "No answer for " .. Options.rejoinForLabel() .. ": join yourself when the server is back.", colors.warn) end
    if data.newCharacter then return note("died", "Your character there has died: join once yourself to make a new one.", colors.muted) end
    if not data.ip then Rejoin.hide(); return end
    local target, why, whyKey = Rejoin.target(data)
    if not target then return note(whyKey or "missing", "The account " .. tostring(data.user) .. ": " .. tostring(why) .. ".", colors.warn) end
    local now = getTimestampMs()
    local tries = tonumber(data.tries) or 0
    if not Rejoin.deadline and Rejoin.goNow then
        Rejoin.goNow = nil
        if tries == 0 then Rejoin.deadline = now end
    end
    Rejoin.deadline = Rejoin.deadline or (now + Rejoin.delayMs(tries))
    local left = Rejoin.deadline - now
    if left <= 0 then
        -- Due: unless "Keep trying for" has run out.
        if Rejoin.outOfTime(data, now) then hold(data, "tries"); Rejoin.deadline = nil; return end
        -- A failed try first goes back, as its Back button does.
        if failed then
            Rejoin.pressingBack = true
            pcall(function() ConnectToServer.instance:onBackButton() end)
            Rejoin.pressingBack = nil
        end
        Rejoin.join(target, data)
        return
    end
    local seconds = math.ceil(left / 1000)
    local first = {{"Rejoining ", colors.muted}, {target.name, colors.text}, {" as ", colors.muted}, {target.user, colors.text}}
    -- The game answers our Disconnect on its Workshop screen by pressing Back
    -- itself: the countdown is then the menu's, and the reason goes on it too.
    local second = data.wfail and Rejoin.workshopLine(data, seconds)
        or failed and {{"It did not connect. ", colors.warn}, {"Trying again in ", colors.muted}, {seconds .. " s", colors.text}}
        or {{"In ", colors.muted}, {seconds .. " s", colors.text}, {tries > 0 and ("  (try " .. (tries + 1) .. ")") or "", colors.faint}}
    Rejoin.show(first, second, true)
end

-- ----------------------------------------------------------------- the panel

local Panel
local function panelClass()
    if Panel then return Panel end
    Panel = ISPanel:derive("SecondNatureRejoinPanel")
    function Panel:render()
        ISPanel.render(self)
        local x, y = 12, 8
        for _, line in ipairs(self.lines or {}) do
            local pen = x
            for _, span in ipairs(line) do
                local c = span[2] or colors.text
                self:drawText(span[1], pen, y, c.r, c.g, c.b, c.a or 1, UIFont.Small)
                pen = pen + getTextManager():MeasureStringX(UIFont.Small, span[1])
            end
            y = y + getTextManager():getFontHeight(UIFont.Small) + 2
        end
    end
    return Panel
end

-- countdown: Join now and Cancel; else a note with Close (noteKey: shown once).
function Rejoin.show(first, second, countdown, noteKey)
    local line = getTextManager():getFontHeight(UIFont.Small)
    local function width(spans) local w = 0 for _, s in ipairs(spans) do w = w + getTextManager():MeasureStringX(UIFont.Small, s[1]) end return w end
    local buttonH = line + 6
    local w = math.max(width(first), width(second)) + 24 + 190
    local h = math.max(line * 2 + 18, buttonH + 16)
    local panel = Rejoin.panel
    if not panel then
        local class = panelClass()
        panel = class:new(0, 0, w, h)
        panel:initialise()
        panel.backgroundColor = {r = colors.window.r, g = colors.window.g, b = colors.window.b, a = 0.94}
        panel.borderColor = {r = colors.border.r, g = colors.border.g, b = colors.border.b, a = 1}
        panel.joinButton = ISButton:new(0, 0, 80, buttonH, "Join now", panel, function() Rejoin.deadline = getTimestampMs() end)
        panel.cancelButton = ISButton:new(0, 0, 80, buttonH, "Cancel", panel, function()
            if panel.noteKey then Rejoin.close(panel.noteKey) else Rejoin.cancel() end
        end)
        for _, button in ipairs({panel.joinButton, panel.cancelButton}) do button:initialise(); panel:addChild(button) end
        Rejoin.panel = panel
    end
    panel.lines, panel.noteKey = {first, second}, not countdown and noteKey or nil
    panel:setWidth(w); panel:setHeight(h)
    -- Low on the screen, clear of the menu's title and the connect screen's.
    local screenH = read(function() return getCore():getScreenHeight() end, 1080)
    panel:setX(math.floor((getCore():getScreenWidth() - w) / 2)); panel:setY(math.max(0, screenH - h - 64))
    panel.cancelButton:setTitle(countdown and "Cancel" or "Close")
    panel.joinButton:setVisible(countdown)
    panel.cancelButton:setX(w - 12 - 80); panel.cancelButton:setY(math.floor((h - buttonH) / 2))
    panel.joinButton:setX(w - 12 - 80 - 8 - 80); panel.joinButton:setY(math.floor((h - buttonH) / 2))
    if not panel.shown then panel:addToUIManager(); panel.shown = true end
    panel:setVisible(true)
    panel:bringToTop()
end

function Rejoin.hide()
    local panel = Rejoin.panel
    if panel and panel.shown then panel:setVisible(false); panel:removeFromUIManager(); panel.shown = false end
end

-- Cancel (or Abort on our try): no rejoin until the player joins a server again
-- themselves; kept in the file, as leaving a server's screen reloads Lua.
function Rejoin.cancel()
    Rejoin.cancelled = true
    local data = Rejoin.data or Rejoin.load()
    hold(data, "cancel")
    Rejoin.data = data
    Rejoin.hide()
end

-- Close on a note: not shown again until its reason changes.
function Rejoin.close(key)
    local data = Rejoin.data or Rejoin.load()
    data.told = key
    Rejoin.save(data)
    Rejoin.data = data
    Rejoin.hide()
end

-- The screen the game shows in place of the world when the server goes away
-- (ServerDisconnectState: Lua events are cleared there, the UI still updates):
-- the same countdown, then its own "Quit to menu", so the menu can rejoin.
function Rejoin.disconnectScreen(ui, reason)
    Log.flush()
    if not ui or not Options.autoRejoin() then return end
    local kind = Rejoin.refusal(reason)
    if kind then
        -- Kicked or banned (or refused): held until the player joins again themselves.
        local data = Rejoin.load()
        if data.ip then hold(data, kind) end
        return
    end
    -- The game's server list cannot be read here (its account store is closed
    -- on this screen): a remembered server is enough; the menu checks the rest.
    local data = Rejoin.load()
    if not data.ip or not data.user or data.newCharacter or data.held then return end
    -- The server went away under the player: the rejoin that follows is one
    -- nobody may be there for.
    data.dropped = "1"
    Rejoin.save(data)
    local update = ui.update
    local deadline = getTimestampMs() + Options.rejoinDelayMs()
    -- The game cleared every UI element on the way here: a panel from before is gone.
    Rejoin.panel = nil
    Rejoin.cancelled, Rejoin.deadline = nil, nil
    ui.update = function(self, ...)
        if update then update(self, ...) end
        if Rejoin.cancelled then Rejoin.hide(); return end
        local left = deadline - getTimestampMs()
        data = Rejoin.data or data
        if left <= 0 then
            Rejoin.hide()
            data.goNow = "1"
            Rejoin.save(data)
            self:onToMainMenu()
            return
        end
        Rejoin.show({{"The server went away. ", colors.warn}, {"Rejoining ", colors.muted}, {data.name or data.ip, colors.text}},
            {{"Back to the menu in ", colors.muted}, {math.ceil(left / 1000) .. " s", colors.text}}, true)
        -- "Join now" sets the deadline Rejoin.tick reads; here it means: now.
        if Rejoin.deadline then deadline, Rejoin.deadline = 0, nil end
    end
end

function Rejoin.hookDisconnect()
    local original = ISServerDisconnectUI_OnServerDisconnectUI
    if type(original) ~= "function" or Rejoin.disconnectHooked == original then return end
    local wrapped = function(reason, ...)
        local result = original(reason, ...)
        pcall(Rejoin.disconnectScreen, ISServerDisconnectUI and ISServerDisconnectUI.instance, reason)
        return result
    end
    Rejoin.disconnectHooked = wrapped
    ISServerDisconnectUI_OnServerDisconnectUI = wrapped
end

function Rejoin.install()
    Rejoin.hook()
    Rejoin.hookDisconnect()
    -- A join of ours that fails after connecting reloaded Lua first: its own
    -- flag went with it, so it comes back from the file (before menuStart
    -- settles the join under way).
    if Rejoin.auto == nil then Rejoin.auto = Rejoin.load().pauto == "1" end
    pcall(Rejoin.menuStart)
    if Rejoin.installed then return end
    Rejoin.installed = true
    if Events.OnFETick then
        Events.OnFETick.Add(function()
            local ok, failure = pcall(Rejoin.tick)
            if not ok and not Rejoin.logged then
                Rejoin.logged = true
                print("[SecondNature] Rejoin skipped: " .. tostring(failure))
            end
        end)
    end
    if Events.OnConnectionStateChanged then
        Events.OnConnectionStateChanged.Add(function(state)
            -- The server resets Lua after Connected and may not load this mod for OnConnected.
            if state ~= "Connected" or not LuaBuddy or not LuaBuddy.skipClickToStartForExistingPlayer then return end
            local pending = Rejoin.load()
            if pending.pip and pending.pauto == "1" and not pending.held and Rejoin.wantsStart() then
                pcall(LuaBuddy.skipClickToStartForExistingPlayer, 600)
            end
        end)
    end
    Events.OnGameStart.Add(Rejoin.inGame)
    if Events.OnServerWorkshopItems then
        Events.OnServerWorkshopItems.Add(function(flag, a, b) pcall(Rejoin.workshopEvent, flag, a, b) end)
    end
    if Events.OnPlayerDeath then Events.OnPlayerDeath.Add(function(player) pcall(Rejoin.died, player) end) end
    if Events.OnCreatePlayer then Events.OnCreatePlayer.Add(function(index, player) pcall(Rejoin.playerCreated, index, player) end) end
end

return Rejoin
