local RESOURCE = GetCurrentResourceName()
local MAX_DURATION = 600000
local INPUT_SPRINT = 21
local INPUT_DUCK = 36
local INPUT_VEH_EXIT = 75
local INPUT_VEH_MOUSE_CONTROL_OVERRIDE = 106
local active = nil

local function playerState()
    return LocalPlayer and LocalPlayer.state or nil
end

local function interrupted(data, ped)
    if not data.useWhileDead and IsEntityDead(ped) then return true end
    if not data.allowRagdoll and IsPedRagdoll(ped) then return true end
    if not data.allowCuffed and IsPedCuffed(ped) then return true end
    if not data.allowFalling and IsPedFalling(ped) then return true end
    if not data.allowSwimming and IsPedSwimming(ped) then return true end
    return false
end

local function translatable(data)
    if type(data) ~= 'table' then return false end
    local duration = tonumber(data.duration)
    if not duration or duration ~= duration or duration < 1 or duration > MAX_DURATION then return false end
    if data.label ~= nil and (type(data.label) ~= 'string' or #data.label > 256 or data.label:find('\0', 1, true)) then
        return false
    end
    if data.anim ~= nil and type(data.anim) ~= 'table' then return false end
    if data.prop ~= nil and type(data.prop) ~= 'table' then return false end
    if data.disable ~= nil and type(data.disable) ~= 'table' then return false end
    return true
end

local function loadDict(dict, entry)
    if type(dict) ~= 'string' or dict == '' or not DoesAnimDictExist(dict) then return false end
    RequestAnimDict(dict)
    local deadline = GetGameTimer() + 5000
    while not HasAnimDictLoaded(dict) do
        if entry and entry.cancelled then return false end
        if GetGameTimer() > deadline then return false end
        Wait(0)
    end
    return true
end

local function startAnim(ped, anim, entry)
    if type(anim) ~= 'table' then return nil end
    if anim.dict then
        if type(anim.clip) ~= 'string' or not loadDict(anim.dict, entry) then return nil end
        if entry and entry.cancelled then
            RemoveAnimDict(anim.dict)
            return nil
        end
        TaskPlayAnim(ped, anim.dict, anim.clip, anim.blendIn or 3.0, anim.blendOut or 1.0, anim.duration or -1,
            anim.flag or 49, anim.playbackRate or 0, anim.lockX or false, anim.lockY or false, anim.lockZ or false)
        RemoveAnimDict(anim.dict)
        return 'dict'
    end
    if type(anim.scenario) == 'string' and anim.scenario ~= '' then
        TaskStartScenarioInPlace(ped, anim.scenario, 0, anim.playEnter ~= false)
        return 'scenario'
    end
    return nil
end

local function stopAnim(ped, anim, kind)
    if kind == 'dict' then
        StopAnimTask(ped, anim.dict, anim.clip, 1.0)
        Wait(0)
    elseif kind == 'scenario' then
        ClearPedTasks(ped)
    end
end

local function props(value)
    if type(value) ~= 'table' then return nil end
    if value.model then return value end
    local list = {}
    for _, prop in ipairs(value) do
        if type(prop) == 'table' and prop.model then list[#list + 1] = prop end
    end
    return #list > 0 and list or nil
end

local function disableFor(value)
    if type(value) ~= 'table' then return nil end
    return {
        move = value.move == true,
        car = value.car == true,
        combat = value.combat == true,
        mouse = value.mouse == true,
    }
end

local function progressPosition(position, style)
    if position == 'bottom' or position == 'middle' or position == 'top' or position == 'center' then
        return position
    end
    return style == 'circle' and 'middle' or 'bottom'
end

local function cancelCortex()
    local cancelFn = lib and rawget(lib, 'cancelProgress')
    if type(cancelFn) ~= 'function' then return end
    if GetInvokingResource and GetInvokingResource() ~= nil then
        CreateThread(function() pcall(cancelFn) end)
    else
        pcall(cancelFn)
    end
end

local function cortexBusy()
    local busyFn = lib and rawget(lib, 'isProgressActive')
    if type(busyFn) ~= 'function' then return false end
    local ok, busy = pcall(busyFn)
    return ok and busy == true
end

local function oxBusy()
    local original = OxBridge.original('progressActive')
    if not original then return false end
    local ok, busy = pcall(original)
    return ok and busy == true
end

local function waitTurn()
    while active or cortexBusy() or oxBusy() do Wait(0) end
end

local function display(entry, style)
    local progressFn = lib and rawget(lib, 'progress')
    if type(progressFn) ~= 'function' then return false end

    local data = entry.data
    local request = {
        duration = math.floor(tonumber(data.duration)),
        label = data.label or '',
        position = progressPosition(data.position, style),
        style = style,
        canCancel = data.canCancel == true,
        useWhileDead = data.useWhileDead == true,
        disable = disableFor(data.disable),
    }

    CreateThread(function()
        while (cortexBusy() or oxBusy()) and not entry.cancelled do Wait(0) end
        local result = false
        if not entry.cancelled then
            local ok, completed = pcall(progressFn, request)
            result = ok and completed == true
        end
        entry.result = result
    end)

    while entry.result == nil do
        if entry.cancelled then cancelCortex() end
        Wait(0)
    end
    return entry.result
end

local function watch(entry)
    local data = entry.data
    CreateThread(function()
        local disable = data.disable
        while not entry.finished do
            if type(disable) == 'table' then
                if disable.sprint and not disable.move then
                    DisableControlAction(0, INPUT_SPRINT, true)
                end
                if disable.move or disable.duck then
                    DisableControlAction(0, INPUT_DUCK, true)
                end
                if disable.car then
                    DisableControlAction(0, INPUT_VEH_EXIT, true)
                end
                if disable.mouse then
                    DisableControlAction(0, INPUT_VEH_MOUSE_CONTROL_OVERRIDE, true)
                end
            end
            if not entry.cancelled and interrupted(data, PlayerPedId()) then
                entry.cancelled = true
                cancelCortex()
            end
            Wait(0)
        end
    end)
end

local function release(entry)
    if entry.released then return end
    entry.released = true
    entry.finished = true
    if entry.synced then pcall(TriggerServerEvent, 'ox_lib:progressProps', nil) end
    local state = playerState()
    if state then state.invBusy = entry.busyBefore end
    if active == entry then active = nil end
end

local function run(data, style)
    local caller = GetInvokingResource() or '?'
    waitTurn()
    local ped = PlayerPedId()
    if interrupted(data, ped) then return nil end

    local state = playerState()
    local busyBefore = nil
    if state then busyBefore = state.invBusy end
    local entry = {
        data = data,
        cancelled = false,
        finished = false,
        busyBefore = busyBefore,
    }
    active = entry
    if state then state.invBusy = true end

    local ok, completed = pcall(function()
        local synced = props(data.prop)
        if synced then
            entry.synced = true
            TriggerServerEvent('ox_lib:progressProps', synced)
        end
        entry.animKind = startAnim(ped, data.anim, entry)
        watch(entry)
        return not entry.cancelled and display(entry, style)
    end)

    local cancelled = entry.cancelled
    entry.finished = true
    pcall(stopAnim, PlayerPedId(), data.anim, entry.animKind)
    release(entry)

    if not ok then
        print(('^3[cortex-lib]^7 oxbridge progress from %s failed: %s^7'):format(caller, tostring(completed)))
    end

    return ok and completed == true and not cancelled
end

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE or not active then return end
    local entry = active
    entry.cancelled = true
    cancelCortex()
    if entry.animKind == 'dict' then
        pcall(StopAnimTask, PlayerPedId(), entry.data.anim.dict, entry.data.anim.clip, 1.0)
    elseif entry.animKind == 'scenario' then
        pcall(ClearPedTasks, PlayerPedId())
    end
    release(entry)
end)

local function oxProgress(name, data)
    while active or cortexBusy() or oxBusy() do Wait(0) end
    return OxBridge.fallback(name, data)
end

local function progressBar(data)
    if not OxBridge.ready('progress') or not translatable(data) then
        return oxProgress('progressBar', data)
    end
    return run(data, 'bar')
end

local function progressCircle(data)
    if not OxBridge.ready('progress') or not translatable(data) then
        return oxProgress('progressCircle', data)
    end
    return run(data, 'circle')
end

local function cancelProgress()
    if not active then return OxBridge.fallback('cancelProgress') end
    active.cancelled = true
    cancelCortex()
end

local function progressActive()
    if active or cortexBusy() then return true end
    return oxBusy()
end

OxBridge.define('progress', 'progressBar', progressBar)
OxBridge.define('progress', 'progressCircle', progressCircle)
OxBridge.define('progress', 'cancelProgress', cancelProgress)
OxBridge.define('progress', 'progressActive', progressActive)

local function scheduleStalePropCleanup()
    SetTimeout(1000, function()
        local state = playerState()
        if not state or state['lib:progressProps'] == nil or active then return end
        local original = OxBridge.original('progressActive')
        local ok, oxActive = pcall(function() return original and original() end)
        if ok and not oxActive then
            TriggerServerEvent('ox_lib:progressProps', nil)
        end
    end)
end

if OxBridge.oxPresent() then
    scheduleStalePropCleanup()
end

AddEventHandler('onClientResourceStart', function(resource)
    if resource == 'ox_lib' then
        scheduleStalePropCleanup()
    end
end)
