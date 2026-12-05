-- Game-boundary doubles for the Body suites. A player answers the IsoPlayer calls the Body services make (a missing
-- method is nil, as a Lua call on a table lacks it; the engine clears the force flags every frame, as IsoPlayer does
-- from its input state, measured in Movement.lua's notes), a Java Integer is a value only tostring can read, and the
-- action queue follows the installed game's ISTimedActionQueue (client/TimedActions/ISTimedActionQueue.lua).
local D = {}

-- A Java Integer in Kahlua: userdata that tonumber() rejects but tostring() prints.
function D.int(n) return setmetatable({}, { __tostring = function() return tostring(n) end }) end

function D.square(z) return { z = z or 0, getZ = function(self) return self.z end } end

local FLAGS = { "isDead", "isAsleep", "isAiming", "pressedAim", "isAttacking", "isShoving", "isPerformingShoveAnimation",
    "isRunning", "isSprinting", "isClimbing", "isbFalling", "isKnockedDown", "isPerformingGrappleAnimation",
    "isSitOnGround", "isSittingOnFurniture", "isSitting", "isResting", "isDraggingCorpse", "isPlayerMoving" }

-- opts: num, localPlayer (default true), square (default a square), pad (joypad id), vehicle
function D.player(opts)
    opts = opts or {}
    local p = { s = { moving = false, autoWalk = false, forceRun = false, forceSprint = false, forceAim = false,
        sneaking = false, writes = 0, native = nil } }
    local s = p.s
    for key, value in pairs(opts.flags or {}) do s[key] = value end
    function p:getPlayerNum() return D.int(opts.num or 0) end
    function p:isLocalPlayer() return opts.localPlayer ~= false end
    function p:getCurrentSquare() if opts.noSquare then return nil end return s.square or D.square(0) end
    function p:getInventory() return s.inventory end
    function p:getVehicle() return s.vehicle end
    function p:getJoypadBind() return D.int(opts.pad or -1) end
    function p:pressedMovement(ignoreCooldown) return s.moving end
    for _, name in ipairs(FLAGS) do
        p[name] = function() return s[name] == true end
    end
    function p:setAutoWalk(v) s.autoWalk = v; s.writes = s.writes + 1 end
    -- IsoPlayer takes the vector as a screen-relative input and maps it to the world direction while auto-walking:
    -- world.x = in.y + in.x, world.y = in.y - in.x (zombie.characters.IsoPlayer, from the bytecode).
    function p:setAutoWalkDirection(v)
        s.input = { v.x, v.y }
        local wx, wy = v.y + v.x, v.y - v.x
        local size = math.sqrt(wx * wx + wy * wy)
        s.heading = size > 0 and { wx / size, wy / size } or { 0, 0 }
        s.writes = s.writes + 1
    end
    function p:setForceRun(v) s.forceRun = v; s.writes = s.writes + 1 end
    function p:setForceSprint(v) s.forceSprint = v; s.writes = s.writes + 1 end
    function p:setForceAim(v) s.forceAim = v; s.writes = s.writes + 1 end
    function p:setSneaking(v) s.sneaking = v; s.writes = s.writes + 1 end
    function p:isSneaking() return s.sneaking end
    -- IsoPlayer resets run, sprint and aim from its input state each frame.
    function p:frame() s.forceRun, s.forceSprint, s.forceAim = false, false, false end
    -- The engine's native action stack.
    function p:StartAction(a) s.native = a; a.lua:start() end
    -- A native action that is started gets stop; one still waiting to start gets interruptWaitToStart, and no stop.
    function p:StopAllActionQueue()
        local native = s.native
        if native and native.lua then
            if native.started == false then native.lua:interruptWaitToStart() else native.lua:stop() end
        end
        s.native = s.afterClear
    end
    function p:getCharacterActions()
        return { contains = function(_, a) return a ~= nil and a == s.native end,
            isEmpty = function() return s.native == nil end, size = function() return s.native and 1 or 0 end }
    end
    function p:hasTimedActions() return s.native ~= nil end
    function p:setIsFarming() end
    function p:setTimedActionToRetrigger() end
    function p:getTimedActionToRetrigger() return nil end
    function p:getCurrentState() return {} end
    return p
end

-- Vector2 as the game's: a mutable pair.
function D.vector2()
    Vector2 = { new = function(x, y)
        local v = { x = x, y = y }
        function v:set(a, b) self.x, self.y = a, b end
        return v
    end }
end

-- The stock queue and base action, ported from the installed game's Lua (their order of events), for the suites that
-- do not load the real files. Returns the base action class.
function D.stockQueue()
    instanceof = function() return false end
    table.wipe = table.wipe or function(t) for k in pairs(t) do t[k] = nil end end
    local Q = {}
    Q.__index = Q
    ISTimedActionQueue = Q
    Q.queues = {}
    function Q:addToQueue(action)
        local count = #self.queue
        table.insert(self.queue, action)
        if count == 0 then self.current = action; action:begin() end
    end
    function Q:indexOf(action)
        for i, v in ipairs(self.queue) do if v == action then return i end end
        return -1
    end
    function Q:removeFromQueue(action)
        local i = self:indexOf(action)
        if i ~= -1 then table.remove(self.queue, i) end
    end
    function Q:isCurrentActionAddingOtherActions()
        local current = self.queue[1]
        return current ~= nil and current._isAddingActions and tonumber(current._numAddedActions) ~= nil
    end
    function Q:cancelQueue()
        for i = 1, #self.queue do
            if not self.queue[i]:isStarted() then self.queue[i]:forceCancel() end
        end
    end
    function Q:clearQueue()
        if self:isCurrentActionAddingOtherActions() then
            local current = self.queue[1]
            for _ = 1, current._numAddedActions do
                self.queue[2]:forceCancel()
                table.remove(self.queue, 2)
            end
            current._numAddedActions = 0
            return
        end
        self:cancelQueue()
        table.wipe(self.queue)
    end
    function Q:resetQueue()
        self:cancelQueue()
        table.wipe(self.queue)
        self.current = nil
    end
    function Q:onCompleted(action)
        self:removeFromQueue(action)
        self.current = self.queue[1]
        if self.current then
            if self.current:isValidStart() then self.current:begin()
            else self:resetQueue() end
        end
    end
    function Q.getTimedActionQueue(character)
        local queue = Q.queues[character]
        if not queue then
            queue = setmetatable({ character = character, queue = {} }, Q)
            Q.queues[character] = queue
        end
        return queue
    end
    function Q.add(action)
        if action.ignoreAction then return end
        local queue = Q.getTimedActionQueue(action.character)
        if queue:isCurrentActionAddingOtherActions() then
            local current = queue.queue[1]
            table.insert(queue.queue, 2 + current._numAddedActions, action)
            current._numAddedActions = current._numAddedActions + 1
            return queue
        end
        queue:addToQueue(action)
        return queue
    end
    function Q.addAfter(previous, action)
        local queue = Q.getTimedActionQueue(action.character)
        local i = queue:indexOf(previous)
        if i ~= -1 then table.insert(queue.queue, i + 1, action); return queue, action end
    end
    function Q.clear(character)
        local queue = Q.getTimedActionQueue(character)
        if not queue:isCurrentActionAddingOtherActions() then character:StopAllActionQueue() end
        queue:clearQueue()
        return queue
    end
    function Q.hasAction(action)
        local queue = Q.queues[action.character]
        return queue ~= nil and queue:indexOf(action) ~= -1
    end
    function Q.isPlayerDoingAction(character)
        return not character:getCharacterActions():isEmpty()
    end
    local Base = {}
    Base.__index = Base
    function Base.new(character, maxTime)
        return setmetatable({ character = character, maxTime = maxTime or 100 }, Base)
    end
    function Base:isValidStart() return true end
    function Base:isStarted() return self.action ~= nil and self.action.started == true end
    function Base:forceCancel() self.cancelled = (self.cancelled or 0) + 1 end
    function Base:forceStop() self.action.lua:stop() end
    function Base:interruptWaitToStart() end
    function Base:begin()
        self.action = { lua = self, started = not self.waiting }
        self.character:StartAction(self.action)
    end
    function Base:start() end
    function Base:stop()
        ISTimedActionQueue.getTimedActionQueue(self.character):resetQueue()
    end
    function Base:perform()
        self.character.s.native = nil
        ISTimedActionQueue.getTimedActionQueue(self.character):onCompleted(self)
    end
    function Base:adjustMaxTime(maxTime) return maxTime end

    -- ISInventoryTransferAction's merge (client/TimedActions/ISInventoryTransferAction.lua): at perform the head
    -- takes every following transfer with the same containers into its list, removes it from the queue and wipes it.
    local Transfer = setmetatable({ Type = "ISInventoryTransferAction" }, { __index = Base })
    Transfer.__index = Transfer
    function Transfer.new(character, item, src, dest)
        local o = Base.new(character)
        o.item, o.srcContainer, o.destContainer, o.queueList = item, src, dest, { item }
        return setmetatable(o, Transfer)
    end
    function Transfer:canMergeAction(action)
        if not action then return false end
        if action.Type ~= self.Type then return false end
        if action.srcContainer ~= self.srcContainer then return false end
        if action.destContainer ~= self.destContainer then return false end
        if action.onCompleteFunc or self.onCompleteFunc then return false end
        return true
    end
    function Transfer:checkQueueList()
        local queue = ISTimedActionQueue.getTimedActionQueue(self.character)
        local at = queue:indexOf(self)
        if at == -1 then return end
        local index = at + 1
        while index <= #queue.queue do
            local action = queue.queue[index]
            if not self:canMergeAction(action) then break end
            self.queueList[#self.queueList + 1] = action.item
            table.remove(queue.queue, index)
            table.wipe(action)
        end
    end
    function Transfer:perform()
        self:checkQueueList()
        if self.onCompleteFunc then self.onCompleteFunc() end
        Base.perform(self)
    end
    Base.Transfer = Transfer
    return Base
end

return D
