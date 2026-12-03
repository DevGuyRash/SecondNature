# Second Nature: the safety ladder

- **Zombies while you are away now end with a safe log-off.** With Autopilot running and you away, if zombies are close for three seconds the survivor leaves the game by the game's own Exit. In single player it saves and quits to the main menu. On a server it disconnects, which takes the character out of the world. A sound and a card come first.
- **What it does depends on how close the zombies are and whether you are there.**
  - Zombies only in view: with you here it pauses where it is and tells you once. Away, it keeps still.
  - Zombies close or chasing: with you here it keeps its hands off and sounds an alert, and never logs off. Away, it logs off after three seconds.
  - Work that is outdoors or on the move (activities declare this) logs off as soon as zombies come into view while you are away.
- **If it is not sure you are there**, because you have not touched the controls for 10 seconds but are not yet counted as away, it shows a banner and sounds an alert first: press any key within 15 seconds or it logs off. A key, a click or moving the mouse cancels it.
- **New setting, "If zombies come while away"**, beside the AFK button on the Now tab and in Settings: **Log off** (default), **Hide first, then log off**, or **Keep still only**.
  - Hide first: outdoor or on-the-move work shuts itself in a room with a door when zombies are only in view and the way is clear, and logs off if they come close.
  - Keep still only: never logs off. Work that is outdoors or on the move waits while you are away.
- **When you load again**, a banner tells you when it logged off, why and what it was doing. The survivor goes back to Autopilot, and anything the practice had changed is put back first.
- **On a server, an automatic rejoin will not go back into it.** The main menu says it logged off and waits until you join yourself.
- **Followed in while you are away:** it keeps still out of sight for as long as the zombies are near and for a minute after, instead of five minutes, and logs off if they keep coming.

Good to know:

- "Hide first" has no effect yet: it applies to outdoor or on-the-move activities, and none exist in this release.
- The game's close-zombie count only sees zombies the survivor can see, not ones behind a wall. A zombie pushing at a door or wall counts once it is chasing the survivor.
- On a server with PvP, the safety system and a disconnect delay set, a survivor whose safety timer is running stays in the world for up to twice that delay after you log off. Otherwise the character leaves at once.
- If the game refuses the exit, the survivor keeps still and the ladder asks again on the next update.
- Autopilot's own supply trips keep their existing behaviour (turn back, shut the door, keep still); the log-off rules above apply to what is running inside Autopilot and to being followed in.
- A key press counts as you being there only while the countdown is showing.
