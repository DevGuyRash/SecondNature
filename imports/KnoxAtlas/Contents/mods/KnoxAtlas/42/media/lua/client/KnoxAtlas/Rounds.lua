-- Which save round each file made from what the container memory found was last written complete in
-- (see docs/developing.md, "What is saved when"). Plain Lua, tested outside the game; Game writes the one
-- small file this is kept in ("rounds") and reads it back.
--
-- A save round has a number. The files made from what the container memory found (the sightings of other
-- players, the journal, the revisit counts) are written first, and the round's number is stamped on each
-- that was written whole, with the world hour its rows were taken at. The ledger that holds the stamps is
-- written next, saying also that the container memory is about to be written in this round, and the memory
-- last. So the memory on disk is never newer than a file unless that file's stamp is older than the memory's
-- round, and then the span it lacks is from its stamp's hour on: a stale file is known to be incomplete for
-- that gap, whatever stopped it (a crash, a disk that would not take it, a file this session cannot write).
-- A file that was clean when the round took its rows is as whole as one just written, and is stamped too.
local Util = require "KnoxAtlas/Util"
local Rounds = { memory = 0, memoryAt = 0, files = {}, known = false, dirty = false }

-- The files whose rows depend on what the memory found, in the order they are written.
Rounds.FILES = { "others", "journal", "revisit" }

function Rounds.reset()
    Rounds.memory, Rounds.memoryAt, Rounds.files, Rounds.known, Rounds.dirty = 0, 0, {}, false, false
end

local function stamp(f) return type(f) == "table" and Util.whole(f.r, 0, 1e9) and Util.num(f.at) end

-- For Store.load: a row that makes no sense is set aside, not dropped.
function Rounds.accept(row)
    if row.t ~= "rounds" or not Util.whole(row.memory, 0, 1e9) or type(row.files) ~= "table" then return nil end
    if row.memoryAt ~= nil and not Util.num(row.memoryAt) then return nil end
    for _, name in ipairs(Rounds.FILES) do
        if row.files[name] ~= nil and not stamp(row.files[name]) then return nil end
    end
    return row
end

-- What the file says becomes the state; a world without one has none (see Rounds.assume), which says nothing is
-- known stale.
function Rounds.load(rows)
    Rounds.reset()
    for _, row in ipairs(rows or {}) do
        if Rounds.accept(row) then
            Rounds.set(row)
            return
        end
    end
end

-- A world with no ledger file (one of 2.3.x, which has none): its files are taken to be whole up to `now`, the
-- round before every other (0), so a file the first round cannot write is older than the memory from now on,
-- and a stamp is on record for it.
function Rounds.assume(now)
    if Rounds.known then return end
    for _, name in ipairs(Rounds.FILES) do Rounds.files[name] = { r = 0, at = now } end
    Rounds.known = true
end

-- A ledger that was there and is not (unreadable, or gone): nothing says what the files hold. Each is taken as
-- older than the memory from the newest hour its own rows prove (`proof[name]`; none for a file not in `proof`,
-- which is not part of this world), to `to`, and the next round writes a ledger.
function Rounds.lost(proof, to)
    Rounds.reset()
    for _, name in ipairs(Rounds.FILES) do
        if proof[name] ~= nil then Rounds.files[name] = { r = 0, at = proof[name] } end
    end
    Rounds.memory, Rounds.memoryAt, Rounds.known, Rounds.dirty = 1, to or 0, true, true
end

-- A clock found earlier than a file's stamp: what is observed from `now` on is on an earlier timeline than the stamp
-- is on, so the file is whole only up to `now`. Carried by every ledger written from here, and by the markers, until
-- the file is written whole.
function Rounds.rollback(now)
    for _, f in pairs(Rounds.files) do
        if f.at > now then
            f.at = now
            Rounds.dirty = true
        end
    end
end

-- The state the row says (a row this version made, once it is on disk, or one read back).
function Rounds.set(row)
    local files = {}
    for _, name in ipairs(Rounds.FILES) do
        local f = row.files[name]
        if f then files[name] = { r = f.r, at = f.at } end
    end
    Rounds.memory, Rounds.memoryAt, Rounds.files, Rounds.known, Rounds.dirty = row.memory, row.memoryAt or 0, files, true, false
end

function Rounds.rows()
    if not Rounds.known then return {} end
    return { Rounds.row(Rounds.memory, {}, false, Rounds.memoryAt) }
end

-- The number of the next round: past every one on record.
function Rounds.next()
    local n = Rounds.memory
    for _, f in pairs(Rounds.files) do if f.r > n then n = f.r end end
    return n + 1
end

-- The ledger as a round would leave it: `stamped` is { name = { r, at } } for the files that round wrote whole
-- (or found clean), `memory` whether it is about to write the container memory. Nothing changes until the row
-- is on disk and Rounds.set is given it. `at` is the hour the round's rows were taken at, kept as the hour the
-- memory was written up to (the end of a gap), never earlier than the ledger already says: a clock that went back
-- does not shorten a span.
function Rounds.row(round, stamped, memory, at)
    local files = {}
    for _, name in ipairs(Rounds.FILES) do
        local f = stamped[name] or Rounds.files[name]
        if f then files[name] = { r = f.r, at = f.at } end
    end
    return { t = "rounds", memory = memory and round or Rounds.memory, memoryAt = memory and math.max(at or 0, Rounds.memoryAt) or Rounds.memoryAt, files = files }
end

-- The files the memory on disk is newer than, as { name, since, to }: those stamped in an earlier round than
-- its, the world hour their rows were taken at, and the hour the memory was last written up to. Not a file that
-- was never stamped.
function Rounds.stale()
    local out = {}
    if not Rounds.known then return out end
    for _, name in ipairs(Rounds.FILES) do
        local f = Rounds.files[name]
        if f and f.r < Rounds.memory then out[#out + 1] = { name = name, since = f.at, to = Rounds.memoryAt } end
    end
    return out
end

return Rounds
