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

-- A failure is exactly one nil: tostring() and string.format() in Kahlua fail on a missing argument.
S.eq(select("#", Safe.try(function() error("boom") end)), 1, "try throw is one value")
S.eq(select("#", Safe.try(nil)), 1, "try of nothing is one value")
S.eq(select("#", Safe.call(object, "fail")), 1, "call throw is one value")
S.eq(select("#", Safe.call(object, "missing")), 1, "call missing is one value")
S.eq(select("#", Safe.call(nil, "add")), 1, "call on nil is one value")
S.eq(select("#", Safe.call(strict, "anything")), 1, "call with a throwing lookup is one value")
S.eq(tostring(Safe.try(function() error("x") end)), "nil", "tostring of a failed try")
S.eq(string.format("%s|%s", "a", tostring(Safe.call(object, "fail"))), "a|nil", "tostring of a failed call keeps its argument")

-- invoke keeps the failure: ok and results, or false and the message; absent is not a failure.
local ok, value = Safe.invoke(object, "add", 5)
S.check(ok == true and value == 15, "invoke result")
local ok2, a2, b2 = Safe.invoke(object, "pair")
S.check(ok2 == true and a2 == "a" and b2 == "b", "invoke keeps every result")
local ok3, err3 = Safe.invoke(object, "fail")
S.check(ok3 == false and string.find(tostring(err3), "java exception", 1, true), "invoke gives the error")
local ok4, err4 = Safe.invoke(strict, "anything")
S.check(ok4 == false and err4 ~= nil, "invoke gives a lookup error")
S.eq(select("#", Safe.invoke(object, "missing")), 2, "invoke missing is true, nil")
local ok5, v5 = Safe.invoke(object, "missing")
S.check(ok5 == true and v5 == nil, "invoke of a missing method is not a failure")
local ok6, v6 = Safe.invoke(nil, "add")
S.check(ok6 == true and v6 == nil, "invoke on nil is not a failure")
-- has: a game object that has the method; text and numbers are not (indexing them reaches the string library or fails).
S.check(Safe.has({ add = function() end }, "add"), "has: an object with the method")
S.check(not Safe.has({}, "add"), "has: an object without it")
S.check(not Safe.has(nil, "add"), "has: nil")
S.check(not Safe.has("text", "len"), "has: text has string.len but is not an object")
S.check(not Safe.has(5, "add"), "has: a number")
print("PASS core/lang/safe")
