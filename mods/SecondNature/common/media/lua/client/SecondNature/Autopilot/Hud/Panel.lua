-- What every HUD panel shares: its frame and title bar, its place on the
-- survivor's part of the screen (kept inside it, remembered after a real move,
-- reset on request), moving and resizing, and docking.
--
-- Moving: hold the mouse button on a panel for a moment (Hold to move), then
-- drag; a quick click (or a swing while fighting) never moves it, anywhere on
-- the panel (Instant moves it at once). A thin line along the top fills while
-- you hold.
-- Resizing: drag the grip in the bottom right corner; double-click it for the
-- default size. Lock in place stops both.
-- Docking: the body figure sits flush against the Vitals panel's side (the
-- right, unless dropped on the left); the two move and stay on screen as one
-- until separated from the quick menu; dropped beside each other again, they
-- dock again.
require "ISUI/ISPanel"
require "ISUI/ISToolTip"
local HudSettings = require "SecondNature/Autopilot/Hud/HudSettings"
local Style = require "SecondNature/Autopilot/Hud/Style"
local Theme = require "SecondNature/Autopilot/Theme"

local Panel = ISPanel:derive("SecondNatureHudPanel")
Panel.snap = 16
-- A press that wanders further than this (pixels) before the hold is up is
-- not a hold: the panel stays.
Panel.slop = 6
-- Two clicks on the grip this close (ms) reset the size.
Panel.doubleClickMs = 400
Panel.radius = 6
Panel.gripSize = 14
-- The right-click hint, longest first: the longest that fits is shown.
Panel.hints = {"Right-click for options", "Right-click"}

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
end

local function now() return getTimestampMs and getTimestampMs() or 0 end
local function mouseDown()
    if not isMouseButtonDown then return true end
    return read(function() return isMouseButtonDown(0) end, true) == true
end

-- The survivor's part of the screen (all of it, or their split-screen share).
function Panel.screen(num)
    local left = getPlayerScreenLeft and read(function() return getPlayerScreenLeft(num) end, 0) or 0
    local top = getPlayerScreenTop and read(function() return getPlayerScreenTop(num) end, 0) or 0
    local width = getPlayerScreenWidth and read(function() return getPlayerScreenWidth(num) end, nil)
        or read(function() return getCore():getScreenWidth() end, 1920)
    local height = getPlayerScreenHeight and read(function() return getPlayerScreenHeight(num) end, nil)
        or read(function() return getCore():getScreenHeight() end, 1080)
    return left, top, width, height
end

-- A panel for a survivor; key names its settings ("vitals.x", "vitals.y"),
-- dx, dy its default place from the top left of the survivor's screen.
function Panel:new(player, key, dx, dy, width, height)
    local num = player:getPlayerNum()
    local left, top = Panel.screen(num)
    local x = tonumber(HudSettings.get(num, key .. ".x")) or (left + dx)
    local y = tonumber(HudSettings.get(num, key .. ".y")) or (top + dy)
    local o = ISPanel.new(self, x, y, width, height)
    o.player, o.playerNum, o.key, o.home = player, num, key, {dx, dy}
    o.background, o.border = false, false
    return o
end

function Panel:initialise()
    ISPanel.initialise(self)
    -- Moving is this file's (hold to move), not ISPanel's.
    self.moveWithMouse = false
    self:refreshLook()
end

-- The look and text measures, read again whenever a setting changes.
function Panel:refreshLook()
    self.look = HudSettings.look(self.playerNum)
    self.font = self.look.font
    self.line = Theme.line(self.font)
    self.locked = HudSettings.get(self.playerNum, "lock") == true
    self.holdMs = tonumber(HudSettings.get(self.playerNum, "hold")) or 400
    self.titleH = HudSettings.get(self.playerNum, "title") == true and (self.line + 7) or 0
    self.hint = HudSettings.get(self.playerNum, "hint") == true
    self.hintWidths = self.hintWidths or {}
    for i, text in ipairs(Panel.hints) do self.hintWidths[i] = Theme.width(text, self.font) end
    self.titleText = nil
    self.lookRevision = HudSettings.revision
end

-- The longest hint that fits in `room` pixels, or nil.
function Panel:hintFor(room)
    if not self.hint then return nil end
    for i, text in ipairs(Panel.hints) do
        if self.hintWidths[i] <= room then return text end
    end
end

-- Every frame: the settings, whether the survivor is still in the slot
-- (split-screen, a respawn; one who left takes the panels with them), clicks
-- passing through while aiming, and a hold, move or resize under way.
-- False when the panel was removed.
function Panel:update()
    ISPanel.update(self)
    if getSpecificPlayer and getSpecificPlayer(self.playerNum) ~= self.player then
        local Hud = require "SecondNature/Autopilot/Hud/Hud"
        Hud.remove(self.playerNum)
        return false
    end
    if self.lookRevision ~= HudSettings.revision then self:refreshLook() end
    self:passClicks()
    self:track()
    return true
end

-- While the survivor aims, the panel lets the mouse through to the world.
function Panel:passClicks()
    -- (pcall with the method itself: no closure made every frame.)
    local ok, aiming = pcall(self.player.isAiming, self.player)
    local pass = HudSettings.get(self.playerNum, "clickThrough") == true and ok and aiming == true and not self.moving and not self.resizing
    if pass ~= (self.passing == true) then
        self.passing = pass
        if self.javaObject then pcall(function() self.javaObject:setConsumeMouseEvents(not pass) end) end
        if pass then self:hideTip() end
    end
end

-- The hold, move or resize under way, from where the mouse is now.
function Panel:track()
    local press = self.press
    if not press then return end
    if not mouseDown() then
        -- Released somewhere the panel did not hear of it.
        return self:release(nil, nil, false)
    end
    local mx, my = getMouseX(), getMouseY()
    local dx, dy = mx - press.mx, my - press.my
    if self.resizing then
        self:resizeTo(press, dx, dy)
        return
    end
    if not self.moving then
        if math.abs(dx) > Panel.slop or math.abs(dy) > Panel.slop then press.wandered = true end
        if not press.wandered and not self.locked and now() - press.at >= self.holdMs then self:beginMove() end
    end
    if self.moving then
        self:setX(press.x + dx); self:setY(press.y + dy)
        self:arrangeDock(self)
    end
end

function Panel:beginMove()
    self.moving = true
    self:hideTip()
end

-- How far the hold has got, 0..1, while it is being held (for the line along the top).
function Panel:holdProgress()
    local press = self.press
    if not press or self.moving or self.resizing or press.wandered or self.locked or self.holdMs <= 0 then return nil end
    local t = (now() - press.at) / self.holdMs
    if t < 0.15 then return nil end
    return math.min(1, t)
end

-- The tooltip for what is under the pointer (key: a row, a body part), its
-- text from self:tipFor(key) only when the key changes. Never over a menu the
-- player opened (the game keeps one per player), nor while moving.
function Panel:showTip(key)
    local menu = getPlayerContextMenu and getPlayerContextMenu(self.playerNum)
    -- (pcall with the method itself: no closure made every frame.)
    if key == nil or self.press or self.passing or (menu and select(2, pcall(menu.getIsVisible, menu)) == true) then return self:hideTip() end
    if not self.tip then
        self.tip = ISToolTip:new()
        self.tip:initialise()
        self.tip:addToUIManager()
        self.tip:setOwner(self)
        self.tip:setAlwaysOnTop(true)
    end
    if self.tipKey ~= key then self.tipKey, self.tip.description = key, self:tipFor(key) end
    self.tip:setVisible(true)
    self.tip:setDesiredPosition(getMouseX() + 22, getMouseY() + 22)
end

function Panel:hideTip()
    if self.tip then self.tip:setVisible(false) end
end

-- The frame: background at this panel's opacity, a thin edge (the accent while
-- moving), and the hold line.
function Panel:drawFrame(opacity)
    local look, r = self.look, Panel.radius
    local theme = look.theme
    opacity = opacity * (theme.veil or 1)
    if opacity > 0 then Style.box(self, 0, 0, self.width, self.height, r, opacity * (theme.bg.a or 1), theme.bg) end
    if self.moving or self.resizing then
        Style.edge(self, 0, 0, self.width, self.height, r, 0.9, look.accent)
    elseif theme.border and opacity > 0 then
        Style.edge(self, 0, 0, self.width, self.height, r, theme.border.a * math.min(1, opacity * 1.6), theme.border)
    end
    local hold = self:holdProgress()
    if hold then Style.pill(self, r, 1, (self.width - 2 * r) * hold, 2, 0.85, look.accent) end
end

-- The title bar: the name in the accent, and on the right what to say there
-- (how things stand), or the right-click hint while pointed at.
function Panel:drawTitle(title, right, rightColor)
    if self.titleH <= 0 then return end
    local look, font = self.look, self.font
    local theme = look.theme
    local y = 3
    Style.text(self, title, 8, y, look.accent, 0.95, font, nil, look.shadow)
    if self.titleText ~= title then self.titleText, self.titleW = title, Theme.width(title, font) end
    local hint = self:isMouseOver() and not self.press and self:hintFor(self.width - 26 - self.titleW)
    if hint then
        Style.text(self, hint, self.width - 8, y, theme.faint, 0.75, font, "right", look.shadow)
    elseif right then
        Style.text(self, right, self.width - 8, y, rightColor or theme.muted, 0.95, font, "right", look.shadow)
    end
    self:drawRect(8, self.titleH - 2, self.width - 16, 1, 0.07, 1, 1, 1)
end

-- Without a title bar the hint sits just under the panel while pointed at.
function Panel:drawHintBelow()
    if self.titleH > 0 or not self:isMouseOver() or self.press then return end
    local hint = self:hintFor(self.width - 4)
    if hint then Style.text(self, hint, self.width - 4, self.height + 2, self.look.theme.faint, 0.8, self.font, "right", true) end
end

-- The grip, shown while pointed at (and not locked).
function Panel:inGrip(x, y)
    return not self.locked and x >= self.width - Panel.gripSize and y >= self.height - Panel.gripSize
end

function Panel:drawGrip()
    if self.locked or not (self:isMouseOver() or self.resizing) then return end
    local over = self:inGrip(self:getMouseX(), self:getMouseY()) or self.resizing
    Style.grip(self, self.width - 2, self.height - 2, over and 0.9 or 0.45, over and self.look.accent or self.look.theme.muted)
end

-- The other panel of the same survivor, when both are up.
function Panel:partner()
    local Hud = require "SecondNature/Autopilot/Hud/Hud"
    local panels = Hud.panels[self.playerNum]
    if not panels then return nil end
    for _, panel in pairs(panels) do
        if type(panel) == "table" and panel ~= self and panel.key and panel.isHudPanel then return panel end
    end
end
Panel.isHudPanel = true

-- Docked unless separated ("dock" false); a reset docks them again.
function Panel:docked() return HudSettings.get(self.playerNum, "dock") ~= false end

-- The pair, when both are up: the Vitals panel and the body figure.
function Panel:pair()
    local Hud = require "SecondNature/Autopilot/Hud/Hud"
    local panels = Hud.panels[self.playerNum]
    if panels and panels.vitals and panels.body then return panels.vitals, panels.body end
end

-- Docked: the other panel placed flush against `anchor` (the one being
-- moved, else the Vitals panel), level with it, and the pair kept inside
-- the survivor's screen as one box.
function Panel:arrangeDock(anchor)
    if not self:docked() then return end
    local vitals, body = self:pair()
    if not vitals then return end
    -- The one under the mouse leads, whoever asks.
    anchor = (body.moving and body) or (vitals.moving and vitals) or anchor or vitals
    local right = HudSettings.get(self.playerNum, "dockSide") ~= "left"
    local gap = 4
    if anchor == vitals then
        body:setX(right and (vitals:getX() + vitals.width + gap) or (vitals:getX() - body.width - gap))
        body:setY(vitals:getY())
    else
        vitals:setX(right and (body:getX() - vitals.width - gap) or (body:getX() + body.width + gap))
        vitals:setY(body:getY())
    end
    local left, top, width, height = Panel.screen(self.playerNum)
    local x0 = math.min(vitals:getX(), body:getX())
    local dx = math.max(left, math.min(x0, left + width - vitals.width - body.width - gap)) - x0
    local y0 = vitals:getY()
    local dy = math.max(top, math.min(y0, top + height - math.max(vitals.height, body.height))) - y0
    if dx ~= 0 or dy ~= 0 then
        for _, panel in ipairs({vitals, body}) do panel:setX(panel:getX() + dx); panel:setY(panel:getY() + dy) end
    end
end

-- Where the player put the panel, or its default place. Layouts fit it from
-- there each time, so a panel that grew and was pushed in from an edge goes
-- back once it shrinks. While it (or its docked partner) is being moved:
-- where it is now.
function Panel:wantedPlace()
    local partner = self:partner()
    if self.moving or (partner and partner.moving) then return self:getX(), self:getY() end
    local left, top = Panel.screen(self.playerNum)
    return tonumber(HudSettings.get(self.playerNum, self.key .. ".x")) or (left + self.home[1]),
        tonumber(HudSettings.get(self.playerNum, self.key .. ".y")) or (top + self.home[2])
end

-- Room the Vitals panel leaves for a docked body figure: its width whether it
-- shows or not (When hurt), so the stats do not re-wrap with every wound.
function Panel:figureRoom()
    local vitals, body = self:pair()
    return (self == vitals and self:docked()) and (body.width + 4) or 0
end

-- Inside the survivor's screen, at least the given height of it showing.
function Panel:clamp(height)
    local left, top, width, screenHeight = Panel.screen(self.playerNum)
    self:setX(math.max(left, math.min(self:getX(), left + width - self.width)))
    self:setY(math.max(top, math.min(self:getY(), top + screenHeight - (height or self.height))))
end

function Panel:resetPosition()
    local left, top = Panel.screen(self.playerNum)
    self:setX(left + self.home[1]); self:setY(top + self.home[2])
    local store = HudSettings.store(self.playerNum)
    store[self.key .. ".x"], store[self.key .. ".y"], store.dock, store.dockSide = nil, nil, nil, nil
    HudSettings.save(self.playerNum)
end

function Panel:remember()
    local store = HudSettings.store(self.playerNum)
    store[self.key .. ".x"], store[self.key .. ".y"] = math.floor(self:getX()), math.floor(self:getY())
    HudSettings.save(self.playerNum)
end

-- Dropped within a few pixels of the other panel's side, level with it: they
-- dock, on that side.
function Panel:dockTo(other)
    if not other then return false end
    local gapRight = math.abs(self:getX() - (other:getX() + other.width))
    local gapLeft = math.abs((self:getX() + self.width) - other:getX())
    local overlap = self:getY() < other:getY() + other.height and other:getY() < self:getY() + self.height
    if not overlap or math.min(gapRight, gapLeft) > Panel.snap then return false end
    -- Which side of the Vitals panel the figure is on.
    local selfRight = gapRight <= gapLeft
    local bodyRight = (self.key == "body") == selfRight
    HudSettings.store(self.playerNum).dockSide = (not bodyRight) and "left" or nil
    HudSettings.set(self.playerNum, "dock", nil)
    self:arrangeDock(other)
    return true
end

-- The size setting a grip drag changes (subclasses: sizeKey, and resizeTo).
function Panel:sizeValue() return tonumber(HudSettings.get(self.playerNum, self.sizeKey)) end

-- How many screen pixels one unit of the size setting is (a larger font, two columns).
function Panel:sizeScale() return math.max(1, self.line / 16) end

-- What a grip drag starts from, beyond the size (subclasses).
function Panel:beginResize(press) end

-- How far a grip drag moved along the size setting's axis.
function Panel:sizeDelta(press, dx, dy) return self.sizeAxis == "y" and dy or dx end

function Panel:resizeTo(press, dx, dy)
    local entry = HudSettings.byKey[self.sizeKey]
    if not entry or not press.size then return end
    local value = HudSettings.clampSlider(entry, press.size + self:sizeDelta(press, dx, dy) / (press.scale or self:sizeScale()))
    if value ~= self:sizeValue() then
        -- Live, saved on release.
        HudSettings.store(self.playerNum)[self.sizeKey] = value
        self:resized()
    end
end

-- A grip drag changed the size: this panel and its docked partner lay out
-- again at their next update. Nothing else hears of it until the release
-- saves the setting, so the stats, the wounds and the settings window are
-- not all read again with every pixel.
function Panel:resized()
    self.sizeDirty = true
    local partner = self:partner()
    if partner then partner.sizeDirty = true end
end

function Panel:resetSize()
    if self.sizeKey then HudSettings.set(self.playerNum, self.sizeKey, nil) end
end

function Panel:onMouseDown(x, y)
    -- Aiming: the click is the world's (nil: not consumed).
    if self.passing then return nil end
    local t = now()
    if self:inGrip(x, y) and self.sizeKey then
        if self.lastGrip and t - self.lastGrip <= Panel.doubleClickMs then
            self.lastGrip = nil
            self:resetSize()
            return true
        end
        self.lastGrip = t
        self.resizing = true
        -- (The scale as the drag starts: what the drag changes must not change it.)
        self.press = {at = t, mx = getMouseX(), my = getMouseY(), x = self:getX(), y = self:getY(), size = self:sizeValue(),
            height = self.height, scale = self:sizeScale()}
        self:beginResize(self.press)
        return true
    end
    self.press = {at = t, mx = getMouseX(), my = getMouseY(), x = self:getX(), y = self:getY(), title = y < self.titleH}
    if not self.locked and self.holdMs <= 0 then self:beginMove() end
    self:hideTip()
    return true
end

-- Let go: a resize is saved; a move is remembered (and docks beside the other
-- panel); a press that never became either is a click, handed to
-- self:clicked(x, y) where the panel has one.
function Panel:release(x, y, inside)
    local press = self.press
    self.press = nil
    if not press then return end
    if self.resizing then
        self.resizing = nil
        HudSettings.save(self.playerNum)
        HudSettings.revision = (HudSettings.revision or 0) + 1
        return
    end
    if not self.moving then
        if inside and not press.wandered and self.clicked then self:clicked(x, y) end
        return
    end
    self.moving = false
    if math.abs(press.x - self:getX()) <= 1 and math.abs(press.y - self:getY()) <= 1 then
        -- Held but not moved: nothing saved.
        if inside and press.title and self.clicked then self:clicked(x, y) end
        return
    end
    local partner = self:partner()
    if self:docked() and partner then
        self:arrangeDock(self)
    elseif partner and partner:getIsVisible() then
        self:dockTo(partner)
    end
    self:remember()
    if self:docked() and partner then partner:remember() end
end

function Panel:onMouseUp(x, y)
    if self.passing and not self.press then return nil end
    self:release(x, y, true)
    return true
end

function Panel:onMouseUpOutside(x, y)
    self:release(x, y, false)
end

function Panel:onMouseMove(dx, dy)
    if self.press then self:track() end
end

function Panel:onMouseMoveOutside(dx, dy)
    if self.press then self:track() end
    self:hideTip()
end

-- A right-click counts only when pressed here too: letting go of aim over a
-- panel opens nothing.
function Panel:onRightMouseDown(x, y)
    if self.passing then return nil end
    self.rightDown = true
    return true
end

function Panel:onRightMouseUpOutside() self.rightDown = nil end

function Panel:onRightMouseUp(x, y)
    if self.passing or not self.rightDown then self.rightDown = nil; return nil end
    self.rightDown = nil
    local Hud = require "SecondNature/Autopilot/Hud/Hud"
    Hud.quickMenu(self.player, self)
    return true
end

function Panel:close()
    self:hideTip()
    if self.tip then self.tip:removeFromUIManager(); self.tip = nil end
    self:setVisible(false)
    self:removeFromUIManager()
end

return Panel
