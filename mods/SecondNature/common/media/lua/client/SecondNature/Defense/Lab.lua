-- Dev-only: the lab command (`SecondNature.defense.lab(player, args)`, used by the test lab's fixture and by a developer in
-- the console): on, off, opt, reset, dump. Nothing in play calls it, and it registers nothing.
local Controller = require "SecondNature/Defense/Controller"
local Options = require "SecondNature/Defense/Options"
local Threat = require "SecondNature/Core/Safety/Threat"

local Lab = {}

function Lab.command(player, args)
    local ctl = Controller.of(player)
    local verb = args[1]
    if verb == "on" then
        Controller.engage(ctl, player, "lab")
    elseif verb == "off" then
        Controller.release(ctl, player, "lab")
    elseif verb == "opt" then
        local value = args[3]
        if value == "true" then value = true elseif value == "false" then value = false
        elseif tonumber(value) then value = tonumber(value) end
        Options.override(args[2], value)
        ctl.opts = Options.values()
        return args[2] .. "=" .. tostring(value)
    elseif verb == "reset" then
        Controller.release(ctl, player, "lab reset")
        Controller.all[Controller.numOf(player)] = nil
        Options.resetOverrides()
        return "reset"
    elseif verb == "dump" then
        local s = ctl.summary or {}
        return string.format("mode=%s tactic=%s gait=%s level=%s engaged=%d minTtc=%.1f nearest=%.1f cov=%.2f why=%s model=%s",
            ctl.mode, tostring(ctl.tactic), tostring(ctl.gait), tostring(Threat.LEVEL_NAME[s.level or 0]),
            s.engaged and #s.engaged or 0, math.min(s.minTtc or 0, 999), math.min(s.nearest or 0, 999),
            s.coverage or 0, tostring(ctl.planWhy) .. " fight=" .. tostring(ctl.fightWhy),
            string.format("w%.2f r%.2f s%.2f z%.2f/%.2f/%.2f", ctl.model.player.walk, ctl.model.player.run,
                ctl.model.player.sprint, ctl.model.zombie[1], ctl.model.zombie[2], ctl.model.zombie[3]))
    end
    local st = Controller.status(ctl)
    return string.format("mode=%s tactic=%s gait=%s", tostring(st.mode), tostring(st.tactic), tostring(st.gait))
end

return Lab
