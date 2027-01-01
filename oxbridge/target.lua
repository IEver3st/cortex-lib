if type(OxBridge) ~= 'table' then return end

local TARGET = 'ox_target'
local MAX_MESSAGE = 1024 * 1024
local MAX_INDEX = 10000
local USE_TIMEOUT_MS = 1000
local WHEEL_CONTROLS = { 14, 15, 16, 17, 99, 115, 261, 262 }
local ATTACK_CONTROLS = { 24, 25, 140, 141, 142, 257, 263, 264 }

local dispatch = nil
local hasOptions = false
local wheelRunning = false
local usedAt = nil
local button = GetConvarInt('ox_target:leftClick', 1) == 1 and 24 or 25

local function fromTarget()
    return GetInvokingResource() == TARGET
end

local function isCallable(value)
    if type(value) == 'function' then return true end
    if type(value) ~= 'table' then return false end
    local mt = getmetatable(value)
    return type(mt) == 'table' and type(rawget(mt, '__call')) == 'function'
end

local function post(data)
    SendNUIMessage({ action = 'oxTarget', data = data })
end

local function index(value)
    local number = type(value) == 'number' and math.tointeger(value) or nil
    return number and number >= 1 and number <= MAX_INDEX and number or nil
end

local function disable(controls)
    for i = 1, #controls do DisableControlAction(0, controls[i], true) end
end

local function readWheel()
    disable(WHEEL_CONTROLS)
    if IsPauseMenuActive() then return 0 end
    if IsDisabledControlJustPressed(0, 15) or IsDisabledControlJustPressed(0, 17) then return -1 end
    if IsDisabledControlJustPressed(0, 14) or IsDisabledControlJustPressed(0, 16) then return 1 end
    return 0
end

local function startWheel()
    if wheelRunning then return end
    wheelRunning = true
    CreateThread(function()
        local direction = lib.getSetting('invertScroll') == true and -1 or 1
        while hasOptions do
            local delta = readWheel()
            if delta ~= 0 then post({ event = 'step', delta = delta * direction }) end
            Wait(0)
        end
        wheelRunning = false
    end)
end

local function blockAttackUntilRelease()
    CreateThread(function()
        repeat
            disable(ATTACK_CONTROLS)
            DisablePlayerFiring(PlayerId(), true)
            Wait(0)
        until not IsDisabledControlPressed(0, button)
    end)
end

local function track(encoded)
    local head = encoded:sub(1, 48)
    if head:find('"setTarget"', 1, true) then
        hasOptions = true
        startWheel()
        return
    end
    hasOptions = false
    if not head:find('"visible"', 1, true) then return end
    local shown = head:find('true', 1, true) ~= nil
    TriggerEvent('cortex-lib:oxTarget:visible', shown)
    if shown then post({ event = 'button', key = button == 24 and 'LMB' or 'RMB' }) end
end

local function hide()
    hasOptions, usedAt = false, nil
    TriggerEvent('cortex-lib:oxTarget:visible', false)
    post({ event = 'visible', state = false })
end

function OxBridge.targetState()
    if OxBridge.externalBridgeActive() then return 'cortex-oxbridge' end
    if not OxBridge.enabled('target') then return 'off' end
    if GetResourceState(TARGET) ~= 'started' then return 'waiting for ox_target' end
    return dispatch and 'cortex-lib' or 'hook missing'
end

exports('_oxTargetAttach', function(callback)
    if not fromTarget() or not isCallable(callback) then return false end
    if not OxBridge.enabled('target') then
        if dispatch then hide() end
        dispatch = nil
        return false
    end
    dispatch = callback
    return true
end)

exports('_oxTargetMessage', function(encoded)
    if not fromTarget() or not dispatch then return false end
    if type(encoded) ~= 'string' or #encoded > MAX_MESSAGE then return false end
    SendNuiMessage('{"action":"oxTarget","data":' .. encoded .. '}')
    track(encoded)
    return true
end)

exports('_oxTargetUse', function()
    if not fromTarget() or not dispatch then return false end
    if hasOptions then
        usedAt = GetGameTimer()
        blockAttackUntilRelease()
        post({ event = 'use' })
    end
    return true
end)

RegisterNUICallback('oxTargetSelect', function(payload, cb)
    cb({ ok = true })
    local used = usedAt
    usedAt = nil
    if not dispatch or not used or GetGameTimer() - used > USE_TIMEOUT_MS or type(payload) ~= 'table' then return end
    local kind, option, zone = payload.type, index(payload.id), index(payload.zone)
    if type(kind) ~= 'string' or #kind > 64 or not option then return end
    if kind == 'zones' and not zone then return end
    dispatch({ kind, option, zone })
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource ~= TARGET then return end
    dispatch = nil
    hide()
end)

CreateThread(function()
    TriggerEvent('cortex-lib:oxTarget:changed')
end)

if type(AddConvarChangeListener) == 'function' then
    AddConvarChangeListener('cortex_ox*', function()
        TriggerEvent('cortex-lib:oxTarget:changed')
    end)
end
