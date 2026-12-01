-- How much the game heals each kind of wound per tick (times the game's
-- speed), with a dressing on and without, as zombie.characters.BodyDamage.
-- BodyPart.DamageUpdate does it. Lua cannot read them; tools/game_rules.py
-- checks them against the installed game. An undressed cut heals 50 times
-- slower than a dressed one, a scratch 15, a deep wound 10.
return {
    scratch = {dressed = 1.5e-4, open = 1e-5},
    cut = {dressed = 5e-5, open = 1e-6},
    deep = {dressed = 2e-5, open = 2e-6},
}
