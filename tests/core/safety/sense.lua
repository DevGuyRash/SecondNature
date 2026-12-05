-- Safety/Sense: loads without side effects, and the readers the picture keeps. Expected values worked by hand.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq = S.eq

S.game()
local events = S.events({ "OnContainerUpdate", "OnObjectAdded", "OnObjectAboutToBeRemoved", "OnTick" })
local Sense = S.fresh "SecondNature/Core/Safety/Sense"
eq(events.count("OnContainerUpdate"), 0, "loading subscribes to nothing")
eq(events.count("OnTick"), 0, "loading subscribes to nothing (tick)")
eq(Sense.armRevision, nil, "the stop certificate's counter is the Defense module's, not the core's")
eq(Sense.world, nil, "so is the planner's world")

-- A door's health and its barricades', each side by itself: a barricade on the far side counts when there is none on
-- the near one (ipairs over the two stopped at the empty first slot).
local function barricade(health) return { getHealth = function() return health end } end
local function door(health, same, opposite)
    return { getHealth = function() return health end,
        getBarricadeOnSameSquare = function() return same end,
        getBarricadeOnOppositeSquare = function() return opposite end }
end
eq(Sense.entryHealth(door(100, nil, nil)), 100, "a bare door")
eq(Sense.entryHealth(door(100, nil, barricade(70))), 170, "a barricade on the far side only")
eq(Sense.entryHealth(door(100, barricade(30), nil)), 130, "a barricade on the near side only")
eq(Sense.entryHealth(door(100, barricade(30), barricade(70))), 200, "both sides")
eq(Sense.entryHealth(door(-5, barricade(-1), barricade(20))), 20, "health below zero counts as none")
S.pass("core/safety/sense")
