local preview

RegisterNetEvent('cortex-lib:mapSpots:message', function(message, lines)
    if source ~= 65535 then return end
    print('[cxspots] ' .. message)
    for _, line in ipairs(lines or {}) do
        if type(line) == 'table' then
            local text = line.text
            for _, field in ipairs({ 'model', 'fallback' }) do
                if line[field] and not IsModelInCdimage(joaat(line[field])) then
                    text = text .. ' | ' .. field .. ' unavailable on this client'
                end
            end
            print(text)
        else
            print(line)
        end
    end
    lib.notify({ title = 'Map spots', description = message, important = true, duration = 6500 })
end)

local function dot(point, size, r, g, b)
    DrawMarker(28, point.x + 0.0, point.y + 0.0, point.z + 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
        size, size, size, r, g, b, 210, false, false, 2, false, nil, nil, false)
end

RegisterNetEvent('cortex-lib:mapSpots:preview', function(spot)
    if source ~= 65535 then return end
    preview = spot
    if not spot then return end
    local hex = exports['cortex-lib']:getPresentation().profile.accent
    local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6), 16)
    local yaw = math.rad(spot.heading)
    local origin = vector3(spot.x, spot.y, spot.z)
    local forward = vector3(-math.sin(yaw), math.cos(yaw), 0.0)
    local right = vector3(forward.y, -forward.x, 0.0)
    local pivot = origin + vector3(0.0, 0.0, 0.32)
    local tip = pivot + forward * 0.5
    local leftWing = pivot - right * 0.09
    local rightWing = pivot + right * 0.09
    local start = GetGameTimer()
    CreateThread(function()
        while preview == spot and (GetGameTimer() - start) % 4294967296 < 180000 do
            if #(GetEntityCoords(PlayerPedId()) - origin) < 60.0 then
                dot(origin, 0.065, r, g, b)
                DrawMarker(1, spot.x + 0.0, spot.y + 0.0, spot.z + 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                    0.035, 0.035, 0.32, r, g, b, 200, false, false, 2, false, nil, nil, false)
                DrawPoly(tip.x, tip.y, tip.z, leftWing.x, leftWing.y, leftWing.z, rightWing.x, rightWing.y, rightWing.z, r, g, b, 220)
                DrawPoly(tip.x, tip.y, tip.z, rightWing.x, rightWing.y, rightWing.z, leftWing.x, leftWing.y, leftWing.z, r, g, b, 220)
                if spot.fallbackAt then dot(spot.fallbackAt, 0.035, 240, 240, 233) end
                Wait(0)
            else
                Wait(400)
            end
        end
        if preview == spot then preview = nil end
    end)
end)

lib.callback.register('cortex-lib:mapSpots:align', function(model)
    local spot = preview
    if not spot then return end
    local hit, entity, point = lib.raycast.fromCamera(17, PlayerPedId(), 12.0)
    if not hit or not point or spot ~= preview then return end
    if model then
        local hash = joaat(model)
        if not entity or entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 3 or GetEntityModel(entity) ~= hash then
            entity = GetClosestObjectOfType(point.x, point.y, point.z, 1.0, hash, false, false, false)
        end
        if entity and entity ~= 0 and DoesEntityExist(entity) and GetEntityType(entity) == 3 then
            point = GetEntityCoords(entity)
            return { x = point.x, y = point.y, z = point.z, heading = GetEntityHeading(entity), snap = true }
        end
    end
    return { x = point.x, y = point.y, z = point.z, heading = spot.heading }
end)

AddEventHandler('onResourceStop', function(resource)
    if preview and preview.resource == resource then preview = nil end
end)
