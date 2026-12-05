-- The HUD frame: one panel per HUD piece per local player, with everything a piece should not have to build again: it
-- moves by hold-and-drag (a quick click never moves it, so it stays put while the survivor fights), resizes by its grip,
-- docks beside another piece, locks, lets clicks through while the survivor aims, takes the survivor's own part of the screen
-- in split screen, and is remembered. Pieces draw only their content.
--
--   Hud.piece(module, id, def)      registers a piece (key "module.id"); frames appear for local players it is wanted for
--   Hud.unpiece(module, id)         takes it away (its frames are removed)
--   Hud.configure(opts)             the caller's persistence and look: load(num) -> table | nil, save(num, table) (the core writes
--                                   no file; the table holds numbers, strings and booleans), look(num) -> a look (below)
--   Hud.sync(character) / Hud.syncAll() / Hud.remove(num)   frames match the pieces, the settings and who is playing
--   Hud.toggle(character)           hides or shows every piece of this survivor (the HUD key's job; the key is the caller's)
--   Hud.get(num, key) / Hud.set(num, key, value)   one survivor's frame settings, saved through the caller (defaults below)
--   Hud.frame(num, key)             a piece's live frame, or nil; Hud.frames(num) lists them
--   Hud.screen(num)                 left, top, width, height of the survivor's part of the screen
--   Hud.install()                   puts in the events that make and remove frames (through Hooks, module "core"); again is harmless
--   Hud.box / Hud.edge(frame, x, y, w, h, radius, alpha, color)   the frame's rounded shapes, for pieces that want the same look
--
-- A piece `def`:
--   title       text or fn(character): the name on the title bar (no title, no bar)
--   size        { width, height } or fn(frame, character, width, height) -> width, height: the content's size; width and height
--               are the player's own size from the grip when there is one. The default is 200 x 40
--   home        { dx, dy } offsets from the top left of the survivor's screen (a negative one counts from the right or bottom
--               edge), or fn(num, screen, width, height) -> x, y with screen = { left, top, width, height }: where the piece
--               sits until the player moves it (a function is asked again each frame, for a piece that follows other UI)
--   wanted      fn(character) -> bool: whether it shows (default yes). Asked about four times a second and when settings change
--   draw        fn(frame, character, x, y, width, height): draws the content with the frame's own draw methods, in the frame's
--               coordinates, in the box below the title bar; guarded, so a failing piece is logged once and left blank
--   click       fn(frame, character, x, y): a click that was not a drag
--   menu        fn(character, frame) -> entries (UI/Menu): added to the right-click menu
--   hide        fn(character, frame): what "Hide this panel" does (default: hides it through the frame settings)
--   resize      true, or { min = { w, h }, max = { w, h } }: a grip in the bottom right corner (double-click for the default size)
--   dock        true: may dock beside another piece that has it, so the two move as one until separated
--   background  false: no background of the frame's own (default yes)
--   passive     true: never takes the mouse (a status line): no hit box, no menu, no move
-- A look: { bg, border, accent, text, muted, faint (colours), font, shadow, veil }, by default from UI/Theme.
--
-- Settings (`Hud.defaults`): lock false, hold 400 (ms to hold before a drag), clickThrough true, opacity 0.72, title true, hint true,
-- hidden false. Per piece: `<key>.x`, `<key>.y` (where it was left, as a share of the survivor's screen, six decimals), `<key>.w`, `<key>.h` (the
-- size from the grip), `<key>.dock` ("<other key>|right" or "|left": docked to it), `<key>.hidden`, `<key>.opacity`.
-- Built from Autopilot's HUD panel (hold to move, grip, dock, click-through, remembered place), the frame parts of its Hud and
-- Style, KnoxAtlas's trip strip (a click that opens the map, a place that follows the hotbar) and ZedWatch's status line (a
-- piece that never takes the mouse).
require "ISUI/ISPanel"
local Theme = require "SecondNature/Core/UI/Theme"
local Menu = require "SecondNature/Core/UI/Menu"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Body = require "SecondNature/Core/Body/Body"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"

local Hud = {}

Hud.defaults = { lock = false, hold = 400, clickThrough = true, opacity = 0.72, title = true, hint = true, hidden = false }
Hud.SNAP = 16          -- how near beside another piece a drop docks
Hud.SLOP = 6           -- a press that wanders further than this (pixels) before the hold is up is not a hold
Hud.DOUBLE_MS = 400    -- two clicks on the grip this close reset the size
Hud.GRIP = 14
Hud.RADIUS = 6
Hud.GAP = 4            -- between docked pieces
Hud.SYNC_MS = 250
-- Changes with every setting and with `Hud.refresh()`, so frames read their look again only then.
Hud.revision = 0

local pieces, order = {}, {}      -- key -> piece, and the keys in the order registered
local sets = {}                   -- player number -> { player, frames = { key -> frame } }
local stores = {}                 -- player number -> the frame settings
local persist = {}                -- load, save, look: the caller's
local installed = false

local FALLBACK = { hudLock = "Lock in place", hudHide = "Hide this panel", hudSeparate = "Separate the panels",
    hudReset = "Reset position", hudResetSize = "Reset size", hudHint = "Right-click for options", hudHintShort = "Right-click" }
local function say(id)
    local text = Theme.t(id)
    if text == "UI_SecondNature_" .. id then return FALLBACK[id] or id end
    return text
end

local function now() return getTimestampMs and getTimestampMs() or 0 end
local function mouseDown() return Safe.read(function() return isMouseButtonDown(0) end, true) == true end

-- Settings ---------------------------------------------------------------------------------------------------------------------

function Hud.configure(opts)
    opts = opts or {}
    persist.load, persist.save, persist.look = opts.load, opts.save, opts.look
    stores = {}
    Hud.revision = Hud.revision + 1
end

-- The caller's look or text size changed: the frames read them again.
function Hud.refresh() Hud.revision = Hud.revision + 1 end

local function store(num)
    local values = stores[num]
    if values then return values end
    values = {}
    local loaded = persist.load and Log.guard("hud.load", persist.load, num)
    if type(loaded) == "table" then
        for key, value in pairs(loaded) do
            local kind = type(value)
            if type(key) == "string" and (kind == "number" or kind == "string" or kind == "boolean") then values[key] = value end
        end
    end
    stores[num] = values
    return values
end

local function save(num)
    if persist.save then Log.guard("hud.save", persist.save, num, store(num)) end
end

function Hud.get(num, key)
    local value = store(num)[key]
    if value == nil then return Hud.defaults[key] end
    return value
end

-- A setting put back to its default is stored as nothing.
function Hud.set(num, key, value)
    if value == Hud.defaults[key] then value = nil end
    store(num)[key] = value
    Hud.revision = Hud.revision + 1
    save(num)
end

-- The look the frames draw with: the caller's, else the palette.
local function lookOf(num)
    local look = persist.look and Log.guard("hud.look", persist.look, num)
    local colors = Theme.colors
    look = type(look) == "table" and look or {}
    return { bg = look.bg or colors.window, border = look.border or colors.line, accent = look.accent or colors.accent,
        text = look.text or colors.text, muted = look.muted or colors.dim, faint = look.faint or colors.faint,
        font = look.font or Theme.metrics().small, shadow = look.shadow == true, veil = look.veil or 1 }
end

-- The survivor's part of the screen (all of it, or their split-screen share).
function Hud.screen(num)
    local left = Safe.read(function() return getPlayerScreenLeft(num) end, 0)
    local top = Safe.read(function() return getPlayerScreenTop(num) end, 0)
    local width = Safe.read(function() return getPlayerScreenWidth(num) end, nil) or Safe.read(function() return getCore():getScreenWidth() end, 1920)
    local height = Safe.read(function() return getPlayerScreenHeight(num) end, nil) or Safe.read(function() return getCore():getScreenHeight() end, 1080)
    return left, top, width, height
end

-- Shapes ---------------------------------------------------------------------------------------------------------------------------
-- Rounded corners are cut from two textures, a disc and a ring (media/ui/SecondNature/hud/ui), so any size stays smooth; where
-- they are not mounted the corners are square.

local function shape(name) return Theme.file("media/ui/SecondNature/hud/ui/" .. name .. ".png") end

function Hud.box(ui, x, y, w, h, radius, alpha, c)
    x, y, w, h = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
    if w <= 0 or h <= 0 or alpha <= 0 then return end
    radius = math.min(radius or 0, math.floor(w / 2), math.floor(h / 2))
    local disc = radius >= 2 and shape("disc")
    if not disc then return ui:drawRect(x, y, w, h, alpha, c.r, c.g, c.b) end
    ui:drawSubTexture(disc, 0, 0, 32, 32, x, y, radius, radius, alpha, c.r, c.g, c.b)
    ui:drawSubTexture(disc, 32, 0, 32, 32, x + w - radius, y, radius, radius, alpha, c.r, c.g, c.b)
    ui:drawSubTexture(disc, 0, 32, 32, 32, x, y + h - radius, radius, radius, alpha, c.r, c.g, c.b)
    ui:drawSubTexture(disc, 32, 32, 32, 32, x + w - radius, y + h - radius, radius, radius, alpha, c.r, c.g, c.b)
    if w > 2 * radius then
        ui:drawRect(x + radius, y, w - 2 * radius, radius, alpha, c.r, c.g, c.b)
        ui:drawRect(x + radius, y + h - radius, w - 2 * radius, radius, alpha, c.r, c.g, c.b)
    end
    if h > 2 * radius then ui:drawRect(x, y + radius, w, h - 2 * radius, alpha, c.r, c.g, c.b) end
end

function Hud.edge(ui, x, y, w, h, radius, alpha, c)
    x, y, w, h = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
    if w <= 0 or h <= 0 or alpha <= 0 then return end
    radius = math.min(radius or 0, math.floor(w / 2), math.floor(h / 2))
    local ring = radius >= 2 and shape("ring")
    if not ring then return ui:drawRectBorder(x, y, w, h, alpha, c.r, c.g, c.b) end
    ui:drawSubTexture(ring, 0, 0, 32, 32, x, y, radius, radius, alpha, c.r, c.g, c.b)
    ui:drawSubTexture(ring, 32, 0, 32, 32, x + w - radius, y, radius, radius, alpha, c.r, c.g, c.b)
    ui:drawSubTexture(ring, 0, 32, 32, 32, x, y + h - radius, radius, radius, alpha, c.r, c.g, c.b)
    ui:drawSubTexture(ring, 32, 32, 32, 32, x + w - radius, y + h - radius, radius, radius, alpha, c.r, c.g, c.b)
    ui:drawRect(x + radius, y, w - 2 * radius, 1, alpha, c.r, c.g, c.b)
    ui:drawRect(x + radius, y + h - 1, w - 2 * radius, 1, alpha, c.r, c.g, c.b)
    ui:drawRect(x, y + radius, 1, h - 2 * radius, alpha, c.r, c.g, c.b)
    ui:drawRect(x + w - 1, y + radius, 1, h - 2 * radius, alpha, c.r, c.g, c.b)
end

-- The frame ------------------------------------------------------------------------------------------------------------------------

local Frame = ISPanel:derive("SecondNatureHudFrame")

local function text(value, character)
    if type(value) == "function" then return Log.guard("hud.title", value, character) end
    return value
end

function Frame:new(character, num, piece)
    local o = ISPanel.new(self, 0, 0, 1, 1)
    o.player, o.num, o.piece, o.key = character, num, piece, piece.key
    o.background, o.border = false, false
    o.cw, o.ch, o.titleH = 1, 1, 0
    return o
end

function Frame:instantiate()
    ISPanel.instantiate(self)
    -- Moving is this file's (hold to move), not ISPanel's.
    self.moveWithMouse = false
    if self.piece.passive and self.javaObject then self.javaObject:setConsumeMouseEvents(false) end
end

local function setting(self, name) return Hud.get(self.num, name) end
local function pieceSetting(self, name) return store(self.num)[self.key .. "." .. name] end

function Frame:opacityNow()
    local own = pieceSetting(self, "opacity")
    return Num.of(own, nil) or Num.of(Hud.get(self.num, "opacity"), 0.72)
end

-- The look, the line height, the title bar: read again when a setting or the text size changes.
function Frame:refreshLook()
    if self.look and self.lookRevision == Hud.revision and self.lookVersion == Theme.version then return end
    self.lookRevision, self.lookVersion = Hud.revision, Theme.version
    self.look = lookOf(self.num)
    self.font = self.look.font
    self.line = Theme.line(self.font)
    local titled = self.piece.title ~= nil and setting(self, "title") ~= false and not self.piece.passive
    self.titleH = titled and (self.line + 7) or 0
end

-- Where the piece sits when the player has not put it anywhere.
local function homeOf(self, left, top, width, height, w, h)
    local home = self.piece.home
    if type(home) == "function" then
        local x, y = Log.guard("hud.home", home, self.num, { left = left, top = top, width = width, height = height }, w, h)
        return Num.of(x, left), Num.of(y, top)
    end
    local dx, dy = 0, 0
    if type(home) == "table" then dx, dy = Num.of(home[1], 0), Num.of(home[2], 0) end
    return dx >= 0 and left + dx or left + width - w + dx, dy >= 0 and top + dy or top + height - h + dy
end

-- The content's size, from the piece (and the player's own size where they have resized it).
function Frame:measure()
    local piece = self.piece
    local userW, userH = Num.of(pieceSetting(self, "w"), nil), Num.of(pieceSetting(self, "h"), nil)
    if not piece.resize then userW, userH = nil, nil end
    local w, h
    if type(piece.size) == "function" then
        w, h = Log.guard("hud.size", piece.size, self, self.player, userW, userH)
    elseif type(piece.size) == "table" then
        w, h = userW or piece.size[1], userH or piece.size[2]
    end
    w, h = Num.of(w, userW or 200), Num.of(h, userH or 40)
    return math.max(1, math.floor(w)), math.max(1, math.floor(h))
end

local function resizeBounds(piece)
    local limits = type(piece.resize) == "table" and piece.resize or {}
    local min, max = limits.min or { 40, 16 }, limits.max or { 4096, 4096 }
    return min[1] or 40, min[2] or 16, max[1] or 4096, max[2] or 4096
end

-- The frames that move with this one: docked to it, or it to them, however far along.
local function group(self)
    local set = sets[self.num]
    local members, queue = { [self] = true }, { self }
    local i = 1
    while queue[i] do
        local frame = queue[i]
        i = i + 1
        for _, other in pairs(set and set.frames or {}) do
            if not members[other] and (frame:anchor() == other or other:anchor() == frame) then
                members[other] = true
                queue[#queue + 1] = other
            end
        end
    end
    return queue
end

-- The frame this one is docked to, and which side of it, when both are up.
function Frame:anchor()
    local link = pieceSetting(self, "dock")
    if type(link) ~= "string" then return nil end
    local key, side = link:match("^(.*)|(%a*)$")
    local set = sets[self.num]
    local frame = key and set and set.frames[key]
    if frame and frame ~= self then return frame, side == "left" and "left" or "right" end
end

function Frame:docked()
    if self:anchor() then return true end
    for _, other in pairs(sets[self.num] and sets[self.num].frames or {}) do
        if other ~= self and other:anchor() == self then return true end
    end
    return false
end

-- How far a frame and the pieces docked to it (and those docked to them) reach to the left and right of its own left edge.
local function span(root)
    local set = sets[root.num]
    local offsets, low, high = { [root] = 0 }, 0, root.placeW or root.width
    local queue, i = { root }, 1
    while queue[i] do
        local anchor = queue[i]
        i = i + 1
        for _, frame in pairs(set and set.frames or {}) do
            local to, side = frame:anchor()
            if not offsets[frame] and to == anchor then
                local w = frame.placeW or frame.width
                offsets[frame] = side == "left" and offsets[anchor] - w - Hud.GAP or offsets[anchor] + (anchor.placeW or anchor.width) + Hud.GAP
                low, high = math.min(low, offsets[frame]), math.max(high, offsets[frame] + w)
                queue[#queue + 1] = frame
            end
        end
    end
    return low, high
end

-- Inside the survivor's screen, the whole frame, and every piece docked to it with it.
function Frame:clamp()
    local left, top, width, height = Hud.screen(self.num)
    local low, high = span(self)
    self:setX(math.max(left - low, math.min(self:getX(), left + width - high)))
    self:setY(math.max(top, math.min(self:getY(), top + height - (self.placeH or self.height))))
end

-- Where the frame belongs: beside its anchor, else where the player left it, else its home.
function Frame:place()
    -- Moving, or carried along with a piece that is: the move places it.
    if self.moving or self.carried then return end
    local anchor, side = self:anchor()
    local left, top, width, height = Hud.screen(self.num)
    local w, h = self.placeW or self.width, self.placeH or self.height
    local x, y
    if anchor then
        x = side == "left" and anchor:getX() - w - Hud.GAP or anchor:getX() + (anchor.placeW or anchor.width) + Hud.GAP
        y = anchor:getY()
    else
        local fx, fy = Num.of(pieceSetting(self, "x"), nil), Num.of(pieceSetting(self, "y"), nil)
        if fx and fy then x, y = left + fx * width, top + fy * height
        else x, y = homeOf(self, left, top, width, height, w, h) end
    end
    if x ~= self:getX() then self:setX(x) end
    if y ~= self:getY() then self:setY(y) end
    if not anchor then self:clamp() end
end

-- Every frame: the size, the place, and a hold, move or resize under way.
function Frame:update()
    if ISPanel.update then ISPanel.update(self) end
    -- A survivor who left the slot (split screen, a respawn) takes the frames with them.
    if getSpecificPlayer and getSpecificPlayer(self.num) ~= self.player then
        Hud.remove(self.num)
        return
    end
    self:refreshLook()
    local w, h = self:measure()
    self.cw, self.ch = w, h
    local width, height = w, h + self.titleH
    if self.piece.passive then width, height = 0, 0 end
    if self.width ~= width then self:setWidth(width) end
    if self.height ~= height then self:setHeight(height) end
    -- Content size matters to the place of a passive piece, which has no size of its own.
    self.placeW, self.placeH = w, h + self.titleH
    self:place()
    self:passClicks()
    self:track()
end

-- While the survivor aims, the frame lets the mouse through to the world.
function Frame:passClicks()
    local ok, aiming = pcall(self.player.isAiming, self.player)
    local pass = self.piece.passive == true
        or (setting(self, "clickThrough") ~= false and ok and aiming == true and not self.moving and not self.resizing)
    if pass ~= (self.passing == true) then
        self.passing = pass
        if self.javaObject then pcall(function() self.javaObject:setConsumeMouseEvents(not pass) end) end
    end
end

function Frame:locked() return setting(self, "lock") == true end

function Frame:inGrip(x, y)
    return self.piece.resize and not self:locked() and x >= self.width - Hud.GRIP and y >= self.height - Hud.GRIP
end

-- How far the hold has got, 0..1, while it is held (for the line along the top).
function Frame:holdProgress()
    local press = self.press
    local ms = Num.of(setting(self, "hold"), 400)
    if not press or self.moving or self.resizing or press.wandered or self:locked() or ms <= 0 then return nil end
    local t = (now() - press.at) / ms
    if t < 0.15 then return nil end
    return math.min(1, t)
end

function Frame:beginMove()
    self.moving = true
    -- Everything docked moves as one: each from where it stood.
    self.press.origins = {}
    for _, member in ipairs(group(self)) do
        self.press.origins[member] = { member:getX(), member:getY() }
        if member ~= self then member.carried = true end
    end
end

local function putDown(press)
    for member in pairs(press and press.origins or {}) do member.carried = nil end
end

function Frame:track()
    local press = self.press
    if not press then return end
    if not mouseDown() then return self:release(nil, nil, false) end
    local dx, dy = getMouseX() - press.mx, getMouseY() - press.my
    if self.resizing then
        local minW, minH, maxW, maxH = resizeBounds(self.piece)
        local w = Num.clamp(press.w + dx, minW, maxW)
        local h = Num.clamp(press.h + dy, minH, maxH)
        store(self.num)[self.key .. ".w"], store(self.num)[self.key .. ".h"] = math.floor(w), math.floor(h)
        return
    end
    if not self.moving then
        if math.abs(dx) > Hud.SLOP or math.abs(dy) > Hud.SLOP then press.wandered = true end
        local hold = Num.of(setting(self, "hold"), 400)
        if not press.wandered and not self:locked() and now() - press.at >= hold then self:beginMove() end
    end
    if self.moving then
        local left, top, width, height = Hud.screen(self.num)
        -- The whole group stays inside the screen as one box.
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for member, origin in pairs(press.origins) do
            x0, y0 = math.min(x0, origin[1] + dx), math.min(y0, origin[2] + dy)
            x1, y1 = math.max(x1, origin[1] + dx + member.width), math.max(y1, origin[2] + dy + member.height)
        end
        local shiftX = math.max(left - x0, math.min(0, left + width - x1))
        local shiftY = math.max(top - y0, math.min(0, top + height - y1))
        for member, origin in pairs(press.origins) do
            member:setX(origin[1] + dx + shiftX)
            member:setY(origin[2] + dy + shiftY)
        end
    end
end

function Frame:remember()
    local left, top, width, height = Hud.screen(self.num)
    local values = store(self.num)
    for _, member in ipairs(group(self)) do
        values[member.key .. ".x"] = math.floor(((member:getX() - left) / width) * 1000000 + 0.5) / 1000000
        values[member.key .. ".y"] = math.floor(((member:getY() - top) / height) * 1000000 + 0.5) / 1000000
    end
    save(self.num)
end

-- Dropped within a few pixels of another piece's side, level with it: they dock, on that side.
function Frame:dockOnDrop()
    if not self.piece.dock or self:docked() then return false end
    for key, other in pairs(sets[self.num] and sets[self.num].frames or {}) do
        if other ~= self and other.piece.dock and other:isVisible() then
            local gapRight = math.abs(self:getX() - (other:getX() + other.width))
            local gapLeft = math.abs(self:getX() + self.width - other:getX())
            local level = self:getY() < other:getY() + other.height and other:getY() < self:getY() + self.height
            if level and math.min(gapRight, gapLeft) <= Hud.SNAP then
                local right = gapRight <= gapLeft
                store(self.num)[self.key .. ".dock"] = key .. (right and "|right" or "|left")
                self:place()
                return true
            end
        end
    end
    return false
end

-- Let go: a resize is kept; a move is remembered (and docks beside another piece); a press that never became either is a click.
function Frame:release(x, y, inside)
    local press = self.press
    self.press = nil
    if not press then return end
    if self.resizing then
        self.resizing = nil
        save(self.num)
        return
    end
    if not self.moving then
        if inside and not press.wandered and self.piece.click then
            Log.guard("hud." .. self.key .. ".click", self.piece.click, self, self.player, x, y - self.titleH)
        end
        return
    end
    self.moving = false
    putDown(press)
    if math.abs(press.x - self:getX()) <= 1 and math.abs(press.y - self:getY()) <= 1 then
        -- Held but not moved: nothing kept.
        if inside and press.title and self.piece.click then Log.guard("hud." .. self.key .. ".click", self.piece.click, self, self.player, x, y - self.titleH) end
        return
    end
    self:dockOnDrop()
    self:remember()
end

function Frame:onMouseDown(x, y)
    -- Aiming (or a status line): the click is the world's.
    if self.passing then return nil end
    local t = now()
    if self:inGrip(x, y) then
        if self.lastGrip and t - self.lastGrip <= Hud.DOUBLE_MS then
            self.lastGrip = nil
            self:resetSize()
            return true
        end
        self.lastGrip = t
        self.resizing = true
        self.press = { at = t, mx = getMouseX(), my = getMouseY(), x = self:getX(), y = self:getY(), w = self.cw, h = self.ch }
        return true
    end
    self.press = { at = t, mx = getMouseX(), my = getMouseY(), x = self:getX(), y = self:getY(), title = y < self.titleH }
    if not self:locked() and Num.of(setting(self, "hold"), 400) <= 0 then self:beginMove() end
    return true
end

function Frame:onMouseUp(x, y)
    if self.passing and not self.press then return nil end
    self:release(x, y, true)
    return true
end

function Frame:onMouseUpOutside(x, y) self:release(x, y, false) end
function Frame:onMouseMove() if self.press then self:track() end end
function Frame:onMouseMoveOutside() if self.press then self:track() end end

-- A right-click counts only when pressed here too: letting go of aim over a frame opens nothing.
function Frame:onRightMouseDown()
    if self.passing then return nil end
    self.rightDown = true
    return true
end
function Frame:onRightMouseUpOutside() self.rightDown = nil end
function Frame:onRightMouseUp(x, y)
    if self.passing or not self.rightDown then self.rightDown = nil; return nil end
    self.rightDown = nil
    Hud.menu(self)
    return true
end

function Frame:resetPosition()
    local values = store(self.num)
    for _, member in ipairs(group(self)) do values[member.key .. ".x"], values[member.key .. ".y"] = nil, nil end
    values[self.key .. ".dock"] = nil
    save(self.num)
end

function Frame:resetSize()
    local values = store(self.num)
    values[self.key .. ".w"], values[self.key .. ".h"] = nil, nil
    save(self.num)
end

-- Drawing --------------------------------------------------------------------------------------------------------------------------

function Frame:prerender()
    if not self.look or self.piece.passive then return end
    local look, radius = self.look, Hud.RADIUS
    if self.piece.background ~= false then
        local opacity = self:opacityNow() * look.veil
        if opacity > 0 then Hud.box(self, 0, 0, self.width, self.height, radius, opacity * (look.bg.a or 1), look.bg) end
        if self.moving or self.resizing then Hud.edge(self, 0, 0, self.width, self.height, radius, 0.9, look.accent)
        elseif look.border and opacity > 0 then Hud.edge(self, 0, 0, self.width, self.height, radius, (look.border.a or 1) * math.min(1, opacity * 1.6), look.border) end
    end
    local hold = self:holdProgress()
    if hold then self:drawRect(radius, 1, (self.width - 2 * radius) * hold, 2, 0.85, look.accent.r, look.accent.g, look.accent.b) end
    if self.titleH > 0 then
        local title = text(self.piece.title, self.player)
        if title and title ~= "" then
            self:drawText(tostring(title), 8, 3, look.accent.r, look.accent.g, look.accent.b, 0.95, self.font)
            if self:isMouseOver() and not self.press and setting(self, "hint") ~= false then
                local hint = say("hudHint")
                local room = self.width - 26 - Theme.width(title, self.font)
                if Theme.width(hint, self.font) > room then hint = say("hudHintShort") end
                if Theme.width(hint, self.font) <= room then
                    self:drawTextRight(hint, self.width - 8, 3, look.faint.r, look.faint.g, look.faint.b, 0.75, self.font)
                end
            end
            self:drawRect(8, self.titleH - 2, self.width - 16, 1, 0.07, 1, 1, 1)
        end
    end
end

function Frame:render()
    if not self.look then return end
    local piece = self.piece
    if piece.draw then
        Log.guard("hud." .. self.key .. ".draw", piece.draw, self, self.player, 0, self.titleH, self.cw, self.ch)
    end
    if piece.resize and not self.piece.passive and not self:locked() and (self:isMouseOver() or self.resizing) then
        local over = self:inGrip(self:getMouseX(), self:getMouseY()) or self.resizing
        local c = over and self.look.accent or self.look.muted
        local a = over and 0.9 or 0.45
        local x, y = self.width - 2, self.height - 2
        for row = 0, 2 do
            for col = 0, 2 - row do self:drawRect(x - 4 - col * 4, y - 4 - row * 4, 2, 2, a, c.r, c.g, c.b) end
        end
    end
end

function Frame:close()
    self:setVisible(false)
    self:removeFromUIManager()
end

-- The right-click menu ------------------------------------------------------------------------------------------------------------

function Hud.menu(frame)
    local num, character = frame.num, frame.player
    local piece = frame.piece
    local entries = {
        { id = "lock", label = say("hudLock"), icon = "lock", checked = function() return Hud.get(num, "lock") == true end,
            run = function() Hud.set(num, "lock", not (Hud.get(num, "lock") == true)) end },
        { id = "hide", label = say("hudHide"), icon = "close", run = function()
            if piece.hide then piece.hide(character, frame) else Hud.set(num, frame.key .. ".hidden", true); Hud.sync(character) end
        end },
    }
    if piece.menu then
        local more = Log.guard("hud." .. frame.key .. ".menu", piece.menu, character, frame)
        for _, entry in ipairs(type(more) == "table" and more or {}) do entries[#entries + 1] = entry end
    end
    entries[#entries + 1] = { id = "separate", label = say("hudSeparate"), icon = "separate",
        when = function() return frame:docked() end,
        run = function()
            local values = store(num)
            for _, member in ipairs(group(frame)) do values[member.key .. ".dock"] = nil end
            save(num)
        end }
    entries[#entries + 1] = { id = "position", label = say("hudReset"), icon = "position", run = function() frame:resetPosition() end }
    entries[#entries + 1] = { id = "size", label = say("hudResetSize"), icon = "fit",
        when = function() return piece.resize and (store(num)[frame.key .. ".w"] ~= nil or store(num)[frame.key .. ".h"] ~= nil) end,
        run = function() frame:resetSize() end }
    return Menu.open(num, entries, { module = "core", playerIndex = num, frame = frame }, getMouseX(), getMouseY())
end

-- Pieces and frames -------------------------------------------------------------------------------------------------------------------

function Hud.piece(module, id, def)
    if type(def) ~= "table" then return nil end
    local key = tostring(module) .. "." .. tostring(id)
    local piece = {}
    for name, value in pairs(def) do piece[name] = value end
    piece.key, piece.module = key, module
    if not pieces[key] then order[#order + 1] = key end
    pieces[key] = piece
    -- A replaced piece's frame is made again from the new one.
    for _, set in pairs(sets) do
        local frame = set.frames[key]
        if frame then frame:close(); set.frames[key] = nil end
    end
    Hud.syncAll()
    return key
end

function Hud.unpiece(module, id)
    local key = tostring(module) .. "." .. tostring(id)
    if not pieces[key] then return false end
    pieces[key] = nil
    for i = #order, 1, -1 do if order[i] == key then table.remove(order, i) end end
    for _, set in pairs(sets) do
        local frame = set.frames[key]
        if frame then frame:close(); set.frames[key] = nil end
    end
    return true
end

local function shown(piece, character, num)
    local values = store(num)
    if values.hidden == true or values[piece.key .. ".hidden"] == true then return false end
    if piece.wanted == nil then return true end
    return Log.guard("hud." .. piece.key .. ".wanted", piece.wanted, character) == true
end

function Hud.remove(num)
    local set = sets[num]
    if not set then return end
    sets[num] = nil
    for _, frame in pairs(set.frames) do frame:close() end
end

function Hud.sync(character)
    local body = Body.of(character)
    if not body or not body.isLocal or body.num == nil then return end
    local num = body.num
    local set = sets[num]
    if not set or set.player ~= character then
        Hud.remove(num)
        set = { player = character, frames = {} }
        sets[num] = set
    end
    local alive = Safe.read(function() return not character:isDead() end, false)
    for _, key in ipairs(order) do
        local piece = pieces[key]
        local want = alive and shown(piece, character, num)
        local frame = set.frames[key]
        if want and not frame then
            frame = Frame:new(character, num, piece)
            frame:initialise()
            frame:addToUIManager()
            set.frames[key] = frame
        elseif not want and frame then
            frame:close()
            set.frames[key] = nil
        end
    end
end

function Hud.syncAll()
    for num = 0, 3 do
        local character = getSpecificPlayer and getSpecificPlayer(num)
        if character then Hud.sync(character) else Hud.remove(num) end
    end
end

-- The HUD key's job: every piece of this survivor hidden, or back.
function Hud.toggle(character)
    local body = Body.of(character)
    if not body or body.num == nil then return end
    Hud.set(body.num, "hidden", not (Hud.get(body.num, "hidden") == true))
    Hud.sync(character)
end

function Hud.frame(num, key)
    local set = sets[num]
    return set and set.frames[key] or nil
end

function Hud.frames(num)
    local out = {}
    for _, key in ipairs(order) do
        local frame = Hud.frame(num, key)
        if frame then out[#out + 1] = frame end
    end
    return out
end

-- A new world or a new connection: every frame goes and the settings are read again.
function Hud.clear()
    for num in pairs(sets) do Hud.remove(num) end
    stores = {}
end

function Hud.install()
    if installed then return true end
    installed = true
    Hooks.on("core", "OnCreatePlayer", function(_, character) Hud.sync(character) end, "hud.created")
    Hooks.on("core", "OnPlayerDeath", function(character)
        local body = Body.of(character)
        if body and body.num ~= nil then Hud.remove(body.num) end
    end, "hud.died")
    Hooks.on("core", "OnGameStart", Hud.syncAll, "hud.start")
    local last = 0
    Hooks.on("core", "OnTick", function()
        local t = now()
        if t - last >= Hud.SYNC_MS or t < last then
            last = t
            Hud.syncAll()
        end
    end, "hud.tick")
    return true
end

return Hud
