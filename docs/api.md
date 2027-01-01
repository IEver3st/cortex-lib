# Developer API

For installation and player settings, read the [customer guide](../README.md). This reference is for developers integrating Cortex resources.

## Features

| Module | Context | What it does |
| :--- | :---: | :--- |
| `notify` | client | HUD toasts, progress bars, alert dialogs, text UI and helpers (`success`, `error`, `info`) |
| `callback` | shared | Promise-style client ↔ server RPC with `await` support |
| `groups` | server | Crew and group-job helpers over cortex-phone (members, jobs board, stages, payouts); nil-safe when the phone is stopped |
| `menu` | client | Keyboard and mouse NUI menus with nested options |
| `radial` | client | Radial menu picked by direction, with pages and nested submenus |
| `zones` | client | Poly, box and sphere zones — `onEnter`, `onExit`, `inside` |
| `points` | client | Distance-based point triggers — `onEnter`, `onExit`, `nearby` |
| `raycast` | client | Camera and coordinate raycasts |
| `getters` | client | Closest / nearby player, vehicle, ped and object queries |
| `vehicleReplay` | client | Shared wheel-speed and suspension telemetry for Director and Rewind |
| `disablecontrols` | client | Instance-based control locks (movement, combat, vehicle, mouse) |
| `help` | client | GTA-style controls legend (label + keycaps) at the bottom-right of the safe zone |
| `interaction` | client | Owner-scoped screen and world prompt registry + 3D NUI renderer |
| `callouts` | client | Pins, leaders and labels on an entity's parts, with a switch block, picked with the game cursor |
| `settings` | client | KVP-backed settings registry with built-in NUI settings menu |
| `timer` | shared | Pausable / resumable timer class |
| `waitFor` | shared | `waitFor(condition, timeout)` helper |
| `utils` | shared | JSON, KVP, distance, table and number utilities |
| `worldScreen` | client | DUI pages on props: texture replace with a held model, variant pools, projected-quad cursor mapping and key hit tests |
| `cache` | client | Live `ped`, `playerId`, `serverId`, `vehicle`, `seat` cache updated every 100ms |

> Client utilities from `client/utils.lua` and `client/debug_panel.lua` are also available (pool clearing, ped/vehicle helpers, camera direction, clipboard, debug panel).

---

## Requirements

- **FiveM** `cerulean` (fx_version `cerulean`, games `gta5` and `gta5enhanced`)
- **Lua 5.4** — every dependent resource must have `lua54 'yes'` in its `fxmanifest.lua`. GTA V Enhanced runs Lua 5.5, which the library also accepts; `lib.isEnhanced` is `true` there
- **cortex-lib must start first** — before any resource that uses `lib`

---

## Installation

**1. Install the resource**

Copy or clone into your server's resources, e.g.:

```
resources/[eco]/cortex-lib
```

**2. Ensure start order**

In `server.cfg` — before any dependent resource:

```cfg
ensure cortex-lib
```

**3. Load it in each dependent resource**

In your resource's `fxmanifest.lua`:

```lua
fx_version 'cerulean'
game 'gta5'
lua54 'yes'

shared_script '@cortex-lib/init.lua'
```

That's it. `lib` and `cache` are now available globally in that resource.

### Scripts that also use ox_lib

`cortex-lib` and `ox_lib` both set the global `lib`, and the one loaded last replaces the other. If a script uses `ox_lib`, load only `@ox_lib/init.lua` and call the Cortex interface through exports. They take the same arguments as the matching `lib` functions:

```lua
exports['cortex-lib']:showInteraction({ id = 'shop', key = 'E', label = 'Open shop' })
exports['cortex-lib']:hideInteraction('shop')
```

`cortex-lib` must still start before the script.

> [!CAUTION]
> If `lua54 'yes'` is missing, cortex-lib will throw on load.

---

## Quick Start

### Notifications

```lua
lib.notify({ type = 'info', title = 'Hello', description = 'World!' })
lib.notify({ type = 'success', description = 'Saved!' })
lib.notify({ type = 'error', title = 'Failed', description = 'Try again.' })

-- server -> client
TriggerClientEvent('cortex-lib:notify', source, {
  type = 'info', description = 'Sent from server!'
})
```

A round icon sits beside the message in every HUD design. Its colour recedes over the notice lifetime.
Set `showDuration = false` for a steady icon. Descriptions support inline `[KEY]` tokens.

For an objective, pass `cue = { text = 'Meet the organizer at City Hall plaza.', target = 'organizer' }`.
The HUD highlights the first literal match in the sentence. Keep the full briefing in `title` and
`description` for recent notices and as a fallback if the target is absent. The sentence has a limit
of 256 bytes and the target has a limit of 96 bytes.

The player's **Notifications** settings apply on top of your `duration`
(a 0.75, 1 or 1.5x lifetime multiplier) and cap how many are visible (3, 5 or 8). Past the cap, timed notices leave;
persistent ones are held and come back as space frees.

### Progress, text UI and the controls legend

```lua
-- Progress: bar (label, percent, 8u meter) or circle (96u ring). Returns true when it ran its duration.
local done = lib.progress({ duration = 5000, label = 'Lockpicking', style = 'circle', canCancel = true })

-- Text UI: [KEY] tokens become keycaps. Short copy reads as a display-caps action; long copy as a sentence.
-- `icon` accepts 'hand', any built-in Cortex glyph, or a Font Awesome name (up to 128 bytes).
lib.showTextUI('[E] Open trunk  [SHIFT+G] Lock', { position = 'bottom-center' })
local open, text = lib.isTextUIOpen()
lib.hideTextUI()

-- Help: a GTA-style controls legend, bottom-right inside the safe zone. `value` is space-separated keys
-- ("W S A D", "SHIFT+E", "LEFT ALT", "Esc · Backspace"); a value that is not keys renders as plain text.
lib.showHelp({ { label = 'Grab', value = 'E' }, { label = 'Back', value = 'BACKSPACE' } }, { compact = false })
lib.hideHelp()
```

- On completion the progress fill pulses to paper; on cancellation it turns sand and reads CANCELLED before
  leaving. The percent readout follows the player's **Show percentage** setting.
- The legend stays visible when the player turns control hints off, because it carries the only instructions.
  It publishes its height as `--cx-help-legend-height` so bottom-right neighbours can sit above it. Other
  resources' HUDs read `LocalPlayer.state.cortexHelpLegend`: how far the legend reaches up from the bottom of the
  screen in NUI px (0 when hidden; local only).

### Dialogs

Both dialogs yield, take NUI focus, and open as a 520u slip centre-low over a light scrim. Enter confirms,
Escape cancels (unless `cancel = false`), and the focused action flips to paper.

```lua
-- Alert: returns 'confirm' or 'cancel' (timeout, stop or a second open also return 'cancel'),
-- then why it closed: 'chosen' (the player picked), 'timeout', 'busy' (another alert was open),
-- 'focus' (NUI focus failed), 'replaced' (another modal took over), 'stopped' or 'invalid'.
local answer, why = lib.alertDialog({
  header = 'Replace equipment?',
  content = 'Your current equipment will be returned.\n\nThis cannot be undone.', -- blank line = new paragraph
  centered = false,          -- true centres title, copy and actions
  cancel = true,             -- false = confirm-only, Escape and outside clicks do nothing
  labels = { confirm = 'Replace', cancel = 'Keep current' },
})

-- Form: returns a values table, or nil on cancel/timeout/invalid input.
local values = lib.contextMenu({
  title = 'Equipment profile',
  labels = { confirm = 'Save', cancel = 'Discard' },
  values = { name = 'Patrol', count = '2', enabled = true, mode = 'standard' },
  fields = {
    { name = 'name', type = 'input', label = 'Profile name', required = true, placeholder = 'Name this loadout' },
    { name = 'count', type = 'input', inputType = 'number', label = 'Quantity', min = 1, max = 10, step = 1 },
    { name = 'code', type = 'input', inputType = 'password', label = 'Locker code' },
    { name = 'enabled', type = 'checkbox', label = 'Audio feedback', description = 'Play a click when it opens.' },
    { name = 'mode', type = 'select', label = 'Operation', required = true,
      options = { { value = 'standard', label = 'Standard' }, { value = 'night', label = 'Night patrol' } } },
  },
})
```

| Field key | Notes |
| --- | --- |
| `type` | `input` (default), `text`, `checkbox`, `select` |
| `label`, `description`, `placeholder` | Eyebrow label; `description` renders under it |
| `inputType` | `text`, `number`, `email`, `password` (Show/Hide toggle), `search`, `url` |
| `required` | Marked with a soft-red pip; Confirm is blocked with an inline error until filled |
| `min`, `max`, `step` | Optional, number inputs only: finite, `min <= max`, `step > 0`. Adds a stepper (buttons, Arrow keys, Shift = x10); results outside the bounds are rejected |
| `options` | `select` only: `{ value, label }` records or scalars (string, number, boolean) |

Text and number results are strings; checkboxes are booleans; selects return the option's value with its
type preserved. Untouched optional fields are omitted from the result.

### Callbacks

```lua
-- server
lib.callback.register('myResource:getData', function(source, key)
  -- Treat source/key as hostile input. Revalidate permissions, session state,
  -- ownership and gameplay prerequisites on the server before any mutation.
  return { source = source, key = key }
end)

-- client
CreateThread(function()
  local data = lib.callback.await('myResource:getData', false, 'test')
  print(json.encode(data))
end)
```

### Groups (server)

`lib.groups` wraps the cortex-phone group exports for job scripts. Crews form in the phone's Groups app; your job registers on its jobs board and the crew leader starts it. While cortex-phone is stopped, queries return `nil`, `{}` or `0` and mutations return `false, 'phone_unavailable'`, so your resource can start in any order. cortex-phone remains the authority for membership, job ownership and payouts; see its `APP_API.md` for limits.

```lua
lib.groups.registerJob('armoured_truck', {
  label = 'Armoured truck', description = 'Stop the truck and empty it before the cops arrive.',
  icon = 'bank', color = '#30d158', category = 'Heist', payout = 'Up to $4,000 each',
  minMembers = 2, maxMembers = 4, requireReady = true, maxActive = 1, -- extra crews queue
}, {
  onStart = function(groupId, members)
    if not enoughPolice() then return false, 'Not enough police in the city.' end
    lib.groups.setStage(groupId, { title = 'Find the truck', subtitle = 'Route 68', progress = 0 })
    lib.groups.setWaypoint(groupId, { x = 1203.4, y = 2650.1, z = 37.8, label = 'Truck route' })
    return true
  end,
  onMemberLeft = function(groupId, member, reason) end, -- 'left', 'kicked', 'dropped', 'job'
  onEnd = function(groupId, result) cleanup(groupId) end, -- abandoned, disbanded or crew too small
})

-- Later, after your own server checks:
lib.groups.pay(groupId, { amount = 8000, split = true, account = 'cash', reason = 'Armoured truck', id = 'final' })
lib.groups.endJob(groupId, { success = true, summary = 'Clean getaway.' })
```

| Function | Returns |
| --- | --- |
| `get(groupIdOrSource)`, `getPlayerGroup(source)` | Group table or `nil` |
| `getMembers(groupIdOrSource)` | Members with `citizenid`, `name`, `number`, `source` (nil offline), `online`, `leader`, `ready`, `participant` |
| `getSources(groupIdOrSource, participantsOnly?)` | Online server IDs, for `TriggerClientEvent` |
| `getSize(groupIdOrSource)` | Active members, online members |
| `isLeader(source, groupId?)`, `getJob(groupIdOrSource)`, `getPlayerGroups(source)` | Leader flag, running/queued job, summaries |
| `registerJob(id, definition, handlers)`, `unregisterJob(id)`, `setJobAvailable(id, available, reason?)`, `startJob(groupId, jobId)` | `ok, reason` |
| `setStage`, `setWaypoint`, `clearWaypoint`, `setBlip`, `addObjective`, `setObjective`, `notify`, `endJob`, `pay` | `ok` (`pay` also returns `{ paid, failed, each }`) |
| `on(event, handler)` | Listens to `memberJoined`, `memberLeft`, `memberRejoined`, `leaderChanged`, `disbanded`, `jobQueued`, `jobStarted`, `jobEnded` |

Only the resource that registered a job can change its runs. `registerJob` stores the definition and registers it again when cortex-phone restarts.

### Framework (server and client)

`lib.framework` gives a resource one API for Qbox (`qbx_core`), QBCore (`qb-core`) and ESX (`es_extended`), so it does not carry its own bridge. It loads only in resources that use it and changes nothing for the rest.

Status: checked in game on Qbox against direct `qbx_core` calls. The QBCore and ESX adapters are written against qb-core 1.3.0, qb-inventory 2.2.3 and es_extended 1.16.3 and have not been run on a live server yet.

```lua
local fw = lib.framework

local job, grade, onDuty = fw.job(source)
if job ~= 'police' or not onDuty then return end

local paid, code = fw.money.remove(source, 'bank', 250, 'Impound fee')
if not paid then
  if code == 'unknown' then return end -- may have gone through: do not retry or refund
  return lib.notify(source, { description = code == 'insufficient' and 'Not enough in the bank.' or 'Payment failed.', type = 'error' })
end
```

The framework and inventory are detected from what is started. Force either one in `server.cfg` when detection is wrong:

```cfg
setr cortex_framework qbx              # qbx | qb | esx | standalone
setr cortex_framework_inventory ox     # ox | qb | esx | none
```

Without a framework, `kind()` is `standalone`: identity falls back to the player name and license, jobs are `nil`, and money and items return `false, 'no_framework'` or `'no_inventory'`.

Server:

| Function | Returns |
| --- | --- |
| `kind()`, `inventory()`, `describe()` | `'qbx'`, `'qb'`, `'esx'` or `'standalone'`; `'ox'`, `'qb'`, `'esx'` or `'none'`; both as one line for a start message |
| `isLoaded(source)` | `true` once the player has a character |
| `characterId(source)`, `characterName(source)` | Citizen ID or ESX identifier (`nil` without a character); character name, else the player name |
| `license(source)`, `identifier(source, prefix)` | `license:...` or any other identifier, `nil` when absent |
| `meta(source, key)` | Player metadata value |
| `sourceOf(characterId)` | Server ID of that character while online |
| `job(source)` | `name, grade, onDuty, label, type`. Duty is `true` on ESX unless the job says otherwise |
| `hasGroup(source, filter)` | `filter` is a name, a list of names, or `{ name = minimumGrade }`. Jobs everywhere, gangs on Qbox and QBCore |
| `money.get(source, account)` | Balance of `'cash'` or `'bank'`, `nil` when unreadable |
| `money.add(source, account, amount, reason?)`, `money.remove(...)` | `true`, or `false, code` |
| `items.count(source, item)`, `items.has(source, item, amount?)`, `items.canCarry(source, item, amount?)` | Count; booleans |
| `items.add(source, item, amount?, metadata?)`, `items.remove(source, item, amount?, metadata?, slot?)` | `true`, or `false, code` |
| `items.usable(item, handler, { force? })`, `items.releaseUsable(item)` | `ok, code`. `handler(source, { name, slot, metadata })` |
| `onLoaded(handler)`, `onUnloaded(handler)` | `handler(source)` for every character that loads, including the ones already in; `handler(source, 'logout' or 'drop')` |
| `raw(source)` | The framework's own player object, for what the layer does not cover |

Added in framework v2 (cortex-lib 4.6.0, `lib.framework.version == 2`, also the global `CortexFramework`):

| Function | Returns |
| --- | --- |
| `setMeta(source, key, value)` | `true` when written |
| `exists(characterId)`, `nameOf(characterId)` | Whether the character exists, online or not; its name (cached 10 minutes), `'Unknown'` when missing |
| `searchCharacters(query, limit?)` | Up to 50 `{ id, name }` matching a character ID or name |
| `jobs()`, `gangs()` | The framework's job and gang definitions (gangs on Qbox and QBCore) |
| `gradeOf(definition, level)`, `isBossGrade(grade)` | The grade entry for a level; whether it is a boss grade |
| `memberships(source or player)` | Every job and gang the player holds: `{ kind, name, label, level, gradeName, isboss, bankAuth }` |
| `setDuty(source, onDuty)` | `true` when set. On ESX it uses the job's own `onDuty` when that version has it, and keeps the `cortex:onDuty` state bag in step |
| `dutyCount(filter, fallbackJobs?)` | On-duty players for a job name or type (`'leo'`, `'ems'`) |
| `dutyPlayers(jobName)` | `label, { { src, name, grade, level } }` sorted by grade |
| `onJobChanged(handler)`, `onDutyChanged(handler)` | `handler(source, job)`; `handler(source, onDuty)` |
| `isIncapacitated(source)` | `true` while dead, in last stand or cuffed |
| `vehicleCategory(modelHash)` | The framework's vehicle category, or `nil` |
| `hasVehicleKeySystem()`, `hasVehicleKeys(source, vehicle)`, `setVehicleLock(vehicle, locked)` | qbx_vehiclekeys and qb-vehiclekeys; `hasVehicleKeys` is `true` without a key system |
| `money.save(source)` | Saves the player now |
| `money.getOffline(cid, account)`, `money.addOffline(cid, account, amount, reason?, operationId?)`, `money.removeOffline(...)` | Balance and changes for a character that may be offline; online characters go through `money.get/add/remove` |
| `money.owe(cid, 'bank', amount, reason?, ref?)`, `money.settleOwed(source)` | Records a bank payment for an offline character in `cortex_fw_owed` (created on first use, needs oxmysql); paid when that character next loads on QBCore and ESX. `ref` makes a payment recorded once |
| `money.totalChecking()` | Sum of every character's bank balance plus pending owed payments |
| `onMoneyChanged(handler)` | `handler(source, account, delta, balance, reason)` after every confirmed change |
| `items.counts(source, names)` | `{ [name] = count }` |
| `items.definition(name)` | The inventory's item definition, or `nil` |
| `items.slots(source, name)`, `items.setMetadata(source, slot, name, metadata, match?)`, `items.removeSlot(source, name, slot, amount?, match?)`, `items.hasMetadata()` | Slot-level reads and changes. `match` is metadata the slot must carry, so a change never lands on a swapped stack |

`money.add` and `money.remove` take an optional fifth `operationId`, passed to the Qbox money calls. `items.canCarry` takes optional metadata.

Money and item changes only return `true` when the change is confirmed. Amounts are whole numbers above zero. A removal checks the balance first on every framework, so a bank account never goes negative through this API.

| Code | Meaning |
| --- | --- |
| `no_player`, `no_framework`, `no_inventory` | Nothing to act on |
| `bad_account`, `bad_amount`, `bad_item` | The call was wrong |
| `insufficient` | Not enough money or items; nothing changed |
| `rejected` | The framework or inventory refused; nothing changed |
| `unsupported` | Metadata or slot on an inventory without them (ESX default) |
| `taken` | Another resource already registered that usable item. Pass `{ force = true }` to replace it |
| `error` | The framework is missing the method |
| `unknown` | The change may have applied. Never retry and never refund; log it |

Client:

| Function | Returns |
| --- | --- |
| `kind()`, `isLoaded()` | As on the server, for the local player |
| `playerData()` | `{ characterId, name, job = { name, grade, onDuty, label, type } }` or `nil` |
| `job()` | `name, grade, onDuty, label, type` |
| `onLoaded(handler)`, `onUnloaded(handler)`, `onJobChanged(handler)` | `onLoaded` runs once the character's data can be read, and at once for a character already in. `onUnloaded` runs as the character leaves. On Qbox its data can still be read inside the handler; on QBCore and ESX it may already be gone, so keep what you need from `onLoaded`. `onJobChanged` passes `name, grade, onDuty, label, type` and fires once per real change, duty included |
| `raw()` | The framework's own player data |
| `inventory()`, `gang()` | `'ox'`, `'qb'`, `'esx'` or `'none'`; `{ name, label, grade, gradeName }` or `nil` (v2) |
| `money()`, `onMoneyChanged(handler)` | `cash, bank`; `handler(cash, bank)` on each change (v2) |
| `vitals()` | `hunger, thirst, stress` as 0 to 100, including esx_status (v2) |
| `isIncapacitated()` | `true` while dead, in last stand, cuffed or escorted (v2) |
| `itemCount(name)`, `playerItems()`, `useItem(entry)`, `closeInventory()` | Count; `{ name, label, count, slot, image, metadata }` list; uses an entry from `playerItems`; closes the open inventory (v2) |

`playerData().job` also carries `gradeName` in v2.

Client values are for display. Decide permissions, prices and rewards on the server.

### Zones & Points

```lua
-- box zone
lib.zones.box({
  coords = vector3(0, 0, 0),
  size = vector3(10, 10, 5),
  debug = false,
  onEnter = function() print('entered') end,
  onExit  = function() print('exited') end,
})

-- distance point
lib.points.new({
  coords = vector3(100.0, 200.0, 30.0),
  distance = 3.0,
  onEnter = function() lib.notify({ description = 'Near point' }) end,
})
```

### Menus & Radial

```lua
lib.registerMenu({
  id = 'actions',
  title = 'Actions',
  options = {
    { label = 'Repair', icon = 'wrench', args = { action = 'repair' } },
    { label = 'Clean', args = { action = 'clean' } },
  }
}, function(selected, _, args)
  print(('selected %d: %s'):format(selected, args.action))
end)
lib.showMenu('actions')

lib.registerRadial({
  id = 'doors',
  items = {
    { id = 'door_fl', label = 'Front Left', icon = 'door', onSelect = function() print('front left') end },
    { id = 'hood', label = 'Hood', icon = 'car', disabled = true, description = 'Stand at the front of the vehicle.' },
  }
})

lib.registerRadial({
  id = 'vehicle',
  title = 'Vehicle',
  items = {
    { id = 'engine', label = 'Engine', icon = 'bolt', description = 'Start or stop the engine.',
      onSelect = function() print('engine') end },
    { id = 'doors', label = 'Doors', icon = 'door', menu = 'doors', badge = 4 },
    { id = 'scrap', label = 'Scrap vehicle', icon = 'trash', confirm = 'Press again to scrap it. This cannot be undone.',
      onSelect = function() print('scrap') end },
  }
})
lib.showRadial('vehicle')
```

Menu input modes:

- Default: the menu takes NUI focus with a cursor. Up/Down move (wrapping), Left/Right change value rows, Enter selects, Space toggles check rows, Backspace and Esc close (the reason passed to `onClose` is the key). Home/End jump to the first/last row, PageUp/PageDown move a page, and the mouse wheel moves the selection. Moving the mouse over a row selects it; clicking submits, except on a check row, where a click toggles. Right-click closes with reason `'Backspace'`.
- `gameControls = true`: vMenu style. There's no NUI focus, so the player keeps moving, driving and looking around with the mouse. The scroll wheel or arrows move the selection; left click, Enter or pad A selects (and toggles checkbox rows); right click, Backspace or pad B closes with reason `'Backspace'`; Esc closes with `'Escape'`. Left/right arrows and the D-pad change value rows. Firing, aiming and weapon-wheel scrolling are blocked while the menu is open and for 300 ms after it closes. Input pauses while another UI holds NUI focus (for example chat) or the pause menu is open.
- `gamepad = false`: in game-control mode, ignores controller input.
- `startIndex = n`: highlights row `n` when the menu opens (or pass `lib.showMenu(id, startIndex)` to override per open without re-registering). Use it with `onSelected` to keep the player's place when you re-register a menu after a change.
- `unregisterOnClose = true`: automatically unregisters a one-shot menu when its session closes (Esc, submit, `hideMenu`, or modal replacement). Also supported on `registerRadial` and `registerActionContext`.
- Lifecycle & cleanup: `lib.hideMenu(runOnClose)` closes your resource's open menu, `lib.getOpenMenu()` returns the active menu id, `lib.setMenuOptions(id, options, index?)` updates options in place, `lib.unregisterMenu(id)` deletes one menu you own (closing it if open), and `lib.clearMenus()` removes all menus owned by your resource (up to 256 menus total). Programmatic `showMenu`, `showRadial`, `alertDialog`, `contextMenu`, and `showActionContext` calls open even when a third-party UI (such as an inventory) currently holds NUI focus, and restore `SetNuiFocusKeepInput` if that foreign UI remains focused after close.

Option fields: `label`, `description`, `icon`, `iconColor` (`#hex` or `var(--token)`), `values` (with `defaultIndex`), `checked`, `progress` (0-100), `close`, `args`, and `disabled = true`. Disabled rows are shown dimmed, skipped by navigation, and refused by Lua: submit, check and side-scroll callbacks for them return `option_disabled` and never reach your handlers. `icon` accepts a Cortex glyph name or a Font Awesome style string (`'car'`, `'fa-solid fa-key'`, `'wrench'`, `'shield'`, `'heart'`, `'lock'`, `'pin'`, `'money'`, …). Unknown names fall back to a monogram, and emoji render as a single-colour silhouette. Lists longer than the screen allows (at most 10 rows) scroll as a window with faded edges and a scroll rail. The header shows the position (`3 / 40`), and the footer lists the controls available for the selected row.

Radial menus:

- Two styles, picked by the player in Settings > Interface > Radial menu style (`radialStyle`, `'wheel'` or `'fan'`). `setr cortex_lib_radial_style fan` changes the server default; the player's choice wins. Consumers register one menu and get both.
  - **Wheel** (default): a ring of icon slips around a hub. The hub names the aimed item and shows its description, or the menu title and RMB Back/Close when nothing is aimed. With one to three items the slips become wide petals; two items sit left and right.
  - **Fan**: a pointer origin at the centre of the screen and a column of named rows curving to its right, with the title above and the legend below. The aimed row flips to paper and shows its description under the label. It suits menus that replace a small list menu, where the names matter more than the icons. Pointing left of the origin aims the mirrored row on the right. Up / Down step through enabled rows, Right opens a submenu and Left goes back. `appearance = 'compact-control'` and empty menus always use the wheel.
- Selection is by direction. The player moves the mouse anywhere on screen past a small dead zone around the centre, holds arrow keys (two arrows aim diagonally on the wheel), or presses `1`-`8` to pick a slip on the current page directly. On the wheel the first slip sits at 12 o'clock and the rest run clockwise. Left click or Enter confirms. A click confirms only the slip that is visibly selected, so a double-click that opens a submenu can't also fire an action inside it. Right click, Backspace or a click in the centre goes back from a submenu and closes at the root. Esc always closes. Tab / Shift+Tab cycle through enabled slips.
- More than 8 items are split into pages of 8, shown as dots with `Q` / `E` under the wheel. The mouse wheel, `Q` / `E` or PageUp / PageDown change pages, and paging wraps. The last page keeps empty ghost slots, so every direction means the same position on every page. The wheel remembers the last page per menu for the rest of the client session.
- Controller: while the player is on a gamepad, the right stick aims (same directions as the mouse), A selects, B goes back or closes, and RB / LB change pages. Pad gameplay buttons are blocked while the radial is open.
- `title` (optional string, at most 64 characters) on `lib.registerRadial` names the menu: the wheel shows it in the idle hub and the fan above the rows. A submenu without its own title shows the label of the item that opened it. Anything else returns `false, 'invalid_title'`.
- Item fields: `id`, `label`, `icon`, `iconColor`, `menu`, `keepOpen`, `onSelect`, plus the optional `description` (a string of at most 256 characters, shown in the hub or under the aimed fan row), `disabled` (boolean), `badge` and `confirm`.
  - `badge`: a non-negative integer (shown as `999+` past 999) or a string of at most 8 characters, drawn as a chip beside the item. Use it for counts such as boards placed or unread items.
  - `confirm`: `true` or a string of at most 128 characters. The first select arms the item: it turns soft red and shows the string (or "Press again to confirm.") in place of its description. A second select within 3 seconds runs it; aiming elsewhere or waiting disarms it. Use it for destructive actions. It guards against slips and is not a permission check.
  - An invalid `badge` or `confirm` returns `false, 'invalid_item'`. A disabled item is drawn dimmed and never flips to paper. Lua refuses it with `disabled_item`, so its `onSelect` never runs, even from a forged NUI click. `icon` uses the same glyph names as menus, but an unknown name shows the label instead of a monogram. A one- or two-character string (`'1'`, `'?'`) renders in display type, and an emoji renders as a silhouette.
- Submenus: the hub shows the menu's `title`, or, when it has none, the label of the item that opened the current level. Slips that open a submenu show an outward chevron. Going back re-selects the item that opened the submenu.
- `releaseSelect = true` (boolean, default off) is for menus opened while a key or mouse button is held. Releasing the right mouse button over a slip selects it, so the player can hold, drag and let go. Releasing over nothing leaves the wheel open for a normal click, and a later right click backs out as usual. It applies to the root view only; a submenu reached by release uses the normal controls. Any other type returns `false, 'invalid_release_select'`.
- `appearance = 'compact-control'` gives a smaller wheel with icon-only slips. The hub carries the label, and there's no description or controls legend.
- Show/hide/refresh/transition messages add the optional fields `trail` (the breadcrumb labels), `focusIndex` (the zero-based item to re-select after a back) and `title`; items carry `badge` and `confirm`. Controller input arrives as `radialPadAim` and `radialPadPress` for the open session. `radialClick`, `radialBack` and `radialClose` payloads are unchanged: `index` is still the source index across pages.
- Lifecycle & cleanup: `lib.hideRadial(skipTransition)` closes your resource's open radial, `lib.addRadialItem(items, parentMenuId?)` / `lib.removeRadialItem(id, parentMenuId?)` / `lib.clearRadialItems(parentMenuId?)` manage root items or items inside a registered submenu (pass `shared = true` on `registerRadial` to let other resources contribute their own owner-scoped items to that submenu), and `lib.unregisterRadial(id)` / `lib.clearRadials()` delete registered radial menus you own (up to 256 radial menus and 64 root items total). `lib.hideContextMenu()` closes your resource's active input form dialog, and `lib.unregisterActionContext(id)` / `lib.clearActionContexts()` delete registered action contexts.

---

## Senders, recent notices and the Look key

Notices come from someone, what the player missed can be read again, and one deliberate look shows everything.

### Senders

```lua
lib.registerSender('fleeca', { label = 'Fleeca', color = '#7fcf94', icon = 'F' })

lib.notify({ sender = 'fleeca', type = 'success', title = 'Deposit', description = '$2,500 deposited to checking.' })

-- a one-off sender, nothing registered
lib.notify({ sender = { label = 'Elena', color = '#e58cb4' }, description = "Car's out front." })
```

Ordinary notices show the sender, title and message inline. The round icon carries the sender's mark.
Warnings and errors use sand and red. Field cues show only the sentence and icon during play.

| Field | Notes |
| --- | --- |
| `id` | 1-48 characters: letters, digits, `_ - . :`, starting with a letter or digit. Ids are shared by every resource; the first one to register an id owns it until it stops. |
| `label` | Required, up to 48 characters. Shown as the title. |
| `color` | `#rrggbb`. Dark colours are lifted toward paper so the ink glyph stays readable. |
| `icon` | A built-in menu icon name, or one or two letters or digits, shown in capitals. Up to 64 characters. The first letter of the label is used when it is missing, unknown or an emoji. |
| `image` | `nui://resource/path.png` (png, svg or webp with transparency). Drawn as a one-colour mask in the sender's colour. |

`lib.registerSender(id, data)` returns `true`, or `false` and a reason: `invalid_sender_id`, `invalid_sender`,
`invalid_sender_label`, `invalid_sender_color`, `invalid_sender_icon`, `invalid_sender_image`, `sender_owned`,
`capacity_exceeded` (64 senders, 16 per resource). Registering your own id again replaces it.
`lib.removeSender(id)`, `lib.getSender(id)` and `lib.getSenders()` do what they say. A resource's senders are
removed when it stops. An unknown sender id on a notice is ignored and the notice shows without one.

From the server, pass `sender` (an id or a table) on the `cortex-lib:notify` event data. A malformed sender is
dropped on either side and the notice still shows, without one.

### Recent notices

Notices are kept in a log of the last 40, per client and for the session only.

| Notify field | Default | Effect |
| --- | --- | --- |
| `log` | `true` | `false` keeps this notice out of the log. Use it for noise such as a repeating hint. A notice that is not shown (Quiet notifications, or `capacity_exceeded`) is logged anyway, so nothing is lost. |
| `important` | `false` | `true` shows the notice even when the player has Quiet notifications on. |

A notice sent again under the same `id`, or repeated as a `dedupe` duplicate, updates its row and raises its
`count` instead of adding a row.

```lua
local entries = lib.getNoticeLog(10) -- newest first: id, noticeId (the id you gave lib.notify, if any), owner, type, title, description, sender, age (ms), seen, count, shown
lib.clearNoticeLog()                 -- removes your resource's entries

AddEventHandler('cortex-lib:noticeLogged', function(entry) end)
```

**Quiet notifications** (Settings > Notifications, off by default): only warnings, errors, persistent notices
and notices marked `important` appear. Everything else goes straight to the log with `shown = false`. An update
to a notice that is still on screen always goes through, so a persistent notice can be replaced or finished.
The NUI tells Lua when a notice leaves the screen (timed out, dismissed or pushed out by the visible limit), so
"on screen" follows what the player sees.

### The Look key

`+cortexpeek`, default `Z` (`setr cortex_lib_peek_key "Z"` sets the server default; players rebind it under
FiveM key bindings as "Cortex: look (HUD and recent notices)"). A tap shows for 3.5 seconds and a second tap
dismisses it; a hold shows until release, for at most a minute. While it is on, up to five logged notices that
are not already on screen (fewer when many are live, never fewer than two) list next to the live ones, away from the screen edge, newest first, with their age; ones the player
has already looked at are muted. Opening a radial counts as looking.

```lua
AddEventHandler('cortex-lib:peek', function(active) end) -- fires on each edge; false when cortex-lib stops
local looking = lib.isPeeking()

lib.peek(true)  -- hold the look open for your own surface (a phone, a wheel); false if 32 resources already hold it
lib.peek(false) -- release it; released for you if your resource stops
```

A hold from `lib.peek(true)` lapses after 10 minutes; call it again to keep it. A HUD wakes its hidden elements
while the look is on instead of binding its own "show" key. `cortex-hud` does.
While `LocalPlayer.state.cortexStreamerMode` is true (cortex-hud's Streamer Mode), sender notices in the list
show their sender and title only. `lib.getNoticeLog` is not masked.

## Interaction Prompts

Display-only prompts. Your resource owns the input — cortex-lib only renders.

```lua
RegisterKeyMapping('+exampleAction', 'Example action', 'keyboard', 'E')
RegisterCommand('+exampleAction', function()
  -- your own distance / state / permission checks here
end, false)

lib.showInteraction({
  id = 'example-action',
  label = 'INTERACT',
  key = 'E',
  priority = 10,
})

-- replace all prompts owned by this resource
lib.setInteractions({
  { id = 'throw', label = 'THROW', key = 'G', priority = 20 },
  { id = 'aim',   label = 'AIM',   key = 'RMB', priority = 10 },
})

-- GTA-style target context: actions sharing this validated panel render as
-- labeled key discs, a divider, and one filled-center context marker.
local targetPanel = {
  id = 'social-target',
  label = 'STRANGER',
  variant = 'target',
}

lib.setInteractions({
  { id = 'greet', label = 'GREET', key = 'G', priority = 20, panel = targetPanel },
  { id = 'taunt', label = 'TAUNT', key = 'H', priority = 19, panel = targetPanel },
})

lib.hideInteraction('example-action')
lib.clearInteractions()
```

Screen interactions are press-only: perform the action once from the mapped
`+command` after checking `lib.isInteractionActive(id)`. Supplying
`holdDuration` without a world anchor is rejected so the input behavior cannot
contradict the one-press screen UI.

`panel` is optional and screen-only. The supported `target` variant shows each
caller-supplied key label inside its white action disc and uses an outer ring with a
filled center for the context marker. Optional `panel.marker` accepts one letter,
digit, or `?` and defaults to `?`; for example, equipment can supply `marker = 'A'`.
Numpad action discs stack a small `NUM` caption over the digit or Enter arrow,
while the original key string remains the arbitration and accessible identity.
`id` and `label` are bounded and sanitized
at the registry boundary; panel data is copied in public snapshots so callers
cannot mutate live renderer state.

<details>
<summary><strong>World anchors (position / entity / bone)</strong></summary>

Follow a bone-less or moving object's root transform:

```lua
lib.showInteraction({
  id = 'wallet-pickup',
  label = 'PICK UP WALLET',
  key = 'E',
  holdDuration = 350,
  anchor = {
    type = 'entity',
    entity = wallet,
    model = GetEntityModel(wallet), -- optional handle-reuse guard
    offset = { z = 0.08 },
    maxDistance = 2.0,
  },
})
```

Use a named entity bone when the exact moving part matters:

```lua
lib.showInteraction({
  id = 'vehicle-door',
  label = 'OPEN',
  key = 'E',
  priority = 100,
  holdDuration = 1200,
  anchor = {
    type = 'entity-bone',
    entity = vehicle,
    bone = 'door_dside_f',
    offset = { z = 0.08 },
    maxDistance = 2.0,
  },
})

-- static world position
lib.showInteraction({
  id = 'stash',
  label = 'OPEN',
  key = 'E',
  anchor = { type = 'world', x = 0, y = 0, z = 0 },
})
```

- For `world` anchors, `anchor.offset` follows world axes. For `entity` and `entity-bone` anchors, it follows the entity's local axes.
- `anchor.markerDistance` (optional, **0-25**) sets the marker range described below. It defaults to `min(25, max(maxDistance + 4, maxDistance * 2.5))`; `0` (or any value at or below `maxDistance`) disables the marker tier for that anchor.
- The renderer revalidates entity existence, the optional expected model, range, and screen projection every frame. Bone indices are cached per entity/model pair and rebuilt automatically if the handle resolves to a different model.
- World anchors use the same key disc and may opt into the outer hold-progress ring with `holdDuration` (**100-600000 ms**).
- Start and cancel that ring from the owning `+command` / `-command` pair with `lib.startInteractionHold(id)` and `lib.cancelInteractionHold(id)`. The ring is presentation only; the resource still measures elapsed time, revalidates the target, and owns the action.
- `lib.getInteractionState(id)` returns an owner-scoped copy with `active`, `visible`, and (for a visible world prompt) `distance`. `lib.isInteractionVisible(id)` is the cheap boolean form. Check it before starting an anchored action, then revalidate entity identity and gameplay rules again before mutating anything.

</details>

- `note`, `more` and `blocked` are optional and only for anchored prompts. `note` (up to 64 bytes) is one line under the selected row. `more` (1 to 15) marks a row whose list should stay folded to its selected row, with a `+N` mark, until the wheel moves. Only rows on the selected row's key fold; rows on other keys and `blocked` rows stay on screen, and the selection starts on the first row that is not `blocked`. `blocked = true` draws a hollow disc with the label as the reason; a blocked row never takes a key, cannot hold, and reports `isInteractionVisible` only as "drawn".

### Markers and merged lists

World prompts are presented in two tiers, entirely by the renderer:

- **Marker** — a small 12u paper ring with no label, fading with distance. It shows between `maxDistance` and `markerDistance`, and also inside `maxDistance` while the player is neither next to the anchor nor looking at it. Nearby markers merge into one. Markers never make an entry `visible` and never authorize anything. Players can turn them off (Cortex settings: `promptMarkers`).
- **Prompt** — inside `maxDistance` the marker grows into the key disc and label once the player is within 1.5 m of the anchor or the anchor is within 16% of the screen height of the screen centre. It drops back to a marker past 1.8 m and 21%. A running hold keeps its prompt. Set `anchor.alwaysPrompt = true` to show the prompt anywhere inside `maxDistance`, as before.

While a prompt's key is physically held, its key disc sinks and its ring takes the accent colour, in world and screen prompts. This needs FiveM's `IsRawKeyDown`; without it prompts stay still. Punctuation keys are not tracked.

Prompt-tier anchors that project within ~6% of screen height of each other merge into **one list** at the highest-ranked entry's anchor: a rail with dots, the selected row with the full disc and large label, other rows with a dot (they share the selected row's key) or a small disc (they own a different key and stay usable). Up to four rows are visible; further rows fade out along the rail.

- **Same-key rows compete.** The selected row wins that key. `lib.isInteractionActive(id)` reflects the selection, so a consumer that gates its `+command` with `isInteractionActive` works unchanged. `lib.getInteractionState(id).active` changes when the player scrolls.
- **The wheel selects.** Only while a list that contains a key shared by two or more rows is the focused list (nearest the screen centre) does the renderer block the native weapon-wheel inputs and move the selection; a `WHEEL` hint sits under the list. It never takes the wheel when there is nothing to choose, while free-aiming, or over the pause menu. `invertScroll` flips the direction. The selection is frozen while any row's hold ring is running.
- **What the player can use wins.** An anchored entry in reach (inside `maxDistance` and on screen) claims its key ahead of any anchored entry that is out of range, off screen or only a marker, so a far registration can no longer silence the prompt in front of the player. When two separate lists in reach share a key, the list nearest the screen centre owns it whatever the priorities, so the player picks by looking; the owner keeps the key until another list is clearly closer to the centre (5% of screen height), and a running hold keeps it while its anchor stays in range, even if the player looks away. A prompt appears inside `maxDistance` and stays until the player is 0.15 m past it, so standing on the edge does not flicker. Inside one list, rows keep registry rank.
- **Rows are honest.** A row is only offered while its key's owner is in the same list. An entry that loses its key to another list (or to a higher-ranked screen prompt) degrades to a marker instead of showing a key that would run something else.
- **Screen prompts.** A screen prompt competes by `priority` only with anchored entries in reach. One that outranks every in-reach anchor sharing its key keeps world rows of that key out; one that is outranked is hidden only while that anchor is in reach, and returns when the player walks away or looks elsewhere.
- Leaving the list, removing the selected entry, or stopping its owner restores normal arbitration. If the selection moves a key away from an entry with a running hold, that hold is cancelled exactly as when it loses arbitration to a higher priority.

Design implication: give actions that belong together the same key (usually `E`) and the list lets the player choose; give an action its own key only when it must stay one press away.

**Rules**

- IDs are scoped to the invoking resource.
- Max **8 prompts per resource**, **16 total** in the client registry.
- Prompts are removed automatically when their owner resource stops.
- When keys collide, one prompt is active: the selected row of a merged world list first, then anchored prompts in reach (most-centred list first), then everything else by `priority` with screen prompts ahead of out-of-reach anchors. Gate screen actions with `lib.isInteractionActive(id)` and world actions with `lib.isInteractionVisible(id)`.
- A world prompt is `visible` only while its winning entry is in range (prompt tier, not marker) and successfully projected on screen; callers cannot set renderer-owned visibility or list selection.
- `lib.startInteractionHold(id)` and `lib.cancelInteractionHold(id)` are owner-scoped and require a world prompt that defines `holdDuration`.

Available via `lib`, `lib.interaction`, and `exports['cortex-lib']`.

### Inline 2D key rings

An existing resource-owned screen can reuse the same key disc and hold ring without
creating a world anchor or showing a separate progress bar. Load
`https://cfx-nui-cortex-lib/ui/interaction-key.css` and `interaction-key.js`, then use
`CortexInteractionKey.mount(element, { item: { key, holdDuration, holdActive, holdRevision }, className: 'cortex-key-inline', decorative: true })`.
The returned `update(data)` preserves the animation for unchanged state; call
`destroy()` when removing the host. Give the host explicit dimensions and the
existing color tokens (`--hud-interaction`, `--text-primary`, `--text-inverse`,
`--state-focus`, `--shadow-color`). Supply an accessible key label on the host.
Optionally set `--cortex-interaction-ring-stroke` / `--cortex-interaction-ring-progress-stroke`
(viewBox units, default `3` / `3.4`) to keep the ring at least 3u on small hosts.

This shares the renderer used by registered prompts, not their registry or input
ownership. The consumer measures the continuous hold, cancels on release/context
loss, and rechecks gameplay eligibility before acting. Send start/cancel state
only; increment `holdRevision` on each new hold. `cortex-death` is the 2D consumer.

### Performance pattern

Register prompts on state transitions, not in a permanent `Wait(0)` loop. This keeps the export boundary and input normalization off the frame path. Repeating an identical `showInteraction` or `setInteractions` call is an optimized no-op, but event-driven ownership is still cheaper and easier to reason about.

| Hot path | Previous work | Current work |
| :--- | :--- | :--- |
| `isInteractionActive` | Deep-copy and sort the full registry per query | Direct owner/id lookup against mutation-time arbitration |
| Capacity checks | Rebuild the snapshot and scan owners | Constant-time total and per-owner counters |
| Stable visible entity-bone prompt | Resolve the bone and send NUI every frame | Revalidate the model, reuse the bone index, and skip an unchanged NUI frame |
| Moving world prompt in React | Update the root app state | Coalesce to one animation-frame update in an isolated interaction surface |
| Stable vehicle seat cache | Scan fixed seats every 100 ms | Check the cached seat once; scan the vehicle's real seat range only after a change |
| Points with nothing nearby | Resume an empty coroutine every frame | No frame coroutine until the detector finds a nearby point |

```lua
local benchPoint = lib.points.new({
  coords = vector3(-347.14, -133.42, 39.01),
  distance = 2.0,

  onEnter = function()
    lib.showInteraction({
      id = 'mechanic-bench',
      label = 'USE BENCH',
      key = 'E',
      priority = 50,
    })
  end,

  onExit = function()
    lib.hideInteraction('mechanic-bench')
  end,

  nearby = function(self)
    if self.currentDistance <= 1.5
      and IsControlJustReleased(0, 38)
      and lib.isInteractionActive('mechanic-bench')
    then
      -- The server must revalidate the job, inventory and bench proximity.
      TriggerServerEvent('mechanic:server:openBench')
    end
  end,
})
```

Key arbitration is recomputed only when the registry, the list selection or the set of in-reach key owners changes, so `lib.isInteractionActive(id)` is a direct owner-scoped lookup. World projection is frame-bound only while a prompt, hold or focused list is on screen; marker-only frames run at ~30 Hz (the NUI eases the steps), and with nothing in range the worker polls at 50-250 ms by distance. Stable entity bones reuse their lookup, unchanged frames (compared at whole pixels) do not cross the NUI bridge, and the React interaction surface is isolated from unrelated UI.

The scheduling follows the [Cfx `Citizen.Wait` guidance](https://docs.fivem.net/docs/scripting-reference/runtimes/lua/functions/Citizen.Wait): reserve `Wait(0)` for genuinely frame-bound work, adapt idle waits, and cache infrequently changing native results. The cache and points lifecycles are adapted from proven [ox_lib cache](https://github.com/overextended/ox_lib/blob/main/resource/cache/client.lua) and [points](https://github.com/overextended/ox_lib/blob/main/imports/points/client.lua) patterns while retaining cortex-lib's existing public values and callback timing.

---

## Things

A thing is an entity your script hands to cortex-lib together with what can be done to it. You stop drawing prompts, registering a key and checking distance. Needs the cortex-lib release after 3.7.0.

Client:

```lua
local machines = lib.thing({
    id = 'machine',
    range = 2.2,
    markerRange = 9.0,
    status = function(ctx) return ctx.data.soldOut and 'Sold out' or nil end,
    verbs = {
        { id = 'use', label = 'Use', server = true,
          run = function(ctx) openKeypad(ctx.data) end },
        { id = 'service', label = 'Service', server = true,
          can = function(ctx) return isMine(ctx.key) end,
          run = function(ctx) openService(ctx.data) end },
    },
})

machines:add(entity, { key = rec.id, data = rec, anchor = { offset = vec3(0.0, 0.0, 0.3) } })
machines:remove(entity)
machines:destroy()
```

- `key` is your own id for one instance: an integer or a short string. The server sees the key, never the entity.
- `can(ctx)` returns `true`, `false` (the verb is absent) or `false, 'reason'` (the reason shows as the status line).
- `label` is a string of up to 24 characters or a function returning one. Status lines and reasons are cut at 40.
- `hold = ms` makes the verb a hold. cortex-lib measures it and cancels it if the key is released or the prompt stops being usable.
- `stand = function(ctx) return coords, heading end` is where the character walks first. A point farther than `range` + 1 m from the entity is ignored. Reduced motion skips the walk.
- `run(ctx, reply)` is called after the server said yes and the walk ended. `reply` is whatever the server handler returned after `true`. `cancel(ctx, why)` is called if the use ends between the yes and `run`.
- `ctx` has `entity`, `key`, `data`, `coords`, `distance`, `verb`, `locked`, `hold()` and `done()`. The thing's prompt is hidden while `run` executes. Call `ctx.hold()` to keep it hidden after `run` returns and `ctx.done()` when the player is free again. The prompt also returns when the player's lock on the thing is released or runs out.
- `lib.thing.busy(true)` hides every thing while your script has the player (a phone, cuffs, a carry). It is cleared when your resource stops.
- Nothing shows while the player is dead or downed (`isDead` or `inLaststand` player state), ragdolling, in a vehicle, swimming, in NUI focus, in the pause menu, placing an object with `lib.placement` or in a skill check.

Server:

```lua
lib.thing.serve('machine', {
    coords = function(key)
        local m = Machines.get(key)
        return m and vec3(m.x, m.y, m.z), m and m.bucket
    end,
    verbs = {
        use = { range = 2.5, cooldown = 800, lock = 30,
                run = function(src, key) return canOpen(src, key) end },
    },
})

lib.thing.lock('machine', key, holder, seconds)
lib.thing.touch('machine', key, holder, seconds)
lib.thing.release('machine', key, holder)
lib.thing.holder('machine', key)
```

- `coords(key)` is required. A use is refused unless the player's ped is within the verb's `range` of that position and in that routing bucket. Return bucket `-1` for a thing that exists in every bucket.
- `coords` and `run` are called across resources: do not yield in them (no `Wait`, no awaited callback or query).
- `run(src, key)` returns `true`, `true, reply` or `false, 'reason'`. An error is a refusal.
- `lock = seconds` takes the thing's lock for the asking player before `run` and gives it back if `run` refuses. A player holds one such lock at a time until you renew it: after `touch` or `lock` it is yours and a later use elsewhere does not move it. Renew it with `touch` for as long as your session lasts; a lock you have not renewed is given back when the use ends on the client.
- `holder` is a player source or a string tag, so a script can hold the lock for an NPC. The four lock calls only reach things your own resource serves.
- A lock ends at `release`, when its lease runs out, when its player drops, or when your resource stops. It lives in cortex-lib's memory, so keep your own rules underneath it.
- The lock keeps two people off one thing. It is not a till: who gets the last item is still your sale code's decision.

Every thing shares the `+cortex_use` key and one quota of 8 prompt rows. Do not keep your own key mapping for a prompt you moved to a thing. List cortex-lib in your `dependencies` so your script restarts with it; things are not re-registered for a script that outlives a cortex-lib restart.

## Deployables

A unit built into a vehicle model that slides out and stows: the rear command tray on the GSD Drone Tahoe. cortex-lib runs the whole feature itself, so no other resource has to be installed for it. Each client scrubs the model's animation clip, the server owns who may move it, and the state lives on the vehicle, so a player who joins or comes into range later sees the unit where it was left.

Players use it two ways:

- On foot at the unit: hold `G` (`Deploy rear unit` / `Stow rear unit`).
- From the driver seat: Actions (`M`), then Deploy or Stow.

`deployables/config.lua` lists the models:

```lua
CortexDeployables = {
    key = 'G',
    hold = 650,
    reach = 3.0,
    vehicleKeys = 'auto',
    models = {
        ['GSD25DroneTahoe'] = {
            deploy = 'Deploy rear unit',
            stow = 'Stow rear unit',
            anchor = vector3(0.0, -2.95, 0.50),
            trunk = true,
            dict = 'va_DroneTahoeAni',
            clip = 'DroneTahoe',
            bone = 'misc_whiteboard',
            stowedY = -2.28,
            deployedY = -3.16,
        },
    },
}
```

- `key` and `hold` are the on-foot prompt's key and hold time in milliseconds. `reach` is how close to `anchor` the player has to stand, in metres.
- `vehicleKeys = 'auto'` asks `qbx_vehiclekeys` when it runs: a locked vehicle, or one with another player inside, needs the keys. `'none'` skips the key check.
- `anchor` is where the prompt sits, as an offset from the vehicle's origin. `trunk = true` opens the trunk before the unit moves and shuts it after it stows.
- `dict` and `clip` are the animation the model ships. `bone` is a bone that travels with the unit; `stowedY` and `deployedY` are that bone's local Y at each end, which is how cortex-lib knows where the unit is.

The driver can always move the unit. From any other seat it is `driver_only`. On foot the server checks reach, that the vehicle is standing still, and locks and keys.

The server refuses a request with one of these codes: `driver_only`, `too_far`, `moving`, `locked`, `occupied`, `incapacitated`, `cooldown`, `gone`, `invalid`, `unavailable`.

Client:

```lua
local unit = exports['cortex-lib']:getVehicleDeployable(vehicle)

exports['cortex-lib']:setVehicleDeployable(vehicle, true, function(ok, reason)
end)

AddEventHandler('cortex-lib:deployable:changed', function(vehicle, deployed, moving)
end)
```

- `getVehicleDeployable` returns `nil` for a vehicle that is not a deployable, otherwise `{ deployed, moving, deploy, stow }` (two booleans and the two labels).
- `setVehicleDeployable` asks the server for the local player and returns `false` when it could not ask. The callback gets `true`, or `false` and a refusal code.
- `cortex-lib:deployable:changed` fires on this client when a unit starts moving and when it arrives.

Server:

```lua
local deployed = exports['cortex-lib']:getVehicleDeployed(vehicle)
exports['cortex-lib']:setVehicleDeployed(vehicle, true)
```

- `getVehicleDeployed` returns `nil` for a vehicle that is not a deployable.
- `setVehicleDeployed` moves the unit for everyone without a player check; the rules are yours.

## Callouts

Pins on the parts of an entity (a vehicle's doors, windows, seats, engine), each joined by a square leader to a label beside it, plus a block of switches. The player points with the mouse and clicks; nothing takes NUI focus, so driving and walking stay with them. Display only, like interaction prompts: your resource registers the key, decides what every row and switch says, acts on the events and has the server revalidate.

```lua
RegisterKeyMapping('+carParts', 'Vehicle parts', 'keyboard', 'M')
RegisterCommand('+carParts', function()
  local vehicle = cache.vehicle or lib.getClosestVehicle(GetEntityCoords(cache.ped), 4.0)
  if not vehicle then return end
  local ok, err = lib.showCallouts({
    entity = vehicle,
    model = GetEntityModel(vehicle),            -- closes if the handle is reused
    callouts = {
      { id = 'door:0', offset = vector3(-0.9, 0.4, 0.3), rows = {
        { id = 'door:0', name = 'Left door', chip = 'Open' },
        { id = 'window:0', name = 'Window', chip = 'Down' },
      } },
      { id = 'trunk', offset = vector3(0.0, -2.2, 0.4), rows = {
        { id = 'trunk', name = 'Trunk', chip = 'Locked', tone = 'no' },
      } },
    },
    switches = {
      { id = 'lock', text = 'Unlocked', texts = { 'Locked', 'Unlocked' } },
    },
    chips = { 'Open', 'Close', 'Down', 'Up', 'Locked' },
    onEvent = function(event)
      if event.type == 'select' then
        TriggerServerEvent('myres:server:work', event.id) -- revalidated there
      elseif event.type == 'closed' then
        -- event.reason: 'cancel' | 'entity' | 'focus' | 'error' | 'replaced' | 'stopped'
      end
    end,
  })
end, false)
RegisterCommand('-carParts', function() lib.hideCallouts() end, false)
```

| Field | Rules |
| :--- | :--- |
| `entity` | Positive local handle. Required. Never send or persist it. |
| `model` | Optional integer; the session closes with `entity` if the handle later resolves to another model. |
| `bounds` | Optional `{ min, max }` in entity space (each axis within 100). Defaults to the model's dimensions. The labels sit outside the box it projects to. |
| `callouts` | Up to 48: `{ id, offset, order?, minor?, rows }`. `offset` is entity space (each axis within 50). `order` ranks who keeps a label when the screen is short of room (default: list order). `minor = true` shows the label only while the pin is hovered. |
| `rows` | 1 to 4 per callout: `{ id, name, chip?, tone?, hidden?, pending? }`. `name` up to 48 characters, `chip` up to 32. `tone` is `off`, `on` (accent), `you` or `no` (refused, dimmed). `hidden` leaves the row out; `pending` pulses it. The first row is large and the rest small, by declared place. |
| `switches` | Up to 24: `{ id, text, texts?, tone?, hidden?, pending? }`. `texts` lists every text the switch can show (up to 8) so its cell never moves. |
| `title` | Optional `{ name, chip? }` above the switches, for a session with no callouts (a key fob at range). |
| `chips` | Up to 64 strings: every chip a row can show. Each row's cell keeps room for the widest, so a state change repaints in place. |
| `onEvent` | Optional function or funcref, called with the events below. |
| `style` | Optional look: `ink` (default; frameless italic names, dark chips, round pins), `slip` (each row an ink slip, square pins), `paper` (paper tags with ink chips, paper leaders, diamond pins) or `draft` (upright lettering, underlined chips, leaders that end on a bar, ring pins). Every style keeps the same sizes, so the layout is the same. Let the player choose it; a new style on open callouts repaints them. |

Row and switch ids share one namespace (at most 64 characters). At least one callout, switch or title is required; malformed data returns `false, reason` (`invalid_entity`, `invalid_row_tone`, `empty`, ...), never an error. A show from inside a `replaced` or `stopped` event returns `false, 'busy'`.

| Call | Behaviour |
| :--- | :--- |
| `lib.showCallouts(data)` | Opens the invoking resource's callouts, or updates them in place when they are already up on the same entity (call it on state changes, never every frame). One session is up at a time: another resource's call replaces it and the first owner receives `closed` with `replaced`. Returns `true` or `false, reason`. |
| `lib.hideCallouts()` | Closes your session. No `closed` event. |
| `lib.calloutEffect(id, kind)` | `'pop'` after an action landed, `'shake'` after a refusal, on a row or switch id. |
| `lib.isCalloutsOpen()` | Whether your session is up. |
| `lib.getCalloutState()` | `{ open, hot = { id, callout, switch }, labels = { [calloutId] = { x, y, side } }, switches = { [id] = { x, y } }, hover = { ids }, screen = { width, height } }` in screen pixels, for tooling and tests. Presentation, not authorization. |
| `lib.prepareCallouts(style?)` | Starts the label texture and paints the pins (in `style`, default `ink`) ahead of the first session. Call once at start. Returns `false` for an unknown style. |
| `lib.getCalloutStyles()` | The styles `showCallouts` accepts, the default first: `{ 'ink', 'slip', 'paper', 'draft' }`. A consumer can check it exists before offering a style choice. |

| Event | Sent when |
| :--- | :--- |
| `{ type = 'select', id, callout, switch }` | Left click, or Enter / the controller's accept, on a row (`id` is the row id) or a switch (`switch = true`). |
| `{ type = 'wheel', id, callout, rows, delta }` | The wheel over a label; `rows` lists its shown row ids, `delta` is `-1` up or `1` down. |
| `{ type = 'closed', reason }` | Right click, Backspace or Esc (`cancel`, the pause menu is held off briefly), the entity gone or another model (`entity`), the pause menu or NUI focus (`focus`), a renderer error (`error`), another resource's session (`replaced`), or cortex-lib stopping (`stopped`). |

While a session is up the mouse moves the game's cursor instead of the camera, and looking, weapons, the phone, the radio and the pause menu are held; the arrow keys step between labels and a controller stick aims. Labels keep clear of the radar and of other owners' presentation surfaces, never cross their leaders, and stay where they were while the camera moves.

Everything is drawn by the game relative to one `SetDrawOrigin` at the entity's middle, so it stays pinned at render time. Labels are painted into one transparent DUI texture (`ui/callouts.html`) only when their text changes; if the DUI cannot load, labels are game text and every part still works. A moving entity is drawn where it will be this frame; `setr cortex_lib_callouts_predict 0` turns that off.

---

## Settings

Settings are stored per-client with `SetResourceKvp` / `GetResourceKvpString` under `cortex:<key>`. Built-ins (the **CORTEX** tab) are readable with `lib.getSetting(key)`, change through the settings transaction or `lib.setSetting`, and emit `cortex-lib:settingChanged(key, value, 'cortex')` on preview, rollback and save:

| Section | Setting | Default | Control | Purpose |
| --- | --- | --- | --- | --- |
| Interface | Interface size (`uiScale`) | 100 % | Slider 80-130 % | Scales every Cortex prompt, menu and notification. Previews on release. |
| Interface | Text size (`textSize`) | Standard | Standard / Large | Larger body text in menus, dialogs and notifications. |
| Interface | Shared accent (`dynamic_accent`) | Mint | Colour swatches + hex | Highlight colour in every Cortex interface. Five presets, or any `#rrggbb`; a colour too dark for ink text is lightened. A server adds its own presets ahead of these (up to 8 swatches in all) with `setr cortex_lib_accents "Name=#rrggbb;Name=#rrggbb"`, and sets the default for new players with `setr cortex_lib_accent_default "#rrggbb"`. |
| Interface | Surface opacity (`dynamic_opacity`) | 92 % | Slider 65-100 % | How solid menus and panels look. |
| Interface | Motion (`dynamic_motion`) | System | System / Reduced / Full | Follows the OS preference or forces reduced/full animation. |
| Interface | Avoid overlapping overlays (`dynamic_layout`) | On | Toggle | Moves notifications and prompts aside from chat, the HUD and each other. |
| Interface | Control hints (`controlHints`) | On | Toggle | Key hints under menus and prompts; a hint that is the only instruction stays. |
| Notifications | Position (`notifyPosition`) | Middle right | Dropdown (8) | Where notifications appear. Middle right and Middle left start the stack at 40% of the screen height and grow down; a stack too tall for the room below starts higher. |
| Notifications | Display time (`notifyDuration`) | Standard | Short / Standard / Long | Lifetime multiplier 0.75 / 1 / 1.5. |
| Notifications | Visible at once (`notifyLimit`) | 5 | 3 / 5 / 8 | Most notifications shown together. |
| Notifications | Quiet notifications (`notifyQuiet`) | Off | Toggle | Only warnings, errors and notices that wait for the player appear; the rest go to recent notices. |
| Notifications | Sound (`notifySound`) | On | Toggle | Plays a sound when a notification arrives. |
| Notifications | Sound preset (`notifySoundPreset`) | MP Idle Kick | Dropdown + play | Shown while Sound is on; choosing one plays it. |
| Prompts | Distant interaction markers (`promptMarkers`) | On | Toggle | Small marker for interactions that are near but not yet in reach. |
| Prompts | Prompt size (`promptScale`) | Standard | Small / Standard / Large | Size of world and screen prompts and the controls legend. |
| Prompts | Target menu size (`targetScale`) | Normal | Small / Normal / Large | Size of the `ox_target` list (0.82 / 1 / 1.2). |
| Prompts | Invert list scroll (`invertScroll`) | Off | Toggle | Flips the wheel direction in stacked prompt lists and the target menu. |
| Progress | Show percentage (`showPercent`) | On | Toggle | Percent readout on progress bars and circles. |
| Progress | Position (`progressPosition`) | Set by script | Set by script / Bottom / Middle / Top | Where progress bars and circles sit. `auto` keeps the `position` each `progressBar` call passes. |
| Progress | Style (`progressStyle`) | Set by script | Set by script / Bar / Circle | Shows every action as a bar or a circle. `auto` keeps the style each call passes. |
| Progress | Size (`progressSize`) | Standard | Small / Standard / Large | Scales progress bars and circles (0.85 / 1 / 1.2). |
| Graphics | Volumetric lights (`volumetricLights`) | Off | Toggle | Visible beams for lamps that opt in through `lib.volumetric.playerEnabled()` (cortex-flashlight, gsd-arges). cortex-polcam ignores it. The description warns that the frame-rate cost varies by hardware, graphics settings and lights on screen. |

Server defaults: `setr cortex_default:<tabId>:<key> "<value>"` replaces the default of any visible field except `buttons`, in the built-in tab (`cortex`) or a registered one. It is read when cortex-lib starts for the built-in tab and when a tab registers for the rest, so set it before `ensure cortex-lib`. Toggles take `true`/`false`, `1`/`0` or `on`/`off`; other fields take the stored option or number. The value must pass the field's own validation, otherwise the script default stays and F8 names the convar. A stored player value always wins. `getSetting`, `getTabSetting` and the `defaults` in `getSettingsSchema()` return the server default without any change in the consumer. `cortex_default:cortex:dynamic_accent` takes priority over `cortex_lib_accent_default`, and `cortex_default:cortex:radialStyle` over `cortex_lib_radial_style`. `/cortexsettings defaults` prints the local player's changed values, plus any server defaults already set, as `setr` lines in F8.

A field in any registered tab may set `category = 'interface' | 'notifications' | 'prompts' | 'progress' | 'map'`. A settings host (cortex-pause) lists that field in the matching tab instead of under Scripts; the value still belongs to the script that registered it. Other values are ignored.

`notifyDuration` is stored as the enum; the NUI receives the multiplier. A consumer tab that declares its own key with one of these names keeps its own value when that consumer calls `getSetting`/`setSetting`.

The shared NUI receives `SendNUIMessage({ action = 'cortex:prefs', data = { prefs = { scale, textSize, notifyDuration, notifyLimit, showPercent, promptMarkers, promptScale, targetScale, controlHints, invertScroll, radialStyle, progressPosition, progressStyle, progressSize } } })` when it posts `cortexPrefsReady` (once mounted, retried until answered), on every preview, on Discard/rollback, on Save/Apply and on `lib.setSetting`. `scale` is `uiScale / 100`; `notifyDuration` is 0.75 / 1 / 1.5. Shared appearance (`dynamic_*`) keeps flowing through `client/presentation.lua` → `dynamic-ui.js`.

Skins: `exports['cortex-lib']:setPresentationDesign(id)` restyles progress and text UI for a HUD design. Notifications and recent notices use the same layout across designs. `id` is `'cortex'` (the default frameless look), `'leonida'` (flat dark cards, upright caps) or `'vi'` (translucent cards, round coins, sentence-case titles); anything else returns `false, 'invalid_design'`. The last resource to set it owns it; `nil` from that owner hands it back, and it clears when that owner stops. The design reaches the NUI as `html[data-cx-design]` through the presentation profile. cortex-hud sets it from its active design unless `Config.LibSkin = false`.

Migration: values saved by the retired `cortex-dynamic` tab (`cortex:cortex-dynamic:dynamic_*`) are copied to `cortex:dynamic_*` once when an existing value is absent, then removed; its twelve `dynamic_independent_*` keys are deleted. Stored values outside a field's range or options fall back to the default.

Settings hosts: a resource named in `setr cortex_lib_settings_hosts "cortex-pause"` (comma or space separated; default `cortex-pause`; read once when cortex-lib starts) can show and change every tab on the player's behalf. `exports['cortex-lib']:getSettingsSchema()` returns the same tab list the Settings page gets (`id`, `label`, `group`, `fields`, `values`, `defaults`; the built-in tab is `cortex`). `exports['cortex-lib']:setHostedSetting(tabId, key, value)` returns `true, storedValue` or `false, reason` (`not_allowed`, `settings_open`, `unknown_tab`, `unsupported_field`, `invalid_value`). It only changes `toggle`, `slider`, `select`, `color` and `soundList` fields, validates the value against the owning tab's field, saves it and fires the same change events as a save from the Settings page.

Register your own tab:

```lua
-- lazy-load to avoid paying for what you don't use
local settings = lib('settings')
local soundOn = settings.getSetting('notifySound')

-- from another resource via exports
exports['cortex-lib']:registerSettings(
  'myResource',
  'My Resource',
  'myResource:',
  {
    { key = 'enabled', type = 'toggle', label = 'Enabled', default = true },
  },
  { enabled = true }
)
```

The third argument is the legacy icon value, a validated KVP namespace ending in `:`, or the fields table itself (then the remaining arguments shift left and values are stored under `cortex:<tabId>:`). Built-in Cortex settings keep their existing `cortex:` keys; consumer tabs should use a stable resource-specific namespace such as `myResource:`. Duplicate tab IDs, field keys, and cross-resource registrations are rejected instead of silently overwriting another owner. Registration also rejects any concrete KVP key that would overlap a built-in field or a field owned by another registered tab; a prefix may be shared only when the resulting field keys remain distinct.

Settings lists every tab in a script library down its left side, grouped under **Everyday**, **Equipment**, **Activities** and **Staff**, then any other group name alphabetically, then **Other**. Within a group the Cortex tab comes first and the rest sort by label. Pick your tab's group with a final options table:

```lua
exports['cortex-lib']:registerSettings('myResource', 'My Resource', 'myResource:', fields, defaults, { group = 'Equipment' })
exports['cortex-lib']:registerSettings('myResource', 'My Resource', fields, defaults, { group = 'Equipment' })
exports['cortex-lib']:registerSettings('myResource', { label = 'My Resource', group = 'Equipment', settings = settings })
```

A `group` field in a script definition (including one returned by a `getSettingsDefinition` export) works the same way. Group names are up to 32 characters and match case-insensitively; a group that is longer, blank or contains control characters is ignored, and the tab falls back as if it had none. Cortex resources without one fall back to a built-in map (cortex-hud, cortex-chat and cortex-inventory under Everyday; cortex-flashlight, cortex-drone and cortex-radio under Equipment; cortex-minigames under Activities; cortex-admin under Staff; and so on). Any other tab without a group goes under Other.

## Pause menu

The quick menu is disabled by default. `/cortexsettings` (bound to I, rebindable
in Key Bindings > FiveM; default set by `setr cortex_lib_settings_key <key>`) and
`openSettingsMenu()` open standalone Cortex Settings. It reopens on the tab,
section and Advanced switch the player last used. It uses the shared modal,
script tabs and native game blur, with no back arrow, game-settings tab or
keybinding link. Escape closes a dropdown first, then closes settings and rolls
back unsaved changes. Apply saves without closing; Save & Resume saves and closes.

Only the server can enable the quick menu. Put this before `ensure cortex-lib`:

```cfg
setr cortex_pause_replace_native 1
setr cortex_pause_title "CORTEX"
```

Use `0` to disable it. The switch also takes effect from the server console;
keep the value in `server.cfg` for restarts. There is no per-player `pauseMenu`
setting. Disabling an open quick menu takes the player to Cortex Settings.

When enabled, Escape, P and controller Start open the quick menu during gameplay.
It offers Resume, Map, Settings, native Key bindings and confirmed Leave server,
plus registered extension pages and locations. Settings always closes directly
back to gameplay. Map and Key bindings release NUI focus and open GTA's native
frontend, then return to the quick menu unless another frontend takes ownership.
The game retains its map, blips, legend and controls. Consumers own their native
commands and mappings; the library has no custom binding registry or editor.

`/cortexpause` and `openPauseMenu()` open the quick menu when enabled, otherwise
settings. `/cortexnative` opens the native map. Entry respects other focused NUI,
native frontends, text entry and pause-control locks. A missing NUI readiness
acknowledgement releases focus after ten seconds and temporarily bypasses Cortex
pause entry. The world keeps running while either menu is open.

Existing settings registration, listeners, action events and KVP namespaces are
unchanged. Consumers must re-register after the library restarts.

### Resource-owned pages and locations

These are **client exports** with matching `lib` facade methods. Definitions are
copied; IDs are scoped to the invoking resource. Re-registering an ID replaces
that owner's entry. Pages and locations disappear on owner stop and must be
registered again after a cortex-lib restart. Register on `onClientResourceStart`
for your own resource and for `cortex-lib`.

| API | Result and behavior |
| --- | --- |
| `openPauseMenu()` | `true` when the opening request is accepted; otherwise `false, 'ui_busy'` or `false`. Focus follows NUI readiness. |
| `closePauseMenu()` | `true` when the caller owns the custom session and it closes; otherwise `false`. Discards previews; does not close a native handoff. |
| `isPauseMenuOpen()` | Boolean covering the custom shell and its native handoff. Observation only. |
| `registerPausePage(definition)` | `true, scopedId` or `false, error`; adds/replaces a navigation page. |
| `unregisterPausePage(id)` | Removes only the caller's page; idempotent, returns `true` or `false, 'invalid_id'`. |
| `registerPauseLocation(definition)` | `true, scopedId` or `false, error`; adds/replaces a waypoint destination. |
| `unregisterPauseLocation(id)` | Removes only the caller's location; same result contract as page removal. |

A page accepts `id`, `label`, optional `description`, optional numeric `order`
(default 100, range -1000..1000), and `sections`. Each section accepts `title`,
plain-text `body`, and optional `actions = { { id, label } }`. Actions require an
`onAction(actionId)` callback in the page definition. It runs after the shell
discards previews and releases focus, allowing the resource to open its own UI.
The NUI reply acknowledges dispatch, not completion of the resource's work.
Exceptions and an explicit `false` callback result produce a failure notification.
Any privileged operation still needs the consumer's server-side authorization.
The browser cannot supply executable commands or event names.

```lua
local function registerPausePage()
    if GetResourceState('cortex-lib') ~= 'started' then return end
    local ok, result = exports['cortex-lib']:registerPausePage({
        id = 'guide',
        label = 'Player guide',
        order = 10,
        sections = {
            {
                title = 'Your preferences',
                body = 'Script preferences are stored on this computer. Use Save to keep your changes.',
                actions = { { id = 'settings', label = 'Open script settings' } },
            },
        },
        onAction = function(actionId)
            if actionId == 'settings' then
                return exports['cortex-lib']:openSettingsMenu()
            end
            return false
        end,
    })
    if not ok then print(('Pause page registration failed: %s'):format(result)) end
end

AddEventHandler('onClientResourceStart', function(resource)
    if resource == GetCurrentResourceName() or resource == 'cortex-lib' then
        registerPausePage()
    end
end)
```

A location definition is `{ id, label, category, x, y }`. Category defaults to
`Locations`; finite world coordinates must be within -20000..20000. Selecting a
location calls `SetNewWaypoint` using the registered coordinates. This adds a
directory without creating, deleting, or taking ownership of existing map blips.
The Locations navigation item appears only when destinations are registered.

Registry limits: 24 pages, 16 sections per page, 8 actions per section, 256
locations. IDs use letters/digits/underscore/hyphen, up to 64 bytes; prototype
property names are rejected. Page labels are limited to 48 bytes, descriptions
256, section titles 96, section bodies 2048, action labels 64, location labels 96,
and categories 64. Duplicate action IDs within a page are rejected.

`cortex-lib:pauseChanged(active, mode)` is a local observation event, with mode
`custom`, `native`, or `closed`. `LocalPlayer.state.cortexPauseOpen` mirrors it
locally with replication disabled. Custom NUI does not change the return value of
GTA's `IsPauseMenuActive()`. A resource that needs to gate its own script commands
should check `isPauseMenuOpen()` or this local flag as well as its normal gameplay
conditions. Do not treat that flag as server authorization.

See [pause research and runtime acceptance](pause-system.md) for native
boundaries, compatibility evidence, and the user-run checks.

---

## World screens

`lib.worldScreen` puts a DUI page on a prop and lets the player point at it. It runs in your resource and cleans up its pages and texture swaps when your resource (or cortex-lib) stops. Your resource owns the page, its messages, input mode, focus and every server check; this module only draws, swaps and maps.

```lua
local ws = lib.worldScreen
local page = ws.page({ url = ('nui://%s/web/screen.html'):format(GetCurrentResourceName()), width = 1024, height = 1280, txd = 'myres_screen' })

-- Every prop of the model now shows the page on its own screen texture. The model is held loaded so the swap survives streaming.
local swap = ws.replace({ model = 'my_screen_prop', dict = 'my_screen_prop_txd', name = 'screen', page = page })

-- Or draw it as a quad on a face in the prop's local axes (x right, y away from the viewer, z up by default).
local face = { centre = vector3(0.0, -0.31, 1.2), w = 0.30, h = 0.40 }
local geo = ws.quad(entity, face, 0.002)
ws.drawQuad(geo.corners, page.txd, page.tex, 0.0, 0.0, 1.0, 1.0)

-- Pointing: project once the camera settles (and while it moves), then hit-test the cursor each frame.
local pointer = ws.pointer({ screen = geo.corners, width = page.width, height = page.height,
    keys = { { id = 'coin', quad = ws.quad(entity, { centre = vector3(0.25, -0.31, 1.0), w = 0.05, h = 0.08 }).corners } } })
pointer:project()
local hit = pointer:hit(ws.cursor())   -- { kind = 'screen', x, y, u, v } in page pixels, { kind = 'key', id, quad }, or nil
```

| Function | |
| --- | --- |
| `page({ url, width, height, txd?, tex? })` | A DUI page and its runtime texture (`page.txd`, `page.tex`). `page:send(msg)` sends a table as JSON; `page:mouse(x, y, button?, down?)` forwards DUI mouse input; `page:destroy()`. Keep pages for the session: a destroyed DUI leaves its runtime texture behind. |
| `replace({ model, dict, name, hd?, page, timeoutMs? })` | Swaps texture `dict/name` (and its HD copy) for the page once the model has loaded, and keeps the model loaded until `swap:release()`. `swap.applied`, `swap.failed`. |
| `pool(size)` | A variant pool: `take(key)` gives the lowest free slot (0-based) or the one `key` holds, `release(key)`, `slotOf(key)`, `holder(slot)`, `free()`. A texture swap is shared by every prop of a model, so a type that needs a different picture per prop ships `size` models that each map their face to their own cell of one shared texture, and each client hands them out with a pool. |
| `cell(index, cols, rows, pageW, pageH)` | A cell's `u0, v0, u1, v1`, inset half a pixel so filtering never picks up a neighbour. |
| `quad(entity, face, lift?, grow?)` | `{ corners = { TL, TR, BR, BL }, centre, normal }` in world space. `face = { centre, w, h, right?, up? }` in the entity's local axes; `normal` is `right x up`, toward the viewer. |
| `facing(geo, point)` | True when `point` is in front of the face. |
| `drawQuad(corners, dict, name, u0, v0, u1, v1, alpha?)` | Draws a texture on a world quad this frame, both windings. |
| `pointer({ screen, width, height, rect?, keys? })` | `screen` is the four world corners (or a function returning them). `pointer:project()` re-projects for the current camera; `pointer:hit(px, py)` maps the cursor onto the page with a homography, so it stays right as the camera eases, or hit-tests `keys` (world quads). `rect` maps the screen to part of the page. |
| `cursor()` | The cursor in screen pixels: `GetNuiCursorPosition()`, or the agent pilot's cursor when it drives this client. |
| `homography(poly)`, `map(inverse, px, py)`, `inside(poly, px, py)`, `projectQuad(corners)`, `projectPoint(v, rw, rh)` | The pieces, for your own layouts. |

---

## Vehicle replay telemetry

`local replay = lib.vehicleReplay` loads the same client utility in Director and
Rewind. Loading it starts no worker. `replay.capture(vehicle)` only reads state
and returns `frame, wheelCount`, bounded to ten actual wheels. The flat frame
contains ten angular speeds followed by ten suspension-compression readings;
`frame.count` is the captured count. Unsupported/missing compression is `-1`.

`replay.interpolate(a, b, fraction)` interpolates this frame. Missing compression
holds its sentinel rather than blending into a real value.
`replay.copy(frame, output, offset, rate)` optionally scales angular speeds by
the playback rate; compression is never scaled. `replay.valid(frame, offset)`
checks the numeric fields. Offsets let Director use the same code in its flat
track storage.

`replay.apply(vehicle, frame, rate, wheelCount, offset)` writes only dedicated
wheel angular speeds, bounded by the current vehicle's actual wheel count and
network ownership. Use `0` for paused spin and a negative rate for reverse.
It does not write wheel geometry or suspension. Cfx exposes
[suspension compression readings](https://github.com/citizenfx/fivem/blob/master/ext/native-decls/GetVehicleWheelSuspensionCompression.md)
but no corresponding per-wheel setter; captured readings are telemetry, not
exact suspension playback. `replay.dent(vehicle, dent, force)` is the shared
bounded-impact primitive used by the existing damage workers.

## How It Works

**Lazy loading** — `lib` is a metatable with `__index` / `__call`. Consumer-local modules are loaded from `imports/<module>/<context>.lua` once and cached; shared files (`shared.lua`) are prepended automatically. UI-backed modules and direct client utilities resolve to cortex-lib exports so callbacks, NUI messages, focus and owner cleanup stay in the resource that owns the shared UI.

```
fxmanifest.lua          →  cerulean, gta5, lua54
resource/init.lua       →  internal lib / cache bootstrap
init.lua                →  external loader for other resources (@cortex-lib/init.lua)
imports/                →  modular lazy-loaded modules (client / server / shared)
client/                 →  directly loaded helpers + interaction renderer + debug panel
ui/                     →  React 18 NUI bundle (index.html, app.js, style.css) + vendored React
tests/                  →  in-game /cortex test menu and specs
```

Public functions are available through the global `lib`. Cortex-owned functions are also exported for explicit cross-resource use:

```lua
-- inside a dependent resource
lib.notify({ type = 'success', description = 'Hello!' })
local notify = lib('notify')
notify({ type = 'success', description = 'Hello!' })

-- cross-resource
exports['cortex-lib']:notify({ type = 'success', description = 'Hello!' })
```

---
