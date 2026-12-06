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

S.pass("core/safety/sense")
