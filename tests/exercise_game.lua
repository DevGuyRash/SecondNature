-- What the installed game says about exercise, as plain numbers, shared by tests/exercise.lua (a plan end to end) and
-- tests/stock_exercise.lua (the installed ISFitnessAction, which also checks every number here against the game's files).
-- Each value is read from the game: FitnessExercises.lua, ISFitnessAction.lua (serverStart's periods), ISFitnessUI.lua
-- (the threshold) and the bytecode of Fitness (incStats, reduceEndurance) and MoodleStat (the endurance levels), or is
-- worked out by hand from them (the XP of a rep).
local G = {}

-- FitnessExercises.exercisesType, the fields an exercise is run by.
G.exercises = {
    squats = {type = "squats", stiffness = "legs", metabolics = "Fitness", xpMod = 1},
    pushups = {type = "pushups", stiffness = "arms,chest", metabolics = "Fitness", xpMod = 1},
    situp = {type = "situp", stiffness = "abs", metabolics = "Fitness", xpMod = 1},
    burpees = {type = "burpees", stiffness = "legs,arms,chest", metabolics = "FitnessHeavy", xpMod = 0.8},
    barbellcurl = {type = "barbellcurl", item = "Base.BarBell", prop = "twohands", stiffness = "arms,chest", metabolics = "FitnessHeavy", xpMod = 1.2},
    dumbbellpress = {type = "dumbbellpress", item = "Base.DumbBell", prop = "switch", stiffness = "arms", metabolics = "FitnessHeavy", xpMod = 1.8},
    bicepscurl = {type = "bicepscurl", item = "Base.DumbBell", prop = "switch", stiffness = "arms", metabolics = "FitnessHeavy", xpMod = 1.8},
}

-- ISFitnessAction:serverStart: the milliseconds a rep takes.
G.period = {squats = 3000, pushups = 1300, situp = 1300, burpees = 2400, barbellcurl = 2200, dumbbellpress = 1500, bicepscurl = 1900}

-- Fitness.incStats: arms +4 and chest +2 Strength, legs +4 and abs +2 Fitness, times xpMod. Worked by hand, per rep:
G.xpPerRep = {
    squats = {Fitness = 4}, situp = {Fitness = 2}, pushups = {Strength = 6},
    burpees = {Fitness = 3.2, Strength = 4.8}, barbellcurl = {Strength = 7.2}, dumbbellpress = {Strength = 7.2}, bicepscurl = {Strength = 7.2},
}

-- Fitness.reduceEndurance: 0.015 a rep, x1.3 for FitnessHeavy.
G.repEndurance, G.heavyFactor = 0.015, 1.3
function G.enduranceCost(kind) return G.repEndurance * (G.exercises[kind].metabolics == "FitnessHeavy" and G.heavyFactor or 1) end

-- MoodleStat.ENDURANCE: above 0.75 level 0, above 0.5 level 1, above 0.25 level 2, above 0.1 level 3, else 4.
function G.moodle(endurance)
    if endurance > 0.75 then return 0 elseif endurance > 0.5 then return 1 elseif endurance > 0.25 then return 2 elseif endurance > 0.1 then return 3 end
    return 4
end
-- ISFitnessUI.enduranceLevelThreshold: the action starts at this level or less and ends above it.
G.threshold = 2

-- The Java Fitness a character has. spec: endurance = {get, set}; addXp(perk name, amount); level(perk name);
-- weightBlocked(). The weight rule of XP.AddXP (no Fitness XP while canAddFitnessXp is false) and its stop at level 10's
-- total (no XP at all) are the game's.
function G.fitness(spec)
    local f = {inited = false, current = nil, reps = 0}
    function f:init() self.inited = true end
    function f:setCurrentExercise(kind) self.current = kind and G.exercises[kind] and self.inited and kind or nil end
    function f:exerciseRepeat()
        assert(self.current, "Fitness.exerciseRepeat with no current exercise: init() was never called, the panel's constructor does")
        self.reps = self.reps + 1
        spec.endurance.set(spec.endurance.get() - G.enduranceCost(self.current))
        for perk, xp in pairs(G.xpPerRep[self.current]) do
            local weight = perk == "Fitness" and spec.weightBlocked and spec.weightBlocked()
            if not weight and spec.level(perk) < 10 then spec.addXp(perk, xp) end
        end
    end
    return f
end

return G
