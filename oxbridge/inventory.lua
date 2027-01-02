if type(OxBridge) ~= 'table' then return end

local INVENTORY = 'ox_inventory'
local SURFACE = 'oxInventory'
local MAX_MESSAGE = 4 * 1024 * 1024
local CALLS = {
    getItemData = true,
    removeComponent = true,
    removeAmmo = true,
    useItem = true,
    giveItem = true,
    useButton = true,
    exit = true,
    swapItems = true,
    buyItem = true,
    craftItem = true,
}

local dispatch = nil
local generation = nil
local keepInput = false

local function fromInventory()
    return GetInvokingResource() == INVENTORY
end

local function isCallable(value)
    if type(value) == 'function' then return true end
    if type(value) ~= 'table' then return false end
    local mt = getmetatable(value)
    return type(mt) == 'table' and type(rawget(mt, '__call')) == 'function'
end

local function send(name, ...)
    if not dispatch then return false end
    local ok, result = pcall(dispatch, name, ...)
    if not ok then return false end
    return result
end

local function enabled()
    return OxBridge.enabled('inventory')
end

function OxBridge.inventoryState()
    if OxBridge.externalBridgeActive() then return 'cortex-oxbridge' end
    if not enabled() then return 'off' end
    if GetResourceState(INVENTORY) ~= 'started' then return 'waiting for ox_inventory' end
    return dispatch and 'cortex-lib' or 'hook missing'
end

lib._registerModalSurface(SURFACE, function()
    generation = nil
    SendNUIMessage({ action = 'oxInventory', data = { action = 'closeInventory' } })
    send('revoked')
end)

exports('_oxInventoryAttach', function(callback)
    if not fromInventory() or not isCallable(callback) then return false end
    if not enabled() then
        dispatch = nil
        return false
    end
    dispatch = callback
    return true
end)

exports('_oxInventoryMessage', function(encoded)
    if not fromInventory() or not dispatch then return false end
    if type(encoded) ~= 'string' or #encoded > MAX_MESSAGE then return false end
    SendNuiMessage('{"action":"oxInventory","data":' .. encoded .. '}')
    return true
end)

exports('_oxInventoryKeepInput', function(keep)
    if not fromInventory() or not dispatch then return false end
    keepInput = keep == true
    if generation then lib._focusModal(SURFACE, generation, keepInput, true) end
    return true
end)

exports('_oxInventoryFocus', function(focus, keep)
    if not fromInventory() or not dispatch then return false end
    if not focus then
        local held = generation
        generation = nil
        if held then lib._releaseModal(SURFACE, held) end
        return true
    end
    keepInput = keep == true
    if not generation then generation = lib._acquireModal(SURFACE, INVENTORY, true) end
    if not generation then return false end
    return lib._focusModal(SURFACE, generation, keepInput, true)
end)

RegisterNUICallback('oxInventoryReady', function(_, cb)
    cb({ ok = true })
    send('ready')
end)

local function blockInventoryEscape()
    DisableFrontendThisFrame()
    local held = false
    for group = 0, 2, 2 do
        DisableControlAction(group, 200, true)
        DisableControlAction(group, 322, true)
        held = held or IsDisabledControlPressed(group, 200) or IsDisabledControlPressed(group, 322)
    end
    return held
end

local function consumeInventoryEscape()
    blockInventoryEscape()
    CreateThread(function()
        local quietFrames = 0
        repeat
            Wait(0)
            quietFrames = blockInventoryEscape() and 0 or quietFrames + 1
        until quietFrames >= 2
    end)
end

RegisterNUICallback('oxInventoryCall', function(payload, cb)
    local name = type(payload) == 'table' and payload.name or nil
    if not dispatch or type(name) ~= 'string' or not CALLS[name] then
        cb({ ok = false })
        return
    end
    if name == 'exit' and generation then consumeInventoryEscape() end
    cb({ ok = true, result = send(name, payload.data) })
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource ~= INVENTORY then return end
    dispatch = nil
    if generation then
        lib._releaseModal(SURFACE, generation)
        generation = nil
    end
    SendNUIMessage({ action = 'oxInventory', data = { action = 'reset' } })
end)

CreateThread(function()
    TriggerEvent('cortex-lib:oxInventory:changed')
end)

if type(AddConvarChangeListener) == 'function' then
    AddConvarChangeListener('cortex_ox*', function()
        TriggerEvent('cortex-lib:oxInventory:changed')
    end)
end
