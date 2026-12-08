-- Standalone integration test for oxbridge/menu.lua and oxbridge/radial.lua
-- exercising real imports/menu/client.lua and imports/radial/client.lua.

local invoking = nil
local paused = false
local nuiFocused = false
local keepInputState = false
local callbacks = {}
local events = {}
local commands = {}
local keyMappings = {}
local messages = {}
local modalGeneration = 0
local activeModalSurface = nil
local activeModalSession = nil
local modalClosers = {}
local fallbacks = {}
local readyState = { menu = true, radial = true }
local mockExports = {}
local convars = { cortex_ox_radial_key = 'F1' }

local function fireEvent(name, ...)
    local list = events[name]
    if not list then return end
    for i = 1, #list do
        list[i](...)
    end
end

local function makeHostileFuncref(fn)
    return setmetatable({}, {
        __index = function()
            error('Cannot index a funcref')
        end,
        __call = function(_, ...)
            return fn(...)
        end,
    })
end

function GetCurrentResourceName() return 'cortex-lib' end
function GetInvokingResource() return invoking end
function GetConvar(name, default) return convars[name] or default end
function RegisterNUICallback(name, callback) callbacks[name] = callback end
function AddEventHandler(name, callback)
    events[name] = events[name] or {}
    events[name][#events[name] + 1] = callback
end
function RegisterCommand(name, callback) commands[name] = callback end
function RegisterKeyMapping(command, description, mapper, parameter)
    keyMappings[command] = { description = description, mapper = mapper, parameter = parameter }
end
function SendNUIMessage(message) messages[#messages + 1] = message end
function IsPauseMenuActive() return paused end
function IsNuiFocused() return nuiFocused end
function SetCursorLocation() end
function CreateThread() end
function DisablePlayerFiring() end
function DisableControlAction() end
function PlayerId() return 1 end
function Wait() end
function SetNuiFocus(hasFocus) nuiFocused = hasFocus == true end
function SetNuiFocusKeepInput(keep) keepInputState = keep == true end

exports = setmetatable({}, {
    __call = function(_, name, fn)
        mockExports['cortex-lib'] = mockExports['cortex-lib'] or {}
        mockExports['cortex-lib'][name] = fn
    end,
    __index = function(_, resourceName)
        return mockExports[resourceName]
    end,
})

lib = {
    _registerModalSurface = function(surface, closer)
        modalClosers[surface] = closer
    end,
    _acquireModal = function(surface)
        if activeModalSurface and modalClosers[activeModalSurface] then
            local prevSurface = activeModalSurface
            local prevSession = activeModalSession
            activeModalSurface = nil
            activeModalSession = nil
            nuiFocused = false
            keepInputState = false
            modalClosers[prevSurface](prevSession, 'replaced')
        end
        modalGeneration = modalGeneration + 1
        activeModalSurface = surface
        activeModalSession = modalGeneration
        return modalGeneration
    end,
    _focusModal = function(surface, session, keepInput)
        if activeModalSurface ~= surface or activeModalSession ~= session then return false end
        nuiFocused = true
        keepInputState = keepInput == true
        return true
    end,
    _matchesModal = function(surface, session, supplied)
        return activeModalSurface == surface and activeModalSession == session and supplied == session
    end,
    _releaseModal = function(surface, session)
        if activeModalSurface ~= surface or activeModalSession ~= session then return false end
        activeModalSurface = nil
        activeModalSession = nil
        nuiFocused = false
        keepInputState = false
        return true
    end,
}

local oxExports = {}
OxBridge = {
    ready = function(surface)
        return readyState[surface] == true
    end,
    define = function(_, exportName, fn)
        oxExports[exportName] = fn
    end,
    fallback = function(exportName, ...)
        fallbacks[#fallbacks + 1] = { name = exportName, args = { ... } }
        return 'fallback:' .. exportName
    end,
    normalizeIcon = function(icon)
        if type(icon) == 'table' then
            local prefix, name = icon[1], icon[2]
            if type(prefix) == 'string' and type(name) == 'string' then
                return prefix .. ' fa-' .. name:gsub('^fa%-', ''), nil
            end
            return nil, nil
        end
        if type(icon) == 'string' then
            if icon:match('^https?://') or icon:match('^nui://') then
                return nil, icon
            end
            return icon, nil
        end
        return nil, nil
    end,
    safeColor = function(color)
        if type(color) ~= 'string' then return nil end
        if color:match('^#%x+$') or color:match('^var%(%-%-[%w%-]+%)$') then
            return color
        end
        if color == 'red' then return '#ef4444' end
        return nil
    end,
}

local menuNative = assert(dofile('imports/menu/client.lua'))
local radialNative = assert(dofile('imports/radial/client.lua'))
dofile('oxbridge/menu.lua')
dofile('oxbridge/radial.lua')

local function lastMessage(action)
    for i = #messages, 1, -1 do
        if not action or messages[i].action == action then
            return messages[i]
        end
    end
    return nil
end

local function nuiCall(name, payload)
    local reply
    callbacks[name](payload, function(value) reply = value end)
    return reply
end

-- ============================================================================
-- PART 1: LIST MENU BRIDGE TESTS
-- ============================================================================

-- 1. Default disableInput (nil -> locked NUI focus, keyboard nav) & callbacks
local selectedLog = {}
local scrollLog = {}
local checkLog = {}
local submitLog = {}
local closeLog = {}

invoking = 'qbx_adminmenu'
oxExports.registerMenu({
    id = 'admin_main',
    title = 'Admin Menu',
    position = 'top-right',
    options = {
        { label = 'Plain', icon = { 'fas', 'user' }, iconColor = 'red', args = { target = 'players' } },
        {
            label = 'Weapons',
            icon = 'fas fa-gun',
            iconColor = 'javascript:bad',
            values = { 'Pistol', { label = 'SMG', description = 'Submachine gun' } },
            defaultIndex = 2,
            args = { 'pistol', 'smg' },
            close = false,
        },
        { label = 'Godmode', checked = false, progress = 140, close = false, args = { toggle = 'god' } },
    },
    onSelected = makeHostileFuncref(function(selected, secondary, args)
        selectedLog[#selectedLog + 1] = { selected = selected, secondary = secondary, args = args }
    end),
    onSideScroll = makeHostileFuncref(function(selected, scrollIndex, args)
        scrollLog[#scrollLog + 1] = { selected = selected, scrollIndex = scrollIndex, args = args }
    end),
    onCheck = makeHostileFuncref(function(selected, checked, args)
        checkLog[#checkLog + 1] = { selected = selected, checked = checked, args = args }
    end),
    onClose = makeHostileFuncref(function(keyPressed)
        closeLog[#closeLog + 1] = keyPressed == nil and '__nil__' or keyPressed
    end),
}, makeHostileFuncref(function(selected, scrollIndex, args, checked)
    submitLog[#submitLog + 1] = { selected = selected, scrollIndex = scrollIndex, args = args, checked = checked }
end))

assert(oxExports.showMenu('admin_main', 2) == true, 'ox showMenu should open')
assert(oxExports.getOpenMenu() == 'admin_main', 'getOpenMenu should return ox menu id')
assert(nuiFocused == true and keepInputState == false, 'default disableInput must lock game input')

local openMsg = lastMessage('menuOpen')
assert(openMsg.data.startIndex == 2, 'showMenu startIndex must reach NUI')
assert(openMsg.data.gameControls == false, 'default disableInput must not use gameControls')
assert(openMsg.data.options[1].icon == 'fas fa-user' and openMsg.data.options[1].iconColor == '#ef4444', 'icon tuple and safeColor must normalize')
assert(openMsg.data.options[2].iconColor == nil, 'unsafe iconColor must be stripped')
assert(openMsg.data.options[3].progress == 100, 'progress must clamp to 100')

-- Initial onSelected fires for startIndex=2 (scroll option -> isScroll=true)
assert(#selectedLog == 1 and selectedLog[1].selected == 2 and selectedLog[1].secondary == 2 and selectedLog[1].args.isScroll == true,
    'initial onSelected must pass scrollIndex and args.isScroll=true')

local session = openMsg.data.session
local rev = openMsg.data.revision

-- Move selection to checkbox option 3 -> isCheck=true
assert(nuiCall('cortex_menu_selected', { id = openMsg.data.id, session = session, revision = rev, selected = 3 }).ok == true)
assert(selectedLog[2].selected == 3 and selectedLog[2].secondary == false and selectedLog[2].args.isCheck == true,
    'onSelected on check row must pass checked boolean and args.isCheck=true')

-- Submit unchecked checkbox row first -> must receive checked=false (not nil!)
assert(nuiCall('cortex_menu_submit', { id = openMsg.data.id, session = session, revision = rev, selected = 3 }).ok == true)
assert(#submitLog == 1 and submitLog[1].selected == 3 and submitLog[1].scrollIndex == nil and submitLog[1].checked == false,
    'submit on unchecked check row must pass boolean false as 4th arg')

-- Toggle checkbox option 3 -> onCheck fires and submit receives checked=true
assert(nuiCall('cortex_menu_check', { id = openMsg.data.id, session = session, revision = rev, selected = 3, checked = true }).ok == true)
assert(#checkLog == 1 and checkLog[1].selected == 3 and checkLog[1].checked == true and checkLog[1].args.toggle == 'god')
assert(nuiCall('cortex_menu_submit', { id = openMsg.data.id, session = session, revision = rev, selected = 3 }).ok == true)
assert(#submitLog == 2 and submitLog[2].selected == 3 and submitLog[2].scrollIndex == nil and submitLog[2].checked == true,
    'submit on check row must pass checked as 4th arg and nil scrollIndex')

-- Side scroll option 2 -> onSideScroll fires and submit receives updated scrollIndex
assert(nuiCall('cortex_menu_sideScroll', { id = openMsg.data.id, session = session, revision = rev, selected = 2, scrollIndex = 1 }).ok == true)
assert(#scrollLog == 1 and scrollLog[1].selected == 2 and scrollLog[1].scrollIndex == 1 and scrollLog[1].args[1] == 'pistol')
assert(nuiCall('cortex_menu_submit', { id = openMsg.data.id, session = session, revision = rev, selected = 2, scrollIndex = 1 }).ok == true)
assert(#submitLog == 3 and submitLog[3].selected == 2 and submitLog[3].scrollIndex == 1 and submitLog[3].checked == nil)
assert(oxExports.getOpenMenu() == 'admin_main', 'close=false option must keep menu open')

-- User Backspace closes and passes 'Backspace' to onClose
assert(nuiCall('cortex_menu_close', { id = openMsg.data.id, session = session, revision = rev, keyPressed = 'Backspace' }).ok == true)
assert(oxExports.getOpenMenu() == nil and closeLog[#closeLog] == 'Backspace')

-- 2. hideMenu(true) passes nil (not 'programmatic') and works cross-resource
assert(oxExports.showMenu('admin_main', 1) == true)
invoking = 'other_resource'
oxExports.hideMenu(true)
assert(oxExports.getOpenMenu() == nil and closeLog[#closeLog] == '__nil__', 'hideMenu(true) must pass nil to onClose even cross-resource')

-- 3. disableInput = false (qbx_customs) -> gameControls = true, >64 values, defaultIndex = 0 clamped
invoking = 'qbx_customs'
local paints = {}
for i = 1, 156 do paints[i] = 'Paint ' .. i end
oxExports.registerMenu({
    id = 'customs-colors',
    title = 'Colors',
    disableInput = false,
    options = {
        { label = 'Pearlescent', values = paints, defaultIndex = 0, close = true },
    },
}, function() end)
assert(oxExports.showMenu('customs-colors') == true)
openMsg = lastMessage('menuOpen')
assert(openMsg.data.gameControls == true and nuiFocused == false, 'disableInput=false must map to gameControls=true without NUI focus')
assert(#openMsg.data.options[1].values == 156 and openMsg.data.options[1].defaultIndex == 1,
    'must support >64 values (156 paints) and clamp defaultIndex=0 to 1')
oxExports.hideMenu(false)

-- 4. setMenuOptions single append from empty options (>64 options: 122 sports vehicles!) + live update
invoking = 'qbx_adminmenu'
oxExports.registerMenu({ id = 'spawn_sports', title = 'Sports', options = {} }, function() end)
for i = 1, 122 do
    oxExports.setMenuOptions('spawn_sports', { label = 'Car ' .. i, args = { 'car' .. i } }, i)
end
assert(oxExports.showMenu('spawn_sports', 120) == true)
openMsg = lastMessage('menuOpen')
assert(#openMsg.data.options == 122 and openMsg.data.startIndex == 120, 'must support >64 options (122 cars) appended via setMenuOptions')

-- Single option live update while open
oxExports.setMenuOptions('spawn_sports', { label = 'Updated Car 1' }, 1)
assert(lastMessage('menuSetOption').data.option.label == 'Updated Car 1')

-- Full table override while open
oxExports.setMenuOptions('spawn_sports', { { label = 'Only One' } })
assert(#lastMessage('menuSetOptions').data.options == 1)

-- Switching menus via showMenu does not spuriously fire old menu's onClose
local beforeCloseCount = #closeLog
assert(oxExports.showMenu('admin_main', 1) == true)
assert(#closeLog == beforeCloseCount, 'showMenu replacement must not invoke previous onClose')

-- Resource stop cleanup closes open menu and removes owner menus
fireEvent('onClientResourceStop', 'qbx_adminmenu')
assert(oxExports.getOpenMenu() == nil, 'stopping owner resource must close active ox menu')
assert(pcall(oxExports.showMenu, 'admin_main') == false, 'stopped resource menus must be removed')

-- Ready=false falls back to OxBridge.fallback
readyState.menu = false
assert(oxExports.getOpenMenu() == 'fallback:getOpenMenu')
readyState.menu = true

-- ============================================================================
-- PART 2: RADIAL MENU BRIDGE TESTS
-- ============================================================================

-- 1. Keybind registration check
assert(keyMappings['+cortex_ox_radial'] ~= nil, '+cortex_ox_radial key mapping must be registered')
assert(keyMappings['+cortex_ox_radial'].parameter == 'F1', 'radial keybind must default to F1 (no Z collision)')
assert(keyMappings['+cortex_ox_radial'].description == 'Cortex: Radial menu (ox_lib)')
assert(type(commands['+cortex_ox_radial']) == 'function' and type(commands['-cortex_ox_radial']) == 'function')

-- Native Cortex radial item must stay isolated from ox_lib clearRadialItems
invoking = 'cortex-native'
radialNative.addRadialItem({ id = 'native-item', label = 'Native' })

-- Pressing key with empty ox root items is a no-op
commands['+cortex_ox_radial']()
assert(oxExports.getCurrentRadialId() == nil and not radialNative.isRadialOpen())

-- 2. Register submenus, root items, FA tuple, nui:// image, https:// image, string export onSelect, funcref onSelect
local exportCalls = {}
mockExports['qbx_radialmenu'] = {
    handleVehicleExport = function(selfArg, menuId, itemIndex)
        exportCalls[#exportCalls + 1] = { selfArg = selfArg, menuId = menuId, itemIndex = itemIndex }
    end,
}

local fnCalls = {}
invoking = 'qbx_radialmenu'
oxExports.registerRadial({
    id = 'vehicleMenu',
    title = 'Vehicle',
    items = {
        -- Omitted id on submenu item must be synthesized
        {
            label = 'Flip Vehicle',
            icon = 'nui://qbx_radialmenu/web/flip.png',
            iconWidth = 36,
            iconHeight = 36,
            onSelect = 'handleVehicleExport',
        },
        {
            id = 'doors',
            label = 'Doors',
            icon = 'https://cdn.example.com/doors.png',
            menu = 'doorsMenu',
            onSelect = makeHostileFuncref(function(menuId, idx)
                fnCalls[#fnCalls + 1] = { menuId = menuId, idx = idx }
            end),
        },
    },
})
oxExports.registerRadial({
    id = 'doorsMenu',
    items = {
        { id = 'hood', label = 'Hood', icon = { 'fas', 'car-side' }, keepOpen = true, onSelect = function(menuId, idx)
            fnCalls[#fnCalls + 1] = { menuId = menuId, idx = idx }
        end },
    },
})

oxExports.addRadialItem({
    {
        id = 'vehicle',
        label = 'Vehicle',
        icon = { 'fas', 'car' },
        iconColor = '#22c55e',
        menu = 'vehicleMenu',
    },
    {
        id = 'bad-img',
        label = 'Root Action',
        icon = 'javascript:alert(1)',
        keepOpen = true,
        onSelect = makeHostileFuncref(function(menuId, idx)
            fnCalls[#fnCalls + 1] = { menuId = menuId, idx = idx }
        end),
    },
})

-- Add submenu item from another resource via addRadialItem(item, parentMenuId)
invoking = 'qbx_extra'
oxExports.addRadialItem({
    id = 'extra-seat',
    label = 'Seats',
    icon = 'chair',
    onSelect = function(menuId, idx) fnCalls[#fnCalls + 1] = { extra = true, menuId = menuId, idx = idx } end,
}, 'vehicleMenu')

-- Open via +cortex_ox_radial
invoking = nil
commands['+cortex_ox_radial']()
local showRadialMsg = lastMessage('radialShow')
assert(showRadialMsg ~= nil and #showRadialMsg.data.items == 2, 'keybind must open bridged ox radial')
assert(showRadialMsg.data.items[1].icon == 'fas fa-car' and showRadialMsg.data.items[1].iconColor == '#22c55e')
assert(showRadialMsg.data.items[2].iconImage == nil and showRadialMsg.data.items[2].icon == nil, 'javascript: icon URL must be rejected')
assert(oxExports.getCurrentRadialId() == nil, 'root radial id must be nil')

local rSession = showRadialMsg.data.session

-- Click root keepOpen funcref item -> receives (nil, 2)
local clickRes = nuiCall('radialClick', { index = 1, itemId = 'bad-img', menuId = nil, session = rSession })
assert(clickRes.ok == true and #fnCalls == 1 and fnCalls[1].menuId == nil and fnCalls[1].idx == 2)

-- Navigate to vehicleMenu
clickRes = nuiCall('radialClick', { index = 0, itemId = 'vehicle', menuId = nil, session = rSession })
assert(clickRes.ok == true and oxExports.getCurrentRadialId() == 'vehicleMenu')
local subMsg = lastMessage('radialTransitionIn')
assert(subMsg.data.menuId == 'vehicleMenu' and subMsg.data.trail[1] == 'Vehicle' and subMsg.data.canGoBack == true)
assert(subMsg.data.items[1].iconImage == 'nui://qbx_radialmenu/web/flip.png' and subMsg.data.items[1].iconWidth == 36)
assert(subMsg.data.items[2].iconImage == 'https://cdn.example.com/doors.png')
assert(#subMsg.data.items == 3 and subMsg.data.items[3].id == 'extra-seat', 'submenu addRadialItem must appear')

-- Live refresh when adding to currently open submenu
invoking = 'qbx_extra'
oxExports.addRadialItem({ id = 'extra-2', label = 'Trunk', icon = 'box' }, 'vehicleMenu')
local refreshMsg = lastMessage('radialRefresh')
assert(#refreshMsg.data.items == 4, 'adding item to open submenu must live-refresh')

-- Click item with BOTH menu AND onSelect -> enters doorsMenu AND runs onSelect('vehicleMenu', 2)
clickRes = nuiCall('radialClick', { index = 1, itemId = 'doors', menuId = 'vehicleMenu', session = rSession })
assert(clickRes.ok == true and oxExports.getCurrentRadialId() == 'doorsMenu')
assert(#fnCalls == 2 and fnCalls[2].menuId == 'vehicleMenu' and fnCalls[2].idx == 2,
    'item with both menu and onSelect must navigate and invoke onSelect with parent menu id')

-- Back returns to vehicleMenu and sends focusIndex = 1
assert(nuiCall('radialBack', { menuId = 'doorsMenu', session = rSession }).ok == true)
assert(oxExports.getCurrentRadialId() == 'vehicleMenu')
assert(lastMessage('radialTransitionIn').data.focusIndex == 1, 'back must restore focusIndex of parent item')

-- Click string export onSelect in vehicleMenu -> closes radial and calls exports['qbx_radialmenu']['handleVehicleExport'](0, 'vehicleMenu', 1)
local flipNuiId = lastMessage('radialTransitionIn').data.items[1].id
clickRes = nuiCall('radialClick', { index = 0, itemId = flipNuiId, menuId = 'vehicleMenu', session = rSession })
assert(clickRes.ok == true and #exportCalls == 1)
assert(exportCalls[1].selfArg == 0 and exportCalls[1].menuId == 'vehicleMenu' and exportCalls[1].itemIndex == 1,
    'string export onSelect must receive (0, currentMenuId, itemIndex)')
assert(not radialNative.isRadialOpen(), 'non-keepOpen click must close radial')

-- Idempotent hideRadial when already closed
oxExports.hideRadial()

-- Disable radial closes when open and blocks opening
commands['+cortex_ox_radial']()
assert(radialNative.isRadialOpen())
oxExports.disableRadial(true)
assert(not radialNative.isRadialOpen(), 'disableRadial(true) must hide open ox radial')
commands['+cortex_ox_radial']()
assert(not radialNative.isRadialOpen(), 'disabled ox radial must not reopen')
oxExports.disableRadial(false)

-- Pressing keybind again while open hides it
commands['+cortex_ox_radial']()
assert(radialNative.isRadialOpen())
commands['+cortex_ox_radial']()
assert(not radialNative.isRadialOpen(), 'pressing keybind while open must toggle closed')

-- Resource stop cleanup removes items added into another resource's submenu
commands['+cortex_ox_radial']()
rSession = lastMessage('radialShow').data.session
assert(nuiCall('radialClick', { index = 0, itemId = 'vehicle', menuId = nil, session = rSession }).ok == true)
assert(#lastMessage('radialTransitionIn').data.items == 4)
fireEvent('onClientResourceStop', 'qbx_extra')
assert(#lastMessage('radialRefresh').data.items == 2, 'stopping qbx_extra must remove its items from vehicleMenu and live-refresh')

-- clearRadialItems wipes ox root items, transitions back to root, and leaves native Cortex radial intact
oxExports.clearRadialItems()
assert(oxExports.getCurrentRadialId() == nil and #lastMessage('radialTransitionIn').data.items == 0)
oxExports.hideRadial()

-- Native Cortex radial still opens its own item!
invoking = 'cortex-native'
assert(radialNative.showRadial() == true and #lastMessage('radialShow').data.items == 1 and lastMessage('radialShow').data.items[1].id == 'native-item',
    'ox clearRadialItems must never touch native Cortex radial items')
radialNative.hideRadial(true)

-- Ready=false falls back
readyState.radial = false
assert(oxExports.getCurrentRadialId() == 'fallback:getCurrentRadialId')
readyState.radial = true

print('oxbridge menu & radial spec: PASS')
