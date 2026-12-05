-- The game's ISUI classes and their boundary, as doubles that behave like the game's own Lua (read from
-- media/lua/client/ISUI: ISUIElement, ISPanel, ISPanelJoypad, ISButton, ISCollapsableWindow, ISResizeWidget, ISLabel,
-- ISRichTextPanel, ISTextEntryBox, ISToolTip, ISContextMenu). What the doubles keep from the game, because the code under
-- test depends on it:
--   * setX/setY/setWidth keep a top-level element on the screen (ISUIElement:getKeepOnScreen);
--   * ISContextMenu is one object per player, filled again for every menu (clear() wipes its options into a pool, and
--     allocOption wipes a pooled option), sub menus come from a pool (getNew), options carry iconTexture, toolTip,
--     checkMark, subOption, onHighlight and onSelect as the game's own fields;
--   * addChild instantiates both elements and instantiate calls createChildren; ISButton widens itself to its title;
--   * drawText on a collapsed element draws nothing; a stencil rect clips what is drawn.
-- Every draw call is recorded with its owner, its absolute box and the clip in force, so a test can ask what stayed
-- inside which box. Fonts are measured by a monospace stand-in whose sizes the test chooses (D.font(width, height)).
-- Nothing here is a copy of the code under test: the numbers come from the game's own sources.
local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")

local D = { drawn = {}, ui = {}, mouse = { x = 0, y = 0, down = {} }, keys = {}, sounds = {}, toasts = {} }

-- Fonts -----------------------------------------------------------------------------------------------------------------
-- UIFont values are Java enums in the game; strings stand in. A font's width per character and height follow the
-- text size the test picks: Small is the base, Medium one step up, Large and Massive more.
UIFont = { Small = "Small", Medium = "Medium", Large = "Large", Massive = "Massive" }
local steps = { Small = { 0, 0 }, Medium = { 1, 4 }, Large = { 3, 10 }, Massive = { 6, 20 } }
D.size = { width = 7, height = 16 }
D.measures = 0
function D.font(width, height) D.size.width, D.size.height = width, height end
local function charWidth(font) return D.size.width + steps[font][1] end
local function lineHeight(font) return D.size.height + steps[font][2] end
function D.textWidth(text, font) return #tostring(text) * charWidth(font or UIFont.Small) end
local manager = {}
function manager:getFontHeight(font) return lineHeight(font) end
function manager:MeasureStringX(font, text)
    S.check(text ~= nil, "MeasureStringX needs a string")
    D.measures = D.measures + 1
    return #text * charWidth(font)
end
-- DrawString straight to the screen (the toast cards): recorded with its absolute position.
function manager:DrawString(font, x, y, str, r, g, b, a)
    D.drawn[#D.drawn + 1] = { kind = "string", text = str, x = x, y = y, w = #str * charWidth(font), h = lineHeight(font), font = font, color = { r = r, g = g, b = b, a = a } }
end
function manager:getFontFromEnum(font) return { getLineHeight = function() return lineHeight(font) end } end
function getTextManager() return manager end

-- The core ----------------------------------------------------------------------------------------------------------------
D.screen = { width = 1920, height = 1036 }
D.options = { menuFont = "Medium", fontSize = 2, tutorial = false }
function getCore()
    return {
        getScreenWidth = function() return D.screen.width end, getScreenHeight = function() return D.screen.height end,
        getOptionContextMenuFont = function() return D.options.menuFont end, getOptionFontSizeReal = function() return D.options.fontSize end,
        isTutorial = function() return D.options.tutorial end,
    }
end
-- The renderer (getRenderer()) draws rectangles and lines straight to the screen: recorded the same way.
D.renderer = {}
function D.renderer:renderRect(x, y, w, h, r, g, b, a)
    S.check(w >= 0 and h >= 0 and a >= 0 and a <= 1, "a rectangle with a negative size or an alpha outside 0..1")
    D.drawn[#D.drawn + 1] = { kind = "screenrect", x = x, y = y, w = w, h = h, color = { r = r, g = g, b = b, a = a } }
end
function D.renderer:renderline(_, x, y, x2, y2, r, g, b, a, thickness)
    S.check(a >= 0 and a <= 1 and thickness > 0, "a line with an alpha outside 0..1 or no thickness")
    D.drawn[#D.drawn + 1] = { kind = "screenline", x = x, y = y, x2 = x2, y2 = y2, color = { r = r, g = g, b = b, a = a } }
end
function getRenderer() return D.renderer end
-- Each local player's viewport: the whole screen unless the test splits it (D.split(playerNum, left, top, width, height)).
D.viewports = {}
function D.split(player, left, top, width, height) D.viewports[player] = { left, top, width, height } end
function getPlayerScreenLeft(n) return D.viewports[n] and D.viewports[n][1] or 0 end
function getPlayerScreenTop(n) return D.viewports[n] and D.viewports[n][2] or 0 end
function getPlayerScreenWidth(n) return D.viewports[n] and D.viewports[n][3] or D.screen.width end
function getPlayerScreenHeight(n) return D.viewports[n] and D.viewports[n][4] or D.screen.height end

D.texts = {}
function getText(key, ...)
    local text = D.texts[key]
    if text == nil then return key end
    local args = { ... }
    return (string.gsub(text, "%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
end
function getTextOrNull(key) return D.texts[key] end
D.texts.UI_Yes, D.texts.UI_No, D.texts.UI_Ok, D.texts.UI_Cancel = "Yes", "No", "OK", "Cancel"

-- Textures: a stock texture (a name in the game's texture packs) resolves unless the test lists it in D.missing; a file
-- path resolves only when the test says the file is mounted (D.files). A texture knows its name as the game's does.
D.missing, D.files = {}, {}
function getTexture(name)
    if D.missing[name] then return nil end
    if string.find(name, "/", 1, true) and not D.files[name] then return nil end
    return { name = name, getName = function(self) return self.name end }
end
function fileExists(path) return D.files[path] == true end
function getSoundManager() return { playUISound = function(_, sound) D.sounds[#D.sounds + 1] = sound end } end

-- Input -------------------------------------------------------------------------------------------------------------------
Keyboard = { KEY_ESCAPE = 1, KEY_1 = 2, KEY_2 = 3, KEY_RETURN = 28, KEY_NUMPADENTER = 156, KEY_UP = 200, KEY_DOWN = 208,
    KEY_APPS = 221, KEY_F10 = 68, KEY_LCONTROL = 29 }
function Keyboard.isKeyDown(key) return D.keys[key] == true end
function Keyboard.getEventKey() return D.eventKey or 0 end
D.shift, D.ctrl = false, false
function isShiftKeyDown() return D.shift end
function isCtrlKeyDown() return D.ctrl end
D.eaten = {}
GameKeyboard = { eatKeyPress = function(key) D.eaten[#D.eaten + 1] = key end }
function getMouseX() return D.mouse.x end
function getMouseY() return D.mouse.y end
function isMouseButtonDown(button) return D.mouse.down[button] == true end
-- A controller player has a slot at players[playerNum + 1] (a table), as the game's JoypadState has; `focus` is the element that
-- has the controller. setJoypadFocus hands it over, telling the old and the new element.
JoypadState = { players = {} }
Joypad = { AButton = 1, BButton = 2, XButton = 3, YButton = 4, LBumper = 5, RBumper = 6, Texture = { AButton = "AButtonGlyph", BButton = "BButtonGlyph" } }
function D.controller(playerNum) JoypadState.players[playerNum + 1] = { player = playerNum, focus = nil } end
function setJoypadFocus(player, focus)
    local slot = JoypadState.players[player + 1]
    if not slot then return end
    local old = slot.focus
    slot.focus = focus
    if old and old ~= focus and old.onLoseJoypadFocus then old:onLoseJoypadFocus(slot) end
    if focus and focus.onGainJoypadFocus then focus:onGainJoypadFocus(slot) end
end
function getJoypadData(player) return JoypadState.players[player + 1] end
D.mouseActive = false
function wasMouseActiveMoreRecentlyThanJoypad() return D.mouseActive end
function isGamePaused() return false end

-- The UI manager ------------------------------------------------------------------------------------------------------------
UIManager = {
    AddUI = function(jo) D.ui[#D.ui + 1] = jo end,
    RemoveElement = function(jo)
        for i = #D.ui, 1, -1 do if D.ui[i] == jo then table.remove(D.ui, i) end end
    end,
    setShowPausedMessage = function() D.pausedMessage = true end,
    getSpeedControls = function() D.speedTouched = true; return nil end,
}
-- The element's Java object: position, size, visibility and the tree; the Lua element is `lua`.
UIElement = {}
function UIElement.new(lua) return setmetatable({ lua = lua, x = 0, y = 0, width = 0, height = 0, visible = true, children = {} }, { __index = UIElement }) end
function UIElement:setX(v) self.x = v end
function UIElement:setY(v) self.y = v end
function UIElement:setWidth(v) self.width = v end
function UIElement:setHeight(v) self.height = v end
function UIElement:setVisible(v) self.visible = v end
function UIElement:isVisible() return self.visible end
function UIElement:isReallyVisible() return self.visible and (not self.parentJO or self.parentJO:isReallyVisible()) end
function UIElement:AddChild(jo) self.children[#self.children + 1] = jo; jo.parentJO = self end
function UIElement:RemoveChild(jo)
    for i = #self.children, 1, -1 do if self.children[i] == jo then table.remove(self.children, i) end end
    jo.parentJO = nil
end
function UIElement:ClearChildren() self.children = {} end
function UIElement:getXScroll() return 0 end
function UIElement:getYScroll() return self.yscroll or 0 end
function UIElement:setYScroll(v) self.yscroll = v end
function UIElement:getAbsoluteX() return self.x + (self.parentJO and self.parentJO:getAbsoluteX() or 0) end
function UIElement:getAbsoluteY() return self.y + (self.parentJO and self.parentJO:getAbsoluteY() or 0) end
function UIElement:isMouseOver()
    if not self:isReallyVisible() then return false end
    local ax, ay = self:getAbsoluteX(), self:getAbsoluteY()
    return D.mouse.x >= ax and D.mouse.x < ax + self.width and D.mouse.y >= ay and D.mouse.y < ay + self.height
end
function UIElement:setAnchorLeft() end
function UIElement:setAnchorRight() end
function UIElement:setAnchorTop() end
function UIElement:setAnchorBottom() end
function UIElement:setWantKeyEvents(v) self.wantKeys = v end
function UIElement:setConsumeMouseEvents() end
function UIElement:setWantExtraMouseEvents() end
function UIElement:setForceCursorVisible() end
function UIElement:setCapture(v) self.captured = v end
function UIElement:backMost() end
function UIElement:setAlwaysOnTop(v) self.alwaysOnTop = v end
function UIElement:bringToTop() self.top = (D.topSerial or 0) + 1; D.topSerial = self.top end

-- ISBaseObject, ISUIElement, ISPanel ------------------------------------------------------------------------------------------
ISBaseObject = { Type = "ISBaseObject" }
function ISBaseObject:derive(type)
    local o = setmetatable({}, self)
    self.__index = self
    o.Type, o.SuperType = type, self
    return o
end
ISUIElement = ISBaseObject:derive("ISUIElement")
ISUIElement.IDMax = 1
function ISUIElement:initialise()
    self.children, self.childrenInOrder = {}, {}
    self.ID = ISUIElement.IDMax
    ISUIElement.IDMax = ISUIElement.IDMax + 1
end
function ISUIElement:new(x, y, width, height)
    local o = setmetatable({}, self)
    self.__index = self
    o.x, o.y, o.width, o.height = x or 0, y or 0, width or 0, height or 0
    o.anchorLeft, o.anchorRight, o.anchorTop, o.anchorBottom = true, false, true, false
    o.minimumWidth, o.minimumHeight, o.removed = 0, 0, false
    o.wantKeyEvents, o.wantMouseEvents = false, true
    return o
end
function ISUIElement:instantiate()
    self.javaObject = UIElement.new(self)
    local jo = self.javaObject
    jo:setX(self.x); jo:setY(self.y); jo:setWidth(self.width); jo:setHeight(self.height)
    jo:setWantKeyEvents(self.wantKeyEvents or false)
    self:createChildren()
end
function ISUIElement:createChildren() end
function ISUIElement:getKeepOnScreen()
    if self.keepOnScreen ~= nil then return self.keepOnScreen end
    return not self.parent
end
function ISUIElement:setX(x)
    local xs = x
    if self:getKeepOnScreen() then xs = math.max(0, math.min(x, getCore():getScreenWidth() - self.width)) end
    self.x = xs
    if self.javaObject then self.javaObject:setX(xs) end
end
function ISUIElement:setY(y)
    local ys = y
    if self:getKeepOnScreen() then ys = math.max(0, math.min(y, getCore():getScreenHeight() - self.height)) end
    self.y = ys
    if self.javaObject then self.javaObject:setY(ys) end
end
function ISUIElement:setWidth(w)
    self.width = w
    if self:getKeepOnScreen() then self.x = math.max(0, math.min(self.x, getCore():getScreenWidth() - self.width)) end
    if self.javaObject then self.javaObject:setWidth(w); self.javaObject:setX(self.x) end
end
function ISUIElement:setHeight(h)
    self.height = h
    if self:getKeepOnScreen() then self.y = math.max(0, math.min(self.y, getCore():getScreenHeight() - self.height)) end
    if self.javaObject then self.javaObject:setHeight(h); self.javaObject:setY(self.y) end
end
function ISUIElement:getX() return self.x end
function ISUIElement:getY() return self.y end
function ISUIElement:getWidth() return self.width end
function ISUIElement:getHeight() return self.height end
function ISUIElement:getParent() return self.parent end
function ISUIElement:setAnchorRight(v) self.anchorRight = v end
function ISUIElement:setAnchorBottom(v) self.anchorBottom = v end
function ISUIElement:setAnchorLeft(v) self.anchorLeft = v end
function ISUIElement:setAnchorTop(v) self.anchorTop = v end
function ISUIElement:getAbsoluteX() return self.x + (self.parent and self.parent.getAbsoluteX and self.parent:getAbsoluteX() or 0) end
function ISUIElement:getAbsoluteY() return self.y + (self.parent and self.parent.getAbsoluteY and self.parent:getAbsoluteY() or 0) end
function ISUIElement:getMouseX() return D.mouse.x - self:getAbsoluteX() end
function ISUIElement:getMouseY() return D.mouse.y - self:getAbsoluteY() end
function ISUIElement:isMouseOver()
    if not self.javaObject then self:instantiate() end
    return self.javaObject:isMouseOver()
end
function ISUIElement:setVisible(v)
    if not self.javaObject then self:instantiate() end
    self.javaObject:setVisible(v)
end
function ISUIElement:getIsVisible()
    if not self.javaObject then self:instantiate() end
    return self.javaObject:isVisible()
end
ISUIElement.isVisible = ISUIElement.getIsVisible
function ISUIElement:isReallyVisible()
    if not self.javaObject then self:instantiate() end
    return self.javaObject:isReallyVisible()
end
function ISUIElement:addChild(other)
    if not self.javaObject then self:instantiate() end
    if not other.javaObject then other:instantiate() end
    if not self.children then self:initialise() end
    if not other.children then other:initialise() end
    self.children[other.ID] = other
    table.insert(self.childrenInOrder, other)
    self.javaObject:AddChild(other.javaObject)
    other.parent = self
    return other
end
function ISUIElement:removeChild(other)
    if not self.javaObject then return end
    for i = #self.childrenInOrder, 1, -1 do if self.childrenInOrder[i] == other then table.remove(self.childrenInOrder, i) end end
    self.children[other.ID] = nil
    if other.javaObject then self.javaObject:RemoveChild(other.javaObject) end
end
function ISUIElement:addToUIManager()
    if not self.javaObject then self:instantiate() end
    UIManager.AddUI(self.javaObject)
end
function ISUIElement:removeFromUIManager()
    if not self.javaObject then return end
    UIManager.RemoveElement(self.javaObject)
    self.removed = true
end
function ISUIElement:bringToTop() if not self.javaObject then self:instantiate() end; self.javaObject:bringToTop() end
function ISUIElement:setAlwaysOnTop(v) if self.javaObject then self.javaObject:setAlwaysOnTop(v) end end
function ISUIElement:setWantKeyEvents(v)
    self.wantKeyEvents = v
    if not self.javaObject then self:instantiate() end
    self.javaObject:setWantKeyEvents(v)
end
function ISUIElement:setCapture(v) if self.javaObject then self.javaObject:setCapture(v) end end
function ISUIElement:setScrollChildren() end
function ISUIElement:setScrollHeight(h) self.scrollHeight = h end
function ISUIElement:getYScroll() return self.javaObject and self.javaObject:getYScroll() or 0 end
function ISUIElement:setYScroll(y) if not self.javaObject then self:instantiate() end; self.javaObject:setYScroll(y) end
function ISUIElement:addScrollBars()
    self.vscroll = ISUIElement:new(self.width - 17, 0, 17, self.height)
    self.vscroll:initialise()
end
function ISUIElement:onMouseWheel() return false end
function ISUIElement:noBackground() self.background = false; return self end
function ISUIElement:isFocused() return false end

-- Drawing is recorded: absolute position, the owner's box and the stencil rect in force (absolute), at the time of the call.
local function record(self, kind, entry)
    if not self.javaObject then return end
    if self.isCollapsed then return end
    entry.kind, entry.owner = kind, self
    entry.ax, entry.ay = self:getAbsoluteX(), self:getAbsoluteY()
    entry.boxW, entry.boxH = self.width, self.height
    entry.clip = self.stencil and { x = entry.ax + self.stencil.x, y = entry.ay + self.stencil.y, w = self.stencil.w, h = self.stencil.h } or nil
    D.drawn[#D.drawn + 1] = entry
end
local function colour(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function ISUIElement:setStencilRect(x, y, w, h) self.stencil = { x = x, y = y, w = w, h = h } end
function ISUIElement:clearStencilRect() self.stencil = nil end
function ISUIElement:drawRect(x, y, w, h, a, r, g, b) record(self, "rect", { x = x, y = y, w = w, h = h, color = colour(r, g, b, a) }) end
ISUIElement.drawRectStatic = ISUIElement.drawRect
function ISUIElement:drawRectBorder(x, y, w, h, a, r, g, b) record(self, "border", { x = x, y = y, w = w, h = h, color = colour(r, g, b, a) }) end
ISUIElement.drawRectBorderStatic = ISUIElement.drawRectBorder
function ISUIElement:drawTextureScaled(texture, x, y, w, h, a, r, g, b) record(self, "texture", { x = x, y = y, w = w, h = h, texture = texture }) end
ISUIElement.drawTextureScaledAspect = ISUIElement.drawTextureScaled
function ISUIElement:drawTextureScaledColor(texture, x, y, w, h) record(self, "texture", { x = x, y = y, w = w, h = h, texture = texture }) end
local function text(self, how, str, x, y, r, g, b, a, font)
    font = font or UIFont.Small
    local w = #tostring(str) * charWidth(font)
    local left = how == "left" and x or how == "right" and x - w or x - w / 2
    record(self, "text", { text = str, x = left, y = y, w = w, h = lineHeight(font), font = font, color = colour(r, g, b, a) })
end
function ISUIElement:drawText(str, x, y, r, g, b, a, font) text(self, "left", str, x, y, r, g, b, a, font) end
function ISUIElement:drawTextRight(str, x, y, r, g, b, a, font) if str ~= nil then text(self, "right", str, x, y, r, g, b, a, font) end end
function ISUIElement:drawTextCentre(str, x, y, r, g, b, a, font) text(self, "centre", str, x, y, r, g, b, a, font) end

ISPanel = ISUIElement:derive("ISPanel")
function ISPanel:new(x, y, width, height)
    local o = ISUIElement.new(self, x, y, width, height)
    o.background = true
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 0.5 }
    o.borderColor = { r = 0.4, g = 0.4, b = 0.4, a = 1 }
    o.moveWithMouse = false
    return o
end
function ISPanel:prerender()
    if self.background then
        self:drawRect(0, 0, self.width, self.height, self.backgroundColor.a, self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b)
        self:drawRectBorder(0, 0, self.width, self.height, self.borderColor.a, self.borderColor.r, self.borderColor.g, self.borderColor.b)
    end
end
function ISPanel:onMouseDown() if not self.moveWithMouse then return self.wantMouseEvents end end
function ISPanel:onMouseUp() end
function ISPanel:onMouseUpOutside() end
function ISPanel:onMouseMove() end
function ISPanel:onMouseMoveOutside() end
function ISPanel:close() self:setVisible(false) end

ISPanelJoypad = ISPanel:derive("ISPanelJoypad")
function ISPanelJoypad:new(x, y, width, height)
    local o = ISPanel.new(self, x, y, width, height)
    o.joypadButtons, o.joypadButtonsY, o.joypadIndex, o.joypadIndexY = {}, {}, 1, 1
    return o
end
function ISPanelJoypad:onGainJoypadFocus() self.joyfocus = true end
function ISPanelJoypad:onLoseJoypadFocus() self.joyfocus = nil end
function ISPanelJoypad:setISButtonForA(button) self.ISButtonA = button; button:setJoypadButton(Joypad.Texture.AButton) end
function ISPanelJoypad:setISButtonForB(button) self.ISButtonB = button; button:setJoypadButton(Joypad.Texture.BButton) end
function ISPanelJoypad:insertNewLineOfButtons(...)
    local line = {}
    for _, b in ipairs({ ... }) do line[#line + 1] = b end
    self.joypadButtonsY[#self.joypadButtonsY + 1] = line
    return line
end
-- D-pad moves along the lines of controls the panel registered; A on a button clicks it, on an entry opens the on-screen keyboard.
function ISPanelJoypad:focusedChild() return self.joypadButtonsY[self.joypadIndexY] and self.joypadButtonsY[self.joypadIndexY][self.joypadIndex] end
function ISPanelJoypad:onJoypadDirRight() if self.joypadButtonsY[self.joypadIndexY] and self.joypadIndex < #self.joypadButtonsY[self.joypadIndexY] then self.joypadIndex = self.joypadIndex + 1 end end
function ISPanelJoypad:onJoypadDirLeft() if self.joypadIndex > 1 then self.joypadIndex = self.joypadIndex - 1 end end
function ISPanelJoypad:onJoypadDirDown() if self.joypadIndexY < #self.joypadButtonsY then self.joypadIndexY = self.joypadIndexY + 1; self.joypadIndex = 1 end end
function ISPanelJoypad:onJoypadDirUp() if self.joypadIndexY > 1 then self.joypadIndexY = self.joypadIndexY - 1; self.joypadIndex = 1 end end
function ISPanelJoypad:onJoypadDown(button)
    local child = self:focusedChild()
    if button == Joypad.AButton and child and child.isButton then child:forceClick(); return end
    if (button == Joypad.AButton or button == Joypad.XButton) and child and child.Type == "ISTextEntryBox" then
        child.keyboardOpened = (child.keyboardOpened or 0) + 1
        return
    end
    if button == Joypad.BButton and self.ISButtonB then self.ISButtonB:forceClick()
    elseif button == Joypad.AButton and self.ISButtonA then self.ISButtonA:forceClick() end
end

-- Buttons, labels, rich text, text entry, tooltips -------------------------------------------------------------------------------
ISButton = ISPanel:derive("ISButton")
function ISButton:new(x, y, width, height, title, target, onclick, onmousedown, allowMouseUpProcessing)
    local o = ISPanel.new(self, x, y, width, height)
    o.font = UIFont.Small
    o.borderColor = { r = 0.7, g = 0.7, b = 0.7, a = 1 }
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 1 }
    o.backgroundColorMouseOver = { r = 0.3, g = 0.3, b = 0.3, a = 1 }
    o.textureColor, o.textColor = { r = 1, g = 1, b = 1, a = 1 }, { r = 1, g = 1, b = 1, a = 1 }
    if width < D.textWidth(title) + 10 then o.width = D.textWidth(title) + 10 end
    o.title, o.onclick, o.target, o.onmousedown, o.enable = title, onclick, target, onmousedown, true
    o.onClickArgs, o.allowMouseUpProcessing, o.isButton, o.titleLeft = {}, allowMouseUpProcessing, true, false
    return o
end
function ISButton:onMouseDown(x, y)
    if not self:getIsVisible() then return end
    self.pressed = true
    if self.onmousedown == nil or not self.enable then return end
    self.onmousedown(self.target, self, x, y)
end
function ISButton:onMouseUp(x, y)
    if not self:getIsVisible() then return end
    local process = self.pressed == true
    self.pressed = false
    if self.onclick == nil then return end
    if self.enable and (process or self.allowMouseUpProcessing) then
        getSoundManager():playUISound("UIActivateButton")
        self.onclick(self.target, self, self.onClickArgs[1], self.onClickArgs[2], self.onClickArgs[3], self.onClickArgs[4])
    end
end
function ISButton:onMouseUpOutside() self.pressed = false end
function ISButton:setEnable(enabled)
    self.enable = enabled
    if not self.borderColorEnabled then
        self.borderColorEnabled = { r = self.borderColor.r, g = self.borderColor.g, b = self.borderColor.b, a = self.borderColor.a }
        self.backgroundColorEnabled = { r = self.backgroundColor.r, g = self.backgroundColor.g, b = self.backgroundColor.b, a = self.backgroundColor.a }
    end
    if enabled then
        self.borderColor = { r = self.borderColorEnabled.r, g = self.borderColorEnabled.g, b = self.borderColorEnabled.b, a = self.borderColorEnabled.a }
        self.backgroundColor = { r = self.backgroundColorEnabled.r, g = self.backgroundColorEnabled.g, b = self.backgroundColorEnabled.b, a = self.backgroundColorEnabled.a }
    else
        self.borderColor = { r = 0.7, g = 0.1, b = 0.1, a = 0.7 }
        self.backgroundColor = { r = 0, g = 0, b = 0, a = 1 }
    end
end
function ISButton:forceClick()
    if not self:getIsVisible() or not self.enable then return end
    getSoundManager():playUISound("UIActivateButton")
    self.onclick(self.target, self, self.onClickArgs[1], self.onClickArgs[2], self.onClickArgs[3], self.onClickArgs[4])
end
function ISButton:setJoypadButton(texture) self.isJoypad, self.joypadTexture = true, texture end
function ISButton:clearJoypadButton() self.isJoypad, self.joypadTexture = false, nil end
function ISButton:isEnabled() return self.enable end
function ISButton:setImage(image) self.image = image end
function ISButton:setTextureColor(c) self.textureColor = c end
function ISButton:forceImageSize(w, h) self.forcedWidthImage, self.forcedHeightImage = w, h end
function ISButton:setTooltip(tooltip) self.tooltip = tooltip end
function ISButton:setTitle(title) self.title = title end
function ISButton:getTitle() return self.title end
function ISButton:setFont(font) self.font = font end
function ISButton:prerender()
    if self.displayBackground ~= false then
        self:drawRect(0, 0, self.width, self.height, self.backgroundColor.a, self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b)
        self:drawRectBorder(0, 0, self.width, self.height, self.borderColor.a, self.borderColor.r, self.borderColor.g, self.borderColor.b)
    end
end
-- As ISButton:render does: an image is drawn at its (forced) size, the title centred (or at the left with titleLeft).
function ISButton:render()
    if self.image then
        local w, h = self.forcedWidthImage or self.width, self.forcedHeightImage or self.height
        self:drawTextureScaled(self.image, (self.width - w) / 2, (self.height - h) / 2, w, h, 1, 1, 1, 1)
    end
    -- As ISButton:render does: the title is drawn left-aligned from the middle less half its width; a button with a
    -- controller glyph (32 pixels, 5 either side) pushes the title right to start after the glyph.
    local textW = (self.title and self.title ~= "") and D.textWidth(self.title, self.font) or 0
    local x = self.width / 2 - textW / 2
    if self.isJoypad and self.joypadTexture then
        local texX = math.max(5, x - 5 - 32)
        self:drawTextureScaled(self.joypadTexture, texX, self.height / 2 - 16, 32, 32, 1, 1, 1, 1)
        x = texX + 32 + 5
    end
    if self.titleLeft then x = 3 end
    if textW > 0 then self:drawText(self.title, x, (self.height - lineHeight(self.font)) / 2, 1, 1, 1, 1, self.font) end
end

ISLabel = ISUIElement:derive("ISLabel")
function ISLabel:new(x, y, height, name, r, g, b, a, font, bLeft)
    local o = ISUIElement.new(self, x, y, 0, height)
    o.font, o.originalX, o.name = font or UIFont.Small, x, name
    o.width = D.textWidth(name, o.font)
    if bLeft ~= true then o.x = o.x - o.width end
    o.height = height > 0 and height or lineHeight(o.font)
    o.left, o.r, o.g, o.b, o.a = bLeft, r, g, b, a
    return o
end
function ISLabel:setName(name)
    if self.name == name then return end
    self.name = name
    self:setX(self.originalX)
    self:setWidth(D.textWidth(name, self.font))
    if self.left ~= true and not self.center then self:setX(self.x - self.width) end
end
function ISLabel:prerender() self:drawText(self.name, 0, 0, self.r, self.g, self.b, self.a, self.font) end

ISRichTextPanel = ISPanel:derive("ISRichTextPanel")
function ISRichTextPanel:new(x, y, width, height)
    local o = ISPanel.new(self, x, y, width, height)
    o.text, o.marginLeft, o.marginTop, o.marginRight, o.marginBottom = "", 10, 10, 10, 10
    return o
end
function ISRichTextPanel:setMargins(l, t, r, b) self.marginLeft, self.marginTop, self.marginRight, self.marginBottom = l, t, r, b end
function ISRichTextPanel:paginate() self.paginated = (self.paginated or 0) + 1; self.lines = { self.text } end
function ISRichTextPanel:setText(text) self.text = text end

ISTextEntryBox = ISPanelJoypad:derive("ISTextEntryBox")
function ISTextEntryBox:new(title, x, y, width, height)
    local o = ISPanelJoypad.new(self, x, y, width, height)
    o.title, o.text, o.focused, o.maxLength = title, title or "", false, 2000
    return o
end
function ISTextEntryBox:getText() return self.text end
function ISTextEntryBox:setText(s) self.text = s or "" end
function ISTextEntryBox:setPlaceholderText(s) self.placeholder = s end
function ISTextEntryBox:setClearButton(b) self.clearButton = b end
function ISTextEntryBox:setMaxTextLength(n) self.maxLength = n end
function ISTextEntryBox:focus() self.focused = true end
function ISTextEntryBox:unfocus() self.focused = false end
function ISTextEntryBox:isFocused() return self.focused end
function ISTextEntryBox:selectAll() end
function ISTextEntryBox:setJoypadFocused(focused) self.joypadFocused = focused end
function ISTextEntryBox:setTooltip(t) self.tooltip = t end
function ISTextEntryBox:onCommandEntered() end
function ISTextEntryBox:onTextChange() if self.onTextChangeFunction then self.onTextChangeFunction(self.target, self) end end
function ISTextEntryBox:onPressDown() end
function ISTextEntryBox:onPressUp() end
function ISTextEntryBox:prerender() end
-- A test types into the box as the Java entry does: the text changes and onTextChange fires.
function ISTextEntryBox:type(s) self.text = s; self:onTextChange() end

ISToolTip = ISPanel:derive("ISToolTip")
function ISToolTip:new()
    local o = ISPanel.new(self, 0, 0, 0, 0)
    o:noBackground()
    o.name, o.description, o.followMouse = nil, "", true
    return o
end
function ISToolTip:setName(name) self.name = name end
function ISToolTip:setOwner(owner) self.owner = owner end
function ISToolTip:setContextMenu(menu) self.contextMenu = menu end
function ISToolTip:setDesiredPosition(x, y) self.desired = { x, y } end

-- The window ----------------------------------------------------------------------------------------------------------------------
ISResizeWidget = ISPanel:derive("ISResizeWidget")
function ISResizeWidget:new(x, y, width, height, target, yonly)
    local o = ISPanel.new(self, x, y, width, height)
    o.target, o.yonly = target, yonly
    return o
end
function ISResizeWidget:resize(dx, dy)
    local x, y = self.target.width + dx, self.target.height + dy
    if x < self.target.minimumWidth then x = self.target.minimumWidth end
    if y < self.target.minimumHeight then y = self.target.minimumHeight end
    if self.target:getY() + y > getCore():getScreenHeight() then y = getCore():getScreenHeight() - self.target:getY() end
    if self.resizeFunction then self.resizeFunction(self.target, x, y)
    else self.target:setWidth(x); self.target:setHeight(y) end
end
function ISResizeWidget:onMouseDown()
    if not self:getIsVisible() then return end
    self.downX, self.downY, self.resizing = self:getMouseX(), self:getMouseY(), true
    return true
end
function ISResizeWidget:onMouseMove()
    if self.resizing then self:resize(self.yonly and 0 or self:getMouseX() - self.downX, self:getMouseY() - self.downY) end
end
ISResizeWidget.onMouseMoveOutside = ISResizeWidget.onMouseMove
function ISResizeWidget:onMouseUp() if self:getIsVisible() then self.resizing = false; return true end end
ISResizeWidget.onMouseUpOutside = ISResizeWidget.onMouseUp
function ISResizeWidget:prerender() end

ISCollapsableWindow = ISPanel:derive("ISCollapsableWindow")
function ISCollapsableWindow:new(x, y, width, height)
    local o = ISPanel.new(self, x, y, width, height)
    o.borderColor = { r = 0.4, g = 0.4, b = 0.4, a = 1 }
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 0.8 }
    o.pin, o.isCollapsed, o.collapseCounter, o.viewList, o.resizable, o.drawFrame, o.clearStentil = true, false, 0, {}, true, true, true
    o.titleFont = UIFont.Small
    o.titleBarFont = UIFont.Small
    o.titleFontHgt = getTextManager():getFontHeight(o.titleFont)
    return o
end
function ISCollapsableWindow:titleBarHeight() return math.max(16, self.titleFontHgt + 1) end
function ISCollapsableWindow:resizeWidgetHeight() return (lineHeight(UIFont.Small) + 6) / 2 + 2 end
function ISCollapsableWindow:createChildren()
    local rh = self:resizeWidgetHeight()
    self.resizeWidget = ISResizeWidget:new(self.width - rh, self.height - rh, rh, rh, self)
    self.resizeWidget:initialise()
    self.resizeWidget:setVisible(self.resizable)
    self:addChild(self.resizeWidget)
    self.resizeWidget2 = ISResizeWidget:new(0, self.height - rh, self.width - rh, rh, self, true)
    self.resizeWidget2:initialise()
    self.resizeWidget2:setVisible(self.resizable)
    self:addChild(self.resizeWidget2)
    local size = self:titleBarHeight() - 2
    local function button(x, onclick)
        local b = ISButton:new(x, 1, size, size, "", self, onclick)
        b:initialise()
        self:addChild(b)
        return b
    end
    self.closeButton = button(1, function(window) window:close() end)
    self.infoButton = button(1 + size, function() end)
    self.infoButton:setVisible(false)
    self.pinButton = button(self.width - 1 - size, ISCollapsableWindow.pin)
    self.pinButton:setVisible(false)
    self.collapseButton = button(self.pinButton:getX(), ISCollapsableWindow.collapse)
end
function ISCollapsableWindow:close() self:setVisible(false) end
function ISCollapsableWindow:pin() self.pin = true; self.collapseButton:setVisible(true); self.pinButton:setVisible(false) end
function ISCollapsableWindow:collapse() self.pin = false; self.collapseButton:setVisible(false); self.pinButton:setVisible(true) end
function ISCollapsableWindow:setTitle(title) self.title = title end
function ISCollapsableWindow:setResizable(r)
    self.resizable = r
    if self.resizeWidget then self.resizeWidget:setVisible(r) end
    if self.resizeWidget2 then self.resizeWidget2:setVisible(r) end
end
function ISCollapsableWindow:onResize() end
function ISCollapsableWindow:update() end
function ISCollapsableWindow:onMouseDown(x, y)
    if not self:getIsVisible() then return end
    self.moving = true
    self:bringToTop()
end
function ISCollapsableWindow:onMouseMove(dx, dy)
    self.mouseOver = true
    if self.moving then self:setX(self.x + dx); self:setY(self.y + dy) end
end
function ISCollapsableWindow:onMouseUp() if self:getIsVisible() then self.moving = false end end
function ISCollapsableWindow:onMouseUpOutside() if self:getIsVisible() then self.moving = false end end
function ISCollapsableWindow:prerender()
    if self.drawFrame then
        self:drawRect(0, 0, self.width, self:titleBarHeight(), self.backgroundColor.a, self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b)
    end
    if self.background and not self.isCollapsed then
        self:drawRect(0, self:titleBarHeight(), self.width, self.height - self:titleBarHeight(), self.backgroundColor.a, self.backgroundColor.r, self.backgroundColor.g, self.backgroundColor.b)
    end
    if self.title ~= nil and self.drawFrame then self:drawTextCentre(self.title, self.width / 2, 1, 1, 1, 1, 1, self.titleBarFont) end
end

-- The context menu ------------------------------------------------------------------------------------------------------------------
-- One per player, as getPlayerContextMenu gives it; sub menus come from a pool and are the same objects every time.
ISContextMenu = ISPanel:derive("ISContextMenu")
local menus = {}
-- table.wipe: every key removed (the keys are collected first; a table is not changed while it is traversed).
local function wipe(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    for _, k in ipairs(keys) do t[k] = nil end
end
function ISContextMenu:new(x, y, width, height, zoom)
    local o = ISPanel.new(self, x, y, width, height)
    o.zoom, o.font, o.padY = zoom, UIFont.Medium, 6
    o.options, o.numOptions, o.optionPool = {}, 1, {}
    o.visibleCheck, o.forceVisible, o.subOptionNums, o.player = false, true, 0, 0
    o.instanceMap, o.subMenuPool = {}, {}
    return o
end
function getPlayerContextMenu(player)
    if not menus[player] then
        local m = ISContextMenu:new(0, 0, 1, 1, 1)
        m.player = player
        m:initialise(); m:instantiate()
        m:setVisible(false) -- the game creates a player's menu hidden; ISContextMenu.get shows it
        m.instanceMap, m.subMenuPool = {}, {}
        menus[player] = m
    end
    return menus[player]
end
function D.resetMenus() menus = {} end
function ISContextMenu:hideSelf() self:setVisible(false); self.visibleCheck = false; self.forceVisible = false end
function ISContextMenu:hideAndChildren()
    self:hideSelf()
    for _, option in ipairs(self.options) do
        if option.subOption and self:getSubMenu(option.subOption) then self:getSubMenu(option.subOption):hideAndChildren() end
    end
end
function ISContextMenu:isAnyVisible() return self:isVisible() end
function ISContextMenu:removeLastOption()
    table.insert(self.optionPool, self.options[self.numOptions - 1])
    self.options[self.numOptions - 1] = nil
    self.numOptions = self.numOptions - 1
end
function ISContextMenu:setSlideGoalX() end
function ISContextMenu:setSlideGoalY() end
function ISContextMenu:setForceCursorVisible() end
function ISContextMenu:setFontFromOption()
    local f = getCore():getOptionContextMenuFont()
    self.font = f == "Large" and UIFont.Large or f == "Small" and UIFont.Small or UIFont.Medium
end
function ISContextMenu:calcHeight() end
function ISContextMenu:calcWidth() return 1 end
-- The game's "single context menu" option (D.singleMenu(true)): a submenu opens in place of its parent, and gets on top of its own
-- options one option per ancestor (the parent option's name, `isDefaultOption`, no icon), added when the game first needs
-- them (drawing, the controller, getDefaultOptionCount), as ISContextMenu:addDefaultOptions does.
function D.singleMenu(on) D.single = on == true end
function ISContextMenu:isOptionSingleMenu() return D.single == true end
function ISContextMenu:getIndexForSubMenu(subMenu)
    for i, option in ipairs(self.options) do
        if option.subOption and self:getSubMenu(option.subOption) == subMenu then return i end
    end
    return -1
end
function ISContextMenu:addOptionOnTop(name, target, onSelect, ...)
    local moved = {}
    for _, v in ipairs(self.options) do
        v.id = v.id + 1
        moved[v.id] = v
    end
    self.options = moved
    local option = self:allocOption(name, target, onSelect, ...)
    option.id = 1
    self.options[1] = option
    self.numOptions = self.numOptions + 1
    return option
end
function ISContextMenu:displayAncestor() end
function ISContextMenu:addDefaultOptions()
    if self.addedDefaultOptions then return end
    self.addedDefaultOptions = true
    if not self:isOptionSingleMenu() then return end
    local ancestor, child = self.parent, self
    while ancestor do
        local index = ancestor:getIndexForSubMenu(child)
        if index ~= -1 then
            local option = self:addOptionOnTop(ancestor.options[index].name, self, ISContextMenu.displayAncestor, ancestor)
            option.isDefaultOption = true
        end
        child, ancestor = ancestor, ancestor.parent
    end
end
function ISContextMenu:getDefaultOptionCount()
    self:addDefaultOptions()
    local count = 0
    for _, option in ipairs(self.options) do
        if option.isDefaultOption then count = count + 1 else break end
    end
    return count
end
function ISContextMenu:closeAll()
    self:hideAndChildren()
    local isJoypad = JoypadState.players[self.player + 1]
    local parent = self.parent
    if isJoypad and parent == nil then setJoypadFocus(self.player, self.origin) end
    while parent do
        parent:setVisible(false)
        if isJoypad and parent.parent == nil then setJoypadFocus(self.player, parent.origin) end
        parent = parent.parent
    end
end
function ISContextMenu:allocOption(name, target, onSelect, p1, p2, p3, p4, p5, p6, p7, p8, p9, p10)
    if #self.optionPool == 0 then table.insert(self.optionPool, {}) end
    local option = table.remove(self.optionPool, #self.optionPool)
    wipe(option)
    option.id, option.name, option.onSelect, option.target = self.numOptions, name, onSelect, target
    option.param1, option.param2, option.param3, option.param4, option.param5 = p1, p2, p3, p4, p5
    option.param6, option.param7, option.param8, option.param9, option.param10 = p6, p7, p8, p9, p10
    option.subOption = nil
    return option
end
function ISContextMenu:getOptionFromName(name)
    for _, option in ipairs(self.options) do if option.name == name then return option end end
end
function ISContextMenu:addOption(name, target, onSelect, ...)
    if getCore():isTutorial() and self:getOptionFromName(name) then return end
    local option = self:allocOption(name, target, onSelect, ...)
    option.iconTexture, option.color = nil, nil
    self.options[self.numOptions] = option
    self.numOptions = self.numOptions + 1
    return option
end
function ISContextMenu:addSubMenu(option, menu) option.subOption = menu.subOptionNums end
function ISContextMenu:setOptionChecked(option, checked) option.checkMark = checked end
function ISContextMenu:clear()
    for _, option in ipairs(self.options) do table.insert(self.optionPool, option) end
    wipe(self.options)
    self.numOptions, self.mouseOver, self.subMenu = 1, -1, nil
    self.addedDefaultOptions = false
end
function ISContextMenu:isEmpty() return self.numOptions == 1 end
function ISContextMenu.get(player, x, y)
    local context = getPlayerContextMenu(player)
    context:hideAndChildren()
    context:setVisible(true)
    context:clear()
    context:setFontFromOption()
    context.parent = nil
    context.visibleCheck = true
    for _, v in pairs(context.instanceMap) do
        v:setVisible(false)
        v:removeFromUIManager()
        table.insert(context.subMenuPool, v)
    end
    context.instanceMap = {}
    context.subOptionNums = 0
    context.player = player
    context.requestX, context.requestY = x, y
    return context
end
function ISContextMenu:getNew(parentContext)
    local context = getPlayerContextMenu(parentContext.player)
    local sub
    if #context.subMenuPool == 0 then sub = ISContextMenu:new(0, 0, 1, 1, 1.5)
    else sub = table.remove(context.subMenuPool, #context.subMenuPool) end
    sub:initialise(); sub:instantiate(); sub:addToUIManager()
    sub:clear()
    sub:setFontFromOption()
    sub.parent = parentContext
    sub:setVisible(false)
    sub.player = parentContext.player
    context.subOptionNums = context.subOptionNums + 1
    sub.subOptionNums = context.subOptionNums
    context.instanceMap[context.subOptionNums] = sub
    return sub
end
function ISContextMenu:getSubMenu(num) return getPlayerContextMenu(self.player).instanceMap[num] end
-- What the player does with the menu: highlight an option (the game calls onHighlight with the menu and the state),
-- then select it (onSelect is called with the option's target and params, unless it is not available).
function ISContextMenu:highlight(option, on)
    if type(option.onHighlight) == "function" then option:onHighlight(self, on, unpack(option.onHighlightParams or {})) end
end
function ISContextMenu:select(option)
    if option.onSelect ~= nil and not option.notAvailable and not option.isDisabled then
        option.onSelect(option.target, option.param1, option.param2, option.param3, option.param4, option.param5)
        return true
    end
    return false
end
function D.optionNames(menu)
    local out = {}
    for _, option in ipairs(menu.options) do out[#out + 1] = option.name end
    return out
end
function D.option(menu, name)
    for _, option in ipairs(menu.options) do if option.name == name then return option end end
end

-- Driving the UI like the manager does ----------------------------------------------------------------------------------------------
-- Puts the pointer at (x, y) inside the element.
function D.pointAt(element, x, y) D.mouse.x, D.mouse.y = element:getAbsoluteX() + x, element:getAbsoluteY() + y end
function D.click(element, x, y)
    D.pointAt(element, x, y)
    local down = element:onMouseDown(x, y)
    local up = element:onMouseUp(x, y)
    return down, up
end
function D.tick() for _, jo in ipairs({ unpack(D.ui) }) do if jo.lua.update then jo.lua:update() end end end
-- The elements that want keys, top first (the order they were put in the manager, newest first).
local function keyTargets()
    local list = {}
    for i = #D.ui, 1, -1 do
        local jo = D.ui[i]
        if jo.visible and jo.wantKeys then list[#list + 1] = jo.lua end
    end
    return list
end
-- As Build 42's UI manager does: for each element that wants keys, top first, onKeyPress (or onKeyRelease) and THEN
-- isKeyConsumed; an element that consumes the key keeps it from those below it and from the game. The list is taken before
-- the first call, so an element that hides itself in onKeyRelease is still asked. Returns true when a UI element consumed
-- it (the game's own handlers, such as the pause and main-menu keys, then never see it).
function D.pressKey(key)
    D.keys[key], D.eventKey = true, key
    for _, element in ipairs(keyTargets()) do
        if element.onKeyPress then element:onKeyPress(key) end
        if element.isKeyConsumed and element:isKeyConsumed(key) then return true end
    end
    return false
end
function D.releaseKey(key)
    D.keys[key], D.eventKey = nil, key
    for _, element in ipairs(keyTargets()) do
        if element.onKeyRelease then element:onKeyRelease(key) end
        if element.isKeyConsumed and element:isKeyConsumed(key) then return true end
    end
    return false
end
-- A whole key stroke; true when the game never saw it (some element consumed the press and the release).
function D.key(key) local a = D.pressKey(key); D.tick(); local b = D.releaseKey(key); return a and b end

-- The records of one draw pass, by kind and owner.
function D.reset() D.drawn = {} end
function D.texts_of(owner)
    local out = {}
    for _, e in ipairs(D.drawn) do if e.kind == "text" and (owner == nil or e.owner == owner) then out[#out + 1] = e end end
    return out
end
function D.find(text)
    for _, e in ipairs(D.drawn) do if e.kind == "text" and e.text == text then return e end end
end
-- Every text drawn by `owner` (or all) lies inside the owner's own box (and inside the clip when there is one).
function D.insideBoxes(owner, label)
    local count = 0
    for _, e in ipairs(D.drawn) do
        if e.kind == "text" and (owner == nil or e.owner == owner) then
            count = count + 1
            S.check(e.x >= -1 and e.x + e.w <= e.boxW + 1, (label or "text") .. ": '" .. tostring(e.text) .. "' spans " .. e.x .. ".." .. (e.x + e.w) .. " of a box " .. e.boxW .. " wide")
        end
    end
    return count
end

-- Everything the game provides that a core file requires by name is already loaded.
for _, name in ipairs({ "ISPanel", "ISPanelJoypad", "ISButton", "ISCollapsableWindow", "ISLabel", "ISRichTextPanel", "ISTextEntryBox",
        "ISToolTip", "ISContextMenu", "ISUIElement", "ISResizeWidget" }) do package.loaded["ISUI/" .. name] = true end

-- A fresh start for a test section: no windows, no drawing, no pointer, default screen and font, no menus.
function D.reset_all()
    D.drawn, D.ui, D.keys, D.eaten, D.sounds = {}, {}, {}, {}, {}
    D.mouse.x, D.mouse.y, D.mouse.down = 0, 0, {}
    D.screen.width, D.screen.height = 1920, 1036
    D.font(7, 16)
    D.missing, D.files = {}, {}
    D.resetMenus()
    D.single = false
    JoypadState.players = {}
    D.viewports, D.mouseActive = {}, false
end
return D
