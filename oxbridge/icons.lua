local FA_PREFIXES = {
    fas = 'fa-solid',
    far = 'fa-regular',
    fab = 'fa-brands',
    fal = 'fa-light',
    fat = 'fa-thin',
    fad = 'fa-duotone',
    fass = 'fa-solid',
    ['fa-solid'] = 'fa-solid',
    ['fa-regular'] = 'fa-regular',
    ['fa-brands'] = 'fa-brands',
    ['fa-light'] = 'fa-light',
    ['fa-thin'] = 'fa-thin',
    ['fa-duotone'] = 'fa-duotone',
}

-- Cortex palette tokens (see ui/core/tokens.css) plus harmonious tones for
-- common ox_lib / Mantine color names.
local COLOR_MAP = {
    red = '#df918d',
    crimson = '#df918d',
    error = '#df918d',
    green = '#9bc2ae',
    emerald = '#9bc2ae',
    success = '#9bc2ae',
    lime = '#aed08e',
    teal = '#8fcbbf',
    mint = '#8fcbbf',
    accent = '#8fcbbf',
    blue = '#9bbcd3',
    info = '#9bbcd3',
    indigo = '#94a8d9',
    cyan = '#89c4d1',
    yellow = '#d8ba82',
    amber = '#d8ba82',
    gold = '#d8ba82',
    warning = '#d8ba82',
    orange = '#dba37a',
    purple = '#b89fd4',
    violet = '#a99cd8',
    grape = '#c498cc',
    pink = '#d99bb5',
    gray = '#b9bcc0',
    grey = '#b9bcc0',
    silver = '#b9bcc0',
    muted = '#b9bcc0',
    dark = '#8b9096',
    dim = '#8b9096',
    white = '#f0f0e9',
    paper = '#f0f0e9',
    black = '#0f1012',
    ink = '#0f1012',
}

local function trim(value)
    return value:match('^%s*(.-)%s*$') or ''
end

function OxBridge.normalizeIcon(icon)
    local kind = type(icon)
    if kind == 'string' then
        if icon:find('%c') then return nil, nil end
        local trimmed = trim(icon)
        if trimmed == '' then return nil, nil end
        local lower = trimmed:lower()
        if lower:sub(1, 7) == 'http://' or lower:sub(1, 8) == 'https://' or lower:sub(1, 6) == 'nui://' then
            return nil, trimmed
        end
        return trimmed, nil
    end

    if kind == 'table' then
        local rawPrefix, rawName = icon[1], icon[2]
        if type(rawPrefix) ~= 'string' or type(rawName) ~= 'string' then return nil, nil end
        if rawPrefix:find('%c') or rawName:find('%c') then return nil, nil end
        local prefix = trim(rawPrefix)
        local name = trim(rawName):gsub('^[Ff][Aa]%-', '')
        if name == '' then return nil, nil end
        local prefixClass = FA_PREFIXES[prefix:lower()] or (prefix ~= '' and prefix or 'fa-solid')
        return prefixClass .. ' fa-' .. name, nil
    end

    return nil, nil
end

local function parseByteChannel(value)
    local num = tonumber(value)
    if not num or num ~= num or num < 0 or num > 255 or math.floor(num) ~= num then return nil end
    return num
end

function OxBridge.safeColor(value)
    if type(value) ~= 'string' or #value == 0 or #value > 64 or value:find('%c') then return nil end
    local trimmed = trim(value)
    if trimmed == '' then return nil end

    local hex = trimmed:match('^#([%x]+)$')
    if hex and (#hex == 3 or #hex == 4 or #hex == 6 or #hex == 8) then
        return '#' .. hex
    end

    if trimmed:match('^var%(%-%-[%w%-]+%)$') then
        return trimmed
    end

    local lower = trimmed:lower()

    local r, g, b = lower:match('^rgb%(%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*%)$')
    if r then
        local rn, gn, bn = parseByteChannel(r), parseByteChannel(g), parseByteChannel(b)
        if rn and gn and bn then
            return ('#%02x%02x%02x'):format(rn, gn, bn)
        end
        return nil
    end

    local ra, ga, ba, a = lower:match('^rgba%(%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*,%s*([%d%.]+)%s*%)$')
    if ra then
        local rn, gn, bn = parseByteChannel(ra), parseByteChannel(ga), parseByteChannel(ba)
        local an = tonumber(a)
        if rn and gn and bn and an and an == an and an >= 0 and an <= 1 then
            return ('#%02x%02x%02x%02x'):format(rn, gn, bn, math.floor(an * 255 + 0.5))
        end
        return nil
    end

    local name = lower:gsub('%.%d+$', '')
    return COLOR_MAP[name]
end
