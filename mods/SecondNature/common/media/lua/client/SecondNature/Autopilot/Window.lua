-- The Second Nature window: the core's window shell (Core/UI/Kit/Window) with Autopilot's tabs, its one-line strip for a
-- running job, and the choices its rows open. What each tab shows is Views'; this keeps which tabs there are, the open and
-- toggle entry points, what the window looks at while a tab is open, and its menus. An open window pauses nothing.
require "ISUI/ISButton"
require "ISUI/ISContextMenu"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Controller = require "SecondNature/Autopilot/Controller"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local Jobs = require "SecondNature/Autopilot/Jobs"
local Kitchen = require "SecondNature/Autopilot/Kitchen"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Preferences = require "SecondNature/Autopilot/Preferences"
local Registry = require "SecondNature/Autopilot/Registry"
local Kit = require "SecondNature/Core/UI/Kit"
local Shell = require "SecondNature/Core/UI/Kit/Window"
local Num = require "SecondNature/Core/Lang/Num"
local Menu = require "SecondNature/Core/UI/Menu"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local RowKinds = require "SecondNature/Autopilot/RowKinds"
local Tiers = require "SecondNature/Autopilot/TierTargets"
local Views = require "SecondNature/Autopilot/Views"

local Handles = require "SecondNature/Autopilot/Handles"
local Window = {}
Handles.UI = Window
Window.windows = {}

-- One open window per local player: its state, the core window it lives in (`window`) and its row list (`body`).
local Host = {}
Host.__index = Host
Window.Host = Host

local colors = Theme.colors
local refreshMs = 500

-- The sizes the window was always made at, from the font: never narrower than its tabs, so Settings stays inside; never
-- wider or taller than the player's part of a split screen.
local function sizes(playerNum)
    local line = Theme.line()
    local _, _, screenW, screenH = Shell.viewport(playerNum)
    local tabs = 12
    for _, view in ipairs(Views.order) do tabs = tabs + Theme.width(view.title) + line + 2 end
    return {line = line, screenW = screenW, screenH = screenH,
        minWidth = math.min(math.max(line * 15, tabs), screenW - 16), width = math.min(math.max(line * 21, tabs + line * 2), screenW - 16),
        minHeight = math.min(line * 9, screenH - 30)}
end

-- The strip: a running job reduced to one line, for leaving on screen.
local function stripDraw(strip)
    local host, line = strip.host, Theme.line()
    local status = host.status or {}
    local c = Registry.color(Registry.shown(status)) or colors.accent
    strip:drawRect(0, 0, 3, strip.height, 1, c.r, c.g, c.b)
    local icon = Theme.icon(Registry.icon(Registry.shown(status)) or Look.defaultIcon)
    if icon then strip:drawTextureScaledAspect(icon, 8, math.floor((strip.height - line) / 2), line, line, 1, 1, 1, 1) end
    local text = status.active and (Look.plain(status.decisionLabel) or Jobs.title(status)) or "Nothing running"
    local stop = Theme.width("Stop")
    strip.stopX = strip.width - stop - 10
    local over = strip.pointer and strip:getMouseX() >= strip.stopX - 4
    local tone = over and colors.bad or colors.dim
    local font = Theme.metrics().small
    strip:drawText("Stop", strip.stopX, math.floor((strip.height - line) / 2), tone.r, tone.g, tone.b, 1, font)
    strip:drawText(Theme.fit(text, strip.stopX - line - 24), line + 16, math.floor((strip.height - line) / 2),
        colors.text.r, colors.text.g, colors.text.b, 1, font)
    local kind = Registry.progressKind(status)
    local progress = status.active and kind and status.progress and status.progress[kind]
    if progress and not progress.capped then
        strip:drawRect(3, strip.height - 3, (strip.width - 3) * progress.fraction, 3, 0.9, c.r, c.g, c.b)
    end
end

local function stripBuild(host, strip)
    strip.host = host
    strip.prerender = stripDraw
    strip.onMouseMove = function(self) self.pointer = true end
    strip.onMouseMoveOutside = function(self) self.pointer = nil end
    strip.onMouseDown = function(self)
        if not self.pointer or self:getMouseX() < (self.stopX or self.width) - 4 then return false end
        Jobs.stop(host.player, "strip")
        return true
    end
end

-- The "_" in the title bar: shrink to the strip, or back. Only while something runs.
local function placeMiniButton(host)
    local window, button = host.window, host.miniButton
    if not button then return end
    local size = window:titleBarHeight() - 2
    button:setX(window.width - size * 2 - 6)
    button:setVisible(host.status ~= nil and host.status.active == true)
end

-- Geometry is kept per player through Preferences (Core/Data/Store): where the window is, a size only once the player
-- chose one, and whether the strip is wanted.
local function geometry(host)
    return {
        load = function() return host.geometry end,
        save = function(_, g) host:saveGeometry(g) end,
    }
end

function Host:saveGeometry(g)
    local window = self.window
    -- (While the strip shows, the size to keep is the window's own: the strip's is only its look.)
    local full = window.mini and window.fullSize or nil
    g = g or {x = window.x, y = window.y, width = full and full.width or window.width, height = full and full.height or window.height}
    local kept = self.geometry
    kept.x, kept.y = math.floor(g.x), math.floor(g.y)
    kept.width = (window.userSized or self.keepWidth) and math.floor(g.width) or nil
    kept.height = window.userSized and math.floor(g.height) or nil
    if Preferences.saveGeometry(self.player, kept) then return true end
    self.geometryUnsaved = true
end

local function create(player)
    local index = player:getPlayerNum()
    local host = setmetatable({player = player, view = "now", nextRefresh = 0, geometry = Preferences.geometry(player)}, Host)
    -- A width the player chose, kept when only the height went back to fitting.
    host.keepWidth = host.geometry.width ~= nil and host.geometry.height == nil or nil
    RowKinds.install()
    local m = sizes(index)
    local scale = math.max(1, Theme.metrics().smallH / 18)
    local tabs = {}
    for _, view in ipairs(Views.order) do tabs[#tabs + 1] = {id = view.id, title = view.title, right = view.id == "settings"} end
    host.window = Kit.window({
        id = "autopilot.window", title = Theme.brand, player = index, accent = colors.accent,
        width = m.width / scale, height = m.minHeight / scale, minWidth = m.minWidth / scale, minHeight = m.minHeight / scale,
        tabs = tabs, current = host.view, geometry = geometry(host), closeOnDeath = true, focusOnShow = false, escape = false,
        build = function(window, body)
            host.window = window
            host.body = Kit.rows(body, {id = "autopilot.window", module = "autopilot", player = index})
            window:setList(host.body)
            local size = window:titleBarHeight() - 2
            local button = ISButton:new(window.width - size * 2 - 6, 1, size, size, "_", host, Host.toggleMini)
            button.tooltip = "Shrink to one line, or back."
            button:initialise()
            button.borderColor.a, button.backgroundColor.a = 0, 0
            window:addChild(button)
            host.miniButton = button
        end,
        layout = function(window, body, w, h)
            Kit.place(host.body, 1, 0, w - 2, h)
            placeMiniButton(host)
        end,
        mini = {
            height = function() return Theme.line() + 12 end,
            width = function() return math.floor(Theme.line() * 15) end,
            build = function(_, strip) stripBuild(host, strip) end,
            layout = function() placeMiniButton(host) end,
        },
        update = function() host:update() end,
        onTab = function(id) host:onTab(id) end,
        onClose = function() host:closed() end,
        onRightClick = function() return host:openWindowMenu() end,
        onResetSize = function(_, corner) host:resetSize(corner) end,
    })
    local window = host.window
    host.defaultWidth = math.floor(m.width / scale * scale)
    -- Binding the window's key: while it waits for one, every key of this window's player is the window's (in split screen,
    -- another player's keys stay theirs).
    local press, release, consumed = window.onKeyPress, window.onKeyRelease, window.isKeyConsumed
    window.onKeyPress = function(self, key) if host.capturing and self:keyboardMine() then return end return press(self, key) end
    window.onKeyRelease = function(self, key)
        if host.capturing and self:keyboardMine() then return host:captureKey(key) end
        return release(self, key)
    end
    window.isKeyConsumed = function(self, key)
        if host.consumed == key then host.consumed = nil; return true end
        if host.capturing and self:keyboardMine() then return true end
        return consumed(self, key)
    end
    return host
end

-- The window's own right-click menu: Stop, back to fitting the contents, Close.
function Host:openWindowMenu()
    if not self.status then return false end
    local host = self
    Menu.open(self.player:getPlayerNum(), {
        {id = "stop", label = "Stop", icon = "stop", when = function() return host.status.active == true end, run = function() Jobs.stop(host.player, "window-menu") end},
        {id = "fit", label = "Fit window to contents", icon = "fit", when = function() return host.window.userSized == true or host.keepWidth == true end, run = function() host:resetSize(true) end},
        {id = "close", label = "Close", icon = "close", run = function() host:close() end},
    }, {module = "autopilot"}, getMouseX(), getMouseY())
    return true
end

-- Back to fitting the contents: both sizes (the corner), or only the height (the bottom edge).
function Host:resetSize(both)
    local window = self.window
    window.userSized, window.grown = false, 0
    self.keepWidth = both == false or nil
    if both ~= false and self.defaultWidth then window:setWidth(self.defaultWidth) end
    log:detail("ui.fit", {"width", both ~= false}, self.player)
    self:saveGeometry()
    self:invalidate(true)
end

function Host:toggleMini()
    self.geometry.mini = not self.geometry.mini or nil
    log:detail("ui.mini", {"on", self.geometry.mini == true}, self.player)
    self:saveGeometry()
    self:invalidate(true)
end

-- A context menu at the pointer for this player, for code that fills one itself (a dressing list).
function Host:menu()
    return ISContextMenu.get(self.player:getPlayerNum(), getMouseX(), getMouseY())
end

-- A list of values to choose from, at the pointer: each with its icon (the next free step of the ladder when it names
-- none), the current one ticked.
function Host:choose(entries)
    return Menu.open(self.player:getPlayerNum(), entries, {module = "autopilot", list = self.body}, getMouseX(), getMouseY())
end

function Host:chooseJob(job)
    log:event("ui.choose", {"job", job.id, "disabled", job.disabled, "reason", job.reason}, self.player)
    if job.id == "tier" then
        self:choose(Jobs.tierEntries(job.tiers))
        return
    end
    Jobs.launch(self.player, job.mode)
end

function Host:openPlanEditor()
    self.planDraft = {ids = {}, goals = {}, policy = "alternate"}
    self:invalidate(true)
end

function Host:closePlanEditor()
    self.planDraft = nil
    self:invalidate(true)
end

function Host:togglePlanned(id)
    local draft = self.planDraft
    if not draft then return end
    for index, planned in ipairs(draft.ids) do
        if planned == id then table.remove(draft.ids, index); draft.goals[id] = nil; self:invalidate(true); return end
    end
    draft.ids[#draft.ids + 1] = id
    self:invalidate(true)
end

-- These three are changed by clicking their row, each click going to the next value, so no menu is needed.
function Host:nextPlanGoal(id)
    local draft = self.planDraft
    if not draft then return end
    local goal = (draft.goals[id] or 10) % 10 + 1
    draft.goals[id] = goal ~= 10 and goal or nil
    self:invalidate()
end

function Host:nextPlanPolicy()
    local draft = self.planDraft
    if not draft then return end
    for index, policy in ipairs(Jobs.policies) do
        if policy.id == draft.policy then draft.policy = Jobs.policies[index % #Jobs.policies + 1].id; break end
    end
    self:invalidate()
end

function Host:startPlan()
    if not self.planDraft then return end
    local started, message = Jobs.startPlan(self.player, self.planDraft)
    if started then self.planDraft = nil else self.startError = message end
    self:invalidate(true)
end

-- Off, then level 1 up to 10, then off again.
function Host:nextIdleTrain(id)
    local goal = (IdleTraining.goal(id) + 1) % 11
    IdleTraining.set(id, goal)
    log:event("ui.setting", {"idleTrain." .. id, goal}, self.player)
    self:invalidate()
end

-- Every other job, each with its icon; one that cannot start now is greyed with why.
function Host:openSwitchMenu()
    self:choose(Jobs.entries(self.player, self.status, {grouped = true, unavailable = false, empty = "Nothing else is available now"}))
end

function Host:setRange(id)
    Preferences.setRange(self.player, id)
    Controller.setCollectNearby(self.player, Preferences.collectNearby(self.player))
    log:event("ui.setting", {"supplyRange", id}, self.player)
    self:lookAgain()
end

function Host:openRangeMenu()
    local host, current, entries = self, Preferences.range(self.player), {}
    local rangeIcons = {walk = "walk", reach = Look.menuIcon("reach"), carried = Look.menuIcon("carried")}
    for _, entry in ipairs(Preferences.ranges) do
        entries[#entries + 1] = {id = entry.id, label = entry.label, icon = rangeIcons[entry.id], checked = entry.id == current,
            run = function() host:setRange(entry.id) end}
    end
    self:choose(entries)
end

function Host:setOption(id, value)
    Options.set(id, value)
    log:event("ui.setting", {id, value}, self.player)
    self:lookAgain()
end

local function valueEntry(host, id, value, label, checked)
    return {id = id .. "." .. tostring(value), label = label, checked = checked, run = function() host:setOption(id, value) end}
end

function Host:openRadiusMenu()
    local current, entries = Options.searchRadius(), {}
    for _, tiles in ipairs({3, 5, 8, 10, 15, 20, 25, 30}) do entries[#entries + 1] = valueEntry(self, "searchRadius", tiles, tiles .. " tiles", tiles == current) end
    self:choose(entries)
end

-- A distance setting picked from a short list of tiles; 0 reads as Off where the setting allows it.
function Host:openTilesMenu(id, list)
    local current, entries = tonumber(Options.option(id):getValue()), {}
    for _, tiles in ipairs(list) do entries[#entries + 1] = valueEntry(self, id, tiles, tiles == 0 and "Off" or (tiles .. " tiles"), tiles == current) end
    self:choose(entries)
end

-- One menu for every setting with a list of choices.
function Host:openChoiceMenu(id)
    local current, entries = Options.choiceIndex(id), {}
    for index, entry in ipairs(Options.choiceEntries(id)) do
        if Options.choiceShown(entry) then entries[#entries + 1] = valueEntry(self, id, index, entry.label, index == current) end
    end
    self:choose(entries)
end

-- A tier shows the moodle's picture in its tint; "None" has none of its own.
function Host:openMinimumMenu(group)
    local host, entries = self, {}
    for _, item in ipairs(Options.minimumItems(group)) do
        entries[#entries + 1] = {id = item.id, label = item.label .. ": " .. item.choices[item.index].label, icon = Theme.icon(Registry.icon(item.kind)),
            children = function()
                local out = {}
                for index, choice in ipairs(item.choices) do
                    local entry = valueEntry(host, item.id, index, choice.label, index == item.index)
                    entry.icon = "stop"
                    if choice.tier > 0 then
                        local texture, tint = Tiers.texture(item.kind, choice.tier)
                        if texture then entry.icon, entry.tint = texture, tint end
                    end
                    out[#out + 1] = entry
                end
                return out
            end}
    end
    self:choose(entries)
end

function Host:copyReport()
    local ok = pcall(function() Clipboard.setClipboard(Views.report(self.player, self.status)) end)
    log:flush()
    self.copied = ok and "Copied." or "The clipboard is not available here."
    self:invalidate()
end

-- Waiting for a key starts only for the player who has the keyboard; a second call stops waiting.
function Host:beginCapture()
    if not self.capturing and not self.window:keyboardMine() then return end
    self.capturing, self.keyTaken = not self.capturing or nil, nil
    self:invalidate()
end

-- The key pressed while the window waits for one: a key another binding uses is refused, visibly; Escape cancels.
function Host:captureKey(key)
    self.consumed = key
    if key ~= Keyboard.KEY_ESCAPE and key ~= 0 and not Options.bindableWindowKey(key) then
        self.keyTaken = getKeyName(key)
        self:invalidate()
        return
    end
    self.capturing, self.keyTaken = nil, nil
    if key > 0 and key ~= Keyboard.KEY_ESCAPE then Options.set("openWindow", key) end
    self:invalidate()
end

-- The tab chosen (by its strip, the controller's bumpers or `show`).
function Host:onTab(id)
    if self.view == id then return end
    log:detail("ui.tab", {"view", id}, self.player)
    self.view, self.copied = id, nil
    if self.capturing then self:beginCapture() end
    self.freshView = true
    self.forceSupplies = id == "supplies"
    self.kitchen, self.kitchenAt = nil, nil
    self:invalidate(true)
end

function Host:show(id)
    if self.view == id then return end
    self.window:select(id)
    if self.view ~= id then self:onTab(id) end
end

function Host:lookAgain()
    self.forceSupplies = true
    self:invalidate()
end

-- Rebuild now. `reset` also lets an unsized window shrink to the new content.
function Host:invalidate(reset)
    self.nextRefresh = 0
    -- A click on the Kitchen tab (a setting) is seen at once.
    if self.view == "kitchen" then
        self.kitchenAt = nil
        if Kitchen.lookAgain then Kitchen.lookAgain(self.player) end
    end
    if reset then self.resetFit = true end
    if self.window:getIsVisible() and self.body then self:refresh() end
end

local supplyViews = {now = true, supplies = true}

-- Grows the window to its rows (until the player chose a size) and keeps it on the player's part of the screen while
-- nobody holds it.
function Host:fit(reset)
    local window = self.window
    -- The font may have changed since the window was made: never narrower than the tabs, and an unsized window keeps the
    -- width the font gives.
    local m = sizes(window.player)
    window.minimumWidth = math.min(math.max(m.minWidth, window.tabs and window.tabs:minWidth() + 2 or 0), m.screenW - 16)
    window.minimumHeight = m.minHeight
    self.defaultWidth = math.max(m.width, window.minimumWidth)
    if not window.mini then
        local width = (window.userSized or self.keepWidth) and Num.clamp(window.width, window.minimumWidth, m.screenW) or self.defaultWidth
        if width ~= window.width then window:setWidth(width); window:layoutBody() end
    end
    window:fit(self.body.contentHeight, reset)
    if window.moving or (isMouseButtonDown and isMouseButtonDown(0) and window.resizeWidget and window.resizeWidget.resizing) then return end
    local left, top, screenW, screenH = Shell.viewport(window.player)
    window:setX(Num.clamp(window:getX(), left, math.max(left, left + screenW - window.width)))
    window:setY(Num.clamp(window:getY(), top, math.max(top, top + screenH - window.height)))
end

function Host:refresh()
    local player = self.player
    self.status = Controller.status(player)
    local now = Clock.wallMs()
    -- The radius scan belongs to the views that show it, at a calm pace.
    local running = self.status.active or self.status.switching
    local mini = self.geometry.mini and self.status.active
    if supplyViews[self.view] and not mini and not (running and self.view == "now")
            and (self.forceSupplies or not self.reportAt or now < self.reportAt or now - self.reportAt >= (self.view == "supplies" and 1000 or 5000)) then
        self.report = Controller.prepare(player, Preferences.collectNearby(player), true, self.forceSupplies)
        self.reportAt, self.forceSupplies = now, nil
    end
    -- The kitchen is looked over only while its tab is open, every two seconds.
    if self.view == "kitchen" and not mini and (not self.kitchenAt or now < self.kitchenAt or now - self.kitchenAt >= 2000) then
        local ok, summary = pcall(Kitchen.summary, player, now)
        if not ok then log:detail("ui.kitchen", {"error", tostring(summary)}, player) end
        self.kitchen, self.kitchenAt = ok and summary or nil, now
    end
    if self.wasRunning ~= running then self.wasRunning, self.resetFit = running, true end
    if running then self.startError = nil end
    local window = self.window
    self.accent = running and Registry.color(Registry.shown(self.status)) or colors.accent
    if window.tabs then window.tabs.accent = self.accent end
    window:setTitle(self.geometry.mini and running and Jobs.title(self.status) or Theme.brand)
    window:setMini(mini == true)
    self.mini = window.mini
    placeMiniButton(self)
    self.collected = nil
    local fresh = self.freshView
    self.freshView = nil
    self.body:setRows(Views[self.view](self), not fresh)
    local reset = self.resetFit
    self.resetFit = nil
    self:fit(reset)
    -- Opened from a line on the Now tab or the Health panel: that card in view.
    if self.focusCard and self.view == "body" then
        local body = self.body
        for _, entry in ipairs(body.layout) do
            if entry.row.kind == "card" and entry.row.label == self.focusCard then
                body.scroll = math.min(entry.y, math.max(0, body.contentHeight - body.height))
                body:clamp()
            end
        end
        self.focusCard = nil
    end
end

function Host:update()
    local now = Clock.wallMs()
    if now < self.nextRefresh then return end
    self.nextRefresh = now + refreshMs
    self:refresh()
end

function Host:close() self.window:close() end

-- The core window has closed (by the player, Escape, the controller's B or the survivor's death).
function Host:closed()
    if self.capturing then self:beginCapture() end
    if self.body then self.body:hideTip() end
    log:detail("ui.close", nil, self.player)
end

function Host:isVisible() return self.window:getIsVisible() end

function Window.open(player)
    local index = player:getPlayerNum()
    local host = Window.windows[index]
    if host and host.player ~= player then host:close(); host = nil end
    if not host then
        host = create(player)
        Window.windows[index] = host
    end
    host.window:show()
    host.forceSupplies, host.resetFit, host.kitchenAt = true, true, nil
    host:refresh()
    log:event("ui.open", {"view", host.view, "mode", host.status.mode, "active", host.status.active}, player)
    return host
end

function Window.toggle(player)
    local host = Window.windows[player:getPlayerNum()]
    if host and host.player == player and host:isVisible() then host:close(); return end
    return Window.open(player)
end

return Window
