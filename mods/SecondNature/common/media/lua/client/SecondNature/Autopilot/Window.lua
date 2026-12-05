require "ISUI/ISCollapsableWindow"
require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISContextMenu"
local Controller = require "SecondNature/Autopilot/Controller"
local IdleTraining = require "SecondNature/Autopilot/IdleTraining"
local Jobs = require "SecondNature/Autopilot/Jobs"
local Kitchen = require "SecondNature/Autopilot/Kitchen"
local log = require("SecondNature/Core/Runtime/Log").module("autopilot")
local Options = require "SecondNature/Autopilot/Options"
local Preferences = require "SecondNature/Autopilot/Preferences"
local Registry = require "SecondNature/Autopilot/Registry"
local Rows = require "SecondNature/Autopilot/Rows"
local Theme = require "SecondNature/Core/UI/Theme"
local Look = require "SecondNature/Autopilot/Look"
local Icons = require "SecondNature/Core/UI/Menu"
local Tiers = require "SecondNature/Autopilot/TierTargets"
local Views = require "SecondNature/Autopilot/Views"

local Handles = require "SecondNature/Autopilot/Handles"
local Window = ISCollapsableWindow:derive("SecondNatureWindow")
Handles.UI = Window
Window.windows = {}

local colors = Theme.colors
local refreshMs = 500

-- A flat strip of text tabs. Settings sits at the right, apart from the content.
local Tabs = ISPanel:derive("SecondNatureTabs")
function Tabs:onMouseMove() self.pointer = true end
function Tabs:onMouseMoveOutside() self.pointer = nil end
function Tabs:at()
    if not self.pointer then return nil end
    local x = self:getMouseX()
    for _, tab in ipairs(self.slots or {}) do if x >= tab.x and x < tab.x + tab.w then return tab end end
end
function Tabs:arrange()
    local x, gap, line = 6, 2, Theme.line()
    self.slots = {}
    for _, view in ipairs(Views.order) do
        local w = Theme.width(view.title) + line
        local slot = {id=view.id, title=view.title, w=w, x=x}
        if view.id == "settings" then slot.x = math.max(x, self.width - w - 6) end
        self.slots[#self.slots + 1] = slot
        x = slot.x + w + gap
    end
end
function Tabs:prerender()
    local line, over = Theme.line(), self:at()
    self:drawRect(0, self.height - 1, self.width, 1, colors.line.a, colors.line.r, colors.line.g, colors.line.b)
    for _, tab in ipairs(self.slots or {}) do
        local active = tab.id == self.window.view
        local c = active and colors.text or tab == over and colors.text or colors.dim
        if tab == over and not active then self:drawRect(tab.x, 0, tab.w, self.height - 1, colors.raised.a, 1, 1, 1) end
        self:drawText(tab.title, tab.x + math.floor(line / 2), math.floor((self.height - line) / 2), c.r, c.g, c.b, 1, UIFont.Small)
        if active then
            local a = self.window.accent or colors.accent
            self:drawRect(tab.x, self.height - 2, tab.w, 2, 1, a.r, a.g, a.b)
        end
    end
end
function Tabs:onMouseDown()
    local tab = self:at()
    if tab then self.window:show(tab.id) end
    return tab ~= nil
end

-- A running job reduced to one line, for leaving on screen.
local Strip = ISPanel:derive("SecondNatureStrip")
function Strip:prerender()
    local window, line = self.window, Theme.line()
    local status = window.status or {}
    local c = Registry.color(Registry.shown(status)) or colors.accent
    self:drawRect(0, 0, 3, self.height, 1, c.r, c.g, c.b)
    local icon = Theme.icon(Registry.icon(Registry.shown(status)) or Look.defaultIcon)
    if icon then self:drawTextureScaledAspect(icon, 8, math.floor((self.height - line) / 2), line, line, 1, 1, 1, 1) end
    local text = status.active and (Look.plain(status.decisionLabel) or Jobs.title(status)) or "Nothing running"
    local stop = Theme.width("Stop")
    self.stopX = self.width - stop - 10
    local over = self.pointer and self:getMouseX() >= self.stopX - 4
    local tone = over and colors.bad or colors.dim
    self:drawText("Stop", self.stopX, math.floor((self.height - line) / 2), tone.r, tone.g, tone.b, 1, UIFont.Small)
    self:drawText(Theme.fit(text, self.stopX - line - 24), line + 16, math.floor((self.height - line) / 2),
        colors.text.r, colors.text.g, colors.text.b, 1, UIFont.Small)
    local kind = Registry.progressKind(status)
    local progress = status.active and kind and status.progress and status.progress[kind]
    if progress and not progress.capped then
        self:drawRect(3, self.height - 3, (self.width - 3) * progress.fraction, 3, 0.9, c.r, c.g, c.b)
    end
end
function Strip:onMouseMove() self.pointer = true end
function Strip:onMouseMoveOutside() self.pointer = nil end
function Strip:onMouseDown()
    if not self.pointer or self:getMouseX() < (self.stopX or self.width) - 4 then return false end
    Jobs.stop(self.window.player, "strip")
    return true
end

local function clamp(value, low, high) return math.max(low, math.min(value, high)) end

function Window:metrics()
    local core, line = getCore(), Theme.line()
    local screenW, screenH = core:getScreenWidth(), core:getScreenHeight()
    -- Never narrower than the tabs: Settings stays inside the window.
    local tabs = 12
    for _, view in ipairs(Views.order) do tabs = tabs + Theme.width(view.title) + line + 2 end
    return {screenW=screenW, screenH=screenH, line=line,
        minWidth=math.min(math.max(line * 15, tabs), screenW - 16), width=math.min(math.max(line * 21, tabs + line * 2), screenW - 16),
        minHeight=math.min(line * 9, screenH - 30), maxHeight=math.floor(screenH * 0.82)}
end

-- Fit the content until the player chooses a size. Within one view the window
-- only grows, so a line of status appearing does not make it jump about.
function Window:fit(reset)
    local m, g = self:metrics(), self.geometry
    local top = self:titleBarHeight()
    local mini = g.mini and self.status and self.status.active
    local width = clamp(mini and math.floor(m.line * 15) or g.width or m.width, m.minWidth, m.screenW - 8)
    local height
    if mini then height = top + m.line + 12
    elseif g.height then height = clamp(g.height, m.minHeight, m.screenH - 8)
    else
        local wanted = top + self.tabs.height + self.body.contentHeight + self:resizeWidgetHeight()
        if reset then self.grown = 0 end
        self.grown = math.max(self.grown or 0, wanted)
        height = clamp(self.grown, m.minHeight, m.maxHeight)
    end
    self.fitting = true
    if self.width ~= width then self:setWidth(width) end
    if self.height ~= height then self:setHeight(height) end
    if not self.moving then -- the player has hold of it
        self:setX(clamp(g.x or 70, 0, math.max(0, m.screenW - width)))
        self:setY(clamp(g.y or 70, 0, math.max(0, m.screenH - height)))
    end
    self.fitting = nil
    self.mini = mini
    self:arrange()
end

function Window:arrange()
    if not self.body then return end
    local top, rh = self:titleBarHeight(), self:resizeWidgetHeight()
    self.tabs:setVisible(not self.mini)
    self.body:setVisible(not self.mini)
    self.strip:setVisible(self.mini == true)
    if self.mini and self.resize then self.resize.widget.releaseDrag() end
    self.resizeWidget:setVisible(not self.mini)
    self.resizeWidget2:setVisible(not self.mini)
    -- Anchors only follow size changes after the first frame; this window is
    -- fitted before it.
    self.resizeWidget:setX(self.width - rh); self.resizeWidget:setY(self.height - rh)
    self.resizeWidget2:setX(0); self.resizeWidget2:setY(self.height - rh); self.resizeWidget2:setWidth(self.width - rh)
    self.tabs:setWidth(self.width)
    self.tabs:arrange()
    self.body:setWidth(self.width - 2)
    self.body:setHeight(math.max(1, self.height - top - self.tabs.height - rh))
    self.strip:setWidth(self.width)
    self.strip:setHeight(math.max(1, self.height - top))
    local size = top - 2
    self.miniButton:setX(self.width - size * 2 - 6)
    self.miniButton:setVisible(self.status ~= nil and self.status.active == true)
end

function Window:createChildren()
    ISCollapsableWindow.createChildren(self)
    local top, line = self:titleBarHeight(), Theme.line()
    self.tabs = Tabs:new(0, top, self.width, line + 10)
    self.tabs.background, self.tabs.window = false, self
    self.tabs:initialise()
    self:addChild(self.tabs)
    self.body = Rows:new(1, top + self.tabs.height, self.width - 2, 10)
    self.body:initialise()
    self:addChild(self.body)
    self.strip = Strip:new(0, top, self.width, 10)
    self.strip.background, self.strip.window = false, self
    self.strip:initialise()
    self:addChild(self.strip)
    -- A child that ignores the right button would swallow it.
    for _, part in ipairs({self.tabs, self.body, self.strip}) do
        part.onRightMouseUp = function() return self:onRightMouseUp() end
    end
    local size = top - 2
    self.miniButton = ISButton:new(self.width - size * 2 - 6, 1, size, size, "_", self, Window.toggleMini)
    self.miniButton.tooltip = "Shrink to one line, or back."
    self.miniButton:initialise()
    self.miniButton.borderColor.a, self.miniButton.backgroundColor.a = 0, 0
    self:addChild(self.miniButton)
    -- The stock pin collapses a window to its title on mouse-out, which hides
    -- exactly what this one is for. It stays put; the mini strip replaces it.
    self.pin = true
    self.collapseButton:setVisible(false)
    self.pinButton:setVisible(false)
    for _, part in ipairs({self.resizeWidget, self.resizeWidget2, self.tabs, self.body, self.strip, self.miniButton}) do
        -- arrange() places every part. Letting the game move them as well puts
        -- each one a step too far, which a drag then measures itself against.
        part:setAnchorRight(false)
        part:setAnchorBottom(false)
    end
    self:bindHandle(self.resizeWidget, true)
    self:bindHandle(self.resizeWidget2, false)
end

-- A drag is measured on the screen from where the button went down. Nothing the
-- window does to itself on the way can change that.
function Window:bindHandle(widget, corner)
    local window = self
    local function release()
        local drag = window.resize
        window.resize, widget.resizing = nil, false
        widget:setCapture(false)
        if drag and drag.changed then
            log:detail("ui.resize", {"width", window.width, "height", window.height}, window.player)
            window:saveGeometry()
        end
        return true
    end
    widget.releaseDrag = release
    local function drag()
        local held = window.resize
        if not held or held.widget ~= widget then return end
        if isMouseButtonDown and not isMouseButtonDown(0) then release(); return end
        local width = corner and held.width + getMouseX() - held.mouseX or nil
        local height = held.height + getMouseY() - held.mouseY
        if not held.changed and height == held.height and (width or held.width) == held.width then return end
        held.changed = true
        window:onUserResize(width, height)
    end
    widget.onMouseDown = function(control)
        if not control:getIsVisible() then return end
        window.resize = {widget=widget, mouseX=getMouseX(), mouseY=getMouseY(), width=window.width, height=window.height}
        control.resizing = true
        control:setCapture(true)
        return true
    end
    widget.onMouseMove = function(control) control.mouseOver = true; drag() end
    widget.onMouseMoveOutside = function(control) control.mouseOver = false; drag() end
    widget.onMouseUp, widget.onMouseUpOutside = release, release
    -- The game sends this instead of the second press.
    widget.onMouseDoubleClick = function()
        window:resetSize(corner)
        return true
    end
end

-- The corner sets both sizes, the bottom edge only the height.
function Window:onUserResize(width, height)
    local m, g = self:metrics(), self.geometry
    g.x, g.y = self:getX(), self:getY()
    if width then g.width = clamp(math.floor(width), m.minWidth, m.screenW - g.x) end
    g.height = clamp(math.floor(height), m.minHeight, m.screenH - g.y)
    self:fit()
    self.body:measure()
    self:fit()
end

function Window:saveGeometry()
    local g = self.geometry
    if Preferences.saveGeometry(self.player, g) then return end
    self.geometryUnsaved = true
end

function Window:finishMove()
    local origin = self.dragOrigin
    self.dragOrigin = nil
    if not origin or (origin.x == self:getX() and origin.y == self:getY()) then return end
    self.geometry.x, self.geometry.y = math.floor(self:getX()), math.floor(self:getY())
    self:saveGeometry()
end

function Window:onMouseDown(x, y)
    local result = ISCollapsableWindow.onMouseDown(self, x, y)
    if self.moving then self.dragOrigin = {x=self:getX(), y=self:getY()} end
    return result
end

function Window:onMouseUp(x, y)
    local result = ISCollapsableWindow.onMouseUp(self, x, y)
    self:finishMove()
    return result
end

function Window:onMouseUpOutside(x, y)
    local result = ISCollapsableWindow.onMouseUpOutside(self, x, y)
    self:finishMove()
    return result
end

function Window:onRightMouseUp()
    if not self.status then return false end
    local menu = self:menu()
    if self.status.active then Icons.give(menu, menu:addOption("Stop", self, Window.stopFromMenu), "stop") end
    if self.geometry.height or self.geometry.width then Icons.give(menu, menu:addOption("Fit window to contents", self, Window.resetSize), "fit") end
    Icons.give(menu, menu:addOption("Close", self, Window.close), "close")
    return true
end

function Window:stopFromMenu() Jobs.stop(self.player, "window-menu") end

-- Back to fitting the contents: both sizes, or only the height.
function Window:resetSize(both)
    if both ~= false then self.geometry.width = nil end
    self.geometry.height = nil
    log:detail("ui.fit", {"width", both ~= false}, self.player)
    self:saveGeometry()
    self:invalidate(true)
end

function Window:toggleMini()
    self.geometry.mini = not self.geometry.mini or nil
    log:detail("ui.mini", {"on", self.geometry.mini == true}, self.player)
    self:saveGeometry()
    self:invalidate(true)
end

function Window:menu()
    return ISContextMenu.get(self.player:getPlayerNum(), getMouseX(), getMouseY())
end

local function pick(menu, want, label, checked, target, callback, ...)
    local option = menu:addOption(label, target, callback, ...)
    -- The game draws its tick over the icon: both show, the tick on top.
    Icons.give(menu, option, want)
    if option and checked then menu:setOptionChecked(option, true) end
    return option
end

function Window:chooseJob(job)
    log:event("ui.choose", {"job", job.id, "disabled", job.disabled, "reason", job.reason}, self.player)
    if job.id == "tier" then
        Jobs.fillTiers(self:menu(), self.player, job.tiers)
        return
    end
    Jobs.launch(self.player, job.mode)
end

function Window:openPlanEditor()
    self.planDraft = {ids = {}, goals = {}, policy = "alternate"}
    self:invalidate(true)
end

function Window:closePlanEditor()
    self.planDraft = nil
    self:invalidate(true)
end

function Window:togglePlanned(id)
    local draft = self.planDraft
    if not draft then return end
    for index, planned in ipairs(draft.ids) do
        if planned == id then table.remove(draft.ids, index); draft.goals[id] = nil; self:invalidate(true); return end
    end
    draft.ids[#draft.ids + 1] = id
    self:invalidate(true)
end

-- These three are changed by clicking their row, each click going to the next value, so no menu is needed.
function Window:nextPlanGoal(id)
    local draft = self.planDraft
    if not draft then return end
    local goal = (draft.goals[id] or 10) % 10 + 1
    draft.goals[id] = goal ~= 10 and goal or nil
    self:invalidate()
end

function Window:nextPlanPolicy()
    local draft = self.planDraft
    if not draft then return end
    for index, policy in ipairs(Jobs.policies) do
        if policy.id == draft.policy then draft.policy = Jobs.policies[index % #Jobs.policies + 1].id; break end
    end
    self:invalidate()
end

function Window:startPlan()
    if not self.planDraft then return end
    local started, message = Jobs.startPlan(self.player, self.planDraft)
    if started then self.planDraft = nil else self.startError = message end
    self:invalidate(true)
end

-- Off, then level 1 up to 10, then off again.
function Window:nextIdleTrain(id)
    local goal = (IdleTraining.goal(id) + 1) % 11
    IdleTraining.set(id, goal)
    log:event("ui.setting", {"idleTrain." .. id, goal}, self.player)
    self:invalidate()
end

function Window:openSwitchMenu()
    local menu, offered = self:menu(), 0
    for _, job in ipairs((Jobs.list(self.player, self.status))) do
        if not job.running then
            offered = offered + 1
            local option = menu:addOption(job.title, self, Window.chooseJob, job)
            if option then
                Icons.give(menu, option, job.id == "tier" and Look.menuIcon("tier") or Theme.icon(job.icon))
                option.notAvailable = job.disabled
                -- As in the world menu: what it does, or why it cannot start now.
                if job.id ~= "tier" then Jobs.tip(menu, option, job.title, job.disabled and job.reason or job.sub, job.disabled) end
                if job.id == "tier" then
                    local sub = ISContextMenu:getNew(menu)
                    menu:addSubMenu(option, sub)
                    option.onSelect = nil
                    Jobs.fillTiers(sub, self.player, job.tiers)
                end
            end
        end
    end
    if offered == 0 then
        local option = menu:addOption("Nothing else is available now")
        if option then option.notAvailable = true; Icons.give(menu, option, "info") end
    end
end

function Window:setRange(id)
    Preferences.setRange(self.player, id)
    Controller.setCollectNearby(self.player, Preferences.collectNearby(self.player))
    log:event("ui.setting", {"supplyRange", id}, self.player)
    self:lookAgain()
end

function Window:openRangeMenu()
    local menu, current = self:menu(), Preferences.range(self.player)
    for _, entry in ipairs(Preferences.ranges) do pick(menu, entry.id, entry.label, entry.id == current, self, Window.setRange, entry.id) end
end

function Window:setOption(id, value)
    Options.set(id, value)
    log:event("ui.setting", {id, value}, self.player)
    self:lookAgain()
end

function Window:openRadiusMenu()
    local menu, current = self:menu(), Options.searchRadius()
    for _, tiles in ipairs({3, 5, 8, 10, 15, 20, 25, 30}) do
        pick(menu, nil, tiles .. " tiles", tiles == current, self, Window.setOption, "searchRadius", tiles)
    end
end

-- A distance setting picked from a short list of tiles; 0 reads as Off where the setting allows it.
function Window:openTilesMenu(id, list)
    local menu, current = self:menu(), tonumber(Options.option(id):getValue())
    for _, tiles in ipairs(list) do
        pick(menu, nil, tiles == 0 and "Off" or (tiles .. " tiles"), tiles == current, self, Window.setOption, id, tiles)
    end
end

-- One menu for every setting with a list of choices.
function Window:openChoiceMenu(id)
    local menu, current = self:menu(), Options.choiceIndex(id)
    for index, entry in ipairs(Options.choiceEntries(id)) do
        pick(menu, nil, entry.label, index == current, self, Window.setOption, id, index)
    end
end

function Window:openMinimumMenu(group)
    local menu = self:menu()
    for _, item in ipairs(Options.minimumItems(group)) do
        local parent = menu:addOption(item.label .. ": " .. item.choices[item.index].label, nil, nil)
        Icons.give(menu, parent, Theme.icon(Registry.icon(item.kind)))
        local sub = ISContextMenu:getNew(menu)
        menu:addSubMenu(parent, sub)
        for index, choice in ipairs(item.choices) do
            -- A tier shows the moodle's picture in its tint; "None" has none of its own.
            local option = pick(sub, "stop", choice.label, index == item.index, self, Window.setOption, item.id, index)
            if option and choice.tier > 0 then
                local texture, color = Tiers.texture(item.kind, choice.tier)
                if texture then option.iconTexture, option.color = texture, color end
            end
        end
    end
end


function Window:copyReport()
    local ok = pcall(function() Clipboard.setClipboard(Views.report(self.player, self.status)) end)
    log:flush()
    self.copied = ok and "Copied." or "The clipboard is not available here."
    self:invalidate()
end

function Window:beginCapture()
    self.capturing, self.keyTaken = not self.capturing or nil, nil
    self:setWantKeyEvents(self.capturing == true)
    self:invalidate()
end

function Window:onKeyRelease(key)
    if not self.capturing then return end
    self.consumed = key
    if key ~= Keyboard.KEY_ESCAPE and key ~= 0 and not Options.bindableWindowKey(key) then
        self.keyTaken = getKeyName(key)
        self:invalidate()
        return
    end
    self.capturing, self.keyTaken = nil, nil
    self:setWantKeyEvents(false)
    if key > 0 and key ~= Keyboard.KEY_ESCAPE then Options.set("openWindow", key) end
    self:invalidate()
end

function Window:isKeyConsumed(key)
    if self.consumed == key then self.consumed = nil; return true end
    return self.capturing == true
end

function Window:show(id)
    if self.view == id then return end
    log:detail("ui.tab", {"view", id}, self.player)
    self.view, self.copied = id, nil
    if self.capturing then self:beginCapture() end
    self.body:setYScroll(0)
    self.forceSupplies = id == "supplies"
    self.kitchen, self.kitchenAt = nil, nil
    self:invalidate(true)
end

function Window:lookAgain()
    self.forceSupplies = true
    self:invalidate()
end

-- Rebuild now. `reset` also lets an unsized window shrink to the new content.
function Window:invalidate(reset)
    self.nextRefresh = 0
    -- A click on the Kitchen tab (a setting) is seen at once.
    if self.view == "kitchen" then
        self.kitchenAt = nil
        if Kitchen.lookAgain then Kitchen.lookAgain(self.player) end
    end
    if reset then self.resetFit = true end
    if self:getIsVisible() and self.body then self:refresh() end
end

local supplyViews = {now=true, supplies=true}

function Window:refresh()
    local player = self.player
    self.status = Controller.status(player)
    local now = getTimestampMs()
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
    self.accent = running and Registry.color(Registry.shown(self.status)) or colors.accent
    self.title = self.geometry.mini and running and Jobs.title(self.status) or Theme.brand
    self.collected = nil
    self.body:setRows(Views[self.view](self))
    local reset = self.resetFit
    self.resetFit = nil
    -- Rows wrap at the width, and the width may just have changed.
    self:fit(reset)
    self.body:measure()
    self:fit(reset)
    -- Opened from a line on the Now tab or the Health panel: that card in view.
    if self.focusCard and self.view == "body" then
        for _, entry in ipairs(self.body.layout) do
            if entry.row.kind == "card" and entry.row.label == self.focusCard then
                self.body:setYScroll(-math.min(entry.y, math.max(0, self.body.contentHeight - self.body.height)))
            end
        end
        self.focusCard = nil
    end
end

function Window:update()
    ISCollapsableWindow.update(self)
    if not self:getIsVisible() then return end
    if self.player:isDead() then self:close(); return end
    local now = getTimestampMs()
    if now < self.nextRefresh then return end
    self.nextRefresh = now + refreshMs
    self:refresh()
end

function Window:onResize()
    ISCollapsableWindow.onResize(self)
    if not self.fitting then self:arrange() end
end

function Window:close()
    if self.capturing then self:beginCapture() end
    if self.resize then self.resize.widget.releaseDrag() end
    self:finishMove()
    self.body:hideTip()
    log:detail("ui.close", nil, self.player)
    self:setVisible(false)
    self:removeFromUIManager()
end

function Window.open(player)
    local index = player:getPlayerNum()
    local window = Window.windows[index]
    if window and window.player ~= player then window:close(); window = nil end
    if not window then
        window = Window:new(70, 70, 400, 300)
        window.player, window.title, window.view = player, Theme.brand, "now"
        window.backgroundColor, window.borderColor = colors.window, colors.border
        window.geometry = Preferences.geometry(player)
        window.resizable, window.nextRefresh, window.grown = true, 0, 0
        window:initialise()
        Window.windows[index] = window
    end
    window:addToUIManager()
    window:setVisible(true)
    window:bringToTop()
    window.forceSupplies, window.resetFit, window.kitchenAt = true, true, nil
    window:refresh()
    log:event("ui.open", {"view", window.view, "mode", window.status.mode, "active", window.status.active}, player)
    return window
end

function Window.toggle(player)
    local window = Window.windows[player:getPlayerNum()]
    if window and window.player == player and window:getIsVisible() then window:close(); return end
    return Window.open(player)
end

return Window
