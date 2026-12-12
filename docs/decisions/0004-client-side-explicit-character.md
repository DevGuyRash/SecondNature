# 4. Client-side, with the character always explicit

- Status: accepted
- Date: 2026-12-05

## Context

The author plays on servers, including servers that do not list the mod, and plans to let the mod drive characters of its own later. In the author's words: "when we create NPCs, it really is just turning on the autopilot per [character], and we can eventually add like more server side specific logic that doesn't activate when it's client side only."

## Decision

Second Nature runs on the client and works on servers that do not list it. Logic that needs the server lives in `media/lua/shared/SecondNature/` and is used only when the server lists the mod. Every function that acts on a survivor takes the character as an argument through the `Core/Body` adapter and never assumes the local player. Rules 5 and 6 of [the architecture](../architecture/index.md#the-rules) state the details.

## Consequences

- Split screen and characters the mod drives later need no second code path.
- Server-side behaviour, including anything about NPCs, is out of scope until the author decides it. Ask before starting it.
