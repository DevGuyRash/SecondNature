local worker = coroutine.create(function() return tostring(42) end)
local ok, failure = coroutine.resume(worker)
assert(ok == false and failure:find("restoreTop", 1, true), "installed engine must reproduce the Java tail-call failure")
return "REPRODUCED Java tail-call failure"
