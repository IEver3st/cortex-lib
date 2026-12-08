local libResourceName = 'cortex-lib'
local context = IsDuplicityVersion() and 'server' or 'client'

local cache = {}

if context == 'client' then
    -- ped, vehicle and seat are filled by a 100ms worker that starts on the
    -- first read of any of them (lib.getPed, notifications, debug tools).
    local startCacheWorker
    local liveKeys = { ped = true, vehicle = true, seat = true }

    cache = setmetatable({
        playerId = nil,
        serverId = nil,
    }, {
        __index = function(self, key)
            if startCacheWorker and liveKeys[key] then
                startCacheWorker()
            end
            return rawget(self, key)
        end,
        __newindex = function(self, key, value)
            rawset(self, key, value)
        end,
    })

    local GetPedInVehicleSeat = GetPedInVehicleSeat
    local GetVehicleMaxNumberOfPassengers = GetVehicleMaxNumberOfPassengers
    local GetVehiclePedIsIn = GetVehiclePedIsIn
    local PlayerId = PlayerId
    local PlayerPedId = PlayerPedId

    local function findPedSeat(vehicle, ped)
        local passengerCount = math.max(0, math.floor(tonumber(GetVehicleMaxNumberOfPassengers(vehicle)) or 0))

        for seat = -1, passengerCount - 1 do
            if GetPedInVehicleSeat(vehicle, seat) == ped then
                return seat
            end
        end

        return -1
    end

    cache.playerId = PlayerId()
    cache.serverId = GetPlayerServerId(cache.playerId)

    local function refreshCache()
        local playerId = PlayerId()
        if playerId ~= cache.playerId then
            cache.playerId = playerId
            cache.serverId = GetPlayerServerId(playerId)
        end

        local ped = PlayerPedId()
        cache.ped = ped

        if ped ~= 0 then
            local vehicle = GetVehiclePedIsIn(ped, false)
            if vehicle > 0 then
                local vehicleChanged = vehicle ~= rawget(cache, 'vehicle')
                cache.vehicle = vehicle
                local seat = rawget(cache, 'seat')

                if vehicleChanged or type(seat) ~= 'number' or GetPedInVehicleSeat(vehicle, seat) ~= ped then
                    cache.seat = findPedSeat(vehicle, ped)
                end
            else
                cache.vehicle = 0
                cache.seat = -1
            end
        else
            cache.vehicle = 0
            cache.seat = -1
        end
    end

    startCacheWorker = function()
        startCacheWorker = nil
        -- The first read gets current values, not a value from the next tick.
        refreshCache()
        CreateThread(function()
            while true do
                Wait(100)
                refreshCache()
            end
        end)
    end
end

local memberModules = {
    safeJsonDecode = 'utils',
    safeJsonEncode = 'utils',
    kvpGet = 'utils',
    kvpSet = 'utils',
    kvpGetJson = 'utils',
    kvpSetJson = 'utils',
    kvpDelete = 'utils',
    distanceSquared = 'utils',
    distanceSquaredVec = 'utils',
    distance = 'utils',
    isWithinDistance = 'utils',
    isWithinDistanceVec = 'utils',
    shallowCopy = 'utils',
    mergeDefaults = 'utils',
    parseNumber = 'utils',
    clamp = 'utils',
    round = 'utils',
}

if context == 'client' then
    memberModules.getClosestPlayer = 'getters'
    memberModules.getClosestVehicle = 'getters'
    memberModules.getClosestPed = 'getters'
    memberModules.getClosestObject = 'getters'
    memberModules.getNearbyPlayers = 'getters'
    memberModules.getNearbyVehicles = 'getters'
    memberModules.getNearbyPeds = 'getters'
    memberModules.getNearbyObjects = 'getters'
    memberModules.disableControls = 'disablecontrols'
end

local function loadModule(self, moduleName)
    if type(moduleName) ~= 'string' or moduleName == '' then
        error('module name must be a non-empty string', 2)
    end

    local cached = rawget(self, moduleName)
    if cached ~= nil then
        return cached
    end

    local memberModule = memberModules[moduleName]
    if memberModule then
        local loadedModule = loadModule(self, memberModule)
        local member = rawget(self, moduleName)

        if member == nil and type(loadedModule) == 'table' then
            member = loadedModule[moduleName]
        end

        if member ~= nil then
            rawset(self, moduleName, member)
        end

        return member
    end

    local dir = ('imports/%s'):format(moduleName)
    
    local chunk = LoadResourceFile(libResourceName, ('%s/%s.lua'):format(dir, context))
    
    local shared = LoadResourceFile(libResourceName, ('%s/shared.lua'):format(dir))
    
    if shared then
        chunk = chunk and ('%s\n%s'):format(shared, chunk) or shared
    end
    
    if not chunk then
        return nil
    end
    
    local fn, err = load(chunk, ('@@cortex-lib/imports/%s/%s.lua'):format(moduleName, context))
    
    if not fn then
        error(('^1[cortex-lib] Error loading module %s: %s^0'):format(moduleName, err))
    end
    
    local result = fn()
    
    if result ~= nil then
        rawset(self, moduleName, result)
    else
        rawset(self, moduleName, function() end)
    end
    
    return rawget(self, moduleName)
end

lib = setmetatable({
    name = libResourceName,
    context = context,
    cache = cache,
}, {
    __index = loadModule,
    __call = function(self, moduleName)
        return loadModule(self, moduleName)
    end,
})

_ENV.lib = lib
_ENV.cache = cache

function lib.load(moduleName)
    if rawget(lib, moduleName) then
        return rawget(lib, moduleName)
    end
    return loadModule(lib, moduleName)
end

function lib.isInternalResource()
    return GetCurrentResourceName() == libResourceName
end

function lib.hasLoaded()
    return true
end

exports('hasLoaded', lib.hasLoaded)

AddEventHandler('onResourceStart', function(resourceName)
    if resourceName == libResourceName then
        TriggerEvent('cortex-lib:loaded')
    end
end)

local coreModules = {
    'settings',
    'notices',
    'notify',
    'menu',
    'actionContext',
    'radial',
    'callback',
    'help',
    'interaction',
    'callouts',
    'skillCheck',
    'getters',
}

for _, moduleName in ipairs(coreModules) do
    lib.load(moduleName)
end

return lib
