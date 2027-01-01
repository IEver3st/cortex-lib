if GetCurrentResourceName() ~= 'ox_target' then return end

local CORTEX = 'cortex-lib'
local nativeSend = SendNuiMessage
local nativeFocus = SetNuiFocus
local nativeKeepInput = SetNuiFocusKeepInput
local nativeFocused = IsNuiFocused
local nativeRegister = RegisterNUICallback
local nativeSprite = DrawSprite

local HIDE = '{"event": "visible", "state": false}'
local NO_OPTION = { '__global', 0 }

local selectHandler
local selecting
local attached = false
local visible = false

local function bridge(name, ...)
    if GetResourceState(CORTEX) ~= 'started' then return false end
    local resource = exports[CORTEX]
    local ok, result = pcall(resource[name], resource, ...)
    return ok and result or false
end

local function choose(data)
    if not selectHandler then return end
    CreateThread(function()
        selecting = coroutine.running()
        local ok, err = pcall(selectHandler, data, function() end)
        if selecting == coroutine.running() then selecting = nil end
        if not ok then print(('^1[cortex-lib]^7 ox_target option failed: %s'):format(tostring(err))) end
    end)
end

local function attach()
    local accepted = bridge('_oxTargetAttach', choose) == true
    if accepted == attached then return end
    if visible then choose(NO_OPTION) end
    if accepted then
        nativeSend(HIDE)
        nativeFocus(false, false)
        nativeKeepInput(false)
    end
    attached = accepted
end

function SendNuiMessage(encoded)
    if type(encoded) == 'string' and encoded:find('"visible"', 1, true) == 11 then
        visible = encoded:find('true', 1, true) ~= nil
    end
    if attached then
        if bridge('_oxTargetMessage', encoded) then return end
        attached = false
    end
    return nativeSend(encoded)
end

function SetNuiFocus(focus, cursor)
    if not attached then return nativeFocus(focus, cursor) end
    if not focus then return end
    bridge('_oxTargetUse')
    require('client.state').setNuiFocus(false, false)
end

function SetNuiFocusKeepInput(keep)
    if attached then return end
    return nativeKeepInput(keep)
end

function IsNuiFocused()
    if selecting and selecting == coroutine.running() then return true end
    return nativeFocused()
end

function RegisterNUICallback(name, handler)
    if name == 'select' then selectHandler = handler end
    return nativeRegister(name, handler)
end

function DrawSprite(dict, texture, x, y, width, height, heading, r, g, b, a)
    if not attached then return nativeSprite(dict, texture, x, y, width, height, heading, r, g, b, a) end
    if a == 255 then return nativeSprite(dict, texture, x, y, width, height, heading, 143, 203, 191, 255) end
    return nativeSprite(dict, texture, x, y, width * 0.8, height * 0.8, heading, 240, 240, 233, 190)
end

AddEventHandler('cortex-lib:oxTarget:changed', attach)

AddEventHandler('onClientResourceStop', function(resource)
    if resource ~= CORTEX or not attached then return end
    attached = false
    if visible then choose(NO_OPTION) end
end)

CreateThread(attach)
