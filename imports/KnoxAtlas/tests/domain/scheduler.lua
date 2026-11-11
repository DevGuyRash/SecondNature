if package and debug then
    local source=debug.getinfo(1,"S").source:sub(2)
    local root=source:match("^(.*)/tests/domain/scheduler%.lua$") or "."
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end

local Scheduler=require "KnoxAtlas/Scheduler"
local passed=0
local function check(name,work)
    work(); passed=passed+1; print("PASS "..name)
end
local function persistent(key,priority,counts)
    return {key=key,priority=priority,stepBudget=1,step=function()
        counts[key]=(counts[key] or 0)+1
        return {done=false,progress=0}
    end}
end

check("background priorities share every available slice",function()
    local counts={}
    local scheduler=Scheduler.new(function() return 0 end)
    for priority=4,6 do scheduler:submit(persistent("background"..priority,priority,counts)) end
    for _=1,12 do scheduler:tick(1,1) end
    for priority=4,6 do assert(counts["background"..priority]==4,"each background job must receive four of twelve slices") end
end)

check("continuous interactive work retains bounded background service",function()
    local counts={}
    local scheduler=Scheduler.new(function() return 0 end)
    scheduler:submit(persistent("query",1,counts))
    scheduler:submit(persistent("save",4,counts))
    scheduler:submit(persistent("catalog",5,counts))
    for _=1,8 do scheduler:tick(1,2) end
    assert(counts.query>counts.save+counts.catalog,"interactive work receives most available slices")
    assert(counts.save>=1 and counts.catalog>=1,"both background jobs receive service during continuous interaction")
    local saves,catalogs=counts.save,counts.catalog
    scheduler:cancel("query")
    for _=1,4 do scheduler:tick(1,1) end
    assert(counts.save-saves==2 and counts.catalog-catalogs==2,"background-only work resumes equal service immediately")
end)

check("every priority advances while higher-priority work remains continuous",function()
    local counts,last={},{}
    local round=0
    local scheduler=Scheduler.new(function() return 0 end)
    for priority=1,6 do
        local key="priority"..priority
        local job=persistent(key,priority,counts)
        local step=job.step
        job.step=function(...)
            assert(round-(last[key] or 0)<=4+6,"no queued priority can exceed the aging bound")
            last[key]=round
            return step(...)
        end
        scheduler:submit(job)
    end
    for tick=1,120 do round=tick; scheduler:tick(1,1) end
    for priority=1,6 do
        local key="priority"..priority
        assert(counts[key]>=10 and round-last[key]<=4+6,"each continuous producer receives bounded service")
    end
end)

check("priority one work preempts priority two and cancellation removes stale publication",function()
    local counts,published,cancelled={},0,false
    local scheduler=Scheduler.new(function() return 0 end)
    scheduler:submit(persistent("query",2,counts))
    local urgent=persistent("urgent",1,counts)
    urgent.cancel=function() cancelled=true end
    scheduler:submit(urgent,function() published=published+1 end)
    scheduler:tick(1,1)
    assert(counts.urgent==1 and not counts.query,"the highest interactive priority runs first")
    scheduler:cancel("urgent")
    scheduler:tick(1,1)
    assert(cancelled and counts.query==1 and published==0,"cancelled work cannot publish later")
    local old=Scheduler.job("replace",1,"old",function(pulse) pulse(); return "old" end)
    scheduler:submit(old,function() published=published+1 end)
    scheduler:tick(1,1)
    scheduler:submit(Scheduler.job("replace",1,"new",function() return "new" end),function(value)
        assert(value=="new"); published=published+1
    end)
    scheduler:tick(1,1)
    assert(published==1,"replacement publishes exactly the latest result")
    assert(old.step(1).error=="Cancelled","replaced coroutine remains cancelled")
end)

check("a frame deadline bounds a large coroutine operation allowance",function()
    local now,operations,completed=0,0,false
    local scheduler=Scheduler.new(function() return now end)
    local job=Scheduler.job("native",5,"deadline",function(pulse)
        for i=1,20 do
            operations=operations+1; now=now+0.3
            pulse({phase="rooms",processed=i,total=20,progress=i/20,records=i,relations=i-1})
        end
        return "complete"
    end)
    job.stepBudget=1000
    scheduler:submit(job,function(value,failure) assert(value=="complete" and not failure); completed=true end)
    scheduler:tick(1,1000)
    assert(operations==4,"four 0.3 ms operations cross the 1 ms deadline")
    assert(scheduler.lastMs<=1.3,"overshoot is bounded by one indivisible operation")
    local status=scheduler:status().queued[1]
    assert(status.phase=="rooms" and status.processed==4 and status.total==20 and status.progress==0.2)
    assert(status.records==4 and status.relations==3,"diagnostics retain producer counts")
    for _=1,20 do if completed then break end; scheduler:tick(1,1000) end
    assert(completed and operations==20,"deadline yields do not discard work")
end)

check("empty checkpoints preserve progress and an expired deadline still advances",function()
    local operations=0
    local job=Scheduler.job("progress",5,"progress",function(pulse)
        pulse({phase="linking",processed=7,progress=0.25})
        operations=operations+1; coroutine.yield()
        operations=operations+1; pulse()
        return operations
    end)
    local budget={clock=function() return 10 end,deadline=9}
    local first=job.step(64,budget)
    assert(not first.done and first.phase=="linking" and first.processed==7)
    local second=job.step(64,budget)
    assert(operations==1 and second.progress==0.25 and second.phase=="linking","nested direct yields retain the last report")
    local third=job.step(64,budget)
    assert(operations==2 and not third.done and third.processed==7)
    local final=job.step(64,budget)
    assert(final.done and final.result==2)
    local numeric=Scheduler.job("numeric",5,"numeric",function(pulse) pulse(0.5); pulse(); return true end)
    assert(numeric.step(1).progress==0.5 and numeric.step(1).progress==0.5,"numeric progress remains compatible")
end)

check("priority changes retain the active coroutine and its shared deadline",function()
    local now,operations,background,published=0,0,0,false
    local scheduler=Scheduler.new(function() return now end)
    local graph=Scheduler.job("graph",30,"same-input",function(pulse)
        for i=1,40 do operations=operations+1; now=now+0.3; pulse(i/40) end
        return "graph-ready"
    end)
    graph.stepBudget=1000
    scheduler:submit(graph,function(value,failure) assert(value=="graph-ready" and not failure); published=true end)
    scheduler:tick(1,1000)
    assert(operations==4 and not published)
    local job={key="catalog",priority=5,stepBudget=1000,step=function(_,budget)
        background=background+1; now=budget.deadline
        return {done=false}
    end}
    scheduler:submit(job)
    assert(scheduler:prioritize("graph",2) and not scheduler:prioritize("absent",2))
    scheduler:tick(1,1000)
    assert(operations==8 and background==0,"Promoted construction resumes its existing coroutine first")
    assert(scheduler.lastMs<=1.3,"Promotion retains the shared one millisecond frame deadline")
    scheduler:tick(1,1000); scheduler:tick(1,1000)
    assert(background==1,"The fourth tick still gives background work its existing opportunity")
    for _=1,100 do if published then break end; scheduler:tick(1,1000) end
    assert(published and operations==40,"Promotion publishes without restarting or losing construction")
    scheduler:shutdown()
end)

print("PASS "..passed.." deterministic scheduler cases")
