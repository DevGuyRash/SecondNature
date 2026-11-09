local Tables={}

function Tables.any(value)
    for _ in pairs(value or {}) do return true end
    return false
end

return Tables
