-- World/Access: the doors and windows between squares, read live, and the entries of a room or a building. Nothing is kept: a
-- door's state is asked of the door each time, since a zombie, a survivor or another player may have changed it. (Map keeps its
-- own record of the ways in it has seen, as `seen` records: Map/Access. What it records is what the player saw by looking, so it
-- reads no lock; the state here includes the lock, which the survivor learns by trying and the game holds for the loaded door.)
--
--   Access.door(a, b)          -> the door on the edge between two squares, or nil
--   Access.locked(object)      -> whether it is locked, by its own lock or by a key (a window has no key: only its own lock)
--   Access.between(a, b)       -> object, kind: the door ("door") or the window ("window") on the edge between two squares, or nil
--   Access.open, keyLocked, permaLocked, barricaded, glass, climbable: the single facts, each false when the object cannot say
--   Access.read(object, kind) -> { kind, obj, open, locked, barricaded, broken, permaLocked }: `open` is a door that is open, or a window
--                                that is open or broken and not barricaded (a way through now); `locked` is a door locked, or
--                                locked by a key, or a window locked
--   Access.health(object)      -> what a shut door or window has left to take before it gives: its own health and, ahead of it,
--                                its barricades' on either side (the thumps go to a barricade first)
--   Access.at(square, other, object, kind) -> where an entry is: { kind, obj, x, y (the middle of the square inside), outX, outY
--                                (the one outside) }, nothing read from the object
--   Access.entry(square, other, object, kind[, state]) -> Access.at, with the object read (`state`, when it was read already) and
--                                its health
--   Access.entries(from, to, z, opts) -> out, missing, openings: every way between a square of a building and one outside it in the
--                                box from {x0, y0} to {x1, y1} on floor z (`opts.building`: only that building's; `opts.pause`:
--                                called between squares; `opts.make(entry, square, other)`: the entry to keep). The entries are
--                                Access.at's: where each is, and nothing read from it (a plan asks for many; the one who needs a
--                                state reads it). `missing` is how many
--                                squares this client has not loaded (above the ground, air is not missing), and `openings` the ways
--                                in with nothing in them to shut (an archway, a gap, a low fence)
local Safe = require "SecondNature/Core/Lang/Safe"
local Access = {}

-- (Plain calls, not Safe's: a caller that must survive a missing square or a failing game call wraps the call itself, and the
-- planner reads these inside a coroutine that yields between squares, where no protected call may stand over a yield.)
function Access.door(a, b)
    if not a or not b then return nil end
    return a:getDoorTo(b)
end

-- Locked as the game holds it for the loaded door (the survivor learns it only by trying).
function Access.locked(object)
    return Safe.call(object, "isLocked") == true or Safe.call(object, "isLockedByKey") == true
end

function Access.between(a, b)
    local door = Access.door(a, b)
    if door then return door, "door" end
    if not a or not b then return nil end
    local window = a:getWindowTo(b)
    if window then return window, "window" end
    return nil
end

-- One reading of each fact, tolerant of an object that lacks the method (a thumpable door, a window frame, a double): a fact
-- the object cannot give is false.
function Access.open(object)
    if Safe.call(object, "IsOpen") == true then return true end
    return Safe.call(object, "isOpen") == true
end

function Access.keyLocked(object) return Safe.call(object, "isLockedByKey") == true end

function Access.permaLocked(object) return Safe.call(object, "isPermaLocked") == true end

-- A barricade on either side, or the object saying it is barricaded.
function Access.barricaded(object)
    if Safe.call(object, "isBarricaded") == true then return true end
    return (Safe.call(object, "getBarricadeOnSameSquare") or Safe.call(object, "getBarricadeOnOppositeSquare")) and true or false
end

-- A window's glass: nil whole, "smashed" with the glass in the frame, "removed" with it cleared.
function Access.glass(window)
    if Safe.call(window, "isSmashed") ~= true then return nil end
    return Safe.call(window, "isGlassRemoved") == true and "removed" or "smashed"
end

-- Whether the character can climb through it (a window, a window frame, a low fence).
function Access.climbable(object, character) return Safe.call(object, "canClimbThrough", character) == true end

function Access.health(object)
    local health = math.max(0, object:getHealth())
    -- (Each side by itself: a barricade on the far side counts when there is none on the near one.)
    local near, far = object:getBarricadeOnSameSquare(), object:getBarricadeOnOppositeSquare()
    if near then health = health + math.max(0, near:getHealth()) end
    if far then health = health + math.max(0, far:getHealth()) end
    return health
end

function Access.read(object, kind)
    local door = kind == "door"
    local barricaded = Access.barricaded(object)
    local broken = not door and Access.glass(object) ~= nil
    local open
    if door then open = Access.open(object) else open = not barricaded and (Access.open(object) or broken) end
    return { kind = kind, obj = object, open = open, locked = Access.locked(object), barricaded = barricaded, broken = broken,
        permaLocked = Access.permaLocked(object) }
end

function Access.at(square, other, object, kind)
    return { kind = kind, obj = object, x = square:getX() + 0.5, y = square:getY() + 0.5,
        outX = other:getX() + 0.5, outY = other:getY() + 0.5 }
end

function Access.entry(square, other, object, kind, state)
    local entry = Access.at(square, other, object, kind)
    for field, value in pairs(state or Access.read(object, kind)) do entry[field] = value end
    entry.health = Access.health(object)
    return entry
end

local sides
function Access.entries(from, to, z, opts)
    opts = opts or {}
    local out, seen, missing, openings = opts.out or {}, {}, 0, 0
    for y = from.y, to.y do
        for x = from.x, to.x do
            if opts.pause then opts.pause() end
            local sq = getCell():getGridSquare(x, y, z)
            -- (Above the ground a square may simply be air; one the ground floor lacks is one this client has not loaded.)
            if not sq and (z == 0 or not getCell():getGridSquare(x, y, 0)) then missing = missing + 1 end
            if sq and sq:getBuilding() and (not opts.building or sq:getBuilding() == opts.building) then
                sides = sides or { IsoDirections.N, IsoDirections.S, IsoDirections.E, IsoDirections.W }
                for _, dir in ipairs(sides) do
                    local other = sq:getAdjacentSquare(dir)
                    if other and not other:getBuilding() then
                        local object, kind = Access.between(sq, other)
                        if object and not seen[object] then
                            seen[object] = true
                            local entry = Access.at(sq, other, object, kind)
                            out[#out + 1] = opts.make and opts.make(entry, sq, other) or entry
                        elseif not object and other:TreatAsSolidFloor() and (not sq:isBlockedTo(other) or sq:getHoppableTo(other)) then
                            openings = openings + 1
                        end
                    end
                end
            end
        end
    end
    return out, missing, openings
end

return Access
