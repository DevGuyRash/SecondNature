local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local disk = S.game()
local clock = S.clock(1000000)
local events = S.events({"OnPlayerUpdate", "OnSave", "OnMainMenuEnter", "OnDisconnect"})
local Owner = require "SecondNature/Core/Data/Owner"
local Hooks = require "SecondNature/Core/Runtime/Hooks"
local history = require "SecondNature/Defense/KillHistory"
local seats = {}
function getSpecificPlayer(i) return seats[i] end
local world = "A"
function Owner.world() return world end
function Owner.player(p) return p.key end
local function join(slot, name, kills)
    local p = {key = name}
    function p:getPlayerNum() return slot end
    function p:isLocalPlayer() return true end
    function p:getZombieKills() return self.kills end
    function p:update(n)
        self.kills = n
        events.fire("OnPlayerUpdate", self)
    end
    seats[slot] = p
    p:update(kills)
    return p
end

history.install()
history.install()
S.eq(events.count("OnPlayerUpdate"), 1)
local a, b = join(0, "Alice", 40), join(1, "Bo", 22)
S.eq(history.summary(a).session, 0, "joining does not claim previous kills")
a:update(42)
a:update(42)
a:update(43)
b:update(23)
clock.ms = 1060000
a:update(44)
S.eq(history.summary(a).streak, 4)
S.eq(history.summary(b).session, 1)
S.eq(history.count(a, 1000, 1000), 3)
clock.ms = 1121000
S.eq(history.summary(a).streak, 0)
S.eq(history.summary(a).fight, 4)
a:update(46)
S.eq(history.summary(a).fight, 2)
local fights = history.fights(a, 5)
S.eq(#fights, 2)
S.eq(fights[1].count, 2)
S.eq(fights[2].count, 4)
S.eq(fights[2].minutesAgo, 1)
S.eq(history.summary(a, 2).custom, 3)
clock.ms = 2800000
S.eq(history.summary(a).halfHour, 3)
S.eq(history.summary(a).session, 6)
events.fire("OnDisconnect")
a = join(0, "Alice", 46)
S.eq(history.summary(a).session, 0)
S.eq(history.summary(a).day, 6)
clock.ms = 87400000
S.eq(history.summary(a).day, 3)
clock.ms = 605800000
S.eq(history.summary(a).week, 3)
clock.ms = 606000000
S.eq(history.summary(a).week, 0)
S.eq(history.summary(a).total, 6)
world = nil
local c = join(0, "Cara", 8)
c:update(9)
world = "B"
clock.ms = clock.ms + 6000
c:update(9)
for i = 1, 130 do
    clock.ms = clock.ms + 1000
    c:update(9 + i)
end
events.fire("OnSave")
events.fire("OnMainMenuEnter")
c = join(0, "Cara", 139)
c:update(139)
S.eq(history.summary(c).total, 131, "saves include kills before the world key settled and across pages")
S.eq(history.summary(c, 1).custom, 60)
S.eq(history.summary(c).session, 0)
local other = join(0, "Alice", 2)
S.eq(history.summary(other).total, 0, "different world")
c:update(144)
other:update(3)
S.eq(history.summary(other).session, 1, "stale seat cannot take the new session")
Hooks.off("defense")
S.eq(events.count("OnPlayerUpdate"), 0)
S.eq(events.count("OnSave"), 0)
S.check(disk.opens > 0, "history was written through the game file API")
S.pass("defense/kill_history")
