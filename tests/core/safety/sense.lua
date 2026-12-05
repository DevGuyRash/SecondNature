-- Safety/Sense at load and for the stop certificate's revision counter: loading subscribes to nothing (the former Sense
-- subscribed at load); the counter starts at its first reading and counts the game's container, add and remove events.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq = S.eq

S.clock(1000000)
local events = S.events({ "OnContainerUpdate", "OnObjectAdded", "OnObjectAboutToBeRemoved" })
local Sense = S.fresh "SecondNature/Core/Safety/Sense"
eq(events.count("OnContainerUpdate"), 0, "loading subscribes to nothing")
eq(events.count("OnObjectAdded"), 0, "loading subscribes to nothing (add)")
eq(Sense.armRevision(), 0, "the first reading is zero")
eq(events.count("OnContainerUpdate"), 1, "asked once, subscribed once")
events.fire("OnContainerUpdate")
events.fire("OnObjectAdded")
events.fire("OnObjectAboutToBeRemoved")
eq(Sense.armRevision(), 3, "each of the three events counts")
eq(events.count("OnContainerUpdate"), 1, "and asking again does not subscribe again")
print("PASS core/safety/sense")
