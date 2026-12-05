-- The one entry file, and the one Lua global Second Nature defines. Inert for now: it creates the table and nothing
-- else (no event, no wrapper, no file). A later slice wires the boot of the features to the game's start events.
SecondNature = SecondNature or {}

-- The modules, each with whether it is on and why (Core/Runtime/Features), read when asked, not at load.
function SecondNature.features()
    return require("SecondNature/Core/Runtime/Features").status()
end

-- What the character is doing and why. A later core service (Control) fills this in.
function SecondNature.status(character)
    return nil
end

-- One table per feature for state that must survive a Lua reload.
SecondNature.state = SecondNature.state or {}
