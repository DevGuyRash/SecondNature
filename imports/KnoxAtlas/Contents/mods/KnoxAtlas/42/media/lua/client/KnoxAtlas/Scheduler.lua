local JobBoundary=require "KnoxAtlas/JobBoundary"
local Scheduler = {}
Scheduler.__index = Scheduler

function Scheduler.job(key,priority,signature,work)
    local cancelled=false
    local budget=1
    local frameBudget
    local spent=0
    local report=0
    local thread=JobBoundary.create(function()
        return work(function(progress)
            if progress~=nil then report=progress end
            spent=spent+1
            if spent>=budget or frameBudget and frameBudget.clock()>=frameBudget.deadline then coroutine.yield(report) end
        end,function() return frameBudget end)
    end)
    return {key=key,priority=priority,signature=signature,
        cancel=function() cancelled=true end,
        step=function(maxOps,limit)
            if cancelled then return {done=true,error="Cancelled"} end
            budget=math.max(1,maxOps or 64); frameBudget=limit; spent=0
            local ok,result=JobBoundary.resume(thread)
            if not ok then return {done=true,error=tostring(result)} end
            if coroutine.status(thread)=="dead" then return {done=true,progress=1,result=result} end
            if result==nil then result=report end
            if type(result)~="table" then return {done=false,progress=type(result)=="number" and result or 0} end
            local update={done=false}
            for name,value in pairs(result) do update[name]=value end
            return update
        end}
end

function Scheduler.new(clock)
    return setmetatable({clock=clock, jobs={}, order=0, round=0, completed=0, failed=0, lastMs=0}, Scheduler)
end

function Scheduler:cancel(key)
    for i=#self.jobs,1,-1 do
        local item=self.jobs[i]
        if item.job.key==key then
            if item.job.cancel then pcall(item.job.cancel) end
            table.remove(self.jobs,i)
        end
    end
end

function Scheduler:submit(job, completed, progressed)
    assert(type(job)=="table" and type(job.step)=="function" and job.key, "invalid Atlas job")
    self:cancel(job.key)
    self.order=self.order+1
    self.jobs[#self.jobs+1]={job=job, completed=completed, progressed=progressed, order=self.order, lastRound=self.round, progress=0}
    table.sort(self.jobs,function(a,b)
        if (a.job.priority or 5)==(b.job.priority or 5) then return a.order<b.order end
        return (a.job.priority or 5)<(b.job.priority or 5)
    end)
end

function Scheduler:prioritize(key,priority)
    for _,item in ipairs(self.jobs) do
        if item.job.key==key then
            item.job.priority=priority
            table.sort(self.jobs,function(a,b)
                if (a.job.priority or 5)==(b.job.priority or 5) then return a.order<b.order end
                return (a.job.priority or 5)<(b.job.priority or 5)
            end)
            return true
        end
    end
    return false
end

function Scheduler:tick(maxMs,maxOps)
    local start=self.clock()
    local frameBudget={clock=self.clock,deadline=start+(maxMs or 1)}
    local remaining=math.max(1,maxOps or 128)
    local backgroundServed=false
    local fairServed=false
    self.round=self.round+1
    while #self.jobs>0 and remaining>0 do
        local selected=1
        local urgent=(self.jobs[1].job.priority or 5)<4
        if not urgent or self.round%4==0 and not backgroundServed then
            local oldest
            for index,candidate in ipairs(self.jobs) do
                if (candidate.job.priority or 5)>=4 and (not oldest or candidate.order<self.jobs[oldest].order) then oldest=index end
            end
            selected=oldest or selected
        end
        if not fairServed then
            local oldest
            for index,candidate in ipairs(self.jobs) do
                if self.round-candidate.lastRound>=4 and (not oldest
                    or candidate.lastRound<self.jobs[oldest].lastRound
                    or candidate.lastRound==self.jobs[oldest].lastRound and candidate.order<self.jobs[oldest].order) then
                    oldest=index
                end
            end
            if oldest then selected=oldest; fairServed=true end
        end
        local item=self.jobs[selected]
        item.lastRound=self.round
        if (item.job.priority or 5)>=4 then backgroundServed=true end
        local slice=math.min(remaining,math.max(1,item.job.stepBudget or 64))
        local ok,result=pcall(item.job.step,slice,frameBudget)
        remaining=remaining-slice
        if not ok then result={done=true,error=tostring(result)} end
        if type(result)~="table" then result={done=true,error="Job returned no progress record"} end
        item.progress=result.progress or item.progress
        item.report=result
        if result.done then
            table.remove(self.jobs,selected)
            if result.error then self.failed=self.failed+1 else self.completed=self.completed+1 end
            if item.completed then
                local applied,failure=pcall(item.completed,result.result,result.error)
                if not applied then
                    self.failed=self.failed+1
                    print("KnoxAtlas job publication failed: "..tostring(failure))
                end
            end
        else
            if item.progressed then
                local applied,failure=pcall(item.progressed,result.result,result)
                if not applied then self.failed=self.failed+1; print("KnoxAtlas progress publication failed: "..tostring(failure)) end
            end
            self.order=self.order+1; item.order=self.order
            table.sort(self.jobs,function(a,b)
                if (a.job.priority or 5)==(b.job.priority or 5) then return a.order<b.order end
                return (a.job.priority or 5)<(b.job.priority or 5)
            end)
        end
        if self.clock()>=frameBudget.deadline then break end
    end
    self.lastMs=math.max(0,self.clock()-start)
end

function Scheduler:status()
    local queued={}
    for _,item in ipairs(self.jobs) do
        local entry={key=item.job.key,progress=item.progress,priority=item.job.priority or 5}
        for _,name in ipairs({"phase","domain","processed","total","records","relations","building","buildings"}) do
            entry[name]=item.report and item.report[name]
        end
        queued[#queued+1]=entry
    end
    return {queued=queued,completed=self.completed,failed=self.failed,lastMs=self.lastMs}
end

function Scheduler:shutdown()
    while #self.jobs>0 do self:cancel(self.jobs[1].job.key) end
end

return Scheduler
