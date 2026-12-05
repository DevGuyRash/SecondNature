# HUD body figures

The source silhouettes for the on-screen HUD's body figure: [male.png](male.png) and [female.png](female.png), each a flat white shape on a transparent background, front view, arms held slightly away from the body and legs slightly apart so every limb reads as its own shape at small sizes. They were made with image generation for this mod and are original art, not taken from the game or any other mod.

`tools/body_masks.py` turns them into what the game draws: for each figure the whole silhouette (`body.png`), a soft outline (`outline.png`) and one mask per body part named after the game's `BodyPartType`, under `mods/SecondNature/common/media/ui/SecondNature/hud/`, plus `SecondNature/Autopilot/Hud/BodyRegions.lua` with each part's box on the canvas. [regions-preview.png](regions-preview.png) shows the parts, one colour each. Rerun the script after changing either silhouette.

## Prompt

The first request explained the use: a small front-view silhouette for a Project Zomboid (Build 42) health HUD whose body parts light up by wound state, readable at about 120 × 270 px over a dark, busy game world, original art. The second gave the format:

```text
Two images, a male and a female figure, each a solid pure-white silhouette on a fully transparent background (PNG with alpha), front-facing, full body head to feet, on the same tall canvas (about 1:2.25) with the same scale and pose so they can be swapped for each other. A plain symmetric standing pose, arms held slightly away from the torso and legs slightly apart, so hands, forearms, upper arms, thighs, shins and feet read as separate shapes with a small gap between limbs and body. No face, shading, muscle lines, outline, shadow or texture, just one flat filled shape with smooth edges and natural, slightly stylised proportions.
```
