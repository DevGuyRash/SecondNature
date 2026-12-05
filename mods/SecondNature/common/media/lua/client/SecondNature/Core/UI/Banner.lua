-- One banner at the top centre of the screen: a title, a few wrapped lines, an optional bar running down and one button,
-- in the look of UI/Theme with UI/Kit's button. The safety ladder's countdown ("Zombies nearby: press any key within 15
-- seconds ...") and a module's note after it (Autopilot's "Second Nature logged off") use it. It never pauses anything or
-- takes the keyboard: a banner is something to look at, with one button, and everything underneath carries on.
--
--   Banner.show({ kind, title, text, tone, fraction, button, onButton, id })
--       kind      a name for what is on show ("countdown", "note"), read back by Banner.kind()
--       tone      a palette colour name for the accent along the left edge and the title (default "warn")
--       fraction  1 down to 0: the bar, coloured by Theme.timeLeft; nil for none
--       button    the button's text; onButton runs on a press (under Log.guard, the site of `id`, default "core.banner")
--   Banner.hide()
--   Banner.kind()     what is on show, or nil
--   Banner.shown()    { kind, title, text, fraction } of what is on show, or nil (the tests and the log read it)
-- The panel is built on first use and kept.
require "ISUI/ISPanel"
local Theme = require "SecondNature/Core/UI/Theme"
local Kit = require "SecondNature/Core/UI/Kit"

local Banner = {}
local colors = Theme.colors
local panel
local Panel

local BUTTON_W, MARGIN, LEFT = 120, 12, 18

local function panelClass()
    if Panel then return Panel end
    Panel = ISPanel:derive("SecondNatureBanner")
    function Panel:render()
        local line, title = Theme.line(UIFont.Small), Theme.line(UIFont.Medium)
        local y = 10
        local accent = colors[self.tone or "warn"] or colors.warn
        self:drawRect(0, 0, 5, self.height, 1, accent.r, accent.g, accent.b)
        self:drawText(self.title or "", LEFT, y, accent.r, accent.g, accent.b, 1, UIFont.Medium)
        y = y + title + 4
        for _, text in ipairs(self.lines or {}) do
            self:drawText(text, LEFT, y, colors.text.r, colors.text.g, colors.text.b, 1, UIFont.Small)
            y = y + line + 2
        end
        if self.fraction then
            local width = self.width - LEFT - BUTTON_W - 30
            local c = Theme.timeLeft(self.fraction)
            self:drawRect(LEFT, y + 4, width, 6, 0.35, 1, 1, 1)
            self:drawRect(LEFT, y + 4, math.max(0, math.floor(width * self.fraction)), 6, 1, c.r, c.g, c.b)
        end
    end
    return Panel
end

local function screenWidth()
    local core = getCore()
    return core:getScreenWidth()
end

function Banner.show(spec)
    local sw = screenWidth()
    local line, titleH = Theme.line(UIFont.Small), Theme.line(UIFont.Medium)
    local width = math.min(sw - 32, math.max(420, math.floor(sw * 0.38)))
    local lines = Theme.wrap(spec.text or "", width - LEFT - BUTTON_W - 30, UIFont.Small)
    local buttonH = line + 10
    local height = math.max(10 + titleH + 4 + #lines * (line + 2) + (spec.fraction and 16 or 0) + 10, buttonH + 20)
    if not panel then
        panel = panelClass():new(0, 0, width, height)
        panel:initialise()
        panel.backgroundColor = { r = colors.window.r, g = colors.window.g, b = colors.window.b, a = 0.95 }
        panel.borderColor = { r = colors.border.r, g = colors.border.g, b = colors.border.b, a = 1 }
        panel.button = Kit.button(panel, spec.button or "", function() if panel and panel.onButton then panel.onButton() end end,
            { width = BUTTON_W, id = spec.id or "core.banner" })
    end
    panel.kind, panel.title, panel.lines, panel.tone, panel.fraction, panel.onButton =
        spec.kind, spec.title, lines, spec.tone, spec.fraction, spec.onButton
    Kit.place(panel, math.floor((sw - width) / 2), 72, width, height)
    panel.button.title = spec.button or ""
    Kit.place(panel.button, width - MARGIN - BUTTON_W, math.floor((height - buttonH) / 2), BUTTON_W, buttonH)
    if not panel.shown then panel:addToUIManager(); panel.shown = true end
    panel:setVisible(true)
    panel:bringToTop()
end

function Banner.hide()
    if panel and panel.shown then panel:setVisible(false); panel:removeFromUIManager(); panel.shown = false end
end

function Banner.kind() return panel and panel.shown and panel.kind or nil end

function Banner.shown()
    if not (panel and panel.shown) then return nil end
    return { kind = panel.kind, title = panel.title, text = table.concat(panel.lines or {}, " "), fraction = panel.fraction }
end

return Banner
