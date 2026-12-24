# Interaction & World DUI Internals

Detailed presentation mechanics moved out of `AGENTS.md`. Source code and specs remain authoritative if prose drifts.

## 3D anchors

Add an `anchor` to `showInteraction` / `setInteractions` to move a prompt from the screen list into the world renderer:

| `anchor.type` | Required fields | Resolution |
| --- | --- | --- |
| `world` | finite `x`, `y`, `z` | Fixed world coordinate |
| `entity` | positive local `entity` handle | Entity origin or local offset |
| `entity-bone` | positive local `entity` handle and `bone` name | Named bone or hidden while the bone cannot resolve |

- Every anchor may use `maxDistance` (default `3.0`, allowed `0.5`-`25.0`) and `offset` components (each `-10.0`-`10.0`). `world` offsets follow world axes; `entity` and `entity-bone` offsets follow entity local axes. `maxDistance` controls presentation only; it never authorizes actions or removes the entry from arbitration.
- Supply `anchor.model = GetEntityModel(entity)` when handle reuse is possible; the renderer hides the prompt if the handle later resolves to another model, and rechecks existence, bone resolution, range, and screen projection.
- `holdDuration` is optional for anchored prompts (`100`-`600000` ms). On `+command`, confirm visibility and local state, record your own start time, then call `startInteractionHold(id)`; call `cancelInteractionHold(id)` on `-command`, abort, completion, target change, and before hiding. The ring is presentation only.
- Screen prompts are press-only. `panel = { id, label, variant = 'target' }` is screen-only and cannot be combined with an anchor.

## Tiers, merged lists, preference, and World DUI

- **Marker tier:** Between `maxDistance` and `anchor.markerDistance` (`0`-`25`; default `min(25, max(maxDistance + 4, maxDistance * 2.5))`; `0` or `<= maxDistance` disables it; `promptMarkers` setting disables all) the renderer draws a native marker sprite (`cortex_lib_marker/dot`, `SetDrawOrigin` at anchor so it stays pinned when turning). Markers never set `visible`, never authorize, and merge within ~3.5% of screen height. Demoted prompt-tier entries drop to markers.
- **Lists & reach:** Prompt-tier anchors within 6% of screen height of the highest-ranked head merge into one list (rows keep registry rank). Prompt-tier stays active until `maxDistance + 0.15` m once entered. Held entries still in range claim their key first even off-screen; then lists order by head distance to screen centre (running hold first), first row per key claims unless last frame's owner sits within 5% screen height hysteresis. DUI cells assign in focus order (cap 6 lists); excess claims drop to rank order; `lib._setInteractionReach(registryKeys, count)` re-arbitrates and publishes only on `active` changes.
- **Preference:** Focused list (key shared by >= 2 rows, head nearest centre) owns mouse wheel (blocks controls `14/15/16/17/99/115/261/262`, reads disabled just-pressed `15/17/241` up / `14/16/242` down; `invertScroll` flips; disabled while free-aiming/paused; frozen during hold). Non-head selection calls `lib._setInteractionPreference(owner, id)`; `nil` restores priority.
- **Protocol & cadence:** `interaction:world` items support optional `tier`, `group`, `selected`, `active`, `focused`, `fade` (NUI normalizer capped at 16 world items). Mid-frame registry events defer. Cadence: `Wait(0)` when prompt/list/hold/marker on screen; `Wait(33)` in-range-off-screen; `Wait(50)` within 8 m of marker range; else `Wait(250)`. Unchanged frames are skipped.
- **World DUI:** `client/interaction_dui.lua` renders up to 6 lists into one transparent DUI atlas (`ui/world.html`, 2x3 cells of `480x288` `ix`, anchor `48,60`, texture edge capped at `3072` px) drawn with `SetDrawOrigin` + `DrawSpriteUv`. Lua decides cell, flip (`0.70` on / `0.66` off), and bottom clamp; `world.js` draws at `place` prop of `WorldInteractionPrompts`. Content sends as `world:state` with `revision`; page replies `interactionWorldReady` `{ dui, revision }`. New content draws only once painted (max 300 ms; 100 ms fallback) and resends until painted. First DUI takes over once painted (or 1.5 s warm-up); prompt-scale change rebuilds after 500 ms stable, swaps on paint, destroys old 250 ms later. Released cells retain content 400 ms. Mash skill-check messages mirror to DUI. Falls back to NUI `interaction:world` if DUI unavailable within 8 s or `setr cortex_lib_world_dui 0` (keep both paths working).
- **Layout:** Screen prompts sit on the help legend's edge via `--cx-help-legend-height`; interaction surfaces scale from `--ix = --u x --cx-prompt-scale`.
