local JobBoundary={}
local failureKey={}

function JobBoundary.create(work)
    local thread=coroutine.create(function()
        local result=work()
        return result
    end)
    return thread
end

function JobBoundary.fail(message)
    if coroutine.running() then
        coroutine.yield({[failureKey]=tostring(message)})
    end
    error(message,0)
end

function JobBoundary.check(value,message)
    if not value then JobBoundary.fail(message or "Assertion failed") end
    return value
end

function JobBoundary.resume(thread,...)
    local ok,result=coroutine.resume(thread,...)
    if ok and type(result)=="table" and result[failureKey] then return false,result[failureKey] end
    return ok,result
end

return JobBoundary
