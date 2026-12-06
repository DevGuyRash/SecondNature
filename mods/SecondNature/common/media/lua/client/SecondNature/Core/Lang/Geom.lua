local Num = require "SecondNature/Core/Lang/Num"
-- Plane geometry on the world's axes: +x is east, +y is south, one tile is one metre. Angles run clockwise on the
-- map from east, so sector 1 is east and sector 3 of 8 is south.
local Geom = {}

local TWO_PI = 2 * math.pi

local NAMES = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" }

function Geom.dist2(x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    return dx * dx + dy * dy
end

-- The squared length of the offset (dx, dy): for a caller that only compares a distance with a limit (compare against limit * limit).
function Geom.hypot2(dx, dy) return dx * dx + dy * dy end

-- The length of the offset (dx, dy).
function Geom.hypot(dx, dy) return math.sqrt(dx * dx + dy * dy) end

function Geom.dist(x1, y1, x2, y2) return Geom.hypot(x2 - x1, y2 - y1) end

-- The closest point of the segment a-b to p: returns the distance, x, y and the 0..1 position along the segment.
function Geom.project(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = 0
    if len2 > 0 then t = Num.clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0, 1) end
    local x, y = ax + t * dx, ay + t * dy
    return Geom.dist(px, py, x, y), x, y, t
end

-- Which of n equal sectors (1..n; n is always given, Defense uses 16 and 12) the offset (dx, dy) points into; sector k
-- is centred on angle (k - 1) * 2pi / n. A zero offset is sector 1. Nil when n is not a positive number.
function Geom.sector(dx, dy, n)
    if type(n) ~= "number" or n < 1 then return nil end
    local angle = math.atan2(dy, dx)
    if angle < 0 then angle = angle + TWO_PI end -- Kahlua's % keeps the sign, so wrap by hand
    local k = math.floor(angle / TWO_PI * n + 0.5)
    if k >= n then k = k - n end
    return k + 1
end

-- The compass point from one place to another: "E", "SE", "S", "SW", "W", "NW", "N" or "NE".
function Geom.compass(fromX, fromY, toX, toY)
    return NAMES[Geom.sector(toX - fromX, toY - fromY, 8)]
end

-- Where (dx, dy) lies relative to a facing (fx, fy, any length): "here", "ahead", "behind", "right" or "left";
-- nil when the facing has no direction.
-- Ahead is within about 46 degrees of the facing, behind is more than 120 degrees away from it.
function Geom.bearing(fx, fy, dx, dy)
    local len, flen = math.sqrt(dx * dx + dy * dy), math.sqrt(fx * fx + fy * fy)
    if flen == 0 then return nil end
    if len < 0.01 then return "here" end
    local dot = (fx * dx + fy * dy) / (len * flen)
    local cross = (fx * dy - fy * dx) / (len * flen)
    if dot > 0.7 then return "ahead" end
    if dot < -0.5 then return "behind" end
    return cross > 0 and "right" or "left"
end

return Geom
