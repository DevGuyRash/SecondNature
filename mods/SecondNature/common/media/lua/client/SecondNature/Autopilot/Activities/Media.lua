-- Media: plays the tapes and discs you carry on a TV or radio within reach for skill XP below the server's media cutoff, then puts
-- the device back as it was (see Media.lua in the folder above).
local Chores = require "SecondNature/Autopilot/Chores"
local Media = require "SecondNature/Autopilot/Media"

local entry = Chores.entry{
    id = "media", title = "Watch and listen",
    color = {r = 0.66, g = 0.5, b = 0.82, a = 1}, icon = "Media", iconStock = "Item_Cassette3",
    summary = "Plays the VHS tapes and discs you carry on a TV or radio within reach, for the skills they teach below the server's media XP cutoff, skipping what you have heard. The device goes back on or off, to its channel and volume, and the tape back to you.",
    ready = function(n) return n .. (n == 1 and " tape or disc to play" or " tapes and discs to play") end,
    nothing = Media.nothing,
    count = Media.count,
    choose = Media.choose, step = Media.step, unitMs = 60000,
    tally = function(n) return "Played " .. n .. (n == 1 and " tape or disc." or " tapes and discs.") end,
    capture = Media.capture, restore = Media.restore, liveState = Media.liveState, differences = Media.differences,
    phases = {media = "Watching and listening", ["media-restore"] = "Putting the TV or radio back"},
}
-- The device goes back as it was as soon as a tape has played, not at the end of the plan.
entry.restoreAfter = true
entry.walks = true
return entry
