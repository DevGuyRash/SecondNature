-- How the HUD looks, in one place: the themes (panel, text and track colours),
-- the accents, the colour ramps a stat runs along as it worsens, the text
-- sizes, and the shapes every panel draws with (rounded panels, pill bars,
-- chevrons, arrows, grips). Rounded shapes are cut from two textures, a disc
-- and a ring (tools/hud_textures.py), so any size stays smooth.
local Theme = require "SecondNature/Autopilot/Theme"

local Style = {}

local function rgb(r, g, b, a) return {r = r, g = g, b = b, a = a or 1} end
Style.rgb = rgb

-- Each theme: background, border (nil for none), text, muted and faint text,
-- the empty part of a bar, a hovered row, its accent, whether text gets a
-- dark shadow (for a see-through panel over a bright scene), and how much of
-- the chosen background opacity it uses (veil).
Style.themes = {
    {id = "field", label = "Field", tip = "Charcoal, quiet, a thin edge: easy on the eyes day and night.",
        bg = rgb(0.055, 0.058, 0.062), border = rgb(1, 1, 1, 0.08), text = rgb(0.91, 0.91, 0.89), muted = rgb(0.60, 0.62, 0.62),
        faint = rgb(0.47, 0.49, 0.49), track = rgb(1, 1, 1, 0.075), hover = rgb(1, 1, 1, 0.05), accent = "sage"},
    {id = "ember", label = "Ember", tip = "Warm dark brown with amber headings, like a lamp-lit notebook.",
        bg = rgb(0.075, 0.058, 0.045), border = rgb(0.95, 0.70, 0.40, 0.12), text = rgb(0.95, 0.91, 0.85), muted = rgb(0.68, 0.60, 0.52),
        faint = rgb(0.52, 0.46, 0.40), track = rgb(1, 0.85, 0.65, 0.08), hover = rgb(1, 0.85, 0.65, 0.06), accent = "amber"},
    {id = "night", label = "Contrast", tip = "Black, bright text and bolder bars: readable over snow, fire or noon sun.",
        bg = rgb(0, 0, 0), border = rgb(1, 1, 1, 0.18), text = rgb(1, 1, 1), muted = rgb(0.78, 0.80, 0.80),
        faint = rgb(0.62, 0.64, 0.64), track = rgb(1, 1, 1, 0.14), hover = rgb(1, 1, 1, 0.08), accent = "cyan", bold = true},
    {id = "glass", label = "Glass", tip = "No edge and a light veil: the world shows through, text keeps a shadow.",
        bg = rgb(0.02, 0.025, 0.03), text = rgb(0.95, 0.95, 0.93), muted = rgb(0.74, 0.76, 0.76),
        faint = rgb(0.60, 0.62, 0.62), track = rgb(1, 1, 1, 0.12), hover = rgb(1, 1, 1, 0.06), accent = "slate", shadow = true, veil = 0.45},
}
Style.themeById = {}
for _, theme in ipairs(Style.themes) do Style.themeById[theme.id] = theme end

Style.accents = {
    {id = "sage", label = "Sage", color = rgb(0.58, 0.78, 0.58)},
    {id = "amber", label = "Amber", color = rgb(0.94, 0.69, 0.34)},
    {id = "cyan", label = "Cyan", color = rgb(0.42, 0.79, 0.87)},
    {id = "rose", label = "Rose", color = rgb(0.91, 0.54, 0.62)},
    {id = "violet", label = "Violet", color = rgb(0.71, 0.61, 0.93)},
    {id = "slate", label = "Slate", color = rgb(0.68, 0.74, 0.82)},
}
Style.accentById = {}
for _, accent in ipairs(Style.accents) do Style.accentById[accent.id] = accent end

-- The ramps a stat's colour runs along, 0 fine to 1 at its worst; the moodle
-- tiers start at 0.25, 0.5, 0.75 and 1. Colour-blind safe: Okabe and Ito's
-- blue, yellow and vermillion, which differ in lightness too.
Style.ramps = {
    standard = {{0, rgb(0.45, 0.79, 0.51)}, {0.25, rgb(0.80, 0.82, 0.36)}, {0.5, rgb(0.96, 0.71, 0.28)},
        {0.75, rgb(0.95, 0.45, 0.24)}, {1, rgb(0.89, 0.21, 0.21)}},
    colourblind = {{0, rgb(0.34, 0.67, 0.92)}, {0.25, rgb(0.56, 0.80, 0.90)}, {0.5, rgb(0.94, 0.87, 0.30)},
        {0.75, rgb(0.92, 0.61, 0.10)}, {1, rgb(0.84, 0.37, 0.0)}},
    grey = {{0, rgb(0.62, 0.64, 0.64)}, {0.5, rgb(0.82, 0.82, 0.80)}, {1, rgb(1, 1, 1)}},
}

-- A colour along a ramp, written into `out` (no new table: the panels colour
-- their rows every refresh). steps: the colour of the moodle tier reached,
-- rather than a smooth blend.
function Style.rampInto(out, ramp, s, steps)
    ramp = Style.ramps[ramp] or ramp or Style.ramps.standard
    s = math.max(0, math.min(1, s or 0))
    if steps then s = math.min(1, math.floor(s * 4 + 1e-6) / 4) end
    local low, high = ramp[1], ramp[#ramp]
    for index = 2, #ramp do
        if s <= ramp[index][1] then low, high = ramp[index - 1], ramp[index]; break end
    end
    local span = high[1] - low[1]
    local t = span > 0 and (s - low[1]) / span or 0
    local a, b = low[2], high[2]
    out.r, out.g, out.b, out.a = a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1
    return out
end

-- Fine and quiet: the ramp's first colour, half way to grey, so a column of
-- full bars does not shout.
function Style.calmInto(out, ramp)
    Style.rampInto(out, ramp, 0)
    out.r, out.g, out.b = out.r * 0.55 + 0.30, out.g * 0.55 + 0.30, out.b * 0.55 + 0.30
    return out
end

-- Text sizes: the game's own fonts, so they are always sharp.
Style.fonts = {{"small", "Small"}, {"medium", "Medium"}, {"large", "Large"}}
function Style.font(size)
    if not UIFont then return nil end
    if size == "medium" then return UIFont.Medium or UIFont.Small end
    if size == "large" then return UIFont.Large or UIFont.Medium or UIFont.Small end
    return UIFont.Small
end

local textures = {}
function Style.texture(name)
    local tex = textures[name]
    if not tex then
        tex = Theme.file("media/ui/SecondNature/hud/ui/" .. name .. ".png")
        textures[name] = tex
    end
    return tex
end

-- A rectangle with rounded corners of radius r, filled.
function Style.box(ui, x, y, w, h, r, a, c)
    x, y, w, h = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
    if w <= 0 or h <= 0 or a <= 0 then return end
    r = math.min(r or 0, math.floor(w / 2), math.floor(h / 2))
    local disc = r >= 2 and Style.texture("disc")
    if not disc then return ui:drawRect(x, y, w, h, a, c.r, c.g, c.b) end
    ui:drawSubTexture(disc, 0, 0, 32, 32, x, y, r, r, a, c.r, c.g, c.b)
    ui:drawSubTexture(disc, 32, 0, 32, 32, x + w - r, y, r, r, a, c.r, c.g, c.b)
    ui:drawSubTexture(disc, 0, 32, 32, 32, x, y + h - r, r, r, a, c.r, c.g, c.b)
    ui:drawSubTexture(disc, 32, 32, 32, 32, x + w - r, y + h - r, r, r, a, c.r, c.g, c.b)
    -- (A side no longer than its two corners has nothing between them.)
    if w > 2 * r then
        ui:drawRect(x + r, y, w - 2 * r, r, a, c.r, c.g, c.b)
        ui:drawRect(x + r, y + h - r, w - 2 * r, r, a, c.r, c.g, c.b)
    end
    if h > 2 * r then ui:drawRect(x, y + r, w, h - 2 * r, a, c.r, c.g, c.b) end
end

-- Its 1-pixel edge.
function Style.edge(ui, x, y, w, h, r, a, c)
    x, y, w, h = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
    if w <= 0 or h <= 0 or a <= 0 then return end
    r = math.min(r or 0, math.floor(w / 2), math.floor(h / 2))
    local ring = r >= 2 and Style.texture("ring")
    if not ring then return ui:drawRectBorder(x, y, w, h, a, c.r, c.g, c.b) end
    ui:drawSubTexture(ring, 0, 0, 32, 32, x, y, r, r, a, c.r, c.g, c.b)
    ui:drawSubTexture(ring, 32, 0, 32, 32, x + w - r, y, r, r, a, c.r, c.g, c.b)
    ui:drawSubTexture(ring, 0, 32, 32, 32, x, y + h - r, r, r, a, c.r, c.g, c.b)
    ui:drawSubTexture(ring, 32, 32, 32, 32, x + w - r, y + h - r, r, r, a, c.r, c.g, c.b)
    ui:drawRect(x + r, y, w - 2 * r, 1, a, c.r, c.g, c.b)
    ui:drawRect(x + r, y + h - 1, w - 2 * r, 1, a, c.r, c.g, c.b)
    ui:drawRect(x, y + r, 1, h - 2 * r, a, c.r, c.g, c.b)
    ui:drawRect(x + w - 1, y + r, 1, h - 2 * r, a, c.r, c.g, c.b)
end

-- A bar with round ends, h tall; shorter than it is tall, a squashed disc.
function Style.pill(ui, x, y, w, h, a, c)
    -- On whole pixels, so the ends meet the middle without a seam.
    x, y, w, h = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
    if w <= 0 or h <= 0 or a <= 0 then return end
    local disc = h >= 3 and Style.texture("disc")
    if not disc then return ui:drawRect(x, y, w, h, a, c.r, c.g, c.b) end
    if w <= h then return ui:drawTextureScaled(disc, x, y, w, h, a, c.r, c.g, c.b) end
    local half = math.floor(h / 2)
    ui:drawSubTexture(disc, 0, 0, 32, 64, x, y, half, h, a, c.r, c.g, c.b)
    ui:drawRect(x + half, y, w - 2 * half, h, a, c.r, c.g, c.b)
    ui:drawSubTexture(disc, 32, 0, 32, 64, x + w - half, y, half, h, a, c.r, c.g, c.b)
end

-- (The game draws free shapes at screen positions, not the panel's own.)
local function absolute(ui, x, y)
    local ax = ui.getAbsoluteX and ui:getAbsoluteX() or 0
    local ay = ui.getAbsoluteY and ui:getAbsoluteY() or 0
    return x + ax, y + ay
end

-- A triangle: pointing down (open) or right (folded), size s, top left at x, y.
function Style.chevron(ui, x, y, s, open, a, c)
    x, y = absolute(ui, x, y)
    if open then
        ui:drawTextureAllPoint(nil, x, y, x + s, y, x + s / 2, y + s * 0.62, x + s / 2, y + s * 0.62, c.r, c.g, c.b, a)
    else
        ui:drawTextureAllPoint(nil, x, y, x + s * 0.62, y + s / 2, x + s * 0.62, y + s / 2, x, y + s, c.r, c.g, c.b, a)
    end
end

-- A small arrow head for a trend: up or down, s wide.
function Style.arrow(ui, x, y, s, up, a, c)
    x, y = absolute(ui, x, y)
    local h = s * 0.7
    if up then
        ui:drawTextureAllPoint(nil, x + s / 2, y, x + s / 2, y, x + s, y + h, x, y + h, c.r, c.g, c.b, a)
    else
        ui:drawTextureAllPoint(nil, x, y, x + s, y, x + s / 2, y + h, x + s / 2, y + h, c.r, c.g, c.b, a)
    end
end

-- The resize grip: three dots along the corner's diagonal, bottom right at x, y.
function Style.grip(ui, x, y, a, c)
    -- Bottom row three dots, then two, then one: a triangle in the corner.
    for row = 0, 2 do
        for col = 0, 2 - row do ui:drawRect(x - 4 - col * 4, y - 4 - row * 4, 2, 2, a, c.r, c.g, c.b) end
    end
end

-- A drag handle: two columns of three dots.
function Style.handle(ui, x, y, a, c)
    for col = 0, 1 do
        for row = 0, 2 do ui:drawRect(x + col * 4, y + row * 4, 2, 2, a, c.r, c.g, c.b) end
    end
end

-- Text with a dark shadow under it where the theme asks (or always: shadow true).
function Style.text(ui, text, x, y, c, a, font, align, shadow)
    local draw = (align == "right" and ui.drawTextRight) or (align == "centre" and ui.drawTextCentre) or ui.drawText
    if shadow then draw(ui, text, x + 1, y + 1, 0, 0, 0, 0.75 * a, font) end
    draw(ui, text, x, y, c.r, c.g, c.b, a, font)
end

return Style
