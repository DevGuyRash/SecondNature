-- What every HUD panel shares: its place on the survivor's part of the screen
-- (kept inside it, remembered after a real drag, reset on request), and
-- docking: the body figure sits flush against the Vitals panel's side (the
-- right, unless dropped on the left), the two move, resize and stay on screen
-- as one until separated from the quick menu; dropped beside each other again,
-- they dock again.
require "ISUI/ISPanel"
require "ISUI/ISToolTip"
local HudSettings = require "AutoMindful/Hud/HudSettings"

local Panel = ISPanel:derive("SecondNatureHudPanel")
Panel.snap = 16
-- A press and release this close (pixels) is a click, not a drag.
Panel.clickSlop = 3

local function read(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then return value end
    return fallback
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
    self.moveWithMouse = true
end

-- Every frame: the lock setting, and whether the survivor is still in the
-- slot (split-screen, a respawn); one who left takes the panels with them.
-- False when the panel was removed.
function Panel:update()
    ISPanel.update(self)
    if getSpecificPlayer and getSpecificPlayer(self.playerNum) ~= self.player then
        local Hud = require "AutoMindful/Hud/Hud"
        Hud.remove(self.playerNum)
        return false
    end
    self.moveWithMouse = HudSettings.get(self.playerNum, "lock") ~= true
    return true
end

-- The tooltip for what is under the pointer (key: a row, a body part), its
-- text from self:tipFor(key) only when the key changes. Never over a menu the
-- player opened (the game keeps one per player).
function Panel:showTip(key)
    local menu = getPlayerContextMenu and getPlayerContextMenu(self.playerNum)
    -- (pcall with the method itself: no closure made every frame.)
    if key == nil or (menu and select(2, pcall(menu.getIsVisible, menu)) == true) then return self:hideTip() end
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

-- The other panel of the same survivor, when both are up.
function Panel:partner()
    local Hud = require "AutoMindful/Hud/Hud"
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
    local Hud = require "AutoMindful/Hud/Hud"
    local panels = Hud.panels[self.playerNum]
    if panels and panels.vitals and panels.body then return panels.vitals, panels.body end
end

-- Docked: the other panel placed flush against `anchor` (the one being
-- dragged, else the Vitals panel), level with it, and the pair kept inside
-- the survivor's screen as one box.
function Panel:arrangeDock(anchor)
    if not self:docked() then return end
    local vitals, body = self:pair()
    if not vitals then return end
    -- The one under the mouse leads, whoever asks.
    anchor = (body.moving and body) or (vitals.moving and vitals) or anchor or vitals
    local right = HudSettings.get(self.playerNum, "dockSide") ~= "left"
    if anchor == vitals then
        body:setX(right and (vitals:getX() + vitals.width) or (vitals:getX() - body.width))
        body:setY(vitals:getY())
    else
        vitals:setX(right and (body:getX() - vitals.width) or (body:getX() + body.width))
        vitals:setY(body:getY())
    end
    local left, top, width, height = Panel.screen(self.playerNum)
    local x0 = math.min(vitals:getX(), body:getX())
    local dx = math.max(left, math.min(x0, left + width - vitals.width - body.width)) - x0
    local y0 = vitals:getY()
    local dy = math.max(top, math.min(y0, top + height - body.height)) - y0
    if dx ~= 0 or dy ~= 0 then
        for _, panel in ipairs({vitals, body}) do panel:setX(panel:getX() + dx); panel:setY(panel:getY() + dy) end
    end
end

-- Where the player put the panel, or its default place. Layouts fit it from
-- there each time, so a panel that grew and was pushed in from an edge goes
-- back once it shrinks. While it (or its docked partner) is being dragged:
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
    return (self == vitals and self:docked()) and body.width or 0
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

-- Moving one docked panel brings the other along.
function Panel:follow()
    if self.moving then self:arrangeDock(self) end
end

function Panel:onMouseMove(dx, dy)
    ISPanel.onMouseMove(self, dx, dy)
    self:follow()
end

function Panel:onMouseMoveOutside(dx, dy)
    ISPanel.onMouseMoveOutside(self, dx, dy)
    self:follow()
    self:hideTip()
end

-- Only a real drag is remembered: a plain click leaves the default place free
-- to follow a new screen size.
function Panel:onMouseDown(x, y)
    self.pressedAt = {self:getX(), self:getY()}
    return ISPanel.onMouseDown(self, x, y)
end

-- Released: a drag is remembered (and docks beside the other panel); a plain
-- click goes to self:clicked(x, y) where the panel has one.
function Panel:dropped(x, y, inside)
    local at = self.pressedAt
    self.pressedAt = nil
    if not at then return end
    if math.abs(at[1] - self:getX()) <= Panel.clickSlop and math.abs(at[2] - self:getY()) <= Panel.clickSlop then
        -- A shaky click: back where it was, nothing saved.
        self:setX(at[1]); self:setY(at[2])
        if self:docked() then self:arrangeDock(self) end
        if inside and self.clicked then self:clicked(x, y) end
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
    ISPanel.onMouseUp(self, x, y)
    self:dropped(x, y, true)
end

function Panel:onMouseUpOutside(x, y)
    ISPanel.onMouseUpOutside(self, x, y)
    self:dropped(x, y, false)
end

function Panel:onRightMouseUp(x, y)
    local Hud = require "AutoMindful/Hud/Hud"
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
