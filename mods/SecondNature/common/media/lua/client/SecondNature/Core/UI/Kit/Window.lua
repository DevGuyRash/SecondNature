-- The window shell: the game's collapsible window with the core's look, an optional strip (or rail) of tabs, a body the
-- module fills, and remembered geometry. Having a window open pauses nothing (a window is only elements in the UI manager),
-- and an open window takes no key from the game except in the one case below.
--
--   local window = Kit.window({
--       id = "logistics.pane", title = "Logistics", width = 520, height = 380, minWidth = 400, minHeight = 240,
--       tabs = { { id = "now", title = "Now" }, { id = "settings", title = "Settings", right = true } }, current = "now",
--       tabsPosition = "left",                               -- a vertical rail instead of the strip along the top
--       player = 0, accent = color,
--       geometry = { load = function(id) return { x=, y=, width=, height= } or nil end, save = function(id, geometry) end },
--       build = function(window, body) ... window:setList(list) end,  -- once, before the first layout
--       layout = function(window, body, width, height) end,  -- whenever the size changes, and when a tab is chosen
--       update = function(window) end,                        -- every UI tick while it is open
--       onTab = function(id) end, onClose = function(window) end,
--       onRightClick = function(window, x, y) end,            -- right click on the window, its tabs, or the empty part of its list
--       onResetSize = function(window, corner) end,           -- double click on a resize handle (then call window:fit again)
--       mini = { height = n | fn(window), width = n | fn(window), build = fn(window, strip), layout = fn(window, strip, w, h) },
--       closeOnDeath = true, collapsible = true, resizable = false, escape = false, focusOnShow = false,
--   })
--   window:show()
--   require("SecondNature/Core/UI/Kit/Window").viewport(player) -> left, top, width, height: that player's part of a split
--                                                         screen (the whole screen without one)
--   window:keyboardMine() -> whether the keyboard is this window's player's (Body.fromInput), for a module's own key handling
--
-- Geometry: the design size (`width`, `height`, `minWidth`, `minHeight`) is for the normal text size and grows with the font;
-- a saved size wins over it. `load(id)` is asked once when the window is made, `save(id, g)` when the player has moved or
-- resized it (the mouse is up) and when it closes: the core writes no file. The window is centred in, and kept inside, the
-- viewport of `opts.player` (split screen), so a module that keeps one geometry per player gives each its own `id`.
--
-- Keys. A window has the keyboard only when something in it asks for it: a row list that was clicked (Kit/Rows), or the
-- pointer being over the window when `escape` is not false. Then Escape closes it (first letting the list go) and the keys
-- the list uses are its own. Otherwise every key goes to the game: Escape still cancels the player's action or opens the
-- main menu. A key the window took on its press is consumed for its release too, also when that release is what closed the
-- window (Build 42 asks `isKeyConsumed` after `onKeyRelease`), so the release never reaches the game's pause handler.
-- `focusOnShow` (default true) gives the keyboard to the window's list when it opens. Controller: the window takes the
-- controller when it opens for a controller player (B closes, the bumpers switch tab, the rest goes to the list).
--
-- `window.body` is a transparent panel below the tabs and above the resize handles (right of the rail); its children's
-- coordinates are its own. `window:fit(contentHeight)` grows the window to its content until the player chooses a size;
-- `window:setMini(on)` swaps the window for a one-line strip (`opts.mini`).
-- Built from Autopilot's Window (tabs, geometry kept on move and resize end, mini strip, fit, handle double-click, close on
-- death) and the former Logistics' K.Window and MainWindow (design size scaled by the font, Escape to close, navigation rail).
local Kit = require "SecondNature/Core/UI/Kit"
local Rows = require "SecondNature/Core/UI/Kit/Rows"
local Theme = require "SecondNature/Core/UI/Theme"
local Log = require "SecondNature/Core/Runtime/Log"
local Body = require "SecondNature/Core/Body/Body"
require "ISUI/ISCollapsableWindow"
require "ISUI/ISPanel"

local Window = ISCollapsableWindow:derive("SecondNatureWindow")
local Shell = {}

local function clamp(value, low, high) return math.max(low, math.min(value, high)) end

-- Guard sites belong to the window's id: "<id>:window.<what>".
local function guard(self, what, fn, ...)
    if fn then return Log.guard(tostring(self.id or "core") .. ":window." .. what, fn, ...) end
end

-- The owning player's viewport (split screen), else the whole screen: left, top, width, height.
function Shell.viewport(player)
    if player ~= nil and getPlayerScreenWidth then
        return getPlayerScreenLeft(player), getPlayerScreenTop(player), getPlayerScreenWidth(player), getPlayerScreenHeight(player)
    end
    local core = getCore()
    return 0, 0, core:getScreenWidth(), core:getScreenHeight()
end

-- The window's geometry as the caller keeps it: whole numbers.
local function geometryOf(w)
    return { x = math.floor(w.x), y = math.floor(w.y), width = math.floor(w.width), height = math.floor(w.height) }
end

-- Makes the window. It is not shown until `:show()`.
function Shell.new(opts)
    opts = opts or {}
    local m = Theme.metrics()
    local vl, vt, vw, vh = Shell.viewport(opts.player)
    local scale = math.max(1, m.smallH / 18)
    local saved = {}
    if opts.geometry and opts.geometry.load then
        saved = Log.guard(tostring(opts.id or "core") .. ":window.load", opts.geometry.load, opts.id) or {}
        if type(saved) ~= "table" then saved = {} end
    end
    local minW = math.min(math.floor((opts.minWidth or 400) * scale), vw - 20)
    local minH = math.min(math.floor((opts.minHeight or 240) * scale), vh - 20)
    local width = clamp(tonumber(saved.width) or math.floor((opts.width or 520) * scale), minW, vw - 20)
    local height = clamp(tonumber(saved.height) or math.floor((opts.height or 380) * scale), minH, vh - 20)
    local x = clamp(tonumber(saved.x) or (vl + math.floor((vw - width) / 2)), vl, math.max(vl, vl + vw - width))
    local y = clamp(tonumber(saved.y) or (vt + math.floor((vh - height) / 2)), vt, math.max(vt, vt + vh - height))
    local window = Window:new(x, y, width, height)
    window.opts, window.id, window.player, window.accent = opts, opts.id, opts.player, opts.accent
    window.minimumWidth, window.minimumHeight = minW, minH
    window.backgroundColor, window.borderColor = Theme.colors.window, Theme.colors.border
    window.resizable = opts.resizable ~= false
    window.rawTitle = opts.title
    -- The game sizes the title bar from `titleFontHgt`: at the large text size the title is drawn in the bigger font, so the
    -- bar has to be as tall as that font or the title overdraws what is under it.
    window.titleFont, window.titleBarFont, window.titleFontHgt = m.small, m.small, m.smallH
    window.userSized = tonumber(saved.height) ~= nil
    window.armed = {}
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
    local window = self
    local function resize(target, width, height)
        local vl, vt, vw, vh = Shell.viewport(target.player)
        target:setWidth(clamp(width, target.minimumWidth, vw))
        target:setHeight(clamp(height, target.minimumHeight, vh))
        target.userSized = true
        target:onResize()
    end
    self.resizeWidget.resizeFunction, self.resizeWidget2.resizeFunction = resize, resize
    -- A double click on a handle goes back to fitting the content: the corner sets both sizes, the bottom edge the height.
    self.resizeWidget.onMouseDoubleClick = function() window:onResetSize(true); return true end
    self.resizeWidget2.onMouseDoubleClick = function() window:onResetSize(false); return true end
    -- Anchors only follow size changes after the first frame, and the window places its parts itself: letting the game
    -- move them as well puts each one a step too far, which a drag then measures itself against.
    for _, part in ipairs({ self.resizeWidget, self.resizeWidget2 }) do
        part:setAnchorRight(false)
        part:setAnchorBottom(false)
    end
    local top = self:titleBarHeight()
    if opts.tabs then
        self.tabs = Kit.tabs(self, opts.tabs, function(id)
            guard(self, "tab", opts.onTab, id)
            self:layoutBody()
        end, { accent = opts.accent, current = opts.current or (opts.tabs[1] and opts.tabs[1].id), vertical = opts.tabsPosition == "left", id = opts.id })
        self.tabs:setY(top)
        self.tabs.onRightMouseUp = function(_, x, y) return window:onRightClick(x, y) end
        local need = self.tabs:minWidth() + 2
        if opts.tabsPosition == "left" then need = need + math.floor(160 * math.max(1, Theme.metrics().smallH / 18)) end
        self.minimumWidth = math.max(self.minimumWidth, need)
        if self.width < self.minimumWidth then self:setWidth(self.minimumWidth) end
    end
    self.body = ISPanel:new(0, top, self.width, 10)
    self.body:initialise()
    self.body.background = false
    self.body.anchorRight, self.body.anchorBottom = false, false
    self.body.onRightMouseUp = function(_, x, y) return window:onRightClick(x, y) end
    self:addChild(self.body)
    if opts.mini then
        self.strip = ISPanel:new(0, top, self.width, 10)
        self.strip:initialise()
        self.strip.background = false
        self.strip.onRightMouseUp = function(_, x, y) return window:onRightClick(x, y) end
        self:addChild(self.strip)
        self.strip:setVisible(false)
        guard(self, "mini.build", opts.mini.build, self, self.strip)
    end
    self:setTitle(self.rawTitle)
    -- Placed first (so the module's widgets have a size to be made in), built, and only then laid out by the module.
    self:placeBody()
    guard(self, "build", opts.build, self, self.body)
    self:layoutBody()
end

-- The title fits between the buttons.
function Window:setTitle(title)
    self.rawTitle = title
    if title == nil then self.title = nil; return end
    local room = self.width - 2 * (self:titleBarHeight() + 8)
    self.title = Theme.fit(title, room, self.titleBarFont)
end

-- Where the body is: below the title bar and the tabs (or right of the rail), above the resize handles.
function Window:bodyRect()
    local top = self:titleBarHeight()
    local left = 0
    if self.tabs and self.tabs.vertical then left = self.railWidth or self.tabs:minWidth()
    elseif self.tabs then top = top + self.tabs.height end
    local bottom = self.height - (self.resizable and self:resizeWidgetHeight() or 0)
    return left, top, self.width - left, math.max(1, bottom - top)
end

-- Places every part for the current size (no call into the module).
function Window:placeBody()
    if not self.body then return end
    local rh = self:resizeWidgetHeight()
    self.resizeWidget:setX(self.width - rh)
    self.resizeWidget:setY(self.height - rh)
    self.resizeWidget2:setX(0)
    self.resizeWidget2:setY(self.height - rh)
    self.resizeWidget2:setWidth(self.width - rh)
    local mini = self.mini
    self.resizeWidget:setVisible(self.resizable and not mini)
    self.resizeWidget2:setVisible(self.resizable and not mini)
    if self.tabs then
        self.tabs:setVisible(not mini)
        local top = self:titleBarHeight()
        self.tabs:setY(top)
        if self.tabs.vertical then
            self.railWidth = self.tabs:minWidth()
            Kit.place(self.tabs, 0, top, self.railWidth, self.height - top - (self.resizable and rh or 0))
            self.tabs:arrange(self.railWidth)
        else
            self.tabs:setWidth(self.width)
            self.tabs:arrange()
        end
    end
    self.body:setVisible(not mini)
    local x, y, w, h = self:bodyRect()
    Kit.place(self.body, x, y, w, h)
    self:setTitle(self.rawTitle)
    return x, y, w, h
end

-- Places every part and calls the module's layout (or the mini strip's).
function Window:layoutBody()
    if not self.body then return end
    local x, y, w, h = self:placeBody()
    local mini = self.opts and self.opts.mini
    if self.mini and self.strip and mini then
        local top = self:titleBarHeight()
        Kit.place(self.strip, 0, top, self.width, math.max(1, self.height - top))
        guard(self, "mini.layout", mini.layout, self, self.strip, self.strip.width, self.strip.height)
        return
    end
    guard(self, "layout", self.opts and self.opts.layout, self, self.body, w, h)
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

-- The list the keyboard and the controller work in (set by the module in `build`).
function Window:setList(list) self.list = list end

-- Size to content ---------------------------------------------------------------------------------------------------------------

-- Grows the window to hold `contentHeight` of body, until the player has chosen a size: within one view it only grows, so a
-- line of status appearing does not make the window jump about (`reset` lets it shrink again, as a new view does).
function Window:fit(contentHeight, reset)
    if self.userSized or self.mini then return false end
    local _, _, _, vh = Shell.viewport(self.player)
    local top = self:titleBarHeight() + ((self.tabs and not self.tabs.vertical) and self.tabs.height or 0)
    local wanted = top + contentHeight + (self.resizable and self:resizeWidgetHeight() or 0)
    if reset then self.grown = 0 end
    self.grown = math.max(self.grown or 0, wanted)
    local height = clamp(self.grown, self.minimumHeight, math.floor(vh * 0.82))
    if height ~= self.height then
        self:setHeight(height)
        self:layoutBody()
    end
    return true
end

-- The player's own size is forgotten and the window fits its content again (a double click on a handle).
function Window:onResetSize(corner)
    self.userSized, self.grown = false, 0
    guard(self, "reset", self.opts and self.opts.onResetSize, self, corner)
end

-- The mini strip: one line of the module's choosing in place of the tabs and the body.
function Window:setMini(on)
    local mini = self.opts and self.opts.mini
    on = on == true and mini ~= nil
    if on == (self.mini == true) then return end
    local function number(v) if type(v) == "function" then return guard(self, "mini.size", v, self) end return v end
    if on then
        self.fullSize = { width = self.width, height = self.height }
        self.mini = true
        local width = number(mini.width) or self.width
        self:setWidth(width)
        self:setHeight(self:titleBarHeight() + (number(mini.height) or Theme.metrics().smallH + 12))
        self.strip:setVisible(true)
    else
        self.mini = nil
        self.strip:setVisible(false)
        if self.fullSize then self:setWidth(self.fullSize.width); self:setHeight(self.fullSize.height) end
    end
    self:layoutBody()
end

-- Right click ---------------------------------------------------------------------------------------------------------------------

-- The window's own menu: asked of the module's `onRightClick` (the window, its tabs, its body and the empty part of its list
-- all come here). True when the module has one, so the click is taken.
function Window:onRightClick(x, y)
    local hook = self.opts and self.opts.onRightClick
    if not hook then return false end
    guard(self, "menu", hook, self, x, y)
    return true
end
function Window:onRightMouseUp(x, y) return self:onRightClick(x, y) end

-- Geometry -------------------------------------------------------------------------------------------------------------------------

-- Hands the geometry to the caller's `save` now, when it has changed since it was last handed over (never the mini strip's).
function Window:remember()
    if self.mini then return false end
    local g = geometryOf(self)
    local last = self.lastSaved
    if last and last.x == g.x and last.y == g.y and last.width == g.width and last.height == g.height then return false end
    self.lastSaved = g
    local geometry = self.opts and self.opts.geometry
    if geometry and geometry.save then guard(self, "save", geometry.save, self.id, g) end
    return true
end

function Window:update()
    ISCollapsableWindow.update(self)
    if not self:getIsVisible() then return end
    if self.opts.closeOnDeath then
        local survivor = self.player ~= nil and getSpecificPlayer(self.player)
        if not survivor or survivor:isDead() then self:close(); return end
    end
    -- Once the mouse is up after a move or a resize, not on every step of it.
    if not (isMouseButtonDown and isMouseButtonDown(0)) then self:remember() end
    guard(self, "update", self.opts.update, self)
end

-- Keys -------------------------------------------------------------------------------------------------------------------------------

local function mine(self, list)
    local node = list
    while node do
        if node == self then return true end
        node = node.parent
    end
    return false
end

-- The keyboard belongs to one local player (Body.fromInput): a window of another player, and one of a player on a controller, never
-- takes a key from it, so one player's Return cannot press a button in another player's window.
function Window:keyboardMine()
    if self.player == nil then return true end
    local owner = Body.fromInput()
    return owner == nil or owner.num == self.player
end

-- Whether something in the window has asked for the keyboard: a list in it has it, or the pointer is over the window.
function Window:attended()
    if not self:keyboardMine() then return false end
    if Rows.focused and mine(self, Rows.focused) then return true end
    return self.opts.escape ~= false and self:isMouseOver()
end

-- The decision is made when the key goes down, and kept for the whole stroke.
function Window:onKeyPress(key)
    if not self:getIsVisible() then return end
    self.afterRelease = nil
    local take = false
    if not self:keyboardMine() then self.armed[key] = nil; return end
    if Rows.focused and mine(self, Rows.focused) and Rows.takes(key) then take = true
    elseif key == Keyboard.KEY_ESCAPE and self:attended() then take = true end
    self.armed[key] = take or nil
end

-- Asked after onKeyRelease in Build 42: a window that closed on this release is hidden by now, and still says the key was its
-- own, or the release would reach the game's pause and main-menu handlers.
function Window:isKeyConsumed(key)
    if self.armed[key] then return true end
    if self.afterRelease == key then
        self.afterRelease = nil
        return true
    end
    return false
end

function Window:onKeyRelease(key)
    if not self.armed[key] then return end
    self.armed[key] = nil
    self.afterRelease = key
    if Rows.focused and mine(self, Rows.focused) and Rows.takes(key) then
        Rows.onKey(key)
        return
    end
    if key == Keyboard.KEY_ESCAPE then self:close() end
end

-- A click that is not on the list lets it go (Rows does this too, on the next frame, for clicks on other windows).
function Window:onMouseDown(x, y)
    if Rows.focused and mine(self, Rows.focused) and not Rows.focused:isMouseOver() then Rows.focused = nil end
    return ISCollapsableWindow.onMouseDown(self, x, y)
end

-- The controller ---------------------------------------------------------------------------------------------------------------------

function Window:onGainJoypadFocus(joypadData)
    self.joyfocus = joypadData
    if self.list then self.list:onGainJoypadFocus(joypadData) end
end
function Window:onLoseJoypadFocus() self.joyfocus = nil end
function Window:onJoypadDirUp(joypadData) if self.list then self.list:onJoypadDirUp(joypadData) end end
function Window:onJoypadDirDown(joypadData) if self.list then self.list:onJoypadDirDown(joypadData) end end
function Window:onJoypadDown(button, joypadData)
    if button == Joypad.BButton then self:close(); return end
    local bump = (button == Joypad.RBumper and 1) or (button == Joypad.LBumper and -1)
    if bump and self.tabs then
        local list = self.opts.tabs
        for i, tab in ipairs(list) do
            if tab.id == self.tabs.current then
                local to = list[i + bump]
                if to then self:select(to.id) end
                break
            end
        end
        return
    end
    if self.list then self.list:onJoypadDown(button, joypadData) end
end

-- Showing and closing ----------------------------------------------------------------------------------------------------------------

local function slotOf(self)
    return self.player ~= nil and JoypadState and JoypadState.players[self.player + 1] or nil
end

function Window:show()
    self.closed = false
    self.afterRelease = nil
    self:addToUIManager()
    self:setWantKeyEvents(true)
    self:setVisible(true)
    self:bringToTop()
    local slot = slotOf(self)
    if slot then
        if slot.focus ~= self then self.prevFocus = slot.focus end
        setJoypadFocus(self.player, self)
    end
    -- The list takes the keyboard only for the player who has it; a controller player works in it through the controller.
    if self.list and self.opts.focusOnShow ~= false and self:keyboardMine()
        and not (self.player ~= nil and Body.onPad(getSpecificPlayer and getSpecificPlayer(self.player) or nil, self.player)) then self.list:focus() end
    return self
end

function Window:close()
    if self.closed then return end
    self.closed = true
    self:remember()
    Kit.unfocus(self)
    if Rows.focused and mine(self, Rows.focused) then Rows.focused = nil end
    local slot = slotOf(self)
    if slot and slot.focus == self then setJoypadFocus(self.player, self.prevFocus) end
    self:setVisible(false)
    self:removeFromUIManager()
    guard(self, "close", self.opts and self.opts.onClose, self)
end

return Shell
