-- The HUD frame: one panel per HUD piece per local player, with everything a piece should not have to build again: it
-- moves by hold-and-drag (a quick click never moves it, so it stays put while the survivor fights), resizes by its grip,
-- docks beside another piece, locks, lets clicks through while the survivor aims, takes the survivor's own part of the screen
-- in split screen, and is remembered. Pieces draw only their content.
--
--   Hud.piece(module, id, def)      registers a piece (key "module.id"); frames appear for local players it is wanted for
--   Hud.unpiece(module, id)         takes it away (its frames are removed)
--   Hud.configure(opts)             the caller's persistence and look: load(num) -> table | nil, save(num, table, done) (the core writes
--                                   no file; the table holds numbers, strings and booleans; `done(ok)`, when given, once the write
--                                   has ended), look(num) -> a look (below); `Hud.configured` is true once a caller has given them
--   Hud.sync(character) / Hud.syncAll() / Hud.remove(num)   frames match the pieces, the settings and who is playing
--   Hud.toggle(character)           hides or shows every piece of this survivor (the HUD key's job; the key is the caller's); a
--                                   piece hidden from its own menu stays hidden
--   Hud.get(num, key) / Hud.set(num, key, value)   one survivor's frame settings, saved through the caller (defaults below)
--   Hud.setMany(num, list, done)    several {key, value} at once, saved once; `done()` once a save holding them has ended well
--   Hud.frame(num, key)             a piece's live frame, or nil; Hud.frames(num) lists them
--   Hud.screen(num)                 left, top, width, height of the survivor's part of the screen
--   Hud.install()                   puts in the events that make and remove frames (through Hooks, module "core"); again is harmless
--   Hud.show(character, key)        brings a hidden piece back (and the HUD key's hiding): what a module's own switch for the piece calls
--   Hud.entries(frame)              the entries of a frame's right-click menu (UI/Menu), for a piece that opens a menu of its own
--                                   and puts them in it (as a submenu)
--
-- A piece `def`:
--   title       text or fn(character): the name on the title bar (no title, no bar)
--   size        { width, height } or fn(frame, character, width, height) -> width, height: the content's size; width and height
--               are the player's own size from the grip when there is one. The default is 200 x 40
--   home        { dx, dy } offsets from the top left of the survivor's screen (a negative one counts from the right or bottom
--               edge), or fn(num, screen, width, height) -> x, y with screen = { left, top, width, height }: where the piece
--               sits until the player moves it (a function is asked again each frame, for a piece that follows other UI)
--   wanted      fn(character, frame) -> bool: whether it shows (default yes); frame is the live one, or nil. Asked about four times a
--               second and when settings change
--   draw        fn(frame, character, x, y, width, height): draws the content with the frame's own draw methods, in the frame's
--               coordinates, in the box below the title bar; guarded, so a failing piece is logged once and left blank
--   click       fn(frame, character, x, y): a click that was not a drag
--   menu        fn(character, frame) -> entries (UI/Menu): added to the right-click menu
--   hide        fn(character, frame): what "Hide this panel" does (default: hides it through the frame settings)
--   resize      true, or { min = { w, h }, max = { w, h } }: a grip in the bottom right corner (double-click for the default size).
--               A piece that keeps its size in a setting of its own (a size in its own units, an arrangement a drag switches) gives
--               { drag = fn(frame, character, start, dx, dy), begin = fn(frame, character) -> start, done = fn(frame, character, start),
--               reset = fn(frame, character), changed = fn(frame, character) -> bool, grip = fn(frame, character) -> bool }: begin is
--               asked when the grip is pressed (what the drag starts from), drag as the pointer moves dx, dy from the press, done
--               when it is let go, reset on a double-click and by "Reset size" (offered while changed says so); grip false hides
--               the grip for now. The frame stores no size for it: `size` reads the piece's setting
--   dock        true: may dock beside another piece that has it, so the two move as one until separated; or "<other key>|right"
--               (or "|left"): docked there from the start, and again after "Reset position" (the player's own separation is kept
--               as "none" until then). Each side of a piece takes one docked piece
--   tip         fn(frame, character, x, y) -> text | nil: a hover tip for what is under the pointer (x, y in the content's coordinates),
--               shown by the frame and kept away while it is pressed, moving, passing clicks or a menu is open
--   close       fn(frame, character): the frame is going (death, not wanted, hidden): let go of what the piece made
--   status      fn(frame, character) -> text[, colour]: how things stand, on the right of the title bar (where the hint goes while
--               the frame is pointed at)
--   look        fn(character, frame) -> a look: the piece's own, over the caller's (a module whose HUD has themes of its own)
--   rightClick  fn(frame, character, x, y) -> true: a right-click the piece answers with a menu of its own (x, y in the content's
--               coordinates); anything else opens the frame's menu
--   background  false: no background of the frame's own (default yes)
--   passive     true: never takes the mouse (a status line): no hit box, no menu, no move
-- A look: { bg, border, accent, text, muted, faint (colours), font, veil, shadow }, by default from UI/Theme; shadow true puts a
-- dark shadow under the title, the status and the hint (a see-through background over a bright scene).
--
-- Settings (`Hud.defaults`): lock false, hold 400 (ms to hold before a drag), clickThrough true, opacity 0.72, title true, hint true,
-- hidden false. Per piece: `<key>.x`, `<key>.y` (where it was left, as a share of the survivor's screen, six decimals), `<key>.w`, `<key>.h` (the
-- size from the grip), `<key>.dock` ("<other key>|right" or "|left": docked to it), `<key>.hidden`, `<key>.opacity` (its own background,
-- else `opacity`). The hint goes on the title bar, or just under a titled piece whose bar is turned off.
-- Built from the former HUD panel (hold to move, grip, dock, click-through, remembered place), the trip strip (a click that opens
-- the map, a place that follows the hotbar) and the status line (a piece that never takes the mouse).
require "ISUI/ISPanel"
require "ISUI/ISToolTip"
local Theme = require "SecondNature/Core/UI/Theme"
local Menu = require "SecondNature/Core/UI/Menu"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local Log = require "SecondNature/Core/Runtime/Log"
local Body = require "SecondNature/Core/Body/Body"
local Safe = require "SecondNature/Core/Lang/Safe"
local Num = require "SecondNature/Core/Lang/Num"
local Tables = require "SecondNature/Core/Lang/Tables"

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
local waiting = {}                -- player number -> what waits for a save of that player's settings to end well
local installed = false

local FALLBACK = { hudLock = "Lock in place", hudHide = "Hide this panel", hudSeparate = "Separate the panels",
    hudReset = "Reset position", hudResetSize = "Reset size", hudHint = "Right-click for options", hudHintShort = "Right-click" }
local function say(id)
    local text = Theme.t(id)
    if text == "UI_SecondNature_" .. id then return FALLBACK[id] or id end
    return text
end

local now = require("SecondNature/Core/Runtime/Clock").wallMs
local function mouseDown() return Safe.read(function() return isMouseButtonDown(0) end, true) == true end

-- Settings ---------------------------------------------------------------------------------------------------------------------

function Hud.configure(opts)
    opts = opts or {}
    persist.load, persist.save, persist.look = opts.load, opts.save, opts.look
    Hud.configured = true
    stores, waiting = {}, {}
    Hud.revision = Hud.revision + 1
end

-- The caller's look or text size changed: the frames read them again.
function Hud.refresh() Hud.revision = Hud.revision + 1 end

local function store(num)
    local values = stores[num]
    if values then return values end
    values = {}
    local loaded = persist.load and Log.guard("hud.load." .. num, persist.load, num)
    if type(loaded) == "table" then
        for key, value in pairs(loaded) do
            local kind = type(value)
            if type(key) == "string" and (kind == "number" or kind == "string" or kind == "boolean") then values[key] = value end
        end
    end
    stores[num] = values
    return values
end

-- A save the caller replaces with a newer one holds the same values, so what waits is told by whichever ends well.
local function save(num, done)
    if not persist.save then return end
    if done then
        waiting[num] = waiting[num] or {}
        table.insert(waiting[num], done)
    end
    local list = waiting[num]
    Log.guard("hud.save." .. num, persist.save, num, store(num), list and function(ok)
        if ok ~= true or waiting[num] ~= list then return end
        waiting[num] = nil
        for _, fn in ipairs(list) do Log.guard("hud.saved." .. num, fn) end
    end)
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

function Hud.setMany(num, list, done)
    local values = store(num)
    for _, pair in ipairs(list) do
        local value = pair[2]
        if value == Hud.defaults[pair[1]] then value = nil end
        values[pair[1]] = value
    end
    Hud.revision = Hud.revision + 1
    save(num, done)
end

-- The look a frame draws with: the piece's own, else the caller's, else the palette.
local function lookOf(num, frame)
    local look = persist.look and Log.guard("hud.look." .. num, persist.look, num)
    local own = frame and frame.piece.look and Log.guard("hud." .. frame.key .. ".look", frame.piece.look, frame.player, frame)
    local colors = Theme.colors
    look = type(look) == "table" and look or {}
    own = type(own) == "table" and own or {}
    local function pick(name, default)
        if own[name] ~= nil then return own[name] end
        if look[name] ~= nil then return look[name] end
        return default
    end
    return { bg = pick("bg", colors.window), border = pick("border", colors.line), accent = pick("accent", colors.accent),
        text = pick("text", colors.text), muted = pick("muted", colors.dim), faint = pick("faint", colors.faint),
        font = pick("font", Theme.metrics().small), veil = pick("veil", 1), shadow = pick("shadow", false) == true }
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

-- (Kept once found: a frame draws them every frame, and asking the file system again would make garbage each time.)
local shapes = {}
local function shape(name)
    local texture = shapes[name]
    if not texture then
        texture = Theme.file("media/ui/SecondNature/hud/ui/" .. name .. ".png")
        shapes[name] = texture
    end
    return texture
end

local function box(ui, x, y, w, h, radius, alpha, c)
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

local function edge(ui, x, y, w, h, radius, alpha, c)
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

local openMenu -- the right-click menu, below
local Frame = ISPanel:derive("SecondNatureHudFrame")

local function text(self, value)
    if type(value) == "function" then return Log.guard("hud." .. self.key .. ".title", value, self.player) end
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

-- A piece that keeps its size in a setting of its own (resize.drag).
local function ownSize(piece) return type(piece.resize) == "table" and type(piece.resize.drag) == "function" end

local function setting(self, name) return Hud.get(self.num, name) end
local function pieceSetting(self, name) return store(self.num)[self.key .. "." .. name] end

function Frame:opacityNow()
    local own = pieceSetting(self, "opacity")
    return Num.of(own ~= nil and own or Hud.get(self.num, "opacity"), 0.72)
end

-- The look, the line height, the title bar: read again when a setting or the text size changes.
function Frame:refreshLook()
    if self.look and self.lookRevision == Hud.revision and self.lookVersion == Theme.version then return end
    self.lookRevision, self.lookVersion = Hud.revision, Theme.version
    self.look = lookOf(self.num, self)
    self.font = self.look.font
    self.line = Theme.line(self.font)
    local titled = self.piece.title ~= nil and setting(self, "title") ~= false and not self.piece.passive
    self.titleH = titled and (self.line + 7) or 0
end

-- Where the piece sits when the player has not put it anywhere.
local function homeOf(self, left, top, width, height, w, h)
    local home = self.piece.home
    if type(home) == "function" then
        local x, y = Log.guard("hud." .. self.key .. ".home", home, self.num, { left = left, top = top, width = width, height = height }, w, h)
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
    if not piece.resize or ownSize(piece) then userW, userH = nil, nil end
    local w, h
    if type(piece.size) == "function" then
        w, h = Log.guard("hud." .. self.key .. ".size", piece.size, self, self.player, userW, userH)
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
-- The dock the piece is in: the player's own (a link, or "none" when they separated it), else the piece's default.
local function linkOf(self)
    local link = pieceSetting(self, "dock")
    if link == nil and type(self.piece.dock) == "string" then link = self.piece.dock end
    if type(link) ~= "string" or link == "none" then return nil end
    return link
end

function Frame:anchor()
    local link = linkOf(self)
    if not link then return nil end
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
    local offsets, low, high, tall = { [root] = 0 }, 0, root.placeW or root.width, root.placeH or root.height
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
                tall = math.max(tall, frame.placeH or frame.height)
                queue[#queue + 1] = frame
            end
        end
    end
    return low, high, tall
end

-- Inside the survivor's screen, the whole frame and every piece docked to it, the tallest of them setting the height.
function Frame:clamp()
    local left, top, width, height = Hud.screen(self.num)
    local low, high, tall = span(self)
    self:setX(math.max(left - low, math.min(self:getX(), left + width - high)))
    self:setY(math.max(top, math.min(self:getY(), top + height - tall)))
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

-- Every frame: a hold, move or resize under way, the size and the place.
function Frame:update()
    if ISPanel.update then ISPanel.update(self) end
    -- A survivor who left the slot (split screen, a respawn) takes the frames with them.
    if getSpecificPlayer and getSpecificPlayer(self.num) ~= self.player then
        Hud.remove(self.num)
        return
    end
    self:refreshLook()
    -- A hold, move or resize under way first, so a resize shows in the same frame.
    self:passClicks()
    self:track()
    local w, h = self:measure()
    self.cw, self.ch = w, h
    local width, height = w, h + self.titleH
    if self.piece.passive then width, height = 0, 0 end
    if self.width ~= width then self:setWidth(width) end
    if self.height ~= height then self:setHeight(height) end
    -- Content size matters to the place of a passive piece, which has no size of its own.
    self.placeW, self.placeH = w, h + self.titleH
    self:place()
    self:updateTip()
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

function Frame:hasGrip()
    local resize = self.piece.resize
    if not resize or self.piece.passive or self:locked() then return false end
    if type(resize) == "table" and type(resize.grip) == "function" then
        return Log.guard("hud." .. self.key .. ".grip", resize.grip, self, self.player) ~= false
    end
    return true
end

function Frame:inGrip(x, y)
    return self:hasGrip() and x >= self.width - Hud.GRIP and y >= self.height - Hud.GRIP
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
        if ownSize(self.piece) then
            Log.guard("hud." .. self.key .. ".resize", self.piece.resize.drag, self, self.player, press.start, dx, dy)
            return
        end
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

-- Whether something is already docked to this side of the frame.
local function sideTaken(frame, side)
    for _, other in pairs(sets[frame.num] and sets[frame.num].frames or {}) do
        local to, where = other:anchor()
        if to == frame and where == side then return true end
    end
    return false
end

-- Dropped within a few pixels of another piece's side, level with it, where that side is free: they dock, on that side.
function Frame:dockOnDrop()
    if not self.piece.dock or self:docked() then return false end
    for key, other in pairs(sets[self.num] and sets[self.num].frames or {}) do
        if other ~= self and other.piece.dock and other:isVisible() then
            local gapRight = math.abs(self:getX() - (other:getX() + other.width))
            local gapLeft = math.abs(self:getX() + self.width - other:getX())
            local level = self:getY() < other:getY() + other.height and other:getY() < self:getY() + self.height
            local right = gapRight <= gapLeft
            if level and math.min(gapRight, gapLeft) <= Hud.SNAP and not sideTaken(other, right and "right" or "left") then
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
        if ownSize(self.piece) then
            if self.piece.resize.done then Log.guard("hud." .. self.key .. ".resize", self.piece.resize.done, self, self.player, press.start) end
            return
        end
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
        -- A piece that has not been put anywhere is put where it is, so that growing it moves the edge it is held by (a piece
        -- homed to the right or bottom edge would otherwise grow away from the pointer).
        if pieceSetting(self, "x") == nil or pieceSetting(self, "y") == nil then
            local left, top, width, height = Hud.screen(self.num)
            local values = store(self.num)
            values[self.key .. ".x"] = math.floor(((self:getX() - left) / width) * 1000000 + 0.5) / 1000000
            values[self.key .. ".y"] = math.floor(((self:getY() - top) / height) * 1000000 + 0.5) / 1000000
        end
        self.press = { at = t, mx = getMouseX(), my = getMouseY(), x = self:getX(), y = self:getY(), w = self.cw, h = self.ch }
        local resize = self.piece.resize
        if ownSize(self.piece) and resize.begin then
            self.press.start = Log.guard("hud." .. self.key .. ".resize", resize.begin, self, self.player)
        end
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
    if self.tip then self.tip:setVisible(false) end
    local own = self.piece.rightClick
    if own and Log.guard("hud." .. self.key .. ".rightClick", own, self, self.player, x, y - self.titleH) == true then return true end
    openMenu(self)
    return true
end

function Frame:resetPosition()
    local values = store(self.num)
    -- Back to the piece's own place and dock (its default dock, where it declares one).
    local members = group(self)
    -- A piece separated from this one that is meant to dock to it (or the other way round) is put back with it.
    for _, other in pairs(sets[self.num] and sets[self.num].frames or {}) do
        local mine, theirs = type(self.piece.dock) == "string" and self.piece.dock, type(other.piece.dock) == "string" and other.piece.dock
        if other ~= self and ((theirs and theirs:match("^(.*)|") == self.key) or (mine and mine:match("^(.*)|") == other.key)) then
            members[#members + 1] = other
        end
    end
    for _, member in ipairs(members) do
        values[member.key .. ".x"], values[member.key .. ".y"], values[member.key .. ".dock"] = nil, nil, nil
    end
    save(self.num)
end

function Frame:resetSize()
    if ownSize(self.piece) then
        if self.piece.resize.reset then Log.guard("hud." .. self.key .. ".resize", self.piece.resize.reset, self, self.player) end
        return
    end
    local values = store(self.num)
    values[self.key .. ".w"], values[self.key .. ".h"] = nil, nil
    save(self.num)
end

-- Drawing --------------------------------------------------------------------------------------------------------------------------

-- Text in the frame's font, right-aligned at x when `right`, with a dark shadow under it when `shadow`.
local function write(self, value, x, y, c, a, shadow, right)
    local draw = right and self.drawTextRight or self.drawText
    if shadow then draw(self, value, x + 1, y + 1, 0, 0, 0, 0.75 * a, self.font) end
    draw(self, value, x, y, c.r, c.g, c.b, a, self.font)
end

function Frame:prerender()
    if not self.look or self.piece.passive then return end
    local look, radius = self.look, Hud.RADIUS
    if self.piece.background ~= false then
        local opacity = self:opacityNow() * look.veil
        if opacity > 0 then box(self, 0, 0, self.width, self.height, radius, opacity * (look.bg.a or 1), look.bg) end
        if self.moving or self.resizing then edge(self, 0, 0, self.width, self.height, radius, 0.9, look.accent)
        elseif look.border and opacity > 0 then edge(self, 0, 0, self.width, self.height, radius, (look.border.a or 1) * math.min(1, opacity * 1.6), look.border) end
    end
    local hold = self:holdProgress()
    if hold then self:drawRect(radius, 1, (self.width - 2 * radius) * hold, 2, 0.85, look.accent.r, look.accent.g, look.accent.b) end
    if self.titleH > 0 then
        local title = text(self, self.piece.title)
        if title and title ~= "" then
            title = tostring(title)
            write(self, title, 8, 3, look.accent, 0.95, look.shadow)
            local hint = self:isMouseOver() and not self.press and self:hint(self.width - 26 - Theme.width(title, self.font))
            if hint then
                write(self, hint, self.width - 8, 3, look.faint, 0.75, look.shadow, true)
            elseif self.piece.status then
                local status, color = Log.guard("hud." .. self.key .. ".status", self.piece.status, self, self.player)
                if status ~= nil and status ~= "" then write(self, tostring(status), self.width - 8, 3, color or look.muted, 0.95, look.shadow, true) end
            end
            self:drawRect(8, self.titleH - 2, self.width - 16, 1, 0.07, 1, 1, 1)
        end
    end
end

-- The right-click hint that fits in `room` pixels, the longer wording first, or nil (or turned off).
local HINTS = { "hudHint", "hudHintShort" }
function Frame:hint(room)
    if setting(self, "hint") == false then return nil end
    for _, id in ipairs(HINTS) do
        local hint = say(id)
        if Theme.width(hint, self.font) <= room then return hint end
    end
end

-- Without its title bar a titled piece keeps the hint, just under the frame while it is pointed at.
function Frame:hintBelow()
    if self.titleH > 0 or self.piece.title == nil or self.piece.passive or not self:isMouseOver() or self.press then return end
    local hint = self:hint(self.width - 4)
    if hint then write(self, hint, self.width - 4, self.height + 2, self.look.faint, 0.8, true, true) end
end

function Frame:render()
    if not self.look then return end
    local piece = self.piece
    if piece.draw then
        Log.guard("hud." .. self.key .. ".draw", piece.draw, self, self.player, 0, self.titleH, self.cw, self.ch)
    end
    if self:hasGrip() and (self:isMouseOver() or self.resizing) then
        local over = self:inGrip(self:getMouseX(), self:getMouseY()) or self.resizing
        local c = over and self.look.accent or self.look.muted
        local a = over and 0.9 or 0.45
        local x, y = self.width - 2, self.height - 2
        for row = 0, 2 do
            for col = 0, 2 - row do self:drawRect(x - 4 - col * 4, y - 4 - row * 4, 2, 2, a, c.r, c.g, c.b) end
        end
    end
    self:hintBelow()
end

-- A hover tip for what is under the pointer, by the piece's `tip`: made when there is something to say, kept out of the way while the
-- frame is pressed, moving, passing clicks or a menu is open, and always taken out of the UI manager with the frame.
function Frame:updateTip()
    local piece = self.piece
    if not piece.tip then return end
    local menu = getPlayerContextMenu and getPlayerContextMenu(self.num)
    local text
    if not (self.press or self.moving or self.resizing or self.passing) and self:isMouseOver()
        and not (menu and Safe.call(menu, "getIsVisible") == true) then
        text = Log.guard("hud." .. self.key .. ".tip", piece.tip, self, self.player, self:getMouseX(), self:getMouseY() - self.titleH)
    end
    if text == nil then
        if self.tip then self.tip:setVisible(false) end
        return
    end
    if not self.tip then
        self.tip = ISToolTip:new()
        self.tip:initialise()
        self.tip:addToUIManager()
        self.tip:setOwner(self)
        self.tip:setAlwaysOnTop(true)
    end
    if self.tipText ~= text then self.tipText, self.tip.description = text, tostring(text) end
    self.tip:setVisible(true)
    self.tip:setDesiredPosition(getMouseX() + 22, getMouseY() + 22)
end

function Frame:close()
    if self.piece.close then Log.guard("hud." .. self.key .. ".close", self.piece.close, self, self.player) end
    if self.tip then
        self.tip:setVisible(false)
        self.tip:removeFromUIManager()
        self.tip = nil
    end
    self:setVisible(false)
    self:removeFromUIManager()
end

-- The right-click menu ------------------------------------------------------------------------------------------------------------

function Hud.entries(frame)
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
            -- Each docked piece is kept apart (a piece whose default is a dock must say "none", not nothing).
            local values = store(num)
            for _, member in ipairs(group(frame)) do
                if member:anchor() then values[member.key .. ".dock"] = "none" end
            end
            save(num)
        end }
    entries[#entries + 1] = { id = "position", label = say("hudReset"), icon = "position", run = function() frame:resetPosition() end }
    entries[#entries + 1] = { id = "size", label = say("hudResetSize"), icon = "fit",
        when = function()
            if ownSize(piece) then return piece.resize.changed ~= nil and piece.resize.changed(frame, character) == true end
            return piece.resize and (store(num)[frame.key .. ".w"] ~= nil or store(num)[frame.key .. ".h"] ~= nil)
        end,
        run = function() frame:resetSize() end }
    return entries
end

openMenu = function(frame)
    local num = frame.num
    return Menu.open(num, Hud.entries(frame), { module = "core", playerIndex = num, frame = frame }, getMouseX(), getMouseY())
end

-- Pieces and frames -------------------------------------------------------------------------------------------------------------------

function Hud.piece(module, id, def)
    if type(def) ~= "table" then return nil end
    local key = tostring(module) .. "." .. tostring(id)
    local piece = {}
    Tables.assign(piece, def)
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

local function shown(piece, character, num, frame)
    -- A switched-off module draws nothing.
    if Hooks.isOff(piece.module) then return false end
    local values = store(num)
    if values.hidden == true or values[piece.key .. ".hidden"] == true then return false end
    if piece.wanted == nil then return true end
    return Log.guard("hud." .. piece.key .. ".wanted", piece.wanted, character, frame) == true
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
        -- Another survivor in the slot: its settings are read afresh, not the last one's.
        Hud.remove(num)
        stores[num] = nil
        set = { player = character, frames = {} }
        sets[num] = set
    end
    local alive = Safe.read(function() return not character:isDead() end, false)
    for _, key in ipairs(order) do
        local piece = pieces[key]
        local frame = set.frames[key]
        local want = alive and shown(piece, character, num, frame)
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

-- Clears the hiding of one piece (key), or of every piece and the HUD key's hiding (no key).
local function unhide(num, key)
    local values = store(num)
    if key then values[key .. ".hidden"] = nil
    else
        values.hidden = nil
        for _, other in ipairs(order) do values[other .. ".hidden"] = nil end
    end
    Hud.revision = Hud.revision + 1
    save(num)
end

-- Brings a piece the player hid ("Hide this panel") back, and the HUD key's hiding with it: a module's own switch for the piece calls this
-- when it turns the piece on.
function Hud.show(character, key)
    local body = Body.of(character)
    if not body or body.num == nil then return end
    local values = store(body.num)
    values.hidden = nil
    unhide(body.num, key)
    Hud.sync(character)
end

-- The HUD key's job: every piece of this survivor hidden, or back (a piece hidden from its own menu stays hidden).
function Hud.toggle(character)
    local body = Body.of(character)
    if not body or body.num == nil then return end
    Hud.set(body.num, "hidden", Hud.get(body.num, "hidden") ~= true)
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
    -- A new world: nothing of the last one is kept (settings are read again for whoever plays).
    Hooks.on("core", "OnGameStart", function()
        Hud.clear()
        Hud.syncAll()
    end, "hud.start")
    local last = 0
    Hooks.on("core", "OnTick", function()
        local t = now()
        if t - last >= Hud.SYNC_MS or t < last then
            last = t
            Hud.syncAll()
        end
    end, "hud.tick", { rest = false })
    return true
end

return Hud
