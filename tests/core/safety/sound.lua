-- What zombies hear of the survivor: Safety/Rules, ported from ZedWatch's test_sound.lua with its expected values.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local T = (loadTest and loadTest("core/safety/helper.lua")) or assert(loadfile("tests/core/safety/helper.lua"))()
local Rules = require "SecondNature/Core/Safety/Rules"

-- What zombies hear of the survivor. Expected values are the engine's, read from its bytecode and worked by hand:
-- CombatManager.attackCollisionCheck makes every blow that lands a sound of 8 tiles, one time in 3 (a stomp always)
-- with one of 10, else one time in 7 with one of 16; WorldSoundManager.getBiggestSoundZomb has a zombie hear one within
-- its radius times its hearing, a floor counting 3 tiles, farther by 1.2 between rooms and 1.4 more between in and out;
-- IsoWindow.WeaponHit makes a broken window a sound of 20.

T.case("the engine's sounds: a blow's 8, 10 and 16, a broken window's 20", function()
    local S = Rules.blowSounds
    T.eq(S.always, 8); T.eq(S.often, 10); T.eq(S.oftenIn, 3); T.eq(S.loud, 16); T.eq(S.loudIn, 7); T.eq(S.knife, 4)
    T.eq(Rules.windowSound, 20)
end)

T.case("how far a fight's blows are heard: the loudest at the worst, the likelier as usual, the certain at the best", function()
    -- Per blow P(16) = 2/3 x 1/7 = 2/21 and P(10 or more) = 1/3 + 2/21 = 3/7. After k blows the chance one was that
    -- loud is 1 - (1 - p)^k: 10 or more passes even at the 2nd blow (1 - (4/7)^2 = 0.67), 16 at the 7th
    -- (1 - (19/21)^7 = 0.504; at the 6th 0.451).
    T.eq(Rules.blowHeard(1, false, Rules.doom), 16, "at the worst the first may be the loud one")
    T.eq(Rules.blowHeard(1, false, Rules.normal), 8, "as usual the first is only the 8")
    T.eq(Rules.blowHeard(2, false, Rules.normal), 10, "by the second a 10 is likelier than not")
    T.eq(Rules.blowHeard(6, false, Rules.normal), 10)
    T.eq(Rules.blowHeard(7, false, Rules.normal), 16, "by the seventh a 16 is likelier than not")
    T.eq(Rules.blowHeard(50, false, Rules.happy), 8, "at the best only the certain 8")
    T.eq(Rules.blowHeard(1, true, Rules.normal), 10, "a stomp always makes its 10")
    T.eq(Rules.blowHeard(9, true, Rules.doom), 10, "and never the 16")
end)

T.case("who hears a sound: its radius times the hearing, floors three tiles, walls a share farther", function()
    local function ear(x, y, z, room, hearing) return { x = x, y = y, z = z, room = room, hearing = hearing } end
    T.truthy(Rules.hears(8, 0, 0, 0, nil, ear(7.9, 0, 0)), "within 8")
    T.truthy(not Rules.hears(8, 0, 0, 0, nil, ear(8.1, 0, 0)), "beyond 8")
    T.truthy(not Rules.hears(8, 0, 0, 0, nil, ear(7.9, 0, 0, nil, 0.5)), "poor hearing halves it")
    T.truthy(Rules.hears(8, 0, 0, 0, nil, ear(0, 0, 1)), "a floor up, right above")
    -- 7.5^2 + 3^2 = 65.25 > 64
    T.truthy(not Rules.hears(8, 0, 0, 0, nil, ear(7.5, 0, 1)), "a floor up counts three tiles")
    -- Between two rooms: 49/64 x 1.2 = 0.92 heard; 56.25/64 x 1.2 = 1.05 not.
    T.truthy(Rules.hears(8, 0, 0, 0, "a", ear(7, 0, 0, "b")))
    T.truthy(not Rules.hears(8, 0, 0, 0, "a", ear(7.5, 0, 0, "b")))
    -- In and out: x 1.2 x 1.4 = 1.68; 36/64 x 1.68 = 0.945 heard, 39.69/64 x 1.68 = 1.04 not.
    T.truthy(Rules.hears(8, 0, 0, 0, "a", ear(6, 0, 0, false)))
    T.truthy(not Rules.hears(8, 0, 0, 0, "a", ear(6.3, 0, 0, false)))
    T.truthy(Rules.hears(8, 0, 0, 0, false, ear(7.9, 0, 0, false)), "both outdoors: no wall between")
end)

-- (The former suite's remaining cases play whole fights through Rollout; they move with the Defense module's planner.)

print("PASS core/safety/sound")
