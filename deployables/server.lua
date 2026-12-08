local D = CortexDeployables

local RATE_WINDOW_MS = 2000
local RATE_LIMIT = 6
local MAX_SEAT = 14
local REACH_SLACK = 2.5
local STILL_SPEED = 1.5

local buckets = {}
local counter = 0

local function allow(src)
    local now = GetGameTimer()
    local bucket = buckets[src]
    if not bucket or now - bucket.at > RATE_WINDOW_MS then
        bucket = { at = now, count = 0 }
        buckets[src] = bucket
    end
    bucket.count = bucket.count + 1
    return bucket.count <= RATE_LIMIT
end

local function started(name)
    return GetResourceState(name) == 'started'
end

local function hasKeys(src, vehicle)
    if not D.vehicleKeys or not started('qbx_vehiclekeys') then return true end
    local ok, has = pcall(function() return exports.qbx_vehiclekeys:HasKeys(src, vehicle) end)
    return ok and has == true
end

local function lockedValue(value)
    return type(value) == 'number' and value ~= 0 and value ~= 1
end

local function isLocked(vehicle)
    local bag = Entity(vehicle).state.doorslockstate
    if bag ~= nil then return lockedValue(bag) end
    return lockedValue(GetVehicleDoorLockStatus(vehicle))
end

local function incapacitated(src)
    local state = Player(src).state
    if state.isDead or state.inLaststand then return true end
    if not started('qbx_core') then return false end
    local ok, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
    local meta = ok and type(player) == 'table' and player.PlayerData and player.PlayerData.metadata
    if type(meta) ~= 'table' then return false end
    return meta.isdead == true or meta.inlaststand == true or meta.ishandcuffed == true
end

local function modelOf(vehicle)
    return D.model(GetEntityModel(vehicle))
end

local function vehicleFrom(src, net)
    if math.type(net) ~= 'integer' or net <= 0 then return nil end
    local vehicle = NetworkGetEntityFromNetworkId(net)
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) or GetEntityType(vehicle) ~= 2 then return nil end
    if GetEntityRoutingBucket(vehicle) ~= GetPlayerRoutingBucket(src) then return nil end
    return vehicle
end

local function anchorOf(vehicle, model)
    local coords = GetEntityCoords(vehicle)
    local heading = math.rad(GetEntityHeading(vehicle))
    local sin, cos = math.sin(heading), math.cos(heading)
    local anchor = model.anchor
    return vector3(
        coords.x + anchor.x * cos - anchor.y * sin,
        coords.y + anchor.x * sin + anchor.y * cos,
        coords.z + anchor.z
    )
end

local function speedOf(vehicle)
    local velocity = GetEntityVelocity(vehicle)
    return #vector3(velocity.x, velocity.y, velocity.z)
end

local function otherPlayerInside(vehicle, ped)
    for seat = -1, MAX_SEAT do
        local occupant = GetPedInVehicleSeat(vehicle, seat)
        if occupant ~= 0 and occupant ~= ped and IsPedAPlayer(occupant) then return true end
    end
    return false
end

local function refusal(src, vehicle, model)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return 'too_far' end

    local inside = GetVehiclePedIsIn(ped, false)
    if inside == vehicle then
        if GetPedInVehicleSeat(vehicle, -1) == ped then return nil end
        return 'driver_only'
    end
    if inside ~= 0 then return 'too_far' end

    if #(GetEntityCoords(ped) - anchorOf(vehicle, model)) > D.reach + REACH_SLACK then return 'too_far' end
    if speedOf(vehicle) > STILL_SPEED then return 'moving' end

    local locked = isLocked(vehicle)
    local occupied = otherPlayerInside(vehicle, ped)
    if (locked or occupied) and not hasKeys(src, vehicle) then return locked and 'locked' or 'occupied' end
    return nil
end

local function set(vehicle, down)
    counter = counter + 1
    Entity(vehicle).state:set(D.STATE, { down = down, n = counter }, true)
end

lib.callback.register(D.REQUEST, function(src, net, down)
    if type(down) ~= 'boolean' then return false, 'invalid' end
    if not allow(src) then return false, 'cooldown' end

    local vehicle = vehicleFrom(src, net)
    local model = vehicle and modelOf(vehicle)
    if not model then return false, 'gone' end
    if incapacitated(src) then return false, 'incapacitated' end

    local reason = refusal(src, vehicle, model)
    if reason then return false, reason end

    set(vehicle, down)
    return true
end)

AddEventHandler('playerDropped', function()
    buckets[source] = nil
end)

local function configured(vehicle)
    return math.type(vehicle) == 'integer' and vehicle ~= 0 and DoesEntityExist(vehicle)
        and GetEntityType(vehicle) == 2 and modelOf(vehicle) ~= nil
end

exports('getVehicleDeployed', function(vehicle)
    if not configured(vehicle) then return nil end
    return D.down(Entity(vehicle).state[D.STATE])
end)

exports('setVehicleDeployed', function(vehicle, down)
    if not configured(vehicle) or type(down) ~= 'boolean' then return false end
    if D.down(Entity(vehicle).state[D.STATE]) ~= down then set(vehicle, down) end
    return true
end)
