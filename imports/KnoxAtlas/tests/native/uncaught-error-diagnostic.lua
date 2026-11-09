local worker = coroutine.create(function() error("expected diagnostic failure", 0) end)
local ok, failure = coroutine.resume(worker)
return ok, failure
