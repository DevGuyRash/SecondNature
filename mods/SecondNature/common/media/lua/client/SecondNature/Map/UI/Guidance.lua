-- One trip cue for both map surfaces and the strip. Overrides live for this session only;
-- the defaults follow the user's theme. RGB arrays are the route renderer's native colours.
local Trip = require "SecondNature/Map/Trip"
local Theme = require "SecondNature/Core/UI/Theme"
local Guidance = { version = 0 }
local colors = {}

function Guidance.set(slot, text)
    if slot ~= "road" and slot ~= "turn" then return false end
    if type(text) ~= "string" or not string.match(text, "^#?%x%x%x%x%x%x$") then return false end
    local hex = string.upper(string.sub(text, -6))
    local c = { text = "#" .. hex }
    for i = 1, 6, 2 do
        c[#c + 1] = tonumber(string.sub(hex, i, i + 1), 16) / 255
    end
    colors[slot], Guidance.version = c, Guidance.version + 1
    return true
end

function Guidance.reset()
    colors, Guidance.version = {}, Guidance.version + 1
end

local function preset(slot)
    if colors[slot] then return colors[slot] end
    local c = slot == "road" and Theme.accent("route") or Theme.colors.warn
    return { c.r, c.g, c.b }
end

function Guidance.hex(slot)
    local c = preset(slot)
    if c.text then return c.text end
    local function byte(v) return math.floor(v * 255 + 0.5) end
    return string.upper(string.format("#%02x%02x%02x", byte(c[1]), byte(c[2]), byte(c[3])))
end

-- Fade into the turn colour over the second lead interval, reaching it when the chime is due.
function Guidance.color(view)
    local ratio = Trip.approach(view)
    local a = preset("road")
    if not ratio or ratio >= 2 then return a, 0 end
    local b, weight = preset("turn"), math.min(1, 2 - ratio)
    if weight == 1 then return b, weight end
    local out = {}
    for i = 1, 3 do out[i] = a[i] + (b[i] - a[i]) * weight end
    return out, weight
end

return Guidance
