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
local Options = require "AutoMindful/Options"
local Theme = require "AutoMindful/Theme"
local colors = Theme.colors

local Rejoin = {}
local FILE = "AutoMindful/rejoin.txt"
-- ip..user: the last server joined; pip..pauto: the join under way (connecting
-- reloads all Lua with the server's mods before it connects, so it is kept here).
-- goNow: we left a dropped server's screen for the menu ourselves after a
-- countdown, so the menu joins without a second one.
-- refused: kicked or banned; newCharacter: the character there died. Either
-- holds rejoining until the player joins again themselves.
local KEYS = {"ip", "port", "name", "user", "tries", "newCharacter", "refused", "goNow", "pip", "pport", "pname", "puser", "pauto"}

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

-- The saved server and account it names, or nil and why not.
function Rejoin.target(data)
    if not data.ip or not data.port or not data.user then return nil end
    for _, server in ipairs(read(function() return getServerList() end, {}) or {}) do
        if read(function() return server:getIp() end, nil) == data.ip and tostring(read(function() return server:getPort() end, "")) == data.port then
            local accounts = read(function() return server:getAccounts() end, nil)
            for index = 0, accounts and accounts:size() - 1 or -1 do
                local account = accounts:get(index)
                if read(function() return account:getUserName() end, nil) == data.user then
                    if not read(function() return account:isSavePwd() end, false) then
                        return nil, "its password is not saved in the server list"
                    end
                    return {server = server, account = account, name = read(function() return server:getName() end, data.name or data.ip), user = data.user}
                end
            end
        end
    end
    return nil, "it is no longer in the server list"
end

-- A kick or a ban is the server's say: never rejoined by itself. The game's
-- own words for them (translated), else the English ones.
local refusals = {"UI_Policy_Ban", "UI_Policy_BanReason", "UI_Policy_Kick", "UI_Policy_KickReason", "UI_GameLoad_KickChecksum",
    "UI_OnConnectFailed_Banned", "UI_OnConnectFailed_BannedReason", "UI_servers_SteamIDBanned"}
function Rejoin.refused(reason)
    reason = tostring(reason or "")
    if reason == "" then return false end
    local lower = reason:lower()
    if lower:find("kicked", 1, true) or lower:find("banned", 1, true) then return true end
    for _, key in ipairs(refusals) do
        local text = read(function() return getText(key) end, nil)
        -- Up to a reason or a name the text carries ("%1", ":").
        local stem = text and text ~= key and text:match("^([^%%:]+)")
        if stem and #stem > 8 and reason:find(stem, 1, true) then return true end
    end
    return false
end

-- Waiting after tries that did not reach the game: the chosen delay, then
-- longer each time so a server that is down is not hammered (at once included).
function Rejoin.delayMs(tries)
    local chosen = Options.rejoinDelayMs()
    if tries <= 0 then return chosen end
    return math.max(chosen, math.min(60000, 10000 * tries))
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
    data.tries = tostring((tonumber(data.tries) or 0) + 1)
    Rejoin.save(data)
    Rejoin.joining = true
    Rejoin.deadline = nil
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
        Rejoin.save(data)
        return connect(self, previousScreen, serverName, userName, password, ip, localIP, port, ...)
    end
    local onConnected = ConnectToServer.OnConnected
    ConnectToServer.OnConnected = function(self, ...)
        pcall(Rejoin.connected)
        return onConnected(self, ...)
    end
end

-- The join under way connected: it becomes the server to rejoin.
local function promote(data)
    if not data.pip or data.pip == "" or not data.puser or data.puser == "" then return false end
    data.ip, data.port, data.name, data.user = data.pip, data.pport, data.pname, data.puser
    local auto = data.pauto == "1"
    data.pip, data.pport, data.pname, data.puser, data.pauto = nil, nil, nil, nil, nil
    -- A join the player made: a fresh start for the tries.
    if not auto then data.tries = nil end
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
    -- A join the player made themselves: whatever held rejoining is over.
    if not auto then data.refused = nil end
    Rejoin.save(data)
end

-- In a game on a server: the join worked (and is remembered, should the
-- connect have been missed), the tries start again.
function Rejoin.inGame()
    if not isClient() then return end
    local data = Rejoin.load()
    promote(data)
    data.tries, data.newCharacter = nil, nil
    Rejoin.save(data)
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

-- ------------------------------------------------------------------ the tick

function Rejoin.tick()
    if not Options.autoRejoin() or Rejoin.cancelled then Rejoin.hide(); return end
    local failed = Rejoin.failedTry()
    if failed and Rejoin.refused(ConnectToServer.instance.failMessage or read(function() return ConnectToServer.instance.connectLabel.name end, nil)) then
        local data = Rejoin.data or Rejoin.load()
        if not data.refused then data.refused = "1"; Rejoin.save(data) end
        Rejoin.data = data
    end
    if not failed and not Rejoin.onMenu() then Rejoin.deadline = nil; Rejoin.hide(); return end
    local data = Rejoin.data or Rejoin.load()
    Rejoin.data = data
    if data.refused then
        Rejoin.show({{"Not rejoining " .. (data.name ~= "" and data.name or "the server"), colors.text}},
            {{"The server kicked or banned this account: join yourself when you mean to.", colors.bad}}, false)
        return
    end
    if data.newCharacter then
        Rejoin.show({{"Not rejoining " .. (data.name ~= "" and data.name or "the server"), colors.text}},
            {{"Your character there has died: join once yourself to make a new one.", colors.muted}}, false)
        return
    end
    local target, why = Rejoin.target(data)
    if not target then
        if why and data.ip then
            Rejoin.show({{"Not rejoining " .. (data.name or data.ip), colors.text}}, {{"The account " .. data.user .. ": " .. why .. ".", colors.warn}}, false)
        else Rejoin.hide() end
        return
    end
    local now = getTimestampMs()
    local tries = tonumber(data.tries) or 0
    if not Rejoin.deadline and data.goNow then
        -- The countdown was on the dropped server's screen: the first try at once.
        data.goNow = nil
        Rejoin.save(data)
        if tries == 0 then Rejoin.deadline = now end
    end
    Rejoin.deadline = Rejoin.deadline or (now + Rejoin.delayMs(tries))
    local left = Rejoin.deadline - now
    if left <= 0 then
        -- A failed try first goes back, as its Back button does.
        if failed then ConnectToServer.instance:onBackButton() end
        Rejoin.join(target, data)
        return
    end
    local seconds = math.ceil(left / 1000)
    local first = {{"Rejoining ", colors.muted}, {target.name, colors.text}, {" as ", colors.muted}, {target.user, colors.text}}
    local second = failed and {{"It did not connect. ", colors.warn}, {"Trying again in ", colors.muted}, {seconds .. " s", colors.text}}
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

function Rejoin.show(first, second, countdown)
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
        panel.cancelButton = ISButton:new(0, 0, 80, buttonH, "Cancel", panel, function() Rejoin.cancel() end)
        for _, button in ipairs({panel.joinButton, panel.cancelButton}) do button:initialise(); panel:addChild(button) end
        Rejoin.panel = panel
    end
    panel.lines = {first, second}
    panel:setWidth(w); panel:setHeight(h)
    panel:setX(math.floor((getCore():getScreenWidth() - w) / 2)); panel:setY(24)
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

-- Cancel: no rejoin until the next time Lua starts (after a server, or the game).
function Rejoin.cancel()
    Rejoin.cancelled = true
    Rejoin.hide()
end

-- The screen the game shows in place of the world when the server goes away
-- (ServerDisconnectState: Lua events are cleared there, the UI still updates):
-- the same countdown, then its own "Quit to menu", so the menu can rejoin.
function Rejoin.disconnectScreen(ui, reason)
    if not ui or not Options.autoRejoin() then return end
    if Rejoin.refused(reason) then
        -- Kicked or banned: held until the player joins again themselves.
        local data = Rejoin.load()
        if data.ip then data.refused = "1"; Rejoin.save(data) end
        return
    end
    -- The game's server list cannot be read here (its account store is closed
    -- on this screen): a remembered server is enough; the menu checks the rest.
    local data = Rejoin.load()
    if not data.ip or not data.user or data.newCharacter then return end
    local update = ui.update
    local deadline = getTimestampMs() + Options.rejoinDelayMs()
    -- The game cleared every UI element on the way here: a panel from before is gone.
    Rejoin.panel = nil
    Rejoin.cancelled, Rejoin.deadline = nil, nil
    ui.update = function(self, ...)
        if update then update(self, ...) end
        if Rejoin.cancelled then Rejoin.hide(); return end
        local left = deadline - getTimestampMs()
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
    -- flag went with it, so it comes back from the file.
    if Rejoin.auto == nil then Rejoin.auto = Rejoin.load().pauto == "1" end
    if Rejoin.installed then return end
    Rejoin.installed = true
    if Events.OnFETick then
        Events.OnFETick.Add(function()
            local ok, failure = pcall(Rejoin.tick)
            if not ok and not Rejoin.logged then
                Rejoin.logged = true
                print("[AutoMindful] Rejoin skipped: " .. tostring(failure))
            end
        end)
    end
    Events.OnGameStart.Add(Rejoin.inGame)
    if Events.OnPlayerDeath then Events.OnPlayerDeath.Add(function(player) pcall(Rejoin.died, player) end) end
end

return Rejoin
