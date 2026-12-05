local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = (loadTest and loadTest("defense/helper.lua")) or assert(loadfile("tests/defense/helper.lua"))()
package.preload["ISUI/ISUIElement"] = function() return true end
ISUIElement = ISUIElement or {}
function ISUIElement:derive(name) return setmetatable({ Type = name }, { __index = self }) end
local Ring = require "SecondNature/Defense/Ring"

T.case("the threat ring: one arrow a way, coloured by the most pressing, counting them, idle ones only within sight", function()
    -- Screen: x to the right, y down; the survivor at the origin. Two east (one chasing, one searching), one west idle
    -- at 5 tiles within a sight of 10, one north idle at 15 beyond it, one south attacking.
    local me = { x = 0, y = 0, z = 0 }
    local zeds = {
        { x = 5, y = 0, dist = 5, activity = "chase", ttc = 2 },
        { x = 6, y = 0, dist = 6, activity = "search" },
        { x = -5, y = 0, dist = 5, activity = "idle" },
        { x = 0, y = -15, dist = 15, activity = "idle" },
        { x = 0, y = 1, dist = 1, activity = "attack", ttc = 0 },
        { x = 3, y = 3, dist = 4.2, activity = "chase", down = true },
    }
    local arrows = Ring.arrows(me, zeds, 10)
    local by = {}
    for _, a in ipairs(arrows) do by[a.sector] = a end
    T.eq(#arrows, 3, "east, south and west")
    T.eq(by[0].activity, "chase", "east: the chasing one sets the colour")
    T.eq(by[0].count, 2, "east counts both")
    T.eq(by[0].ttc, 2, "east: the soonest")
    T.eq(by[3].activity, "attack", "south (+y: twelve ways of 30 degrees, the fourth)")
    T.eq(by[6].activity, "idle", "west, idle within sight")
    T.eq(by[9], nil, "north idle beyond sight is not drawn")
end)

T.case("the threat ring points at a zombie on another floor where the game draws it", function()
    -- An isometric projection like the game's: a tile east is (32, 16) on screen, a tile south (-32, 16), a floor up 96
    -- higher. One floor up at (2, 1) it shows at (32, -48): solved on the ground's axes that is (-1, -2), bearing 243.4
    -- degrees, the ninth of twelve ways (sector 8). Taken on the ground alone it would be (2, 1), 26.6 degrees, sector 1.
    local function iso(x, y, z) return (x - y) * 32, (x + y) * 16 - (z or 0) * 96 end
    local me = { x = 0, y = 0, z = 0 }
    local arrows = Ring.arrows(me, { { x = 2, y = 1, z = 1, dist = 2.2, activity = "chase", ttc = 4 } }, 10, iso)
    T.eq(#arrows, 1, "one way")
    T.eq(arrows[1].sector, 8, "toward where it is drawn, up the screen")
    T.near(arrows[1].near, math.atan2(-2, -1), 1e-9, "its bearing on the ground the screen shows")
end)


T.case("the ring is drawn through its own player's viewport only (split screen has no clipping of its own)", function()
    local drawn = {}
    local element = setmetatable({ playerNum = 1, arrows = {}, vw = 640, vh = 480 }, { __index = Ring })
    element.setStencilRect = function(_, x, y, w, h) drawn[#drawn + 1] = { "set", x, y, w, h } end
    element.clearStencilRect = function() drawn[#drawn + 1] = { "clear" } end
    getSpecificPlayer = function() return nil end
    Ring.render(element)
    T.eq(drawn[1][1], "set", "clipped before anything is drawn")
    T.eq(drawn[1][4], 640, "to the pane's width")
    T.eq(drawn[1][5], 480, "and height")
    T.eq(drawn[#drawn][1], "clear", "and let go after")
end)

print("PASS defense/ring")
