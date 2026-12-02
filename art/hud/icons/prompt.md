# Second Nature HUD icons: ChatGPT prompts

Made with ChatGPT image generation (model selector "6 Pro", Create image tool).

Attachment: pz_moodle_style_reference.png, a sheet of eight vanilla Build 42 moodles (media/ui/Moodles/128: Mood_Bored, Mood_Stressed, Mood_Ill, Status_Hunger, Status_HeavyLoad, Status_Thirst, Status_DifficultyBreathing, Status_TemperatureLow).

One request, one generated sheet (1448x1086 RGBA PNG with real transparency), cut into twelve icons. No redo was needed.

## Prompt (exact text; the list was typed as an ordered list)

```
I'm making HUD icons for a Project Zomboid Build 42 mod. The attached sheet is eight of the game's own moodle icons; the new ones need to sit next to these in the same panel and look like part of the same set: chunky cartoon shapes with a dark outline, soft shading, muted game colours, centred, no text or letters. They get drawn at about 32x32 pixels, so each needs a bold, simple silhouette that still reads that small.

I'd like twelve icons on one sheet, in a 4 by 3 grid with plenty of empty space between them so I can cut them apart, on a fully transparent background (no cells, frames, shadows on the ground, or labels). Row by row:
1. Strength: a dumbbell (shipped as `skills/Strength.png`; other skills take their pictures from the game).
2. Morale: a thumbs-up hand.
3. Sanity: a pink brain.
4. Idleness: an hourglass.
5. Nicotine craving: a lit cigarette with a wisp of smoke.
6. Body heat: an orange flame.
7. Infection: a green germ / microbe blob with little spikes.
8. Body weight: a bathroom scale.
9. Calories: a red apple.
10. Protein: a raw steak.
11. Carbohydrates: a loaf of bread.
12. Fat: a golden drop of cooking oil.
```

## Processing

Cut on empty gaps between rows and columns, solid alpha 235+ snapped to 255 (the generator leaves fills at 250 to 254), edge pixels recoloured from neighbouring solid pixels to remove a light matte fringe, trimmed, centred with the longest side at 75% of the canvas (the median fill of the vanilla 64px moodles), 512px master, 64px downscaled from the master with premultiplied alpha.
