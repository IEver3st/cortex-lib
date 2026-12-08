if GetCurrentResourceName() ~= 'ox_lib' then return end

local CORTEX = 'cortex-lib'
local BRIDGED_EVENTS = {
    ['ox_lib:notify'] = '_oxBridgeNetNotify',
    ['ox_lib:defaultNotify'] = '_oxBridgeNetDefaultNotify',
    ['ox_lib:alertDialog'] = '_oxBridgeNetAlert',
}

local origAddEventHandler = AddEventHandler
local origRegisterNetEvent = RegisterNetEvent

local function copyEvents(source)
    local out = {}
    for name, value in pairs(source) do
        out[name] = value
    end
    return out
end

local hookedEvents = {}
local loadedLate = type(lib) == 'table' and (rawget(lib, 'notify') ~= nil or rawget(lib, 'alertDialog') ~= nil)

local function buildStatus()
    return {
        active = not loadedLate,
        late = loadedLate,
        events = copyEvents(hookedEvents),
    }
end

local function isCallable(value)
    local kind = type(value)
    if kind == 'function' then return true end
    if kind ~= 'table' then return false end
    if rawget(value, '__cfx_functionReference') ~= nil then return true end
    local mt = getmetatable(value)
    return type(mt) == 'table' and type(mt.__call) == 'function'
end

if type(origAddEventHandler) == 'function' then
    origAddEventHandler('cortex-lib:oxbridge:hookProbe', function(reply)
        if isCallable(reply) then
            pcall(reply, buildStatus())
        end
    end)
end

if loadedLate then
    print("^3[cortex-lib]^7 ox_lib_hook.lua loaded after ox_lib's client scripts and cannot intercept ox_lib:notify. Place client_script '@cortex-lib/oxbridge/ox_lib_hook.lua' above client_scripts in ox_lib/fxmanifest.lua.^7")
    if type(SetTimeout) == 'function' then
        SetTimeout(0, function()
            TriggerEvent('cortex-lib:oxbridge:hookReady', buildStatus())
        end)
    end
    return
end

local wrapped = setmetatable({}, { __mode = 'k' })

local function callBridge(exportName, ...)
    local bridge = exports[CORTEX]
    return bridge[exportName](bridge, ...)
end

local function wrapHandler(eventName, cb)
    if type(cb) ~= 'function' or wrapped[cb] then return cb end
    local exportName = BRIDGED_EVENTS[eventName]
    if not exportName then return cb end

    hookedEvents[eventName] = true
    local function wrapper(...)
        if GetResourceState(CORTEX) == 'started' then
            local ok, handled = pcall(callBridge, exportName, ...)
            if ok and handled == true then return end
        end
        return cb(...)
    end
    wrapped[wrapper] = true
    return wrapper
end

if type(origAddEventHandler) == 'function' then
    function AddEventHandler(eventName, cb)
        return origAddEventHandler(eventName, wrapHandler(eventName, cb))
    end
end

if type(origRegisterNetEvent) == 'function' then
    function RegisterNetEvent(eventName, cb)
        if cb ~= nil then
            return origRegisterNetEvent(eventName, wrapHandler(eventName, cb))
        end
        return origRegisterNetEvent(eventName)
    end
end

if type(SetTimeout) == 'function' then
    SetTimeout(0, function()
        TriggerEvent('cortex-lib:oxbridge:hookReady', buildStatus())
    end)
end
