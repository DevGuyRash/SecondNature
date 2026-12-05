-- Which save round each file made from what the container memory found was last written complete in. Plain Lua, tested
-- outside the game; the game adapter (Map/Game/Save) writes the one small file this is kept in ("rounds") and reads it
-- back (Map/Game/Load). The core Store gives each file two checked copies; this ledger is what keeps the files written
-- together consistent with one another.
--
-- A save round has a number. The files made from what the container memory found (the sightings of other
-- players, the journal, the revisit counts) are written first, and the round's number is stamped on each
-- that was written whole, with the world hour its rows were taken at. The ledger that holds the stamps is
-- written next, saying also that the container memory is about to be written in this round, and the memory
-- last. So the memory on disk is never newer than a file unless that file's stamp is older than the memory's
-- round, and then the span it lacks is from its stamp's hour on: a stale file is known to be incomplete for
-- that gap, whatever stopped it (a crash, a disk that would not take it, a file this session cannot write).
-- A file that was clean when the round took its rows is as whole as one just written, and is stamped too.
--
-- The memory is written as many files (a cell each) after the ledger, so a crash in the middle of it leaves cells of
-- this round beside cells of the last, and nothing in the cells says which. The ledger says it: `whole` is the last
-- round whose memory was written to the last cell (and `wholeAt` the hour it was written up to), set by a second
-- ledger written when the memory is done. A ledger that says `memory` is past `whole` was cut in the memory's own
-- write: how many cells are the new round is not known, and a load says so (`Rounds.partial`).
local Num = require "SecondNature/Core/Lang/Num"
local Rounds = { memory = 0, memoryAt = 0, whole = 0, wholeAt = 0, pending = nil, pendingAt = 0, files = {}, known = false, dirty = false }

-- The files whose rows depend on what the memory found, in the order they are written.
Rounds.FILES = { "others", "journal", "revisit" }

function Rounds.reset()
    Rounds.memory, Rounds.memoryAt, Rounds.whole, Rounds.wholeAt, Rounds.files, Rounds.known, Rounds.dirty, Rounds.pending, Rounds.pendingAt = 0, 0, 0, 0, {}, false, false, nil, 0
end

local function stamp(f) return type(f) == "table" and Num.integer(f.r, 0, 1e9) and Num.finite(f.at) end

-- For Files.load: a row that makes no sense is set aside, not dropped.
function Rounds.accept(row)
    if row.t ~= "rounds" or not Num.integer(row.memory, 0, 1e9) or type(row.files) ~= "table" then return nil end
    if row.memoryAt ~= nil and not Num.finite(row.memoryAt) then return nil end
    -- Written by a version that records a memory cut short; one before it has neither.
    if row.whole ~= nil and not (Num.integer(row.whole, 0, 1e9) and row.whole <= row.memory) then return nil end
    if row.wholeAt ~= nil and not Num.finite(row.wholeAt) then return nil end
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

-- A world with no ledger file yet (nothing was written whole before): its files are taken to be whole up to `now`, the
-- round before every other (0), so a file the first round cannot write is older than the memory from now on,
-- and a stamp is on record for it.
function Rounds.assume(now)
    if Rounds.known then return end
    for _, name in ipairs(Rounds.FILES) do Rounds.files[name] = { r = 0, at = now } end
    Rounds.whole, Rounds.wholeAt = Rounds.memory, now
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
    -- What the cells hold is not known either way; taken as one write of them.
    Rounds.whole, Rounds.wholeAt = 1, to or 0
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
    -- A ledger from before the memory's write was recorded says the memory whole, as it always did.
    Rounds.whole, Rounds.wholeAt = row.whole or row.memory, row.wholeAt or (row.whole == nil and row.memoryAt) or 0
    -- A recovery waits for a ledger that says the memory whole (`Rounds.recover`): until one is on disk the next ledger is due.
    if Rounds.pending and Rounds.whole >= Rounds.pending then Rounds.pending = nil end
    Rounds.dirty = Rounds.pending ~= nil
end

function Rounds.rows()
    if not Rounds.known then return {} end
    return { Rounds.row(Rounds.memory, {}, false, Rounds.memoryAt) }
end

-- The ledger once the memory of the round the ledger says it is writing is on disk to the last cell: `whole` catches
-- up with `memory`. Nothing changes until the row is on disk and Rounds.set is given it.
function Rounds.finished()
    local row = Rounds.row(Rounds.memory, {}, false, Rounds.memoryAt)
    -- Not while a recovery waits for its journal: that says the span, and this ledger would end it.
    if not Rounds.pending then row.whole, row.wholeAt = Rounds.memory, Rounds.memoryAt end
    return row
end

-- The memory in this session is whole (nothing of it waits to be written, or a ledger could not say so): the next ledger
-- written says it whole.
function Rounds.settle()
    Rounds.dirty = true
    if not Rounds.pending then Rounds.whole, Rounds.wholeAt = Rounds.memory, Rounds.memoryAt end
end

-- A load found the memory cut short (`Rounds.partial`) and has put the span in the journal; what the cells hold is what the
-- memory is from here. That is not said to the ledger until the journal that holds the gap is on disk: a round's ledger says
-- the memory whole only when that round wrote the journal whole (`Rounds.row`), so a journal that failed to write leaves the
-- ledger saying cut short and the next load says the gap again.
-- It ends at the round and the hour that were found cut short (not at whatever round the memory is by then: a later one may
-- not have finished); a later round is whole only by its own second ledger.
function Rounds.recover() Rounds.pending, Rounds.pendingAt, Rounds.dirty = Rounds.memory, Rounds.memoryAt, true end

-- Whether the memory on disk was cut in its own write: as { since, to, from, round }, the hour of the last memory
-- written to its last cell and the hour the round that was cut took its rows at, the round that was whole and the
-- round that was cut. How many of the cells are the new round is not known. nil when the ledger says the memory whole.
function Rounds.partial()
    if not Rounds.known or Rounds.whole >= Rounds.memory or Rounds.pending then return nil end
    return { since = Rounds.wholeAt, to = Rounds.memoryAt, from = Rounds.whole, round = Rounds.memory }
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
-- does not shorten a span. `whole` is what the ledger already says of the memory: the round just begun is not whole
-- until `Rounds.finished`.
function Rounds.row(round, stamped, memory, at)
    local files = {}
    for _, name in ipairs(Rounds.FILES) do
        local f = stamped[name] or Rounds.files[name]
        if f then files[name] = { r = f.r, at = f.at } end
    end
    local whole, wholeAt = Rounds.whole, Rounds.wholeAt
    -- A recovery ends with the round that wrote the journal holding its gap: the cells are what the memory is.
    local journal = stamped.journal
    if Rounds.pending and journal and journal.r == round then whole, wholeAt = Rounds.pending, Rounds.pendingAt end
    return { t = "rounds", memory = memory and round or Rounds.memory, memoryAt = memory and math.max(at or 0, Rounds.memoryAt) or Rounds.memoryAt, files = files,
        whole = whole, wholeAt = wholeAt }
end

-- The files the memory on disk is newer than, as { name, since, to }: those stamped in an earlier round than
-- its, the world hour their rows were taken at, and the hour the memory was last written up to. Not a file that
-- was never stamped.
function Rounds.stale()
    local out = {}
    if not Rounds.known then return out end
    for _, name in ipairs(Rounds.FILES) do
        local f = Rounds.files[name]
        if f and f.r < Rounds.memory then out[#out + 1] = { name = name, since = f.at, to = Rounds.memoryAt, r = f.r } end
    end
    return out
end

return Rounds
