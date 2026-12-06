-- World/Access: the door or window on an edge, read live. Expected values are worked out by hand from the game's rules: a
-- window is a way through when it is open or broken and nothing is nailed over it; a door is open when it is; a lock is the
-- door's own or its key's; what a shut door has left to take is its health and its barricades' on either side, each by itself.
local S = (loadTest and loadTest("core/support.lua")) or assert(loadfile("tests/core/support.lua"))()
local eq, check = S.eq, S.check
local Access = S.fresh "SecondNature/Core/World/Access"

local function barricade(health) return { getHealth = function() return health end } end
local function door(opts)
    opts = opts or {}
    return { getHealth = function() return opts.health or 100 end, getBarricadeOnSameSquare = function() return opts.same end,
        getBarricadeOnOppositeSquare = function() return opts.opposite end, IsOpen = function() return opts.open == true end,
        isLocked = function() return opts.locked == true end, isLockedByKey = function() return opts.key == true end }
end
local function window(opts)
    local w = door(opts)
    w.isSmashed = function() return opts.smashed == true end
    w.isGlassRemoved = function() return opts.removed == true end
    w.isLockedByKey = nil
    return w
end

-- What a shut door has left: its own health and its barricades', each side by itself (the far one counts when the near is bare).
eq(Access.health(door({ health = 100 })), 100, "a bare door")
eq(Access.health(door({ health = 100, opposite = barricade(70) })), 170, "a barricade on the far side only")
eq(Access.health(door({ health = 100, same = barricade(30) })), 130, "a barricade on the near side only")
eq(Access.health(door({ health = 100, same = barricade(30), opposite = barricade(70) })), 200, "both sides")
eq(Access.health(door({ health = -5, same = barricade(-1), opposite = barricade(20) })), 20, "health below zero counts as none")

-- A door: open when it is; locked by its own lock or its key; barricaded either side.
local closed = Access.read(door(), "door")
check(not closed.open and not closed.locked and not closed.barricaded, "a plain shut door")
check(Access.read(door({ open = true }), "door").open, "an open door is open")
check(Access.read(door({ locked = true }), "door").locked, "locked by its lock")
check(Access.read(door({ key = true }), "door").locked, "locked by its key")
check(Access.read(door({ opposite = barricade(5) }), "door").barricaded, "barricaded from the far side")
-- A window is a way through when open or broken and not barricaded; a lock on a window is its own.
check(Access.read(window({ open = true }), "window").open, "an open window")
check(Access.read(window({ smashed = true }), "window").open, "a smashed window is a way through")
check(Access.read(window({ smashed = true, removed = true }), "window").broken, "glass removed is broken too")
check(not Access.read(window({ open = true, same = barricade(5) }), "window").open, "an open window with a barricade is no way through")
check(not Access.read(window({}), "window").open, "a shut window")
check(Access.read(window({ locked = true }), "window").locked, "a locked window")
check(not Access.read(window({}), "window").locked, "a window has no key lock")

-- Between two squares: the door first, then the window, then nothing.
local d, w = door(), window({})
local function square(spec) return { getDoorTo = function() return spec.door end, getWindowTo = function() return spec.window end,
    getX = function() return spec.x or 0 end, getY = function() return spec.y or 0 end } end
local obj, kind = Access.between(square({ door = d, window = w }), square({}))
check(obj == d and kind == "door", "a door wins")
obj, kind = Access.between(square({ window = w }), square({}))
check(obj == w and kind == "window", "a window")
eq(Access.between(square({}), square({})), nil, "an edge with neither")
eq(Access.between(nil, square({})), nil, "no square")

-- Where an entry is: the middle of the square inside and of the one outside.
local at = Access.at(square({ x = 4, y = 7 }), square({ x = 5, y = 7 }), d, "door")
eq(at.x, 4.5, "the middle of the inside square") eq(at.outX, 5.5, "and the outside one's") eq(at.y, 7.5, "on its row")
check(at.open == nil, "nothing is read from the door for where it is")
local entry = Access.entry(square({ x = 4, y = 7 }), square({ x = 5, y = 7 }), door({ health = 50, locked = true }), "door")
eq(entry.health, 50, "an entry has its health") check(entry.locked and not entry.open, "and its state")
-- The single facts, each read the way the game spells it for that kind of object, and false when an object cannot say.
check(Access.open({ isOpen = function() return true end }), "a thumpable door says isOpen")
check(Access.open({ IsOpen = function() return true end }), "a door says IsOpen")
check(not Access.open({}), "an object that cannot say is not open")
check(Access.barricaded({ isBarricaded = function() return true end }), "isBarricaded")
check(not Access.barricaded({}), "no barricade")
eq(Access.glass({ isSmashed = function() return false end }), nil, "whole glass")
eq(Access.glass({ isSmashed = function() return true end, isGlassRemoved = function() return false end }), "smashed", "glass in the frame")
eq(Access.glass({ isSmashed = function() return true end, isGlassRemoved = function() return true end }), "removed", "glass cleared")
check(Access.keyLocked({ isLockedByKey = function() return true end }) and not Access.keyLocked({}), "the key lock")
check(Access.permaLocked({ isPermaLocked = function() return true end }), "a perma lock")
check(Access.climbable({ canClimbThrough = function(_, who) return who == "me" end }, "me"), "climbable by the one it lets through")
check(not Access.climbable({}, "me"), "not climbable when it cannot say")
S.pass("core/world/access")
