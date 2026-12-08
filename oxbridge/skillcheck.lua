-- ox_lib skillCheck bridge -> cortex-lib native radial & multi-stage skill checks.
if type(OxBridge) ~= 'table' or type(OxBridge.define) ~= 'function' then return end

local PRESETS = {
    easy = { targetSize = 0.14, speed = 0.42 },
    medium = { targetSize = 0.11, speed = 0.62 },
    hard = { targetSize = 0.07, speed = 0.78 },
}

local MAX_STAGES = 16
local MIN_TARGET_SIZE, MAX_TARGET_SIZE = 0.04, 0.35
local MIN_SPEED, MAX_SPEED = 0.1, 2.0
local BASE_SPEED = 0.42
local MIN_TARGET_START = 0.25

local bridgeActive = false

local function clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

local function round4(value)
    return math.floor(value * 10000 + 0.5) / 10000
end

local function isPositiveFinite(value)
    return type(value) == 'number' and value == value and value > 0 and value < math.huge
end

local function normalizeInputKey(value)
    if type(value) ~= 'string' then return nil end
    if value:match('^[a-zA-Z0-9]$') or value:upper() == 'SPACE' then
        return value:upper()
    end
    return nil
end

local function normalizeInputs(inputs)
    if inputs == nil then
        return { 'E' }
    end
    if type(inputs) ~= 'table' or #inputs < 1 then
        return nil
    end
    local count = 0
    local pool = {}
    for index, raw in pairs(inputs) do
        if type(index) ~= 'number' or index % 1 ~= 0 or index < 1 or index > #inputs then
            return nil
        end
        local normalized = normalizeInputKey(raw)
        if not normalized then
            return nil
        end
        count = count + 1
        pool[index] = normalized
    end
    if count ~= #inputs then
        return nil
    end
    return pool
end

local function translateDifficultySpec(spec)
    if type(spec) == 'string' then
        local preset = PRESETS[spec]
        if not preset then return nil end
        return { targetSize = preset.targetSize, speed = preset.speed }
    end
    if type(spec) ~= 'table' or spec[1] ~= nil then
        return nil
    end
    if spec.areaSize == nil and spec.speedMultiplier == nil then
        return nil
    end
    local areaSize = 50
    if spec.areaSize ~= nil then
        if not isPositiveFinite(spec.areaSize) then return nil end
        areaSize = spec.areaSize
    end
    local speedMultiplier = 1
    if spec.speedMultiplier ~= nil then
        if not isPositiveFinite(spec.speedMultiplier) then return nil end
        speedMultiplier = spec.speedMultiplier
    end
    return {
        targetSize = round4(clamp(areaSize / 360, MIN_TARGET_SIZE, MAX_TARGET_SIZE)),
        speed = round4(clamp(speedMultiplier * BASE_SPEED, MIN_SPEED, MAX_SPEED)),
    }
end

local function randomTargetStart(targetSize)
    local low = MIN_TARGET_START
    local high = math.min(0.85, 0.96 - targetSize)
    local raw = low + math.random() * (high - low)
    return clamp(round4(raw), low, high)
end

local function pickKey(pool)
    if #pool == 1 then return pool[1] end
    return pool[math.random(1, #pool)]
end

local function buildStages(difficulty, pool)
    local isSingleCustom = type(difficulty) == 'table'
        and difficulty[1] == nil
        and (difficulty.areaSize ~= nil or difficulty.speedMultiplier ~= nil)

    if type(difficulty) == 'string' or isSingleCustom then
        local translated = translateDifficultySpec(difficulty)
        if not translated then return nil end
        return {
            {
                speed = translated.speed,
                targetSize = translated.targetSize,
                targetStart = randomTargetStart(translated.targetSize),
                key = pickKey(pool),
            },
        }
    end

    if type(difficulty) ~= 'table' or #difficulty < 1 or #difficulty > MAX_STAGES then
        return nil
    end

    local count = 0
    local stages = {}
    for index, entry in pairs(difficulty) do
        if type(index) ~= 'number' or index % 1 ~= 0 or index < 1 or index > #difficulty then
            return nil
        end
        local translated = translateDifficultySpec(entry)
        if not translated then
            return nil
        end
        count = count + 1
        stages[index] = {
            speed = translated.speed,
            targetSize = translated.targetSize,
            targetStart = randomTargetStart(translated.targetSize),
            key = pickKey(pool),
        }
    end

    if count ~= #difficulty then
        return nil
    end

    return stages
end

local function computeDuration(stages)
    if #stages == 1 then
        return math.min(120000, math.max(10000, math.ceil(3500 / stages[1].speed)))
    end
    local total = 0
    for index = 1, #stages do
        total = total + math.max(7000, math.ceil(2500 / stages[index].speed))
    end
    return math.min(120000, math.max(10000, total))
end

local function isFallbackActive()
    local original = type(OxBridge.original) == 'function' and OxBridge.original('skillCheckActive') or nil
    if type(original) ~= 'function' then return false end
    local ok, running = pcall(original)
    return ok and running == true
end

local function skillCheck(difficulty, inputs)
    if not OxBridge.ready('skillcheck') then
        return OxBridge.fallback('skillCheck', difficulty, inputs)
    end
    if bridgeActive or (rawget(lib, '_skillCheckRunning') and lib._skillCheckRunning()) or isFallbackActive() then
        return nil
    end

    local pool = normalizeInputs(inputs)
    if not pool then
        return OxBridge.fallback('skillCheck', difficulty, inputs)
    end

    local stages = buildStages(difficulty, pool)
    if not stages then
        return OxBridge.fallback('skillCheck', difficulty, inputs)
    end

    local config
    if #stages == 1 then
        local stage = stages[1]
        config = {
            type = 'radial',
            label = 'Skill check',
            speed = stage.speed,
            targetStart = stage.targetStart,
            targetSize = stage.targetSize,
            key = stage.key,
            duration = computeDuration(stages),
        }
    else
        config = {
            type = 'radial',
            label = 'Skill check',
            stages = stages,
            duration = computeDuration(stages),
        }
    end

    bridgeActive = true
    local ok, passed, reason = pcall(lib.skillCheck, config)
    bridgeActive = false

    if not ok then
        return false
    end
    if not passed and reason == 'busy' then
        return nil
    end
    return passed == true
end

local function cancelSkillCheck()
    if bridgeActive then
        if rawget(lib, '_cancelSkillCheckForce') then
            lib._cancelSkillCheckForce()
        elseif rawget(lib, 'cancelSkillCheck') then
            lib.cancelSkillCheck()
        end
        return
    end
    return OxBridge.fallback('cancelSkillCheck')
end

local function skillCheckActive()
    if bridgeActive then
        return true
    end
    return isFallbackActive()
end

OxBridge.define('skillcheck', 'skillCheck', skillCheck)
OxBridge.define('skillcheck', 'cancelSkillCheck', cancelSkillCheck)
OxBridge.define('skillcheck', 'skillCheckActive', skillCheckActive)
