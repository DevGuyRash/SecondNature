-- The window shell: the game's collapsible window with the core's look, an optional strip of tabs, a body the module
-- fills, and remembered geometry. Having a window open pauses nothing (a window is only elements in the UI manager).
--
--   local window = Kit.window({
--       id = "logistics.pane", title = "Logistics", width = 520, height = 380, minWidth = 400, minHeight = 240,
--       tabs = { { id = "now", title = "Now" }, { id = "settings", title = "Settings", right = true } }, current = "now",
--       player = 0, accent = color,
--       geometry = { load = function(id) return { x=, y=, width=, height= } or nil end, save = function(id, geometry) end },
--       build = function(window, body) ... end,            -- once: add the module's widgets to `body`
--       layout = function(window, body, width, height) end, -- whenever the size changes, and when a tab is chosen
--       update = function(window) end,                      -- every UI tick while it is open
--       onTab = function(id) end, onClose = function(window) end,
--   })
--   window:show()
--
-- The design size (`width`, `height`, `minWidth`, `minHeight`) is for the normal text size and grows with the font; the
-- saved size wins over it. Geometry persistence is the caller's: `load(id)` once when the window is made, `save(id, g)`
-- when the player has moved or resized it (the mouse is up) and when it closes. The core writes no file. Escape closes the
-- window unless a list in it has the keyboard (Kit/Rows). `window.body` is a transparent panel below the tabs and above
-- the resize handles; its children's coordinates are its own.
-- Built from Autopilot's Window (tabs, geometry kept on move and resize end) and LootBox's K.Window (design size scaled by the
-- font, the `remember` callback, Escape to close).
local Kit = require "SecondNature/Core/UI/Kit"
local Rows = require "SecondNature/Core/UI/Kit/Rows"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
require "ISUI/ISCollapsableWindow"
require "ISUI/ISPanel"

local Window = ISCollapsableWindow:derive("SecondNatureWindow")
local Shell = {}

local function clamp(value, low, high) return math.max(low, math.min(value, high)) end
local function guard(site, fn, ...) if fn then return Log.guard(site, fn, ...) end end

local function screen() local core = getCore(); return core:getScreenWidth(), core:getScreenHeight() end

-- The window's geometry as the caller keeps it: whole numbers.
local function geometryOf(w)
    return { x = math.floor(w.x), y = math.floor(w.y), width = math.floor(w.width), height = math.floor(w.height) }
end

-- Makes the window. It is not shown until `:show()`.
function Shell.new(opts)
    opts = opts or {}
    local m = Theme.metrics()
    local sw, sh = screen()
    local scale = math.max(1, m.smallH / 18)
    local saved = {}
    if opts.geometry and opts.geometry.load then saved = guard("core.window.load", opts.geometry.load, opts.id) or {} end
    local minW = math.min(math.floor((opts.minWidth or 400) * scale), sw - 20)
    local minH = math.min(math.floor((opts.minHeight or 240) * scale), sh - 20)
    local width = clamp(tonumber(saved.width) or math.floor((opts.width or 520) * scale), minW, sw - 20)
    local height = clamp(tonumber(saved.height) or math.floor((opts.height or 380) * scale), minH, sh - 20)
    local x = clamp(tonumber(saved.x) or math.floor((sw - width) / 2), 0, math.max(0, sw - width))
    local y = clamp(tonumber(saved.y) or math.floor((sh - height) / 2), 0, math.max(0, sh - height))
    local window = Window:new(x, y, width, height)
    window.opts, window.id, window.player, window.accent = opts, opts.id, opts.player, opts.accent
    window.minimumWidth, window.minimumHeight = minW, minH
    window.backgroundColor, window.borderColor = Theme.colors.window, Theme.colors.border
    window.resizable = opts.resizable ~= false
    window.rawTitle = opts.title
    window.titleBarFont = m.small
    window.lastSaved = geometryOf(window)
    window:initialise()
    return window
end

function Window:createChildren()
    ISCollapsableWindow.createChildren(self)
    local opts = self.opts or {}
    -- The stock pin collapses a window to its title when the pointer leaves, which hides what a window is for. A module
    -- that wants the game's collapsing asks for it.
    if not opts.collapsible then
        self.pin = true
        self.collapseButton:setVisible(false)
        self.pinButton:setVisible(false)
    end
    local function resize(target, width, height)
        local sw, sh = screen()
        target:setWidth(clamp(width, target.minimumWidth, sw))
        target:setHeight(clamp(height, target.minimumHeight, sh))
        target:onResize()
    end
    self.resizeWidget.resizeFunction, self.resizeWidget2.resizeFunction = resize, resize
    -- Anchors only follow size changes after the first frame, and the window places its parts itself: letting the game
    -- move them as well puts each one a step too far, which a drag then measures itself against.
    for _, part in ipairs({ self.resizeWidget, self.resizeWidget2 }) do
        part:setAnchorRight(false)
        part:setAnchorBottom(false)
    end
    local top = self:titleBarHeight()
    if opts.tabs then
        self.tabs = Kit.tabs(self, opts.tabs, function(id)
            guard("core.window.tab", opts.onTab, id)
            self:layoutBody()
        end, { accent = opts.accent, current = opts.current or (opts.tabs[1] and opts.tabs[1].id) })
        self.tabs:setY(top)
        self.minimumWidth = math.max(self.minimumWidth, self.tabs:minWidth() + 2)
        if self.width < self.minimumWidth then self:setWidth(self.minimumWidth) end
    end
    self.body = ISPanel:new(0, top, self.width, 10)
    self.body:initialise()
    self.body.background = false
    self.body.anchorRight, self.body.anchorBottom = false, false
    self:addChild(self.body)
    self:setTitle(self.rawTitle)
    self:layoutBody()
    guard("core.window.build", opts.build, self, self.body)
    self:layoutBody()
end

-- The title fits between the buttons.
function Window:setTitle(title)
    self.rawTitle = title
    if title == nil then self.title = nil; return end
    local room = self.width - 2 * (self:titleBarHeight() + 8)
    self.title = Theme.fit(title, room, self.titleBarFont)
end

-- Where the body is: below the title bar and the tabs, above the resize handles.
function Window:bodyRect()
    local top = self:titleBarHeight() + (self.tabs and self.tabs.height or 0)
    local bottom = self.height - (self.resizable and self:resizeWidgetHeight() or 0)
    return 0, top, self.width, math.max(1, bottom - top)
end

-- Places every part for the current size and calls the module's layout.
function Window:layoutBody()
    if not self.body then return end
    local rh = self:resizeWidgetHeight()
    self.resizeWidget:setX(self.width - rh)
    self.resizeWidget:setY(self.height - rh)
    self.resizeWidget2:setX(0)
    self.resizeWidget2:setY(self.height - rh)
    self.resizeWidget2:setWidth(self.width - rh)
    if self.tabs then
        self.tabs:setY(self:titleBarHeight())
        self.tabs:setWidth(self.width)
        self.tabs:arrange()
    end
    local x, y, w, h = self:bodyRect()
    Kit.place(self.body, x, y, w, h)
    self:setTitle(self.rawTitle)
    guard("core.window.layout", self.opts and self.opts.layout, self, self.body, w, h)
end

function Window:onResize()
    if ISCollapsableWindow.onResize then ISCollapsableWindow.onResize(self) end
    self:layoutBody()
end

-- Chooses a tab (its module's onTab runs, and the layout).
function Window:select(id)
    if self.tabs then self.tabs:select(id) end
end
function Window:current() return self.tabs and self.tabs.current end

-- Geometry -------------------------------------------------------------------------------------------------------------------

-- Hands the geometry to the caller's `save` now, when it has changed since it was last handed over.
function Window:remember()
    local g = geometryOf(self)
    local last = self.lastSaved
    if last and last.x == g.x and last.y == g.y and last.width == g.width and last.height == g.height then return false end
    self.lastSaved = g
    local geometry = self.opts and self.opts.geometry
    if geometry and geometry.save then guard("core.window.save", geometry.save, self.id, g) end
    return true
end

function Window:update()
    ISCollapsableWindow.update(self)
    if not self:getIsVisible() then return end
    -- Once the mouse is up after a move or a resize, not on every step of it.
    if not (isMouseButtonDown and isMouseButtonDown(0)) then self:remember() end
    guard("core.window.update", self.opts and self.opts.update, self)
end

-- Keys ------------------------------------------------------------------------------------------------------------------------

local function mine(self, list)
    local node = list
    while node do
        if node == self then return true end
        node = node.parent
    end
    return false
end

function Window:isKeyConsumed(key)
    if not self:getIsVisible() then return false end
    return key == Keyboard.KEY_ESCAPE or (Rows.focused ~= nil and mine(self, Rows.focused) and Rows.takes(key))
end

function Window:onKeyRelease(key)
    if not self:getIsVisible() then return end
    if Rows.focused and mine(self, Rows.focused) and Rows.takes(key) then
        Rows.onKey(key)
        return
    end
    if key == Keyboard.KEY_ESCAPE then self:close() end
end

-- Showing and closing ----------------------------------------------------------------------------------------------------------

function Window:show()
    self.closed = false
    self:addToUIManager()
    self:setWantKeyEvents(true)
    self:setVisible(true)
    self:bringToTop()
    return self
end

function Window:close()
    if self.closed then return end
    self.closed = true
    self:remember()
    Kit.unfocus(self)
    if Rows.focused and mine(self, Rows.focused) then Rows.focused = nil end
    self:setVisible(false)
    self:removeFromUIManager()
    guard("core.window.close", self.opts and self.opts.onClose, self)
end

return Shell
