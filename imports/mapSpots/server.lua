local owner = GetCurrentResourceName()
local channel = owner .. ':mapSpots'
local watching = false

local function watch(kind, add, remove, publishPositions)
    assert(not watching, 'one map spot watcher per resource')
    watching = true
    local active, pending, current = {}, {}, {}
    local busy, stopped, subscribed = false, false, false

    local function publish()
        if not publishPositions then return end
        local list = {}
        for _, s in pairs(active) do
            list[#list + 1] = { x = s.x, y = s.y, z = s.z, key = s.key, mode = s.mode }
        end
        GlobalState:set(channel, list, true)
    end

    local function retire(spot)
        local ok, err = pcall(remove, spot)
        if not ok then print(('^1[%s] Failed to remove %s: %s^7'):format(owner, spot.key, tostring(err))) end
        return ok
    end

    local function apply(row)
        local spot = row.spot
        local key = spot.key
        local previous = active[key]
        if previous then
            if not retire(previous) then return false, 'could not remove previous spot' end
            active[key] = nil
        end
        if row.disabled then return true end
        if current[key] ~= row or GetResourceState(spot.resource) ~= 'started' then return false, 'map stopped' end
        local ok, result, reason = pcall(add, spot)
        if not ok then
            print(('^1[%s] Failed to add %s: %s^7'):format(owner, key, tostring(result)))
            return false, 'product error, check the server console'
        end
        if not result then return false, tostring(reason or 'spot rejected'):sub(1, 180) end
        if current[key] ~= row or stopped then
            retire(spot)
            return false, 'spot changed'
        end
        active[key] = spot
        return true
    end

    local function receive(rows)
        if stopped then return end
        for _, row in ipairs(rows) do
            local key = row.spot.key
            current[key] = row
            pending[#pending + 1] = row
        end
        if busy then return end
        busy = true
        local index = 1
        while index <= #pending and not stopped do
            local row = pending[index]
            local key = row.spot.key
            if current[key] == row then
                local ok, reason = apply(row)
                if current[key] == row and not stopped then
                    TriggerEvent('cortex-lib:mapSpots:result', owner, key, row.revision, ok, reason)
                end
            end
            index = index + 1
        end
        pending, busy = {}, false
        if not stopped then publish() end
    end

    local function subscribe()
        if subscribed then return end
        subscribed = true
        receive(exports['cortex-lib']:watchMapSpots(kind))
    end

    AddEventHandler(channel .. ':apply', receive)
    AddEventHandler('onServerResourceStart', function(resource)
        if resource == 'cortex-lib' and not stopped then subscribe() end
    end)
    AddEventHandler('onResourceStop', function(resource)
        if resource == owner then
            stopped = true
            if publishPositions then GlobalState:set(channel, nil, true) end
            return
        end
        if resource == 'cortex-lib' then subscribed = false end
        local changed = false
        for key, row in pairs(current) do
            if resource == 'cortex-lib' or row.spot.resource == resource then
                current[key] = nil
                if active[key] then
                    local old = active[key]
                    active[key], changed = nil, true
                    retire(old)
                end
            end
        end
        if changed then publish() end
    end)
    subscribe()
end

return { watch = watch }
