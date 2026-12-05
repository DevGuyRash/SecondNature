local S = loadTest and loadTest("core/support.lua") or dofile("tests/core/support.lua")
local Safe = require "SecondNature/Core/Lang/Safe"

-- try: results pass through, a throw is nil, arguments are forwarded, a non-function is nil.
S.eq(Safe.try(function(a, b) return a + b end, 2, 3), 5, "try forwards arguments")
S.eq(Safe.try(function() error("boom") end), nil, "try swallows a throw")
S.eq(Safe.try(nil), nil, "try of nothing")
local a, b = Safe.try(function() return 1, 2 end)
S.check(a == 1 and b == 2, "try keeps every result")

-- read: nil and throws take the fallback; false and 0 are answers.
S.eq(Safe.read(function() return 7 end, 1), 7, "read value")
S.eq(Safe.read(function() return nil end, 1), 1, "read nil takes fallback")
S.eq(Safe.read(function() error("x") end, 1), 1, "read throw takes fallback")
S.eq(Safe.read(function() return false end, true), false, "read keeps false")
S.eq(Safe.read(function() return 0 end, 9), 0, "read keeps zero")
S.eq(Safe.read(function() error("x") end), nil, "read without fallback")

-- call: methods get the object and arguments; absent objects, absent methods and throws are nil.
local object = {n = 10}
function object:add(x) return self.n + x end
function object:fail() error("java exception") end
function object:pair() return "a", "b" end
S.eq(Safe.call(object, "add", 5), 15, "call passes self and arguments")
S.eq(Safe.call(object, "fail"), nil, "call swallows a throw")
S.eq(Safe.call(object, "missing"), nil, "call of a missing method")
S.eq(Safe.call(nil, "add", 1), nil, "call on nil")
S.eq(Safe.call(5, "add", 1), nil, "call on a number")
S.eq(Safe.call("abc", "len"), 3, "call on a string uses its methods")
S.eq(select("#", Safe.call(object, "pair")), 2, "call keeps every result")
local strict = setmetatable({}, {__index = function() error("no such field") end})
S.eq(Safe.call(strict, "anything"), nil, "call when the lookup itself throws")
print("PASS core/lang/safe")
