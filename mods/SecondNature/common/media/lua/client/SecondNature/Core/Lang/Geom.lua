-- Plane geometry on the world's axes: +x is east, +y is south, one tile is one metre. Angles run clockwise on the
-- map from east, so sector 1 is east and sector 3 of 8 is south.
local Geom = {}

local TWO_PI = 2 * math.pi

local NAMES = {
    [8] = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" },
    [16] = { "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW", "N", "NNE", "NE", "ENE" },
}

function Geom.dist2(x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    return dx * dx + dy * dy
end

function Geom.dist(x1, y1, x2, y2) return math.sqrt(Geom.dist2(x1, y1, x2, y2)) end

-- Which of n equal sectors (1..n, default 8) the offset (dx, dy) points into; sector k is centred on angle
-- (k - 1) * 2pi / n. A zero offset is sector 1.
function Geom.sector(dx, dy, n)
    n = n or 8
    local angle = math.atan2(dy, dx)
    if angle < 0 then angle = angle + TWO_PI end -- Kahlua's % keeps the sign, so wrap by hand
    local k = math.floor(angle / TWO_PI * n + 0.5)
    if k >= n then k = k - n end
    return k + 1
end

-- The compass point (8 or 16, default 8) from one place to another: "E", "SE", ...
function Geom.compass(fromX, fromY, toX, toY, points)
    points = points == 16 and 16 or 8
    return NAMES[points][Geom.sector(toX - fromX, toY - fromY, points)]
end

-- Where (dx, dy) lies relative to a facing (fx, fy, any length): "here", "ahead", "behind", "right" or "left".
-- Ahead is within about 46 degrees of the facing, behind is more than 120 degrees away from it.
function Geom.bearing(fx, fy, dx, dy)
    local len, flen = math.sqrt(dx * dx + dy * dy), math.sqrt(fx * fx + fy * fy)
    if len < 0.01 or flen == 0 then return "here" end
    local dot = (fx * dx + fy * dy) / (len * flen)
    local cross = (fx * dy - fy * dx) / (len * flen)
    if dot > 0.7 then return "ahead" end
    if dot < -0.5 then return "behind" end
    return cross > 0 and "right" or "left"
end

return Geom
