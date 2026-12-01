-- What every HUD panel shares: its place on the survivor's part of the screen
-- (kept inside it, remembered after a real drag, reset on request), and
-- docking: dropped beside the other panel it snaps to its side, and the two
-- then move as one until separated from the quick menu.
require "ISUI/ISPanel"
require "ISUI/ISToolTip"
local HudSettings = require "AutoMindful/Hud/HudSettings"

local Panel = ISPanel:derive("SecondNatureHudPanel")
Panel.snap = 16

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
    if key == nil or (menu and read(function() return menu:getIsVisible() end, false)) then return self:hideTip() end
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

function Panel:docked() return HudSettings.get(self.playerNum, "dock") == true end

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
    store[self.key .. ".x"], store[self.key .. ".y"], store.dock = nil, nil, nil
    HudSettings.save(self.playerNum)
end

function Panel:remember()
    local store = HudSettings.store(self.playerNum)
    store[self.key .. ".x"], store[self.key .. ".y"] = math.floor(self:getX()), math.floor(self:getY())
    HudSettings.save(self.playerNum)
end

-- Dropped within a few pixels of the other panel's side, level with it: snapped
-- beside it, and from then on they move together.
function Panel:dockTo(other)
    if not other then return false end
    local gapRight = math.abs(self:getX() - (other:getX() + other.width))
    local gapLeft = math.abs((self:getX() + self.width) - other:getX())
    local overlap = self:getY() < other:getY() + other.height and other:getY() < self:getY() + self.height
    if not overlap or math.min(gapRight, gapLeft) > Panel.snap then return false end
    self:setX(gapRight <= gapLeft and (other:getX() + other.width) or (other:getX() - self.width))
    self:setY(other:getY())
    HudSettings.set(self.playerNum, "dock", true)
    other:remember()
    return true
end

-- Moving one docked panel moves the other the same way.
function Panel:follow(dx, dy)
    if not self.moving or not self:docked() then return end
    local other = self:partner()
    if other then other:setX(other:getX() + dx); other:setY(other:getY() + dy) end
end

function Panel:onMouseMove(dx, dy)
    ISPanel.onMouseMove(self, dx, dy)
    self:follow(dx, dy)
end

function Panel:onMouseMoveOutside(dx, dy)
    ISPanel.onMouseMoveOutside(self, dx, dy)
    self:follow(dx, dy)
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
    if at[1] == self:getX() and at[2] == self:getY() then
        if inside and self.clicked then self:clicked(x, y) end
        return
    end
    local partner = self:partner()
    if not self:docked() and partner and partner:getIsVisible() then self:dockTo(partner) end
    self:remember()
    local other = self:docked() and self:partner()
    if other then other:remember() end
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
