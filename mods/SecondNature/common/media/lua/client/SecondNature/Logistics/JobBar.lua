-- A small strip for the job in progress. It appears only when a job lasts or
-- needs you, stays out of the way, and unfolds when clicked.
require "ISUI/ISPanel"
local Kit = require "SecondNature/Core/UI/Kit"
local Clock = require "SecondNature/Core/Runtime/Clock"
local Theme = require "SecondNature/Core/UI/Theme"
local App = require "SecondNature/Logistics/App"

local JobBar = ISPanel:derive("SecondNatureJobBar")
JobBar.bars = {}
local places = {}
local WIDTH, LIST = 330, 190
local DELAY = 1200

local needs = { needs_review = true, paused = true, pausing = true, cancelling = true }

function JobBar.new(playerIndex)
    local width = math.max(WIDTH, math.floor(WIDTH * Theme.metrics().smallH / 18))
    local place = places[playerIndex]
    local x = place and place.x or (getPlayerScreenLeft(playerIndex) + getPlayerScreenWidth(playerIndex) - width - 24)
    local y = place and place.y or (getPlayerScreenTop(playerIndex) + 110)
    local o = ISPanel.new(JobBar, x, y, width, 10)
    o.playerIndex = playerIndex
    o.background, o.border = false, false
    o.moveWithMouse = false
    o:initialise()
    o:addToUIManager()
    return o
end

function JobBar:createChildren()
    local bar, id = self, "logistics.jobbar"
    local function button(text, run, tooltip, tone)
        return Kit.button(bar, text, function() run(bar) end, { tone = tone or "ghost", tooltip = tooltip, id = id })
    end
    self.pauseButton = button("Pause", JobBar.pauseOrResume)
    self.stopButton = button("Stop", JobBar.stop, "Stop this job for good. Nothing already moved is undone.")
    self.hideButton = button("Hide", JobBar.hide, "The job keeps running. The job key brings this back.")
    self.menuButton = button("Menu", function(b) require("SecondNature/Logistics/UI").open(b.playerIndex) end, "Planner, loot list, storage, settings and help.")
    self.actionButton = button("Check trash can", JobBar.action, nil, "primary")
    self.forgetButton = button("Forget it", JobBar.forget, "Stop tracking gear that can no longer be found.")
    self.notes = Kit.rows(self, { id = id, module = "logistics", player = self.playerIndex, emptyText = "No notes yet." })
end

local function app(self) return App.peek(self.playerIndex) end

function JobBar:pauseOrResume()
    local instance = app(self)
    if not instance then return end
    local status, ok, err = instance:status()
    if self.mode == "previous" then ok, err = instance:resumePrevious()
    elseif status.canResume then ok, err = instance:resume()
    else ok, err = instance:pause() end
    self.problem = not ok and err or nil
    self.drawnAt = nil
end

function JobBar:stop()
    local instance = app(self)
    if not instance then return end
    if self.mode == "previous" then instance:discardPrevious() else
        local _, err = instance:cancel()
        self.problem = err
    end
    self.drawnAt = nil
end

function JobBar:hide() self.dismissed = true; self:setVisible(false) end

function JobBar:action()
    local instance = app(self)
    if not instance then return end
    if self.recovering then
        local ok, err = instance:recoverPersonalGear()
        self.problem = not ok and err or nil
    else require("SecondNature/Logistics/UI").showBinReview(self.playerIndex) end
    self.drawnAt = nil
end

function JobBar:forget()
    local instance = app(self)
    if instance then local ok, err = instance:forgetPersonalGear(); self.problem = not ok and err or nil end
    self.drawnAt = nil
end

function JobBar:onMouseDown(x, y)
    self.downX, self.downY, self.moving, self.dragged = getMouseX(), getMouseY(), true, false
    self:bringToTop()
    return true
end

function JobBar:drag()
    if not self.moving then return end
    local dx, dy = getMouseX() - self.downX, getMouseY() - self.downY
    if self.dragged or math.abs(dx) + math.abs(dy) > 4 then
        self.dragged = true
        self:setX(self.x + dx); self:setY(self.y + dy)
        self.downX, self.downY = getMouseX(), getMouseY()
        places[self.playerIndex] = { x = self.x, y = self.y }
    end
end
function JobBar:onMouseMove() self:drag() end
function JobBar:onMouseMoveOutside() self:drag() end
function JobBar:onMouseUpOutside() self.moving = false end
function JobBar:onMouseUp()
    if self.moving and not self.dragged then self.open = not self.open end
    self.moving = false
    return true
end

-- "Paused by aiming. Choose Resume to continue." says the same thing as the buttons.
local function pausedLine(reason)
    reason = tostring(reason or ""):gsub("%s*Choose Resume[^%.]*%.?", "")
    if reason == "" then return "Paused" end
    return reason:find("^Paused") and reason or ("Paused. " .. reason)
end

local function noteRows(status)
    local rows, byReason = {}, {}
    for _, reason in ipairs(status.reasons or {}) do
        local key = tostring(reason.reason or reason.status)
        local row = byReason[key]
        if not row then
            row = { title = tostring(reason.itemName), subSpans = { { key, Theme.colors.warn } }, count = 0, tooltip = key }
            byReason[key] = row
            rows[#rows + 1] = row
        elseif row.count < 4 then row.title = row.title .. ", " .. tostring(reason.itemName) end
        row.count = row.count + 1
        row.right = tostring(row.count)
    end
    for _, room in ipairs(status.survey and status.survey.unsearchedRooms or {}) do
        rows[#rows + 1] = { title = tostring(room.roomName) .. ", floor " .. tostring(room.z), subSpans = { { tostring(room.reason), Theme.colors.bad } } }
    end
    return rows
end

function JobBar:read(status)
    local previous = status.previous
    local moment = tostring(status.state) .. tostring(status.label) .. tostring(status.done)
    if self.problem and self.problemAt and self.problemAt ~= moment then self.problem = nil end
    self.problemAt = moment
    self.recovering = status.recovery and (status.recovery.blocking or (status.recovery.blocking == nil and status.recovery.pending)) or false
    self.mode = (status.hasJob or status.consuming) and "job" or self.recovering and "recovery" or previous and "previous" or "idle"
    local tone, line, fraction = "accent", "", nil
    local done, total = status.done or 0, status.total or 0
    if self.mode == "previous" then
        self.label, line, tone = previous.label or "Previous job", "Set aside. Resume it when you are ready.", "dim"
        done, total = previous.done or 0, previous.total or 0
    elseif self.mode == "recovery" then
        self.label = "Gear left in storage"
        line = tostring(status.recovery.reason or (tostring(status.recovery.count or 0) .. " items at " .. tostring(status.recovery.location or "a container")))
        tone = "warn"
    else
        self.label = status.label or "Logistics job"
        if status.state == "needs_review" then line, tone = "Check the trash can to continue", "warn"
        elseif status.state == "paused" then line, tone = pausedLine(status.reason), "warn"
        elseif status.state == "pausing" then line, tone = "Pausing...", "warn"
        elseif status.state == "cancelling" then line, tone = "Stopping...", "warn"
        elseif status.state == "failed" then line, tone = tostring(status.reason or "Stopped"), "bad"
        else
            line = tostring(status.waiting or status.itemName or status.reason or "Working")
            if (status.carried or 0) > 0 then line = line .. ", carrying " .. status.carried end
        end
    end
    if status.intent == "pour" then
        local litres = string.format("%.2f L poured", status.pourLiters or 0)
        line = line ~= "" and (line .. ". " .. litres) or litres
    elseif status.condense then
        line = tostring(status.condense.transfers or 0) .. " moves, carrying " .. string.format("%.1f", status.condense.currentWeight or 0)
            .. (status.state == "paused" and (". " .. pausedLine(status.reason)) or "")
    end
    local survey = status.survey
    if survey and survey.roomsTotal > 1 and not survey.complete and status.state == "running" then line = "Room " .. tostring(math.min(survey.roomsTotal, survey.roomsDone + 1)) .. " of " .. tostring(survey.roomsTotal) .. ". " .. line end
    if total > 0 then fraction = math.min(1, done / total) end
    self.line, self.lineTone, self.fraction = self.problem or status.warning or line, self.problem and "bad" or tone, fraction
    self.count = total > 0 and (tostring(done) .. " / " .. tostring(total)) or nil
    self.skipped = status.skipped or 0
    self.pauseButton:setVisible(self.mode == "previous" or status.canPause == true or status.canResume == true)
    self.pauseButton:setText((self.mode == "previous" or status.canResume) and "Resume" or "Pause")
    self.stopButton:setVisible(self.mode ~= "recovery")
    self.stopButton:setText(self.mode == "previous" and "Discard" or "Stop")
    self.actionButton:setVisible(status.state == "needs_review" or self.mode == "recovery")
    self.actionButton:setText(self.mode == "recovery" and "Fetch my gear" or "Check trash can")
    self.forgetButton:setVisible(self.mode == "recovery")
    if self.open then
        local stamp = tostring(#(status.reasons or {})) .. ":" .. tostring(status.label)
        if stamp ~= self.noteStamp then self.noteStamp = stamp; self.notes:setRows(noteRows(status), true) end
    end
end

function JobBar:arrange()
    local m = Theme.metrics()
    local pad = m.pad
    local y = pad + m.smallH + 8 + 6 + m.smallH + 8
    local right = self.width - pad + 6
    for _, button in ipairs({ self.hideButton, self.menuButton, self.stopButton, self.pauseButton, self.forgetButton }) do
        if button:isVisible() then right = right - button.width; Kit.place(button, right, y); right = right - 2 end
    end
    if self.actionButton:isVisible() then Kit.place(self.actionButton, pad - 4, y - 3, self.actionButton.width, m.button) end
    y = y + m.button + 8
    self.notes:setVisible(self.open == true)
    if self.open then
        Kit.place(self.notes, pad, y, self.width - 2 * pad, LIST)
        y = y + LIST + pad
    end
    if self.height ~= y then self:setHeight(y) end
end

-- What the strip says is worked out ten times a second, or at once when it is
-- opened, given a problem or resized; drawing in between reuses it.
local REFRESH_MS = 100
function JobBar:refresh(instance)
    local now = Clock.wallMs()
    local key = tostring(self.open) .. "|" .. tostring(self.problem) .. "|" .. tostring(self.width)
    if self.drawnAt and self.drawnKey == key and now - self.drawnAt < REFRESH_MS and now >= self.drawnAt then return end
    self.drawnAt, self.drawnKey = now, key
    self:read(instance:status())
    self:arrange()
    local m = Theme.metrics()
    local pad, right = m.pad, self.width - m.pad
    if self.count then right = right - Theme.width(self.count, m.small) - m.gap end
    self.shownLabel = Theme.fit(self.label, right - pad, m.small)
    self.shownLine = Theme.fit(self.line, self.width - 2 * pad, m.small)
end

function JobBar:prerender()
    local instance = app(self)
    if not instance then return end
    self:refresh(instance)
    local m, colors = Theme.metrics(), Theme.colors
    local g, l = colors.window, colors.line
    local a = colors[self.lineTone] or colors.accent
    self:drawRect(0, 0, self.width, self.height, g.a, g.r, g.g, g.b)
    self:drawRectBorder(0, 0, self.width, self.height, 0.22, l.r, l.g, l.b)
    self:drawRect(0, 0, 3, self.height, 1, a.r, a.g, a.b)
    local pad = m.pad
    if self.count then
        local d = colors.dim
        self:drawTextRight(self.count, self.width - pad, pad, d.r, d.g, d.b, 1, m.small)
    end
    local t = colors.text
    self:drawText(self.shownLabel or "", pad, pad, t.r, t.g, t.b, 1, m.small)
    local y = pad + m.smallH + 6
    self:drawRect(pad, y, self.width - 2 * pad, 3, 0.14, 1, 1, 1)
    if self.fraction then
        local c = colors[self.lineTone == "warn" and "warn" or "accent"]
        self:drawRect(pad, y, (self.width - 2 * pad) * self.fraction, 3, 0.95, c.r, c.g, c.b)
    end
    local tint = colors[self.lineTone == "accent" and "dim" or self.lineTone] or colors.dim
    self:drawText(self.shownLine or "", pad, y + 8, tint.r, tint.g, tint.b, 1, m.small)
end

function JobBar:onRightMouseUp() self.open = not self.open; return true end

function JobBar.show(playerIndex, problem)
    local bar = JobBar.bars[playerIndex]
    if not bar then bar = JobBar.new(playerIndex); JobBar.bars[playerIndex] = bar end
    bar.dismissed, bar.problem, bar.drawnAt = false, problem, nil
    bar:setVisible(true)
    bar:bringToTop()
    return bar
end

-- Called every frame with cheap checks only.
function JobBar.tick(playerIndex, instance, enabled, status)
    local bar = JobBar.bars[playerIndex]
    local jobs = status or instance.jobs:status()
    local active = instance:active()
    local now = Clock.wallMs()
    if active and not instance.barSince then
        instance.barSince = now
        if bar then bar.dismissed, bar.problem, bar.open, bar.drawnAt = false, nil, false, nil end
    elseif not active then instance.barSince = nil end
    local recovery = instance:recoveryStatus()
    local blocking = recovery.blocking
    if blocking == nil then blocking = recovery.pending end
    local wanted = active and (needs[jobs.state] or now - (instance.barSince or now) > DELAY)
        or instance.parked ~= nil or blocking
    if bar and bar.dismissed then
        if not active and not instance.parked and not blocking then bar.dismissed = false end
        wanted = false
    end
    if bar and bar.pinned and not active then bar.pinned = false end
    if not enabled and not needs[jobs.state] and not (bar and bar.pinned) and not blocking then wanted = false end
    if wanted then
        if not bar then JobBar.show(playerIndex) elseif not bar:isVisible() then bar:setVisible(true) end
    elseif bar and bar:isVisible() and not bar.pinned then bar:setVisible(false) end
end

function JobBar.closeAll()
    for _, bar in pairs(JobBar.bars) do bar:setVisible(false); bar:removeFromUIManager() end
    JobBar.bars = {}
end

return JobBar
