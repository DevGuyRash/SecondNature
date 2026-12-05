-- How much the game heals each kind of wound per tick (times the game's
-- speed), with a dressing on and without, as zombie.characters.BodyDamage.
-- BodyPart.DamageUpdate does it. Lua cannot read them; tools/game_rules.py
-- checks each against the timer it is used on. An undressed cut heals 50
-- times slower than a dressed one, a burn or bite 20, a scratch 15. (A deep
-- wound is not here: undressed, the game never lets it heal at all.)
--
-- A broken bone mends by its splint instead: splinted times the splint's
-- factor, which ISSplint.complete sets to (Doctor level + 1) / 2, so a splint
-- speeds it 5 times at Doctor 0 and 55 times at Doctor 10.
return {
    scratch = {dressed = 1.5e-4, open = 1e-5},
    cut = {dressed = 5e-5, open = 1e-6},
    burn = {dressed = 1e-4, open = 5e-6},
    bite = {dressed = 1e-4, open = 5e-6},
    splint = {splinted = 5e-5, open = 5e-6, doctorAdd = 1, doctorDivide = 2},
}
