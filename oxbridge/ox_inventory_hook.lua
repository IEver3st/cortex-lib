if GetCurrentResourceName() ~= 'ox_inventory' then return end

local CORTEX = 'cortex-lib'
local nativeSend = SendNUIMessage
local nativeFocus = SetNuiFocus
local nativeKeepInput = SetNuiFocusKeepInput
local nativeRegister = RegisterNUICallback

local handlers = {}
local attached = false
local opened = false
local keepInput = false
local cached = { init = nil, metadata = {} }
local METADATA_LIMIT = 32

local function bridge(name, ...)
    if GetResourceState(CORTEX) ~= 'started' then return false end
    local resource = exports[CORTEX]
    local ok, result = pcall(resource[name], resource, ...)
    return ok and result or false
end

local function currentItems()
    local ok, items = pcall(function() return exports.ox_inventory:GetPlayerItems() end)
    return ok and type(items) == 'table' and items or nil
end

local function remember(message)
    if message.action == 'init' then
        cached.init = message
    elseif message.action == 'displayMetadata' then
        local list = cached.metadata
        if #list >= METADATA_LIMIT then table.remove(list, 1) end
        list[#list + 1] = message
    end
end

local function deliver(message)
    if attached then
        if bridge('_oxInventoryMessage', json.encode(message)) then return end
        attached = false
    end
    nativeSend(message)
end

local function replay()
    if not cached.init then return end
    local data = cached.init.data
    local items = currentItems()
    if items and type(data) == 'table' and type(data.leftInventory) == 'table' then data.leftInventory.items = items end
    deliver(cached.init)
    for i = 1, #cached.metadata do deliver(cached.metadata[i]) end
end

local function run(name, data)
    local handler = handlers[name]
    if not handler then return false end
    local reply = promise.new()
    local settled = false
    local function answer(value)
        if settled then return end
        settled = true
        reply:resolve(value == nil and false or value)
    end
    CreateThread(function()
        local ok, err = pcall(handler, data, answer)
        if not ok then
            print(('^1[cortex-lib]^7 ox_inventory "%s" failed: %s'):format(name, tostring(err)))
            answer(false)
        end
    end)
    return Citizen.Await(reply)
end

local function closeOpen()
    if opened and handlers.exit then run('exit') end
end

local function dispatch(name, data)
    if name == 'ready' then
        CreateThread(replay)
        return true
    end
    if name == 'revoked' then
        CreateThread(closeOpen)
        return true
    end
    return run(name, data)
end

local function attach()
    local accepted = bridge('_oxInventoryAttach', dispatch) == true
    if accepted == attached then return end
    closeOpen()
    attached = accepted
    CreateThread(replay)
end

function SendNUIMessage(message)
    if type(message) ~= 'table' then return nativeSend(message) end
    remember(message)
    if message.action == 'setupInventory' then opened = true
    elseif message.action == 'closeInventory' then opened = false end
    return deliver(message)
end

function SetNuiFocus(focus, cursor)
    if attached and bridge('_oxInventoryFocus', focus == true, keepInput) then return end
    return nativeFocus(focus, cursor)
end

function SetNuiFocusKeepInput(keep)
    keepInput = keep == true
    if attached and bridge('_oxInventoryKeepInput', keepInput) then return end
    return nativeKeepInput(keep)
end

function RegisterNUICallback(name, handler)
    handlers[name] = handler
    return nativeRegister(name, handler)
end

AddEventHandler('cortex-lib:oxInventory:changed', function()
    attach()
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource ~= CORTEX or not attached then return end
    attached = false
    closeOpen()
    nativeFocus(false, false)
    nativeKeepInput(false)
    replay()
end)

CreateThread(attach)
