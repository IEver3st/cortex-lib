local D = CortexDeployables
local HOST = GetCurrentResourceName()

local CLIP_END = 0.999
local DICT_WAIT_MS = 1500
local SETTLE_CHECK_MS = 100
local MIN_CLIP_MS = 300.0
local TRAVEL_MARGIN = 0.12
local TRUNK_OPEN_RATIO = 0.6
local TRUNK_OPEN_WAIT_MS = 1500
local SCAN_MS = 400
local SCAN_IDLE_MS = 1500
local SCAN_BATCH = 40
local RECONCILE_MS = 2000
local REACH_HYSTERESIS = 0.5
local LEAVE_SLACK = 1.5
local STILL_SPEED = 1.0
local KEYS_CACHE_MS = 2000
local PIN_MS = 3500
local UPPER_BODY = 48
local ROOF_CONTROL = 101
local THING_ID = 'deployable'
local ACTION_ID = 'deployable'
local HAND = { dict = 'rcmepsilonism8', clip = 'bag_handler_close_trunk_walk_left', play = 900, at = 320, tail = 250 }

local REASONS = {
    driver_only = 'Driver only',
    locked = 'Locked',
    too_far = 'Too far',
    cooldown = 'Slow down',
    gone = 'Vehicle gone',
    incapacitated = 'Not now',
    invalid = 'Not available',
    moving = 'Vehicle is moving',
    occupied = 'Someone is inside',
    unavailable = 'Not available',
}

local THING_RANGE = math.min(25.0, D.reach)

local jobs, held, checked = {}, {}, {}
local active, pinned, keysCache = {}, {}, {}
local boneCache = {}
local thing = nil
local busy = false
local guarding = false
local actionLabel = nil

local _DoesEntityExist = DoesEntityExist
local _GetEntityCoords = GetEntityCoords
local _GetEntityModel = GetEntityModel
local _GetEntitySpeed = GetEntitySpeed
local _GetGameTimer = GetGameTimer
local _GetOffsetFromEntityInWorldCoords = GetOffsetFromEntityInWorldCoords
local _PlayerPedId = PlayerPedId

local function modelOf(vehicle)
    return D.model(_GetEntityModel(vehicle))
end

local function netOf(vehicle)
    if not NetworkGetEntityIsNetworked(vehicle) then return nil end
    local net = NetworkGetNetworkIdFromEntity(vehicle)
    return net ~= 0 and net or nil
end

local function travelOf(vehicle, model)
    local index = boneCache[model]
    if index == nil then
        index = GetEntityBoneIndexByName(vehicle, model.bone)
        boneCache[model] = index
    end
    if index == -1 then return nil end
    local world = GetWorldPositionOfEntityBone(vehicle, index)
    local y = GetOffsetFromEntityGivenWorldCoords(vehicle, world.x, world.y, world.z).y
    return (y - model.stowedY) / (model.deployedY - model.stowedY)
end

local function nativeLowered(vehicle)
    local state = GetConvertibleRoofState(vehicle)
    return state == 1 or state == 2 or state == 4 or state == 6
end

local function restingDown(vehicle, model)
    local travel = travelOf(vehicle, model)
    return (travel ~= nil and travel > 0.5) or nativeLowered(vehicle)
end

local function isDown(vehicle, model)
    local job = jobs[vehicle]
    if job then return job.down end
    return restingDown(vehicle, model)
end

local function isMoving(vehicle, model)
    local job = jobs[vehicle]
    if job then return not job.arrived end
    local travel = travelOf(vehicle, model)
    if travel then return travel > TRAVEL_MARGIN and travel < 1.0 - TRAVEL_MARGIN end
    local state = GetConvertibleRoofState(vehicle)
    return state == 1 or state == 3
end

local function announce(vehicle, model, down, moving)
    if not DoesEntityExist(vehicle) then return end
    if down == nil then down = isDown(vehicle, model) end
    if moving == nil then moving = isMoving(vehicle, model) end
    TriggerEvent(D.CHANGED, vehicle, down, moving)
end

local function trunkUsable(vehicle, model)
    if not model.trunk or IsVehicleDoorDamaged(vehicle, D.TRUNK) then return false end
    local ok, valid = pcall(GetIsDoorValid, vehicle, D.TRUNK)
    return not ok or valid == nil or valid == true or valid == 1
end

local function dictIdle(dict)
    for _, job in pairs(jobs) do
        if job.dict == dict then return false end
    end
    for _, heldDict in pairs(held) do
        if heldDict == dict then return false end
    end
    return true
end

local function holdClip(vehicle, model, phase)
    if not (held[vehicle] and IsEntityPlayingAnim(vehicle, model.dict, model.clip, 3)) then
        if nativeLowered(vehicle) then RaiseConvertibleRoof(vehicle, true) end
        PlayEntityAnim(vehicle, model.clip, model.dict, 1000.0, false, true, false, phase, 0)
        SetEntityAnimSpeed(vehicle, model.dict, model.clip, 0.0)
        held[vehicle] = model.dict
    end
    SetEntityAnimCurrentTime(vehicle, model.dict, model.clip, phase)
end

local function releaseClip(vehicle, model)
    held[vehicle] = nil
    StopEntityAnim(vehicle, model.clip, model.dict, -1000.0)
end

local function awaitTrunkOpen(vehicle, current)
    local deadline = GetGameTimer() + TRUNK_OPEN_WAIT_MS
    while current() and GetGameTimer() < deadline do
        if GetVehicleDoorAngleRatio(vehicle, D.TRUNK) >= TRUNK_OPEN_RATIO then return end
        Wait(0)
    end
end

local function runJob(vehicle, model, job)
    local function current()
        return jobs[vehicle] == job and DoesEntityExist(vehicle)
    end

    local function leave()
        local finished = jobs[vehicle] == job and job.arrived
        if jobs[vehicle] == job then jobs[vehicle] = nil end
        if dictIdle(model.dict) then RemoveAnimDict(model.dict) end
        if finished then
            announce(vehicle, model, job.down, false)
        else
            announce(vehicle, model)
        end
    end

    RequestAnimDict(model.dict)
    local deadline = GetGameTimer() + DICT_WAIT_MS
    while not HasAnimDictLoaded(model.dict) and GetGameTimer() < deadline do Wait(0) end
    if not current() then return leave() end
    if not HasAnimDictLoaded(model.dict) then
        if job.down then LowerConvertibleRoof(vehicle, true) else RaiseConvertibleRoof(vehicle, true) end
        job.arrived = true
        return leave()
    end

    if job.down and trunkUsable(vehicle, model) and GetVehicleDoorAngleRatio(vehicle, D.TRUNK) < TRUNK_OPEN_RATIO then
        SetVehicleDoorOpen(vehicle, D.TRUNK, false, job.instant)
        job.openedTrunk = true
        if not job.instant and job.phase == 0.0 then
            awaitTrunkOpen(vehicle, current)
            if not current() then return leave() end
        end
    end

    local target = job.down and CLIP_END or 0.0
    local clipMs = math.max(GetAnimDuration(model.dict, model.clip) * 1000.0, MIN_CLIP_MS)
    holdClip(vehicle, model, job.phase)
    local last = GetGameTimer()
    while job.phase ~= target do
        Wait(0)
        if not current() then return leave() end
        local now = GetGameTimer()
        local step = (now - last) / clipMs
        last = now
        if job.down then
            job.phase = math.min(target, job.phase + step)
        else
            job.phase = math.max(target, job.phase - step)
        end
        SetEntityAnimCurrentTime(vehicle, model.dict, model.clip, job.phase)
    end

    if job.down then
        job.arrived = true
        Wait(SETTLE_CHECK_MS)
        if not current() then return leave() end
        local travel = travelOf(vehicle, model)
        if travel and travel <= 0.5 then
            releaseClip(vehicle, model)
            LowerConvertibleRoof(vehicle, true)
        end
        return leave()
    end

    releaseClip(vehicle, model)
    if nativeLowered(vehicle) then RaiseConvertibleRoof(vehicle, true) end
    if trunkUsable(vehicle, model) then SetVehicleDoorShut(vehicle, D.TRUNK, false) end
    job.arrived = true
    leave()
end

local function apply(vehicle, down, instant)
    if vehicle == 0 or not DoesEntityExist(vehicle) then return end
    local model = modelOf(vehicle)
    if not model then return end

    local job = jobs[vehicle]
    local phase
    if instant then
        if not down then
            if not job and not held[vehicle] and not restingDown(vehicle, model)
                and not IsEntityPlayingAnim(vehicle, model.dict, model.clip, 3) then
                return
            end
            local trunkWasOpen = job and job.down and not job.arrived and not job.openedTrunk
            jobs[vehicle] = nil
            releaseClip(vehicle, model)
            if nativeLowered(vehicle) then RaiseConvertibleRoof(vehicle, true) end
            if not trunkWasOpen and trunkUsable(vehicle, model) then SetVehicleDoorShut(vehicle, D.TRUNK, true) end
            if dictIdle(model.dict) then RemoveAnimDict(model.dict) end
            announce(vehicle, model, false, false)
            return
        end
        if job and job.down then
            job.phase = CLIP_END
            return
        end
        if not job and held[vehicle] and IsEntityPlayingAnim(vehicle, model.dict, model.clip, 3) then return end
        phase = CLIP_END
    elseif job then
        if job.down == down then return end
        phase = job.phase
    else
        if restingDown(vehicle, model) == down then return end
        phase = down and 0.0 or CLIP_END
    end

    job = { down = down, phase = phase, arrived = false, dict = model.dict, instant = instant == true }
    jobs[vehicle] = job
    announce(vehicle, model)
    CreateThread(function() runJob(vehicle, model, job) end)
end

local function wanted(vehicle)
    return D.down(Entity(vehicle).state[D.STATE])
end

local function request(vehicle, down, cb)
    local function answer(ok, reason)
        if cb then pcall(cb, ok, reason) end
    end

    local model = vehicle ~= 0 and DoesEntityExist(vehicle) and modelOf(vehicle)
    local net = model and netOf(vehicle)
    if not net then
        answer(false, 'unavailable')
        return false
    end

    apply(vehicle, down, false)
    lib.callback(D.REQUEST, false, function(ok, reason)
        if ok == true then return answer(true) end
        if DoesEntityExist(vehicle) then apply(vehicle, wanted(vehicle), true) end
        answer(false, type(reason) == 'string' and REASONS[reason] and reason or 'unavailable')
    end, net, down)
    return true
end

local function refused(ok, reason)
    if ok then return end
    lib.notify({ type = 'error', description = REASONS[reason] or REASONS.unavailable })
end

local function isLocked(vehicle)
    local value = Entity(vehicle).state.doorslockstate
    if value == nil then value = GetVehicleDoorLockStatus(vehicle) end
    return type(value) == 'number' and value ~= 0 and value ~= 1
end

local function keysFor(vehicle)
    if not D.vehicleKeys or GetResourceState('qbx_vehiclekeys') ~= 'started' then return true end
    local now = GetGameTimer()
    local cached = keysCache[vehicle]
    if cached and now - cached.at < KEYS_CACHE_MS then return cached.has end
    local ok, has = pcall(function() return exports.qbx_vehiclekeys:HasKeys(vehicle) end)
    has = ok and has == true
    keysCache[vehicle] = { at = now, has = has }
    return has
end

local function anchorOf(vehicle, model)
    return _GetOffsetFromEntityInWorldCoords(vehicle, model.anchor.x, model.anchor.y, model.anchor.z)
end

local function usable(ctx)
    local vehicle = ctx.entity
    if busy or not DoesEntityExist(vehicle) then return false end
    local model = modelOf(vehicle)
    if not model or isMoving(vehicle, model) then return false end
    if GetEntitySpeed(vehicle) > STILL_SPEED then return false, REASONS.moving end
    if isLocked(vehicle) and not keysFor(vehicle) then return false, REASONS.locked end
    return true
end

local function stillThere(vehicle, model)
    if not DoesEntityExist(vehicle) then return false end
    local ped = PlayerPedId()
    if IsPedRagdoll(ped) or IsEntityDead(ped) or IsPedInAnyVehicle(ped, true) then return false end
    if GetEntitySpeed(vehicle) > STILL_SPEED then return false end
    return #(GetEntityCoords(ped) - anchorOf(vehicle, model)) <= D.reach + LEAVE_SLACK
end

local function loadDict(dict)
    if HasAnimDictLoaded(dict) then return true end
    RequestAnimDict(dict)
    local deadline = GetGameTimer() + DICT_WAIT_MS
    while not HasAnimDictLoaded(dict) and GetGameTimer() < deadline do Wait(0) end
    return HasAnimDictLoaded(dict)
end

local function perform(vehicle)
    local model = modelOf(vehicle)
    if not model then return end
    local ped = PlayerPedId()
    local want = not isDown(vehicle, model)

    busy = true
    local played = loadDict(HAND.dict)
    if played then
        TaskPlayAnim(ped, HAND.dict, HAND.clip, 6.0, -6.0, HAND.play, UPPER_BODY, 0.0, false, false, false)
        Wait(HAND.at)
    end

    if stillThere(vehicle, model) then request(vehicle, want, refused) end

    if played then
        Wait(HAND.tail)
        StopAnimTask(ped, HAND.dict, HAND.clip, 4.0)
        RemoveAnimDict(HAND.dict)
    end
    busy = false
end

local function defineThing()
    local ok, defined = pcall(lib.thing, {
        id = THING_ID,
        range = THING_RANGE,
        markerRange = THING_RANGE,
        verbs = {
            {
                id = 'toggle',
                key = D.key,
                hold = D.hold,
                label = function(ctx)
                    local model = modelOf(ctx.entity)
                    if not model then return nil end
                    return isDown(ctx.entity, model) and model.stow or model.deploy
                end,
                can = usable,
                run = function(ctx)
                    local vehicle = ctx.entity
                    pinned[vehicle] = GetGameTimer() + PIN_MS
                    ctx.hold()
                    CreateThread(function()
                        local done, err = pcall(perform, vehicle)
                        if not done then
                            busy = false
                            print(('^1[%s] deployables: toggle failed: %s^7'):format(HOST, tostring(err)))
                        end
                        ctx.done()
                    end)
                end,
            },
        },
    })
    if not ok then
        print(('^3[%s] deployables: prompt could not be registered: %s^7'):format(HOST, tostring(defined)))
        return nil
    end
    return defined
end

local function releaseThing(vehicle)
    if not active[vehicle] then return end
    pinned[vehicle] = nil
    pcall(thing.remove, thing, vehicle)
    active[vehicle] = nil
end

local function reconcile(vehicle, model, now)
    if jobs[vehicle] or (checked[vehicle] or 0) > now then return end
    local orphaned = checked[vehicle] == nil and not held[vehicle]
        and IsEntityPlayingAnim(vehicle, model.dict, model.clip, 3)
    checked[vehicle] = now + RECONCILE_MS
    local want = wanted(vehicle)
    if orphaned or want ~= restingDown(vehicle, model) then apply(vehicle, want, true) end
end

local function guardRoofInput(vehicle)
    if guarding then return end
    guarding = true
    CreateThread(function()
        while DoesEntityExist(vehicle) and GetVehiclePedIsIn(PlayerPedId(), false) == vehicle do
            DisableControlAction(0, ROOF_CONTROL, true)
            Wait(0)
        end
        guarding = false
    end)
end

local function driverAction(ped, vehicle)
    local label = nil
    if vehicle ~= 0 and GetPedInVehicleSeat(vehicle, -1) == ped and NetworkGetEntityIsNetworked(vehicle) then
        local model = modelOf(vehicle)
        if model then
            label = isDown(vehicle, model) and model.stow or model.deploy
            guardRoofInput(vehicle)
        end
    end
    if label == actionLabel then return end
    if label then
        exports[HOST]:keysAddAction(ACTION_ID, { label = label, where = 'vehicle', order = 40 })
    else
        exports[HOST]:keysRemoveAction(ACTION_ID)
    end
    actionLabel = label
end

local function scan()
    local ped = PlayerPedId()
    local now = GetGameTimer()
    local origin = GetEntityCoords(ped)
    local inside = GetVehiclePedIsIn(ped, false)
    local onFoot = inside == 0 and not IsPedInAnyVehicle(ped, true)
    local found = false
    local near = {}

    local pool = GetGamePool('CVehicle')
    for index = 1, #pool do
        if index % SCAN_BATCH == 0 then Wait(0) end
        local vehicle = pool[index]
        local model = modelOf(vehicle)
        if model and NetworkGetEntityIsNetworked(vehicle) then
            found = true
            reconcile(vehicle, model, now)
            if onFoot and thing then
                local reach = D.reach + (active[vehicle] and REACH_HYSTERESIS or 0.0)
                if #(_GetEntityCoords(vehicle) - origin) <= reach + 8.0 and #(anchorOf(vehicle, model) - origin) <= reach then
                    local onRear = model.anchor.y >= -1.0
                        or GetOffsetFromEntityGivenWorldCoords(vehicle, origin.x, origin.y, origin.z).y <= model.anchor.y + 1.25
                    if onRear then near[vehicle] = model end
                end
            end
        end
    end

    driverAction(ped, inside)
    if busy then return SCAN_MS end

    for vehicle in pairs(active) do
        if not DoesEntityExist(vehicle) or (not near[vehicle] and (pinned[vehicle] or 0) <= now) then
            releaseThing(vehicle)
        end
    end
    for vehicle, model in pairs(near) do
        if not active[vehicle] and thing:add(vehicle, { anchor = { offset = model.anchor } }) then
            active[vehicle] = true
        end
    end

    return found and SCAN_MS or SCAN_IDLE_MS
end

AddStateBagChangeHandler(D.STATE, nil, function(bagName, _, value)
    if bagName:sub(1, 7) ~= 'entity:' then return end
    local vehicle = GetEntityFromStateBagName(bagName)
    if vehicle and vehicle ~= 0 then
        apply(vehicle, D.down(value), false)
        return
    end
    CreateThread(function()
        local deadline = GetGameTimer() + 3000
        while GetGameTimer() < deadline do
            Wait(100)
            local later = GetEntityFromStateBagName(bagName)
            if later and later ~= 0 then
                if DoesEntityExist(later) then apply(later, wanted(later), true) end
                return
            end
        end
    end)
end)

AddEventHandler(HOST .. ':keys:fire', function(owner, kind, id)
    if owner ~= HOST or kind ~= 'action' or id ~= ACTION_ID then return end
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped then return end
    local model = modelOf(vehicle)
    if not model or isMoving(vehicle, model) then return end
    request(vehicle, not isDown(vehicle, model), refused)
end)

exports('getVehicleDeployable', function(vehicle)
    if math.type(vehicle) ~= 'integer' or vehicle == 0 or not DoesEntityExist(vehicle) then return nil end
    local model = modelOf(vehicle)
    if not model then return nil end
    return {
        deployed = isDown(vehicle, model),
        moving = isMoving(vehicle, model),
        deploy = model.deploy,
        stow = model.stow,
        anchor = { x = model.anchor.x, y = model.anchor.y, z = model.anchor.z },
    }
end)

exports('setVehicleDeployable', function(vehicle, down, cb)
    if math.type(vehicle) ~= 'integer' or type(down) ~= 'boolean' then return false end
    return request(vehicle, down, cb)
end)

if D.count > 0 then
    CreateThread(function()
        Wait(500)
        thing = defineThing()
        local pool = GetGamePool('CVehicle')
        for index = 1, #pool do
            local vehicle = pool[index]
            if modelOf(vehicle) and NetworkGetEntityIsNetworked(vehicle) and wanted(vehicle) then
                apply(vehicle, true, true)
            end
        end
        while true do
            local ok, waitMs = pcall(scan)
            if not ok then
                print(('^1[%s] deployables: scan failed: %s^7'):format(HOST, tostring(waitMs)))
                waitMs = 2000
            end
            Wait(waitMs)
        end
    end)

    CreateThread(function()
        while true do
            Wait(10000)
            for _, cache in ipairs({ jobs, held, checked, pinned, keysCache }) do
                for vehicle in pairs(cache) do
                    if not DoesEntityExist(vehicle) then cache[vehicle] = nil end
                end
            end
        end
    end)
end
