local config = type(CortexDeployables) == 'table' and CortexDeployables or {}

local D = {
    STATE = 'cxl:deployed',
    REQUEST = 'cortex-lib:deployable:set',
    CHANGED = 'cortex-lib:deployable:changed',
    TRUNK = 5,
    key = type(config.key) == 'string' and config.key ~= '' and config.key or 'G',
    hold = math.max(100, math.floor(tonumber(config.hold) or 650)),
    reach = math.max(1.0, math.min(10.0, tonumber(config.reach) or 3.0)),
    vehicleKeys = config.vehicleKeys ~= 'none',
    byModel = {},
    count = 0,
}

local function label(value, fallback)
    return type(value) == 'string' and value ~= '' and value:sub(1, 24) or fallback
end

local function point(value)
    local kind = type(value)
    if kind == 'vector3' then return value end
    if kind == 'table' then
        local x, y, z = tonumber(value.x or value[1]), tonumber(value.y or value[2]), tonumber(value.z or value[3])
        if x and y and z then return vector3(x + 0.0, y + 0.0, z + 0.0) end
    end
    return nil
end

for name, entry in pairs(type(config.models) == 'table' and config.models or {}) do
    local stowedY, deployedY = type(entry) == 'table' and tonumber(entry.stowedY), type(entry) == 'table' and tonumber(entry.deployedY)
    local valid = type(entry) == 'table' and type(entry.dict) == 'string' and type(entry.clip) == 'string'
        and type(entry.bone) == 'string' and stowedY and deployedY and stowedY ~= deployedY
    if valid then
        D.byModel[(type(name) == 'number' and math.tointeger(name) or joaat(tostring(name))) & 0xFFFFFFFF] = {
            name = tostring(name),
            deploy = label(entry.deploy, 'Deploy'),
            stow = label(entry.stow, 'Stow'),
            anchor = point(entry.anchor) or vector3(0.0, 0.0, 0.0),
            trunk = entry.trunk == true,
            dict = entry.dict,
            clip = entry.clip,
            bone = entry.bone,
            stowedY = stowedY + 0.0,
            deployedY = deployedY + 0.0,
        }
        D.count = D.count + 1
    else
        print(('^3[cortex-lib] deployables: %s needs dict, clip, bone, stowedY and deployedY; skipped.^7'):format(tostring(name)))
    end
end

function D.model(hash)
    hash = math.tointeger(hash)
    return hash and D.byModel[hash & 0xFFFFFFFF] or nil
end

function D.down(value)
    return type(value) == 'table' and value.down == true
end

CortexDeployables = D
