# Map spots for FiveM

## Export from Cortex Studio

In a Studio build with **Cortex interaction**, select a prop in Interiors. Use the suggested product or choose one yourself. Set the job, group or action, then export the map. Studio writes the manifest entry and JSON for you. Keep the same resource name and spot IDs when updating the map. Choose **None** to leave a prop inactive.

When updating an older Studio map, open its original project first. Studio records the vending machine order so each machine keeps its old stock link if you move it or delete a neighbour. Check the IDs before replacing a map if its machines have already been rearranged in an older editor.

## Set up a map by hand

Place ordinary props in the map. Add this line to its `fxmanifest.lua` and put `cortex-spots.json` beside it. The map needs no Cortex scripts or dependencies. Keep the JSON readable by the server, including when using Asset Escrow.

```lua
cortex_spots 'cortex-spots.json'
```

Update `cortex-lib` before installing the products with map support. Start the library before the products. The map can start first or last. Each running product picks up its own entries. If a product is missing or stopped, the map's original prop stays in place.

Use a JSON array. Replace the example airport positions with the props' world coordinates and headings in degrees. Keep each `id` stable and unique in the map. Use 1 to 32 lowercase letters, digits, dashes or underscores. Keep the resource name under 65 bytes. Use one root file per map, up to 256 spots and 64 KiB. Restart the map after edits and check the server console for rejected entries.

The included [cortex-spots.json](./cortex-spots.json) has one entry for each product. Delete any entries the map won’t use.

For Vending, Caseboard and Whiteboard, set `fallback` to the model name of a separate static prop included in the map. Cortex hides matching map props within 0.75 m of the original prop origin while the replacement is spawned. Use a different model from the Cortex replacement and keep identical props outside that radius. Omit `fallback` only if there is no prop to hide. Geometry baked into the room can't be hidden separately. Computer and Radio use the original prop directly.

If the replacement and the map prop have different origins, include the prop's world position as `"fallbackAt":{"x":-1271,"y":-3012,"z":13.95}`. Otherwise Cortex uses the original spot coordinates. Moving a spot with `/cxspots` keeps the hide location fixed.

Use the board's origin in the default routing bucket. Set `job` to restrict editing. Without it, everyone can edit. Staff permissions still apply and anyone nearby can see the board. Keep the resource name, ID, model and size stable. Stopping the map puts the board away and keeps its contents.

### Server owner adjustments

Give trusted admins the command ACE in `server.cfg`.

```cfg
add_ace group.admin command.cxspots allow
```

Run `/cxspots` in game and open F8 for each spot's key, position and status. The server console accepts the same commands without the slash. Use `/cxspots list my_map 2` for page two of one map or `/cxspots list * 2` for all maps. Each page shows up to 20 entries.

- **Accepted** means the product registered the spot. If F8 says a model is unavailable, check its name and start the resource that streams it. If the model is available, check the prop location, the player's access and the product settings.
- **Rejected** includes the reason. Fix a malformed file or duplicate ID in the map source and restart the map. For an unknown workstation group, preview the listed key and set a valid group.
- **Missing product** means no running script handles that kind. Start or update the named product. **Pending** means registration is still in progress.
- **Disabled** means the server has turned off the spot. The ordinary map prop stays in place.

Stand near the spot and use its exact key. For example, to raise the dispatch interaction by two centimetres and rotate it by one degree, run these commands one at a time.

```text
/cxspots preview my_map:dispatch
/cxspots nudge 0 0 0.02 1
/cxspots set group lspd
/cxspots save
```

Only you see the preview. The coloured dot marks the origin, the arrow shows heading and the white dot marks the static prop when a fallback is set. Check F8 for the exact values. The preview expires after three minutes without edits.

| During a preview | What changes |
| --- | --- |
| `/cxspots align` | Aim at a surface within 10 m. A matching monitor or fallback prop near the hit supplies its origin and heading. Otherwise the point moves to the hit and keeps its heading. Check the height before saving. |
| `/cxspots pos x y z heading` | Sets all four world values. Use `nudge` for offsets in metres and degrees. |
| `/cxspots set heading 90` | Sets one field. You can also set `x`, `y` or `z`. |
| `/cxspots set job police` | Restricts a board or radio base. Use `/cxspots set job *` to remove this job restriction. Product permissions still apply. |
| `/cxspots set group lspd` | Changes the Computer workstation group. |
| `/cxspots set mode charge` | Sets a Radio base to `open`, `charge` or `issue`. Radio decides who qualifies. |
| `/cxspots disable` or `/cxspots enable` | Turns this spot off or back on. |
| `/cxspots reset` | Previews the original map values and clears this spot's overrides when saved. |
| `/cxspots cancel` | Discards the preview. |
| `/cxspots save` | Applies this spot to everyone. Check `/cxspots` again after saving. |

The library saves changes in server KVP storage by map resource, kind and ID. The JSON and map props stay untouched. Restarting the map discards open previews and reapplies saved changes. A running product can reject a save, in which case the library reapplies the previous settings. When the product is missing, check the saved spot again after starting it.

### Vending

Use `type` to pick `soda`, `snack`, `coffee`, `water`, `refill`, `smokes`, `cooler` or `capsule`. Put the origin at floor level. Vendex operates and restocks the machine. Players can buy from it. It stays out of the ownership market. Keep the resource name, spot ID and type unchanged to retain stock and tray items. Check `Config.World.Enabled`, `Config.World.Types` and `Config.Owner.MinSpacing` if it doesn't appear. List each machine once across `cortex_spots` and the older `cortex_vending_sites` files.

For a machine exported by the older vending integration, keep its exact original site ID in `legacyId` (for example, `my_map_vend_1`). Keep the same resource name and machine type. Only set `skin` to a skin supported by that type.

### Radio

Place the point at the charger or desk base. Set `mode` to `open` to use your own radio, `charge` to dock it or `issue` to request a radio. Omitting `mode` selects `open`. Set `job` to limit access. Normal radio rules still apply. Charging needs batteries enabled. Issuing needs explicit approval for this `resource:id` in `RadioConfig.MapIssue.spots`, issuance enabled and the permissions required by Radio. A map entry alone cannot grant an item.

### Computer

Use the monitor's exact model, origin and heading. Pick a `group` from `shared/workstations.lua`. The example uses `lspd`, which requires an on-duty police job. Add a group for your ranger job there if needed. For a custom monitor with the same screen position and dimensions as a supported model, put the custom name in `model` and the matching profile in `screenModel`. Saved desks take priority. Remove any old `/cxdesk` assignment at that point before restarting the map.

### Caseboard

Use a `preset` from `Config.Presets`. On a new server, import any Caseboard backup before starting the map for the first time. Import keeps an existing board with the same map key, even if it's blank. For boards created by other server scripts, `exports['cortex-caseboard']:createBoard(def)` remains available.

### Whiteboard

Use a `model` from `Config.Models`. Set `z` at floor level for `cx_whiteboard_wall`. Its drawing surface is centred 1.45 m above that origin. For boards created by other server scripts, `exports['cortex-whiteboard']:createBoard(def)` remains available.
