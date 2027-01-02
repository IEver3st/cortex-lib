# Changelog

## 4.10.0 (2027-01-01)

Map makers can add interactive equipment with one file. Servers without the matching script keep the original furniture.

### Map spots
Add `cortex_spots 'cortex-spots.json'` to the map manifest. Each entry gives a radio base, desk, vending machine, caseboard or whiteboard its own ID and position.

### Adjust spots in game
Give staff `command.cxspots` and run `/cxspots` to check each spot in F8. Preview a spot, align it with the prop and save. The server keeps your changes when the map restarts.

### Fixed
- Pressing Escape in the Cortex inventory replacement now closes the inventory without opening the pause menu. Press Escape again to pause.

## 4.9.0 (2027-01-01)

### Added
- `ox_target` UI replacement. Hold the target key, scroll to choose an option and click to use it. Submenus and icon colours work, and every Font Awesome Free icon name shows its own icon.
- One-line hook setup: add `client_script '@cortex-lib/oxbridge/ox_target_hook.lua'` above `client_scripts` in `ox_target/fxmanifest.lua`.
- `target` surface option for `cortex_ox_replace`. If you use a comma-separated list, add `target` to it.
- **Target menu size** setting with Small, Normal and Large.

### Changed
- World prompts no longer leave a player check running in the background after the first prompt appears.
- The check for vehicles with deployable parts is spread over several frames in busy areas.

### Fixed
- The Cortex logo now lines up in server consoles that add a timestamp or resource name to each message.

## 4.8.1 (2027-01-01)

### Changed
- `/cortexox` shows `menu: ox_lib` when `ox_lib` started first and its list menus stay in its own UI.

### Fixed
- When `ox_lib` started before `cortex-lib`, menus made with `lib.registerMenu` opened once and then failed with `No menu with id ... was found`. This broke `scully_emotemenu`. Those menus now stay in `ox_lib` and reopen normally. Start `cortex-lib` before `ox_lib` to get them in the Cortex style.

## 4.8.0 (2027-01-01)

### Added
- Server owners can change the default of any setting in the Cortex tab or a script's tab with `setr cortex_default:<tab>:<setting> "<value>"`. Settings a player has already saved keep their value.
- `/cortexsettings defaults` prints your changed settings in F8 as `setr` lines for `server.cfg`.
- GTA V Enhanced: the manifest lists `gta5enhanced`, and the library loads on Lua 5.5 there instead of stopping with a version error. Contributed by Dominic in pull request #2.
- `lib.isEnhanced` is `true` on GTA V Enhanced, on the client and the server.

## 4.7.1 (2026-12-30)

### Changed
- `lib.framework.isIncapacitated` on the client no longer copies the whole player record on every call on Qbox. It keeps the states it needs and follows their change events.
- `lib.thing` spreads its object checks over two shorter steps, which lowers the peak frame cost in busy areas.

### Fixed
- On ESX versions with built-in job duty, `lib.framework.setDuty` changes that duty too, and duty changed by ESX or another script reaches `lib.framework`. Before, the two could disagree.

## 4.7.0 (2026-12-24)

### Added
- `ox_inventory` UI replacement covering the inventory screen, quick slot bar, and item added/removed notices. All server logic, items, and data stay inside `ox_inventory`.
- `inventory` surface option for `cortex_ox_replace`. When the surface is off or `cortex-lib` is stopped, `ox_inventory` shows its own screen again.
- One-line hook setup: add `client_script '@cortex-lib/oxbridge/ox_inventory_hook.lua'` above `client_script 'init.lua'` in `ox_inventory/fxmanifest.lua`.
- Optional `cue` field on notifications highlights a word in a sentence. For example, `cue = { text = 'Meet the organizer at City Hall plaza.', target = 'organizer' }` highlights `organizer`. `text` takes up to 256 bytes and `target` up to 96 bytes.

### Changed
- Notifications no longer have a dark box behind them. The sender, title and message read as one line, and the colour drains from the round icon to show the time left instead of a bar under the text.
- Every HUD design now uses the same notification layout. All scripts that use cortex-lib notifications get the new layout automatically.
- World prompts hide while the `ox_inventory` screen is open.
- A long world prompt wraps onto a second line. It was cut off after about 25 characters.
- `anchor.offset` on a world prompt takes a `vector3` as well as a table. Before, a `vector3` made `showInteraction` refuse the prompt.
- World prompts hide while a cortex-minigames game is running, so another script's prompt no longer sits under the rings.
- Callback responses go only to the resource that asked. Before, every running resource that uses `lib.callback` received and unpacked every response.
- `lib.thing` checks far-away things only once you have moved far enough to reach them, so a large number of props no longer costs time while you stand still or walk.
- `lib.getPed` and progress animations read the current ped directly instead of starting a background worker.

### Fixed
- Restarting cortex-lib closes open callouts and world prompts and tells the scripts that opened them.

## 4.6.0 (2026-12-10)

### Added
- Framework v2 (`lib.framework.version` is now `2`; the same table is also the global `CortexFramework`): the shared Qbox, QBCore and ESX layer now covers what banking, HUD, dispatch, MDT, vending, computer and the robbery scripts need, so they no longer carry their own bridges. Scripts check `lib.framework.version` to tell v2 apart from older cortex-lib.
- Server characters and groups: `exists`, `nameOf` and `searchCharacters` look up offline characters; `setMeta` writes player metadata; `jobs`, `gangs`, `gradeOf`, `isBossGrade` and `memberships` read job and gang definitions and every group a player holds; `setDuty`, `dutyCount`, `dutyPlayers`, `onJobChanged` and `onDutyChanged` cover duty; `isIncapacitated` reads dead, last stand and cuffed states.
- Server vehicles: `vehicleCategory`, `hasVehicleKeySystem`, `hasVehicleKeys` and `setVehicleLock` work with qbx_vehiclekeys and qb-vehiclekeys.
- Server money: `money.save`, offline balances (`money.getOffline`, `money.addOffline`, `money.removeOffline`), `money.totalChecking`, and `onMoneyChanged(handler)`, which passes `source, account, delta, balance, reason` for every confirmed change. `money.add` and `money.remove` take an optional `operationId` and pass it to the Qbox money calls. `money.owe` and `money.settleOwed` keep a ledger of bank payments for offline QBCore and ESX characters in a `cortex_fw_owed` table (created on first use, needs oxmysql) and pay them when the character next loads.
- Server items: `items.counts`, `items.definition`, `items.slots`, `items.setMetadata`, `items.removeSlot` and `items.hasMetadata`; `items.canCarry` takes metadata.
- Client: `inventory()`, `gang()`, `money()`, `vitals()` (hunger, thirst and stress, including esx_status), `isIncapacitated()`, `itemCount`, `playerItems`, `useItem`, `closeInventory` and `onMoneyChanged`. `playerData().job` includes the grade name.
- cortex-inventory is detected as an ox_inventory-compatible inventory and ps-inventory as a QBCore one.

### Fixed
- Framework `job()` on the server read Qbox and QBCore duty from the wrong field and reported every player as on duty. It now reads the job's real duty flag. On ESX, duty follows the `cortex:onDuty` state bag on both server and client.

## 4.5.0 (2026-12-09)

### Changed
- Notifications (ui/surfaces/notify.css, ui/surfaces/notify.js, ui/surfaces/skins.css): notifications now size to their content up to 360u with tighter screen edge offsets, omit duplicate lead text when the notification title matches the sender label, and refine icon and duration alignment across presentation skins.

### Fixed
- Pause menu coexistence (client/pause.lua): cortex-lib's optional built-in quick pause menu now automatically yields native Escape/P interception whenever cortex-pause is running (even if cortex_pause_replace_native 1 is set in server.cfg) and resumes cleanly if cortex-pause stops.

## 4.4.0 (2026-12-08)

### Added
- Shared Cortex icon registry (ui/surfaces/menu.js and ui/surfaces/ox-context.js): added crisp 20-unit stroked SVG glyphs and aliases for common FontAwesome icons (chart-simple, broom, comment-dots, keyboard, hourglass-half, bars-staggered, globe, square, spinner, forward, play, arrows-up-down-left-right, turn-left, hand, circle-dot, tag, hashtag, window-maximize) across action context menus, list menus, radial menus, TextUI, and notification sender coins.

### Fixed
- Action context menus (ox_lib registerContext / lib.registerActionContext): initial selection is now derived synchronously on the first render of every menu and submenu and keyboard navigation syncs DOM focus to the active row, fixing Enter pressing the Back button instead of selecting the highlighted item after opening a submenu.
- Dynamic layout (ui/dynamic-ui.js): open action context panels (.cx-oxctx-panel), metadata slips (.cx-oxctx-meta), and list menus (.cortex-menu) now register as fixed high-priority surfaces so right-side notifications automatically relocate clear of open menus and release placement cleanly when leaving or emptied.

## 4.3.0 (2026-12-08)

### Added
- Automatic ox_lib net-event hook (oxbridge/ox_lib_hook.lua): add client_script '@cortex-lib/oxbridge/ox_lib_hook.lua' above client_scripts in ox_lib/fxmanifest.lua to route direct server TriggerClientEvent('ox_lib:notify', ...), ox_lib:defaultNotify, and ox_lib:alertDialog events (such as ox_inventory, ox_fuel, qbx_core commands, and txAdmin) through Cortex with automatic fallback when disabled or stopped.
- /cortexox and oxBridgeStatus() now report net-event hook status (active, missing, or loaded late) plus per-event call and fallback counters, with a one-time startup tip if ox_lib starts without the hook.

### Fixed
- Bridged ox_lib notifications now treat false title/description fields as omitted rather than rendering literal 'false', match notification types case-insensitively, honor status fallbacks on lib.notify, and avoid re-entering the net hook when server-bridged notifications fall back to ox_lib.

## 4.2.0 (2026-12-07)

### Added
- Automatic `ox_lib` UI replacement: when `ox_lib` is running, `cortex-lib` automatically renders all 9 `ox_lib` UI surfaces (`notify`, `progress`, `textui`, `alert`, `input`, `context`, `menu`, `radial`, `skillcheck`) in Cortex UI with no edits to `ox_lib` or third-party scripts. Start `cortex-lib` before `ox_lib` so it wins on the first call; configure with `setr cortex_ox_replace "all"` (or `off`, or a comma list of surfaces), rebind the bridged radial key with `setr cortex_ox_radial_key "F1"`, and inspect live status with `/cortexox`. Verified live in game across all 9 surfaces with zero fallbacks.
- Action Context Menu (`lib.registerActionContext`, `lib.showActionContext`, `lib.hideActionContext`, `lib.getOpenActionContext`, `lib.unregisterActionContext`, `lib.clearActionContexts`): right-anchored Cortex slip with adjacent metadata/image preview panel, submenus, Back navigation, progress bars, inline markdown and disabled/read-only rows.
- Dialogs (`lib.contextMenu` / `lib.alertDialog`): expanded to cover every `ox_lib` field type (`input`, `number`, `checkbox`, `select`, `multi-select`, `slider`, `color`, `date`, `date-range`, `time`, `textarea`), safe inline markdown in alert copy, alert sizing/overflow options and `lib.closeAlertDialog`.
- Multi-stage radial skill checks (`stages` array, 1–16 stages with per-stage key, speed and target zone, stage counter and pips), plus `lib.skillCheckActive()` and `lib.cancelSkillCheck()`.
- Deployables: a vehicle's built-in unit (a rear command tray, for example) that every player sees slide out and stow, run by cortex-lib alone. On foot, walk to the unit and hold `G`; the driver finds Deploy and Stow under Actions (`M`). The server checks every request (on foot: reach, speed, locks and keys; the driver always can) and late joiners see the unit where it was left. `deployables/config.lua` lists the models; it ships with the GSD Drone Tahoe (`GSD25DroneTahoe`), which opens its trunk before the unit slides out and shuts it after it stows. Other resources read and set it through `getVehicleDeployable`, `setVehicleDeployable`, `getVehicleDeployed` and `setVehicleDeployed`. cortex-hud 3.0.0 and older still show their own Roof control on these vehicles, which this module undoes; update cortex-hud to the next version. See [API reference](docs/api.md#deployables).
- Settings, Progress: players choose where progress bars and circles sit (bottom, middle or top), whether every action shows as a bar or a circle, and how large they are. All three default to what each script asked for.
- Settings fields accept `category` (`interface`, `notifications`, `prompts`, `progress` or `map`), so a settings host can list a script's setting in the tab players expect instead of under Scripts.
- Menu, radial and action context cleanup & collaboration: `lib.unregisterMenu`, `lib.clearMenus`, `lib.unregisterRadial`, `lib.clearRadials`, opt-in `unregisterOnClose = true` on `registerMenu` / `registerRadial` / `registerActionContext`, per-open `lib.showMenu(id, startIndex)` override, radial submenu targeting (`addRadialItem` / `removeRadialItem` / `clearRadialItems` with `parentMenuId`), and `shared = true` cross-resource submenus with automatic `onResourceStop` contributor cleanup.
- TextUI: `lib.isTextUIOpen()` returning `boolean, string?`, raised `opts.icon` limit to 128 bytes, and shared Cortex/Font Awesome SVG glyph fallback.

### Fixed
- Menus, radials, dialogs and action contexts can now open while another script (such as an inventory) holds NUI focus, and restore `SetNuiFocusKeepInput` cleanly when closed; raised menu/root radial registry caps (`MAX_MENUS = 256`, `MAX_ROOT_ITEMS = 64`).
- Menu and action context icons: unknown Font Awesome class strings (such as `fa-solid fa-siren-on`) now derive their fallback monogram from the icon name instead of the `fa-` style prefix.

## 4.1.0 (2026-11-23)

### Added
- `lib.framework`: one server and client API for Qbox, QBCore and ESX (identity, job and duty, groups, cash and bank, items, usable items, load and unload events), so a resource does not need its own bridge. It loads only in resources that use it. Money and item calls return `true` only for a confirmed change and a code otherwise; `unknown` means the change may have applied and must not be retried or refunded. `setr cortex_framework` and `setr cortex_framework_inventory` override detection. Checked in game on Qbox. On QBCore 1.3.0 and ESX Legacy 1.16.3 the server side was run on real servers; the client side has not been played with a player in game yet. See [API reference](docs/api.md#framework-server-and-client).

### Changed
- Notifications appear at the middle right of the screen by default. Settings > Notifications > Position has two new choices, Middle right and Middle left. A player whose position was still Top right moves to Middle right once and can switch back there.
- The Modern skin no longer draws a card behind notifications or the Look list. They sit on the scene with a round coin and a sentence-case title, like the Cortex look. Lore Friendly keeps its cards.

### Fixed
- Radial wheel: a text label (an item with no icon, or an icon name cortex-lib does not know) now stays inside its slip at every slot count. Side and diagonal slips use more, shorter lines and a smaller size, and a label that still does not fit ends in an ellipsis. The hub shows the full label when you aim at it.
- The text shadow behind Look list messages and the list wheel's title is no longer cut off into a dark box at the edges.

## 4.0.0 (2026-11-20)

### Updating from 3.7.0
- Replace the `cortex-lib` folder and restart the server, so every resource that uses cortex-lib loads this version with it.
- Prompts behave differently in every script that uses cortex-lib: a full prompt shows only within 1.5 m or when the player looks at it, and is a small ring otherwise. A script that needs a prompt visible anywhere inside `maxDistance` sets `anchor.alwaysPrompt = true`.
- Two new default keys: `E` uses the thing in front of you and `Z` is the Look key. If your server already uses either, `setr cortex_lib_use_key` and `setr cortex_lib_peek_key` change the defaults, and players can rebind both under FiveM key bindings.
- Four more default keys, shared by every Cortex resource: `X` cancels, `Y` answers, `M` opens Actions and `B` points. Each does nothing until a resource registers something on it, and in a vehicle `X` still ducks unless something is running. `setr cortex_lib_cancel_key`, `cortex_lib_answer_key`, `cortex_lib_actions_key` and `cortex_lib_point_key` change the defaults, and players can rebind all four under FiveM key bindings.

### Added
- Things (`lib.thing`): a script describes an object and what can be done to it, and cortex-lib does the rest. It finds the nearest ones, shows one key and one verb, turns the character's head to it, asks the server before anything happens, walks the character to a stand point if the verb has one, and then calls the script. See **Things** in `docs/api.md`.
- Things, server side: `lib.thing.serve(id, { coords, verbs })` checks every use against the position the server knows, the routing bucket, a per-player rate and cooldown, and a lock. `lib.thing.lock`, `touch`, `release` and `holder` let a script hold that lock for a session or for an NPC. A locked thing reads `In use` to everyone else.
- One key for every thing: `+cortex_use`, default `E`, listed under FiveM key bindings as "Use the thing in front of you". `setr cortex_lib_use_key` changes the server default. A player who rebinds it sees the new key on every thing.
- Interaction prompts: three optional fields on an anchored prompt. `note` is one short line under the selected verb. `more` folds a list that shares a key down to its selected row with a `+N` mark until the wheel moves, and it folds again 2 seconds after the last step. `blocked = true` draws a hollow disc with the label as the reason and never takes a key.
- Interaction prompts: the key disc sinks and its ring turns the accent colour while you hold the key, then springs back on release.
- Interaction prompts: `anchor.alwaysPrompt = true` keeps the old behaviour of showing the prompt anywhere inside `maxDistance`.
- Notifications: a notice can come from a named sender, such as a bank, dispatch or a contact. `lib.registerSender(id, { label, color, icon })` registers one and `sender = id` on `lib.notify` uses it. The notice shows the sender's name as its title and the sender's mark in its colour. See docs/api.md.
- Look key (default `Z`, rebind it under FiveM key bindings as "Cortex: look (HUD and recent notices)"): tap or hold it to list up to five recent notices that are no longer on screen, next to the live ones. Tap again to dismiss. The list appears already clear of any HUD element that wakes on the same press. Opening a radial shows them too. `setr cortex_lib_peek_key` sets the server default.
- Look key for resources: the `cortex-lib:peek` event, `lib.isPeeking()` and `lib.peek(active)` let a HUD wake its hidden elements on the same key instead of binding its own.
- Recent notices: the last 40 notices are kept for the session. `lib.getNoticeLog()` reads them, `log = false` on a notice keeps it out, and the `cortex-lib:noticeLogged` event fires for each one.
- Settings > Notifications > Quiet notifications: only warnings, errors and notices that wait for you appear. The rest go to recent notices. `important = true` on a notice shows it anyway.
- In cortex-hud's Streamer Mode, recent notices from a sender show the sender and title without the message text.
- Skins: `exports['cortex-lib']:setPresentationDesign('cortex'|'lore'|'modern')` restyles notifications (and the Look list), progress and text UI to match a HUD design. cortex-hud sets it from its active design; `nil` hands it back, and it clears when the resource that set it stops.
- Settings hosts: `getSettingsSchema()` returns every settings tab with its fields and values, and `setHostedSetting(tabId, key, value)` changes one toggle, slider, select, colour or sound setting in any tab, checked against that tab's own fields. Only resources listed in the `cortex_lib_settings_hosts` convar can call them, and writes are refused while the Settings page is open.
- Settings hosts also take text and input settings through `setHostedSetting`, and `runHostedAction(tabId, key, action)` presses a settings button for them, raising the same `cortex-lib:settingsAction` event the Settings page does.
- When a settings host is running, the Settings key, `cortexsettings`, `openSettings()` and `openSettingsMenu()` open that host's settings instead of the Cortex Library page. A host exports `openSettings()` and `closeSettings()`; the Library page still opens when no host is running or the host declines.
- Cortex keys: four shared mappings every Cortex resource uses for the same job. Cancel (X) stops the newest thing the player started, Answer (Y) answers the newest invite or check, Actions (M) opens one wheel built from every resource's actions, and Point (B) gives taps and holds to the right owner. Resources use them through `lib.keys` or a copy of `imports/keys/client.lua`, detect them with the `cortex_keys` manifest flag, and keep their own mappings on older cortex-lib. A cancelable progress bar joins the Cancel key; Backspace, Esc and right mouse still cancel it. See `docs/keybindings.md`.

### Changed
- Interaction prompts: the full prompt now shows only when you are within 1.5 m of it or looking at it. Otherwise it stays a marker, and cannot be used until it becomes a prompt.
- Interaction prompts: the marker is now a 12u ring, about half its old size, with no centre dot.
- Notifications: the icon now sits in a round dark coin beside the title, and the coloured rule on the left edge is gone.
- Menus, the fan radial, Settings, dialogs, text UI and the pause menu no longer draw an accent bar on the edge of a hovered or selected row. Hover is a wash and the selected row is the paper one.
- The accent bar is gone from beside titles (menus, dialogs, Settings, the debug panel), from the quick menu's edge and title, from the top of an open dropdown and from under a focused field. Fields have no bottom line at all now: a field is a plain filled box, a focused field gets a lighter fill, and a field with an error gets a soft red fill.

### Fixed
- Interaction prompts: a prompt out of range, off screen or showing only as a marker no longer takes its key from the prompt in front of the player. Standing at one `E` prompt with another on the wall nearby showed two dots and neither could be used; now the one in front of you shows and works.
- Interaction prompts: when two separate prompts in range share a key, the one nearest the centre of the screen is the one you can use, so you pick by looking at it. A running hold keeps its prompt until it ends.
- Interaction prompts: a screen prompt (for example STAND while sitting) is no longer hidden by a higher-priority world prompt the player is nowhere near.

## 3.7.0 (2026-11-13)

### Added
- World screens: `lib.worldScreen` puts a web page on a prop's screen and lets the player point at it, with texture swaps, variant pools and cursor hit tests. See docs/api.md.
- Radial: a second style. Players pick **Wheel** or **Fan** in Settings > Interface > Radial menu style; `setr cortex_lib_radial_style fan` sets the server default. Fan lists the actions by name in a curved column to the right of the pointer, with the aimed row's description under it, so a radial can replace a small list menu.
- Radial: `title` on `lib.registerRadial` names the menu, shown in the idle hub or above the fan.
- Radial: items take `badge` (a count or short tag) and `confirm` (true or a message). A confirm item turns red on the first select and runs on the second, a guard against slips on destructive actions (not a permission check).
- Radial: controller support. The right stick aims, A selects, B goes back, RB / LB change pages.
- Server accent colours: `setr cortex_lib_accents "Name=#rrggbb;Other=#rrggbb"` puts up to 8 of your own swatches first in Settings > Shared accent, and `setr cortex_lib_accent_default "#rrggbb"` sets the default (on its own, it adds that colour as a "Server" swatch when it isn't one of the built-in ones).

### Changed
- Settings: a resource's tab can hold up to 128 fields instead of 64. Cortex Echo needs this to show shape and colour pickers for all of its sounds.
- Radial: redesigned. One to three items are wide petals instead of thin slips, and two items sit left and right. The hub shows the menu title (or the label that opened a submenu) instead of the full breadcrumb, and an unknown icon name shows the item's label instead of a monogram.

### Fixed
- Italic titles, values and key hints in menus, dialogs, the radial, the pause menu and Settings no longer lose the edge of their last letter.
- A progress bar cancelled while its animation or prop was still loading no longer starts that animation or spawns the prop afterwards.
- Thermal: night light volumes (streetlight and lamp haze from graphics packs such as QuantV) no longer show as large flat blobs in thermal views. Cortex PolCam and Cortex Binoculars both get the fix.
- Copy to clipboard works in the FiveM browser again.

## 3.6.0 (2026-11-04)

### Added
- Volumetric lights: `glareSize`, `glareGrowth`, `glareFocus` and `glareLift` shape the glare at the lamp. The defaults keep the old glare.

### Fixed
- Settings: a resource's saved settings could read back as defaults after a relog, or after that resource restarted, so Cortex Chat and other scripts ignored what the player had saved even though Settings showed it. cortex-lib now finds a resource's settings the first time it asks for them, not only at startup.

## 3.5.0 (2026-11-01)

### Added
- Settings has its own key: **I** opens it on every server, with or without cortex-hud. Players rebind it in Settings > Key Bindings > FiveM ("Cortex: open settings"); `setr cortex_lib_settings_key <key>` changes the default, and `""` leaves it unbound. The manifest declares `cortex_settings_key '1'` so consumers can skip binding their own.
- Callout styles: `lib.showCallouts({ style = ... })` picks one of four looks. `ink` is the default and unchanged; `slip` puts each row on an ink slip with square pins; `paper` makes paper tags with ink chips, paper leaders and diamond pins; `draft` uses upright lettering, underlined chips, leaders that end on a bar and ring pins. Every style keeps the same sizes, so labels sit in the same places. `lib.getCalloutStyles()` lists them, and `lib.prepareCallouts(style)` paints the pins in the style the first session will use.

### Changed
- Settings is a script library: scripts are listed down the left, grouped Everyday, Equipment, Activities, Staff and Other with a setting count each, with search at the top. The open script's title and count sit above its settings, and its sections are chips beside the Advanced switch. The horizontal tab strip and the section list are gone. Resources pick their group with `{ group = '...' }` on `registerSettings` or a `group` field in their settings definition; Cortex resources are placed automatically.
- Keycaps: menus, Settings, dialogs and the quick menu draw an opposite arrow pair as one axis keycap, as world prompts already did, and Backspace reads BKSP everywhere.
- Quick menu: brought in line with the Cortex design rules with the same layout. Panels use the shared neutral ink instead of a teal tint, every colour comes from a token, rings and rules are at least 3u, and the clock colon, session dot, beacons and terrain no longer loop. Small labels are larger and higher in contrast.
- Radial: the legend no longer repeats RMB Back/Close; the centre already names it.
- Settings: the Escape hint reads "Discard & resume", which is what it does.

### Fixed
- Settings: Save and Apply only write the settings that changed. They used to rewrite every setting of every tab to disk, which spiked cortex-lib's CPU for a second or two on each save.
- Settings: Escape while searching clears the search and keeps unsaved changes; the next Escape leaves. It used to discard and close at once.
- Settings: the count reads "1 RESULT" and "1 SETTING" instead of "1 RESULTS".
- Dialogs: the Cancel and Confirm row lines up with the fields above it.
- Notifications: the "+N held" count, and the progress cancel hint, are body size so they stay legible at 720p.
- Settings: the search bar and text fields drew the browser's grey input border inside their ink well, so search showed a box within a box. Both now reset it, like the hex and dialog inputs.
- Settings reopens on the tab, section and Advanced switch the player last used instead of jumping back to Cortex. The place is matched by tab id and kept across reconnects; if that tab is gone, Settings opens on the first tab.
- Notifications: a notice sent without a title and longer than one short line used to show as bare body text with no display title. It now takes its title from its own lead: the text before a colon ("Applied Parka layers: ..."), or a short first line or first sentence. Copy with no lead is titled by its type (Done, Notice, Warning, Error). Notices that already have a title, and short single lines, are unchanged.
- Callouts: a leader that ran straight into another pin used to lose its label to hover. It now steps round the pin: a label beside the entity steps up or down within its first row, and a label above goes along to either end first. Layouts that already routed clear are unchanged. The `draft` bar sits across the first row wherever the leader meets it.

## 3.4.0 (2026-10-18)

### Added
- World prompts and lists are drawn by the game from one DUI texture and pinned to their anchors at render time, so they no longer trail or stutter when the camera turns. If the DUI cannot load, the previous NUI layer takes over. Turn it off with `set cortex_lib_world_dui 0`.
- World markers (the dot and ring) are drawn natively for the same reason, and fade in.
- Key glyphs: an opposite arrow pair ("← →", "↑ ↓") shows as one axis glyph.
- Callouts (`lib.showCallouts`): pins on the parts of a vehicle or any entity, each joined by a square leader to a label beside it, with a block of switches. The player points with the game's cursor and clicks while still driving or walking; nothing takes NUI focus. Display only: the calling resource decides what every label says and acts on `select`, `wheel` and `closed` events. Labels are drawn by the game from one DUI texture pinned at render time and fall back to game text if the DUI cannot load. See **Callouts** in `docs/api.md`.

### Changed
- Settings: when the tabs no longer fit on one row, the row scrolls sideways, with arrows at both ends that page it. An arrow shows a dot when a tab with unsaved changes is scrolled out of view on that side.
- License: Cortex Library now ships under the Cortex Library Free Use License instead of MIT. It stays free to use and modify on servers you own or run, including commercial ones; it may not be sold or redistributed. Share the official download link.
- Drop-in update. Restart cortex-lib before the resources that use it.

### Fixed
- Settings: a controller's left and right switch tabs. They used to move focus off the tab row, so only the first tab could be opened.

## 3.3.1 (2026-10-12)

### Added
- Update check: on start the server asks GitHub once for the latest release and prints `Update available: <version>` with the download link when it is newer than the installed library, or `Version <x> is up to date`. A failed check prints one line and changes nothing. Turn it off with `set cortex_lib_version_check 0` in server.cfg.

## 3.3.0 (2026-10-12)

### Added
- Radial menus: `releaseSelect = true` on `lib.registerRadial` lets a hold-to-open key select the item under the pointer when released. Releasing over nothing leaves the menu open. Off by default.
- Menu icons: `traffic-cone`, `road-barrier`, `work-light` and `scene-marker`.
- Prompts and notices step around the voice indicator (`.cx-voice-shell`, `.voip-container-modern`) as they do around the location plaque.

### Fixed
- `lib.placement`: mouse-button bindings register through the mouse mapper (they were left unbound), left click confirms whatever an older saved binding says, and map geometry no longer reads as an invalid surface. Only peds and vehicles are refused.
- Target interaction panels keep their keys inside the panel when a long
  player or target label truncates, including at 720p.
- The controls legend reports its full height to HUDs that share the bottom-right corner (`LocalPlayer.state.cortexHelpLegend`). It was measured while still sliding in, so it came up about 6 units short and the cortex-hud voice indicator sat on the legend's top edge. It is now measured from layout, and measured again after the entrance, on resize and when the safe zone changes.

## 3.2.0

### Added
- Cortex settings → Graphics → **Volumetric lights** (`volumetricLights`, off by default). `lib.volumetric.playerEnabled()` and
  `onPlayerSetting(fn)` let a lamp follow it live (preview, Discard, Save); cortex-flashlight and gsd-arges
  use it, cortex-polcam does not and keeps its beam.
- `lib.volumetric` option `openFade`: how much of a beam that lands on nothing fades out (default 0.2, unchanged for cortex-polcam and gsd-arges). Rings are packed towards the lamp, so 0.2 is a single segment and seen down the beam it reads as a straight cut; cortex-flashlight uses 0.65.
- Interaction prompts and markers hide while `LocalPlayer.state.cortexCharacterSelect` is true (set by cortex-multicharacter) and come back when it clears; registrations are kept.

### Fixed
- `lib.volumetric`: a moving lamp's beam ends where its axis meets the surface this frame. The length came from a ray up to 90 ms old, cast from where the lamp was then, so a torch swinging as its holder walked had its beam end step about ten times a second. The ray now only finds the surface; the distance is re-solved against it every frame, except when the axis has swung off it, where the ray distance stands until the next ray.
- Settings: nothing could be saved (Apply failed / Save failed) when any registered tab had a stale stored value, such as an option the tab no longer offers or a slider value outside its range. Save sends every tab and one invalid value rejected the whole batch. Registered tab values are now checked on load like the Cortex tab's and fall back to the default; a rejected Save names the tab and key in the F8 console. `tests/settings_stale_values_spec.lua`.
- `lib.vehicleReplay`: wheel natives are looked up through the environment instead of `rawget`, so FiveM's lazily created native wrappers are found.

## 3.1.0

### Added
- Consumer-local `lib.placement` model loading and cancellable placement preview with bounded asynchronous surface probes, session-owned input and independent cleanup. The consumer server owns authorization, accounting and entity creation. See `docs/placement.md`.
- Help legend: publishes how far it reaches up from the bottom of the screen as `LocalPlayer.state.cortexHelpLegend` (NUI px, 0 when hidden, local only), so HUDs in other resources can keep the bottom-right corner clear.
- `lib.sensors` (`imports/sensors/client.lua`): the FLIR thermal and phosphor night vision sensors,
  moved out of cortex-polcam so other optics share them. Thermal palettes override and restore the
  seethrough visual settings; night vision grades a timecycle modifier with automatic gain, a manual
  knob and caller-supplied bright-source protection. Resources without the `lib` loader can include
  the file as a client script and use the `CortexSensors` global. See `docs/sensors.md`.

### Fixed
- Radial items registered from another resource were rejected (`invalid_item`) or never fired: their
  `onSelect` arrives as a Cfx funcref (a callable table), and validation and dispatch only accepted Lua
  functions. Both now accept callables; `tests/radial_funcref_spec.lua` covers it. The removed per-resource
  `.menu-shell` background for `cortex-emotemenu` no longer overrides that resource's own surface.

### Validation
- Six placement fixture scenarios and two independent cleanup regression probes pass. FiveM input, model grounding and CEF calibration remain pending user acceptance.

## 3.0.0

### Action required
- Update consumers using the removed UI app API before upgrading. Replace the complete library folder, then restart cortex-lib before consumers. No SQL migration is required.

Every shared surface redesigned to `CORTEX-DESIGN.md`; see `DESIGN.md` for the brief behind each one.

### Breaking
- Removed registered UI apps: `registerUiApp`, `unregisterUiApp`, `openUiApp`, `updateUiApp`, `closeUiApp`
  (and their exports), the `cortex:uiEvent` callback and the bundled weather-zone editor.
- Removed the **Dynamic UI** settings tab and the per-resource "independent appearance" switches. Shared
  accent, surface opacity, motion and overlap avoidance moved to the Cortex tab under the same storage keys;
  saved values migrate automatically.
- World prompts now sit with the key disc on the anchor and the label to its right (lists, markers and single
  prompts share one anatomy). Consumers need no changes.

### Added
- Server group-job helpers over cortex-phone, with unavailable-service fallbacks and registration replay after phone restarts.
- Shared vehicle wheel-speed and suspension telemetry for Director and Rewind.
- Custom six-digit hex accents alongside the built-in colour presets. Dark accents are lightened for readable ink text.
- The shared presentation adapter supplies an accent-derived deep colour for marks on paper.
- Interaction **markers** (a small dot in a ring between `maxDistance` and the new optional
  `anchor.markerDistance`) that grow into the full prompt in range.
- Merged interaction **lists**: nearby prompts become one GTA-style list; the mouse wheel picks the row that
  owns a shared key. `isInteractionActive` follows the selection.
- Player settings: UI scale, text size, control hints, notification duration and limit, distant markers,
  prompt size, invert list scroll, progress percentage. Pushed to the NUI as `cortex:prefs`.
- Settings darken the screen and blur the game natively while open.
- Menu: `disabled` rows, Home/End/PageUp/PageDown, wheel scrolling, `‹ value ›` chevrons.
- Radial: direction selection from anywhere on screen, number keys 1–8, Q/E/wheel paging with page dots,
  optional `description` and `disabled` items, breadcrumbs, remembered page.
- Dialogs: number stepper with optional `min`/`max`/`step`, password reveal, required-field validation.
- Help (`lib.showHelp`) is a bottom-right controls legend; text UI renders `[KEY]` tokens as keycaps.
- Progress end reports completion; completed and cancelled states are shown.
- Skill checks: `sensitivity` option for trace; one smooth sweep completes it (wobble and pauses no longer
  reset it). `mash` and `trace` games added to cortex-minigames.

### Changed
- Focus tint follows the selected shared accent.
- NUI split into `ui/core` (tokens, base helpers, shared kit) and one module per surface in `ui/surfaces`.
- Skill checks restyled to match cortex-minigames.
- Quick menu: removed the coloured edge glow and hairlines; hints use the shared keycaps.
