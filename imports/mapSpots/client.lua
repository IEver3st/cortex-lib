local owner = GetCurrentResourceName()
local channel = owner .. ':mapSpots'

local function observe(apply)
    local stopped = false
    AddStateBagChangeHandler(channel, 'global', function(_, _, value)
        if not stopped then apply(value or {}) end
    end)
    AddEventHandler('onResourceStop', function(name)
        if name == owner then
            stopped = true
            apply({})
        end
    end)
    apply(GlobalState[channel] or {})
end

local function hideFallback(spot)
    local at = spot.fallbackAt or spot
    local x, y, z, model = at.x + 0.0, at.y + 0.0, at.z + 0.0, joaat(spot.fallback)
    CreateModelHideExcludingScriptObjects(x, y, z, 0.75, model, false)
    return function() RemoveModelHide(x, y, z, 0.75, model, false) end
end

return { observe = observe, hideFallback = hideFallback }
