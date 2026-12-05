# Second Nature 0.12.0

- **Only the bags it needs to set down.** When Lifestyle takes your bags off for a session, Second Nature now works out what carrying them would really cost, from the game's own rules, and places only the fewest bags that avoid it. The rest stay with you.
  - **Any session:** a bag that would not fit as it comes off would be dropped by the game, and a dropped item can be cleaned up. Each bag is checked the way the game checks it, in the order Lifestyle takes them off.
  - **Yoga:** standing, a load at the Heavy Load moodle's second tier stops endurance coming back, and from the third tier it strains the body and costs health.
  - **Meditation:** sitting on the ground costs nothing at any load.
  - The Now tab names the bags set down and why.
- **Every bag goes back on.** Once the job ends, the bags Lifestyle took off go back on, the ones it kept from your inventory first, then the placed ones. Before, only placed bags went back on. A bag the game drops anyway is looked for beside you, and if it cannot be picked back up, you are told where it lies and that it was dropped, not placed.
- **Rejoin goes past Click to Start with LuaBuddy.** With a LuaBuddy that has `LuaBuddy.skipClickToStart`, an automatic rejoin back to the same character no longer waits for your click once the world has loaded (**Rejoin: go past Click to Start** under Settings, Multiplayer, on by default). A join you start yourself, or one that makes a new character, still waits for you.
- The HUD's Carried row and the Moodles card read the Heavy Load moodle's lines from the same place, checked against the installed game.
- **No more errors in the game's log from the Now tab.** Checking whether a floor item belongs to a set-down bag asked a floor item for its container's owner. A floor item has no container, so each check threw an error that Second Nature caught but the game still logged (about 20 in a few minutes while the Now tab refreshed its supply scan). It now asks without throwing, and Autocook's stove checks were made safe the same way.
