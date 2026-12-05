-- First aid: sees to the wounds the player asked about, then hands back.
return {
    id = "treat", kind = "job", title = "First aid", listed = false,
    color = {r=0.92, g=0.52, b=0.56, a=1}, icon = "Bandage", iconStock = "Item_Bandage",
    dispatch = "controller", run = function(ctx) return ctx.advanceTreat(ctx.player, ctx.state, ctx.now) end,
}
