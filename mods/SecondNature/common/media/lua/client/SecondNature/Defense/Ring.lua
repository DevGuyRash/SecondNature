-- The threat ring: a world-space drawing (it lies on the ground about the survivor), not a HUD piece: Defense's own element,
-- registered through Hooks (Feature.lua) so a switched-off Defense has none. `Ring.arrows` is the pure geometry.
require "ISUI/ISUIElement"
local Num = require "SecondNature/Core/Lang/Num"
local Geom = require "SecondNature/Core/Lang/Geom"
local hypot = Geom.hypot -- the core's one implementation, bound once for the hot loops
local Clock = require "SecondNature/Core/Runtime/Clock"
local Assess = require "SecondNature/Core/Safety/Assess"

local Ring = ISUIElement:derive("DefenseRing")

-- The threat ring: around the survivor on screen, one crescent for each way zombies are, whether they are on screen or
-- not, the way shooters draw where harm comes from (an arc on a ring about the centre, pointing out at its source) and
-- stealth games draw who is onto you. Each crescent spans the zombies of its way and points at the nearest with a
-- chevron on its outer edge; its colour says what the most pressing of them is doing about the survivor
-- (Assess.activity), its thickness how soon the nearest could be at it, its brightness how near; a number beside it how
-- many there are that way. One about to reach the survivor pulses, and the edge of the screen on its side glows; a way
-- newly come under threat sends out a ping once. Idle ones are only a faint thin mark, and only those near enough to see
-- the survivor (Sense's sight radius) or that the survivor can see: one that has not noticed it is no threat yet, but
-- where they stand is where a way out must not lead. All of it is translucent, over the world rather than in front of it.

Ring.SECTORS = 12
Ring.rings = {}

-- What each activity is drawn as: its colour and how pressing it is (the most pressing of a way gives the crescent its
-- colour). Each also has a shape, so the ring reads without telling colours apart: a solid crescent for one coming at the
-- survivor (attacking, chasing, closing in), a hollow one for one searching where it lost it, a dashed one for one coming
-- to a noise, a faint mark for one not after it.
Ring.ACTIVITY = {
    attack    = { rank = 6, shape = "solid",   color = { 1.0, 0.18, 0.18 } },
    chase     = { rank = 5, shape = "solid",   color = { 1.0, 0.55, 0.15 } },
    closing   = { rank = 5, shape = "solid",   color = { 1.0, 0.55, 0.15 } },
    noise     = { rank = 3, shape = "dotted",  color = { 0.72, 0.52, 1.0 } },
    search    = { rank = 2, shape = "outline", color = { 1.0, 0.9, 0.3 } },
    elsewhere = { rank = 1, shape = "mark",    color = { 0.6, 0.7, 0.85 } },
    idle      = { rank = 1, shape = "mark",    color = { 0.75, 0.75, 0.75 } },
}

-- How the ring is drawn (geometry and look, not anything about zombies). It lies on the ground about the survivor's feet,
-- RADIUS tiles out, so it shows as the game's own ground rings do, an ellipse in the isometric view, keeps to the camera's
-- zoom and points along the world's own bearings. The core is this share of a band texture's height (tools/
-- hud_textures.py: 2 * CORE); an arc is laid in strips this many radians long, short enough that their chords read as a
-- curve; two ways' crescents keep this gap; a crescent is never narrower than this; and the most the ring covers the world
-- it is drawn over (it is translucent).
Ring.RADIUS = 1.8
Ring.CORE_SHARE = 0.4
Ring.STEP = math.rad(3)
Ring.GAP = math.rad(4)
Ring.MIN_SPAN = math.rad(16)
Ring.OPACITY = 0.85
-- (A ping widens for this long, in ms; one about to reach the survivor pulses this often a second; "about to" is within
-- this many seconds.)
Ring.PING_MS = 600
Ring.PULSE_HZ = 2
Ring.SOON = 3

-- Wrap an angle into [-pi, pi). (Never with %: the game's % keeps a negative number's sign.)
local function wrap(a)
    return a - 2 * math.pi * math.floor((a + math.pi) / (2 * math.pi))
end

-- The ways for the zombies in `zeds` (entries with x, y, z, dist, activity, ttc), the survivor at `me`, `sight` how far
-- an idle one may see the survivor, `toScreen(x, y, z)` (when given) where the game draws a point. Each way: its sector
-- and centre bearing in the world (radians, from +x toward +y), the spread of its zombies about that centre (lo, hi), the
-- bearing of its nearest one after the survivor (near; of its nearest one at all when none is), its activity, its count,
-- the nearest one's distance (tiles) and time to contact (s, when after the survivor). One on another floor is taken at
-- the bearing on the ground that the game draws it toward (a floor up shows higher on screen), so the ring points where
-- the player sees it.
function Ring.arrows(me, zeds, sight, toScreen)
    local ways = {}
    local p0x, p0y, exx, exy, eyx, eyy
    if toScreen then
        p0x, p0y = toScreen(me.x, me.y, me.z)
        local ax, ay = toScreen(me.x + 1, me.y, me.z)
        local bx, by = toScreen(me.x, me.y + 1, me.z)
        exx, exy, eyx, eyy = ax - p0x, ay - p0y, bx - p0x, by - p0y
    end
    for _, z in ipairs(zeds) do
        local a = z.activity
        local look = Ring.ACTIVITY[a]
        local after = look and look.shape ~= "mark"
        -- (Every one in the survivor's own sight is shown too, idle or not: a zombie the player can see and the ring does
        -- not show reads as one Defense has missed.)
        if look and not z.down and (after or z.visible or Assess.mightSee(z, me, sight)) then
            local dx, dy = z.x - me.x, z.y - me.y
            local det = exx and (exx * eyy - exy * eyx) or 0
            if (z.z or me.z) ~= me.z and math.abs(det) > 1e-9 then
                -- (Where it shows on screen, as a step on this floor's ground: the screen step solved for the two ground axes.)
                local sx, sy = toScreen(z.x, z.y, z.z)
                sx, sy = sx - p0x, sy - p0y
                dx, dy = (sx * eyy - sy * eyx) / det, (exx * sy - exy * sx) / det
            end
            -- (0-based; Assess.sector wraps the angle itself, as the game's % keeps a negative number's sign.)
            local k = Assess.sector(dx, dy, Ring.SECTORS) - 1
            local w = ways[k]
            if not w then
                w = { sector = k, angle = k * 2 * math.pi / Ring.SECTORS, count = 0, others = 0, rank = 0, nearest = math.huge,
                    ttc = math.huge, lo = math.huge, hi = -math.huge }
                ways[k] = w
            end
            local ang = math.atan2(dy, dx)
            local off = wrap(ang - w.angle)
            if off < w.lo then w.lo = off end
            if off > w.hi then w.hi = off end
            -- (The number counts those after the survivor; those not after it are only marked.)
            if after then w.count = w.count + 1 else w.others = w.others + 1 end
            if look.rank > w.rank then w.rank, w.activity = look.rank, a end
            if z.dist < w.nearest then w.nearest = z.dist end
            -- (The chevron points at the nearest one after the survivor, or at the nearest one when none of the way is.)
            local key = after and z.dist or z.dist + 1e6
            if key < (w.nearKey or math.huge) then w.nearKey, w.near = key, ang end
            if after and (z.ttc or math.huge) < w.ttc then w.ttc = z.ttc end
        end
    end
    local out = {}
    for k = 0, Ring.SECTORS - 1 do
        if ways[k] then out[#out + 1] = ways[k] end
    end
    return out
end


function Ring:new(playerNum)
    local o = ISUIElement.new(self, 0, 0, 0, 0)
    o.playerNum = playerNum
    o.arrows = {}
    o.pings = {}
    return o
end

function Ring:instantiate()
    ISUIElement.instantiate(self)
    self.javaObject:setConsumeMouseEvents(false)
end
function Ring:onMouseDown() return false end
function Ring:onMouseUp() return false end
function Ring:onRightMouseDown() return false end
function Ring:onRightMouseUp() return false end
function Ring:onMouseMove() return false end
function Ring:onMouseWheel() return false end

-- The ring's textures (media/textures/SecondNature/Defense, made by tools/hud_textures.py, the chevron drawn for it), loaded once.
local textures = {}
local function texture(name)
    local t = textures[name]
    if t == nil then
        t = getTexture("media/textures/SecondNature/Defense/" .. name .. ".png") or false
        textures[name] = t
    end
    return t or nil
end

-- A texture on the quad TL, TR, BR, BL (in the ring's own coordinates: drawLine2 and the like draw in the screen's,
-- wrong in a split screen's other panes), tinted c at alpha a.
function Ring:quad(t, x1, y1, x2, y2, x3, y3, x4, y4, c, a)
    self:drawPolygon(t, x1, y1, x2, y2, x3, y3, x4, y4, c[1], c[2], c[3], a)
end

-- A crescent on the ground about (wx, wy), `r` tiles out, from bearing a0 to a1, its band `height` tiles across (glow
-- included), in `shape`'s textures: strips of the band along the arc (every other one for a dashed shape), closed by a
-- half-disc cap at each end. `at(x, y)` places a point of the ground on the ring's own coordinates.
function Ring:arc(at, wx, wy, r, a0, a1, height, shape, c, a)
    local hollow = shape == "outline"
    local band, cap = texture(hollow and "outline" or "band"), texture(hollow and "outline_cap" or "cap")
    if not band then return end
    local ro, ri = r + height / 2, r - height / 2
    local n = math.max(1, math.ceil((a1 - a0) / Ring.STEP))
    local step = (a1 - a0) / n
    for i = 0, n - 1 do
        if shape ~= "dotted" or i % 2 == 0 then
            local t0, t1 = a0 + i * step, a0 + (i + 1) * step
            local c0, s0, c1, s1 = math.cos(t0), math.sin(t0), math.cos(t1), math.sin(t1)
            local x1, y1 = at(wx + c0 * ro, wy + s0 * ro)
            local x2, y2 = at(wx + c1 * ro, wy + s1 * ro)
            local x3, y3 = at(wx + c1 * ri, wy + s1 * ri)
            local x4, y4 = at(wx + c0 * ri, wy + s0 * ri)
            self:quad(band, x1, y1, x2, y2, x3, y3, x4, y4, c, a)
        end
    end
    if cap and shape ~= "dotted" then
        local half = height / 2
        for e = 0, 1 do
            local t, out = e == 0 and a0 or a1, e == 0 and -1 or 1
            local ct, st = math.cos(t), math.sin(t)
            -- (Onward along the arc's tangent past its end, the way the cap's half-disc faces.)
            local tx, ty = -st * out * half, ct * out * half
            local ox, oy, ix, iy = wx + ct * ro, wy + st * ro, wx + ct * ri, wy + st * ri
            local x1, y1 = at(ox, oy)
            local x2, y2 = at(ox + tx, oy + ty)
            local x3, y3 = at(ix + tx, iy + ty)
            local x4, y4 = at(ix, iy)
            self:quad(cap, x1, y1, x2, y2, x3, y3, x4, y4, c, a)
        end
    end
end

-- A square texture of side s centred on (x, y), its top turned to point along (ux, uy).
function Ring:pointed(t, x, y, s, ux, uy, c, a)
    local rx, ry = -uy * s / 2, ux * s / 2
    local fx, fy = ux * s / 2, uy * s / 2
    self:quad(t, x - rx + fx, y - ry + fy, x + rx + fx, y + ry + fy, x + rx - fx, y + ry - fy, x - rx - fx, y - ry - fy, c, a)
end

-- The glow along the edge of the view where the ray from (cx, cy) along (ux, uy) leaves it: the texture's bottom on the
-- edge, its top inward.
function Ring:edgeGlow(cx, cy, ux, uy, unit, c, a)
    local t = texture("edge")
    if not t then return end
    local vw, vh = self.vw, self.vh
    local reach = math.huge
    if ux > 1e-6 then reach = math.min(reach, (vw - cx) / ux) elseif ux < -1e-6 then reach = math.min(reach, -cx / ux) end
    if uy > 1e-6 then reach = math.min(reach, (vh - cy) / uy) elseif uy < -1e-6 then reach = math.min(reach, -cy / uy) end
    local hx, hy = cx + ux * reach, cy + uy * reach
    local len, depth = math.min(vw, vh) * 0.5, unit * 1.6
    local function along(v, room) return math.max(len / 2, math.min(room - len / 2, v)) end
    if hx >= vw - 1 then
        hy = along(hy, vh)
        self:quad(t, vw - depth, hy - len / 2, vw - depth, hy + len / 2, vw, hy + len / 2, vw, hy - len / 2, c, a)
    elseif hx <= 1 then
        hy = along(hy, vh)
        self:quad(t, depth, hy + len / 2, depth, hy - len / 2, 0, hy - len / 2, 0, hy + len / 2, c, a)
    elseif hy <= 1 then
        hx = along(hx, vw)
        self:quad(t, hx - len / 2, depth, hx + len / 2, depth, hx + len / 2, 0, hx - len / 2, 0, c, a)
    else
        hx = along(hx, vw)
        self:quad(t, hx - len / 2, vh - depth, hx + len / 2, vh - depth, hx + len / 2, vh, hx - len / 2, vh, c, a)
    end
end

-- Text with a dark outline under it, readable over night and day alike.
function Ring:label(text, x, y, c, a)
    local h = getTextManager():getFontHeight(UIFont.Medium)
    for _, o in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }, { -1, -1 }, { 1, 1 } }) do
        self:drawTextCentre(text, x + o[1], y + o[2] - h / 2, 0, 0, 0, a * 0.85, UIFont.Medium)
    end
    self:drawTextCentre(text, x, y - h / 2, c[1], c[2], c[3], a, UIFont.Medium)
end

-- Drawn every frame from the ways the last think made, on the ground about where the survivor stands now.
-- Drawn through the viewport of its own player only (split screen draws every pane's HUD in one pass with no clipping):
-- what the ring paints outside the pane, the chevrons and counts at its edge, is cut off by a stencil.
function Ring:render()
    local clipped = self.setStencilRect ~= nil and self.vw ~= nil and self.vh ~= nil
    if clipped then self:setStencilRect(0, 0, self.vw, self.vh) end
    local ok, err = pcall(self.paint, self)
    if clipped and self.clearStencilRect then self:clearStencilRect() end
    if not ok then error(err, 0) end
end

function Ring:paint()
    local num = self.playerNum
    local player = getSpecificPlayer(num)
    if not player or #self.arrows == 0 then return end
    local now = Clock.wallMs()
    local px, py, pz = player:getX(), player:getY(), player:getZ()
    local ax, ay = self:getAbsoluteX(), self:getAbsoluteY()
    local function at(x, y) return isoToScreenX(num, x, y, pz) - ax, isoToScreenY(num, x, y, pz) - ay end
    local cx, cy = at(px, py)
    -- (A tile's width on screen now, for what is sized on screen: the chevron, the ping, the edge's glow.)
    local ex, ey = at(px + 1, py)
    local tile = hypot(ex - cx, ey - cy)
    local function toward(x, y)
        local dx, dy = x - cx, y - cy
        local d = hypot(dx, dy)
        if d < 1e-6 then return 0, -1 end
        return dx / d, dy / d
    end
    local pulse = 0.5 + 0.5 * math.sin(now / 1000 * 2 * math.pi * Ring.PULSE_HZ)
    -- (Kept inside this player's pane, as split screen draws every pane's HUD in one pass with no clipping: where the
    -- ring's outermost reach, its count labels, would leave the view, the whole ring is drawn smaller.)
    local r, reach, fit = Ring.RADIUS, Ring.RADIUS + 1.1, 1
    for k = 0, 11 do
        local b = k * math.pi / 6
        local x, y = at(px + math.cos(b) * reach, py + math.sin(b) * reach)
        local dx, dy = x - cx, y - cy
        if x > self.vw and dx > 0 then fit = math.min(fit, (self.vw - cx) / dx) end
        if x < 0 and dx < 0 then fit = math.min(fit, -cx / dx) end
        if y > self.vh and dy > 0 then fit = math.min(fit, (self.vh - cy) / dy) end
        if y < 0 and dy < 0 then fit = math.min(fit, -cy / dy) end
    end
    if fit < 1 then r = math.max(0, reach * fit - 1.1) end
    local urgent
    for _, w in ipairs(self.arrows) do
        local look = Ring.ACTIVITY[w.activity]
        local c = look.color
        local mark = look.shape == "mark"
        -- (Nearer is brighter; one about to be at the survivor thicker, and pulsing.)
        local alpha = Ring.OPACITY * (mark and 0.5 or math.max(0.55, math.min(1, 1.15 - w.nearest / 40)))
        local soon = not mark and (w.activity == "attack" or w.ttc < Ring.SOON)
        if soon then
            alpha = alpha * (0.7 + 0.3 * pulse)
            if not urgent or w.rank > urgent.rank or (w.rank == urgent.rank and w.ttc < urgent.ttc) then urgent = w end
        end
        local core = (mark and 0.08) or (w.ttc < Ring.SOON and 0.22) or (w.ttc < 8 and 0.17) or 0.13
        local height = core / Ring.CORE_SHARE
        -- (The spread of its zombies, kept to its own sector less the gap, never narrower than MIN_SPAN.)
        local half = math.pi / Ring.SECTORS - Ring.GAP / 2
        local lo, hi = math.max(-half, w.lo - Ring.MIN_SPAN / 4), math.min(half, w.hi + Ring.MIN_SPAN / 4)
        if hi - lo < Ring.MIN_SPAN then
            local mid = (lo + hi) / 2
            lo, hi = math.max(-half, mid - Ring.MIN_SPAN / 2), math.min(half, mid + Ring.MIN_SPAN / 2)
        end
        self:arc(at, px, py, r, w.angle + lo, w.angle + hi, height, look.shape, c, alpha)
        if not mark then
            local chevron = texture("chevron")
            local b = w.near or w.angle
            local size = (0.38 + core * 1.6) * tile
            local out = r + height * 0.35 + 0.12
            local hx, hy = at(px + math.cos(b) * out, py + math.sin(b) * out)
            local ux, uy = toward(hx, hy)
            if chevron then self:pointed(chevron, hx + ux * size * 0.3, hy + uy * size * 0.3, size, ux, uy, c, alpha) end
            if w.count > 1 then
                local lx, ly = at(px + math.cos(w.angle) * (out + 0.55), py + math.sin(w.angle) * (out + 0.55))
                self:label(tostring(w.count), lx, ly, c, math.min(Ring.OPACITY, alpha + 0.15))
            end
        end
    end
    if urgent then
        local b = urgent.near or urgent.angle
        local ux, uy = toward(at(px + math.cos(b), py + math.sin(b)))
        self:edgeGlow(cx, cy, ux, uy, tile, Ring.ACTIVITY[urgent.activity].color, Ring.OPACITY * (0.35 + 0.35 * pulse))
    end
    -- (A ping where a way has newly come under threat: a ring widening on the ground's ring and fading as it goes.)
    local ping, kept = texture("ping"), {}
    for _, p in ipairs(self.pings) do
        local age = now - p.start
        if age < Ring.PING_MS then
            kept[#kept + 1] = p
            if ping then
                local t = age / Ring.PING_MS
                local x, y = at(px + math.cos(p.angle) * r, py + math.sin(p.angle) * r)
                self:pointed(ping, x, y, tile * (0.4 + 1.4 * t), 0, -1, p.color, Ring.OPACITY * 0.8 * (1 - t))
            end
        end
    end
    self.pings = kept
end

-- Called with the status line: keep this player's ring's arrows current, and show it while there is anything to show.
function Ring.refresh(ctl, player)
    local num = Num.of(player:getPlayerNum())
    local ring = Ring.rings[num]
    local arrows = {}
    -- (Worked out once for each new look at the world, a think's, not every frame, whether there is a ring yet or not.)
    local shown = ctl.opts and ctl.opts.hud and ctl.opts.threatRing ~= false
    if ctl.ringSnap == ctl.snap and ctl.ringShown == shown then return end
    ctl.ringSnap, ctl.ringShown = ctl.snap, shown
    if ctl.opts and ctl.opts.hud and ctl.opts.threatRing ~= false and ctl.snap then
        local snap = ctl.snap
        local me = snap.me
        local sight = me.seeRadius and me.seeRadius.normal
        local ok, out = pcall(Ring.arrows, me, snap.zeds, sight, function(x, y, z) return isoToScreenX(num, x, y, z), isoToScreenY(num, x, y, z) end)
        if ok then arrows = out end
    end
    if #arrows == 0 then
        if ring then
            ring.arrows, ring.snap, ring.shown = arrows, ctl.snap, ctl.opts and ctl.opts.hud
            if ring:isVisible() then ring:setVisible(false) end
        end
        return
    end
    if not ring then
        ring = Ring:new(num)
        ring:initialise()
        ring:addToUIManager()
        ring:backMost()
        Ring.rings[num] = ring
    end
    local l, t, w, h = getPlayerScreenLeft(num), getPlayerScreenTop(num), getPlayerScreenWidth(num), getPlayerScreenHeight(num)
    ring:setX(l); ring:setY(t); ring:setWidth(0); ring:setHeight(0)
    ring.vw, ring.vh = w, h
    -- (A ping for each way newly come under threat: one coming at the survivor where none was, or none as pressing.)
    local before = {}
    for _, w in ipairs(ring.arrows or {}) do before[w.sector] = w.rank end
    for _, w in ipairs(arrows) do
        local look = Ring.ACTIVITY[w.activity]
        if look.shape ~= "mark" and w.rank > (before[w.sector] or 0) and w.rank >= Ring.ACTIVITY.chase.rank then
            ring.pings[#ring.pings + 1] = { angle = w.near or w.angle, start = Clock.wallMs(), color = look.color }
        end
    end
    ring.arrows, ring.snap, ring.shown = arrows, ctl.snap, ctl.opts and ctl.opts.hud
    if not ring:isVisible() then ring:setVisible(true) end
end

function Ring.remove(num)
    local ring = Ring.rings[num]
    if ring then
        ring:removeFromUIManager()
        Ring.rings[num] = nil
    end
end

return Ring
