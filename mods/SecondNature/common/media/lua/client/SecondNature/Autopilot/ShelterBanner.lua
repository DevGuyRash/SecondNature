-- The two banners of the safety ladder, top centre of the screen: the countdown while Second
-- Nature is unsure anyone is there ("Zombies nearby: press any key within 15 seconds or Second
-- Nature will log off", with the seconds and a bar running down), and the note after a log-off
-- on the next load. Neither pauses anything or takes the keyboard: a banner is something to
-- look at, with one button, and everything underneath carries on.
local Theme = require "SecondNature/Autopilot/Theme"
local colors = Theme.colors

local Banner = {}
local panel
local Panel

local function panelClass()
    if Panel then return Panel end
    Panel = ISPanel:derive("SecondNatureShelterBanner")
    function Panel:render()
        ISPanel.render(self)
        local line, title = Theme.line(UIFont.Small), Theme.line(UIFont.Medium)
        local x, y = 18, 10
        -- The accent along the left edge says which kind it is.
        local accent = self.accent or colors.warn
        self:drawRect(0, 0, 5, self.height, 1, accent.r, accent.g, accent.b)
        self:drawText(self.title or "", x, y, accent.r, accent.g, accent.b, 1, UIFont.Medium)
        y = y + title + 4
        for _, text in ipairs(self.lines or {}) do
            self:drawText(text, x, y, colors.text.r, colors.text.g, colors.text.b, 1, UIFont.Small)
            y = y + line + 2
        end
        if self.fraction then
            local width = self.width - x - 150
            local c = Theme.timeLeft(self.fraction)
            self:drawRect(x, y + 4, width, 6, 0.35, 1, 1, 1)
            self:drawRect(x, y + 4, math.max(0, math.floor(width * self.fraction)), 6, 1, c.r, c.g, c.b)
        end
    end
    return Panel
end

local function screen()
    local core = getCore()
    return core:getScreenWidth(), core:getScreenHeight()
end

-- What is on show: {kind, title, lines, fraction, button}. The panel is built once and reused.
local function show(kind, title, text, accent, fraction, buttonText, onButton)
    local sw = screen()
    local line, titleH = Theme.line(UIFont.Small), Theme.line(UIFont.Medium)
    local width = math.min(sw - 32, math.max(420, math.floor(sw * 0.38)))
    local lines = Theme.wrap(text, width - 18 - 150, UIFont.Small)
    local height = 10 + titleH + 4 + #lines * (line + 2) + (fraction and 16 or 0) + 10
    local buttonH = line + 10
    height = math.max(height, buttonH + 20)
    if not panel then
        panel = panelClass():new(0, 0, width, height)
        panel:initialise()
        panel.backgroundColor = {r = colors.window.r, g = colors.window.g, b = colors.window.b, a = 0.95}
        panel.borderColor = {r = colors.border.r, g = colors.border.g, b = colors.border.b, a = 1}
        panel.button = ISButton:new(0, 0, 120, buttonH, buttonText, panel, function() if panel and panel.onButton then panel.onButton() end end)
        panel.button:initialise()
        panel:addChild(panel.button)
    end
    panel.kind, panel.title, panel.lines, panel.accent, panel.fraction, panel.onButton = kind, title, lines, accent, fraction, onButton
    panel:setWidth(width); panel:setHeight(height)
    panel:setX(math.floor((sw - width) / 2)); panel:setY(72)
    panel.button:setTitle(buttonText)
    panel.button:setX(width - 12 - 120); panel.button:setY(math.floor((height - buttonH) / 2))
    if not panel.shown then panel:addToUIManager(); panel.shown = true end
    panel:setVisible(true)
    panel:bringToTop()
end

-- The seconds left, and what is left of the whole as a fraction (1 down to 0). "I am here" is the same as a key.
function Banner.countdown(player, seconds, fraction)
    show("countdown", "Zombies nearby",
        "Press any key within " .. seconds .. " second" .. (seconds == 1 and "" or "s") .. " or Second Nature will log off to keep the survivor safe.",
        colors.bad, fraction, "I am here", function() require("SecondNature/Core/Body/Presence").observe(require("SecondNature/Core/Body/Body").of(player), "key") end)
end

-- The note a log-off left, shown once on the next load.
function Banner.note(text)
    show("note", "Second Nature logged off", text, colors.warn, nil, "Close", function() Banner.hide() end)
end

function Banner.hide()
    if panel and panel.shown then panel:setVisible(false); panel:removeFromUIManager(); panel.shown = false end
end

-- "countdown", "note" or nil.
function Banner.kind() return panel and panel.shown and panel.kind or nil end

-- What the banner shows, for tests and the log: title, text, the fraction.
function Banner.shown()
    if not (panel and panel.shown) then return nil end
    return {kind = panel.kind, title = panel.title, text = table.concat(panel.lines or {}, " "), fraction = panel.fraction}
end

return Banner
