local RESOURCE = GetCurrentResourceName()
local MAX_AMOUNT = 2147483647
local USABLE_KVP = 'cortex:framework:usable:'
local UNLOAD_COOLDOWN_MS = 3000

local FRAMEWORK_RESOURCES = { qbx_core = true, ['qb-core'] = true, es_extended = true }
local INVENTORY_RESOURCES = { ox_inventory = true, ['cortex-inventory'] = true, ['qb-inventory'] = true, ['ps-inventory'] = true }
local FORCED_FRAMEWORKS = { qbx = true, qb = true, esx = true, standalone = true }
local FORCED_INVENTORIES = { ox = true, qb = true, esx = true, none = true }
local ACCOUNTS = {
    cash = { qbx = 'cash', qb = 'cash', esx = 'money' },
    bank = { qbx = 'bank', qb = 'bank', esx = 'bank' },
    black_money = { esx = 'black_money' },
}
local DEFAULT_JOB_TYPES = {
    leo = { police = true, bcso = true, sasp = true, sheriff = true, lspd = true },
    ems = { ambulance = true, ems = true, fire = true },
}

local framework = {
    version = 2,
    money = {},
    items = {},
}

local detectedKind
local detectedInventory
local coreObject
local qbV2Checked = false
local qbV2Available = false
local esxUsersCols
local esxJobsCache
local esxJobsAt = 0
local owedReady = false
local nameCache = {}
local lastUnloaded = {}
local lastMoney = {}
local wire

local function started(name)
    return GetResourceState(name) == 'started'
end

local FRAMEWORK_ORDER = { { 'qbx_core', 'qbx' }, { 'qb-core', 'qb' }, { 'es_extended', 'esx' } }

local function inFlight(name)
    local state = GetResourceState(name)
    return state == 'starting' or state == 'stopping'
end

local function try(fn, ...)
    local results = table.pack(pcall(fn, ...))
    if not results[1] then return false end
    return true, table.unpack(results, 2, results.n)
end

local function validSource(src)
    src = tonumber(src)
    if not src or src <= 0 or src ~= math.floor(src) then return nil end
    return math.tointeger(src)
end

local function nonEmpty(value)
    return type(value) == 'string' and value ~= '' and value or nil
end

local function wholeAmount(value)
    if type(value) ~= 'number' or value ~= value then return nil end
    local amount = math.tointeger(value)
    if not amount or amount <= 0 or amount > MAX_AMOUNT then return nil end
    return amount
end

local function reasonText(reason)
    if type(reason) ~= 'string' or reason == '' then return RESOURCE end
    return reason:sub(1, 120)
end

local function dbCall(method, query, params)
    if not started('oxmysql') then return false, nil end
    local ok, result = try(function()
        return exports.oxmysql[method](exports.oxmysql, query, params or {})
    end)
    return ok, result
end

local function kind()
    if detectedKind then return detectedKind end
    local forced = GetConvar('cortex_framework', 'auto'):lower()
    if FORCED_FRAMEWORKS[forced] then
        detectedKind = forced
        return forced
    end
    for index = 1, #FRAMEWORK_ORDER do
        if started(FRAMEWORK_ORDER[index][1]) then
            detectedKind = FRAMEWORK_ORDER[index][2]
            return detectedKind
        end
    end
    for index = 1, #FRAMEWORK_ORDER do
        if inFlight(FRAMEWORK_ORDER[index][1]) then return FRAMEWORK_ORDER[index][2] end
    end
    detectedKind = 'standalone'
    return 'standalone'
end

local function inventory()
    if detectedInventory then return detectedInventory end
    local forced = GetConvar('cortex_framework_inventory', 'auto'):lower()
    local current = kind()
    local found
    if FORCED_INVENTORIES[forced] then
        found = forced
    elseif started('ox_inventory') or started('cortex-inventory') then
        found = 'ox'
    elseif started('qb-inventory') or started('ps-inventory') or current == 'qb' then
        found = 'qb'
    elseif current == 'esx' then
        found = 'esx'
    else
        found = 'none'
    end
    if detectedKind and not inFlight('ox_inventory') and not inFlight('cortex-inventory') and not inFlight('qb-inventory') and not inFlight('ps-inventory') then
        detectedInventory = found
    end
    return found
end

local function core()
    if coreObject then return coreObject end
    local current = kind()
    local ok, object
    if current == 'qb' then
        ok, object = try(function() return exports['qb-core']:GetCoreObject() end)
    elseif current == 'esx' then
        ok, object = try(function() return exports.es_extended:getSharedObject() end)
    end
    if ok and type(object) == 'table' then coreObject = object end
    return coreObject
end

local function player(src)
    src = validSource(src)
    if not src then return nil, kind() end
    local current = kind()
    local ok, found
    if current == 'qbx' then
        ok, found = try(function() return exports.qbx_core:GetPlayer(src) end)
    elseif current == 'qb' then
        local object = core()
        if not object or type(object.Functions) ~= 'table' then return nil, current end
        ok, found = try(object.Functions.GetPlayer, src)
    elseif current == 'esx' then
        local object = core()
        if not object then return nil, current end
        ok, found = try(object.GetPlayerFromId, src)
    end
    if ok and type(found) == 'table' and not found.Offline then return found, current end
    return nil, current
end

local function playerData(src)
    local found, current = player(src)
    if not found then return nil, current, nil end
    if current == 'esx' then return found, current, found end
    local data = found.PlayerData
    if type(data) ~= 'table' then return nil, current, found end
    return data, current, found
end

function framework.kind()
    return kind()
end

function framework.inventory()
    return inventory()
end

function framework.describe()
    return ('%s framework, %s inventory'):format(kind(), inventory())
end

function framework.raw(src)
    return (player(src))
end

function framework.isLoaded(src)
    src = validSource(src)
    if not src then return false end
    if kind() == 'standalone' then return GetPlayerName(src) ~= nil end
    return player(src) ~= nil
end

function framework.identifier(src, prefix)
    src = validSource(src)
    if not src or not nonEmpty(prefix) then return nil end
    local ok, identifiers = try(GetPlayerIdentifiers, src)
    if not ok or type(identifiers) ~= 'table' then return nil end
    local head = prefix .. ':'
    for _, identifier in ipairs(identifiers) do
        if type(identifier) == 'string' and identifier:sub(1, #head) == head then return identifier end
    end
    return nil
end

function framework.license(src)
    return framework.identifier(src, 'license')
end

function framework.characterId(src)
    local data, current = playerData(src)
    if not data then return nil end
    if current == 'esx' then
        local identifier = nonEmpty(data.identifier)
        if identifier then return identifier end
        local ok, value = try(data.getIdentifier)
        return ok and nonEmpty(value) or nil
    end
    return nonEmpty(data.citizenid)
end

local function formatCharName(info)
    if type(info) ~= 'table' then return nil end
    local first = nonEmpty(info.firstname) or nonEmpty(info.firstName)
    local last = nonEmpty(info.lastname) or nonEmpty(info.lastName)
    if not first then return nil end
    local full = last and ('%s %s'):format(first, last) or first
    return full:sub(1, 64)
end

function framework.characterName(src)
    src = validSource(src)
    if not src then return '#?' end
    local data, current = playerData(src)
    if data and current == 'esx' then
        local okFirst, first = try(data.get, 'firstName')
        local okLast, last = try(data.get, 'lastName')
        first = okFirst and nonEmpty(first) or nil
        last = okLast and nonEmpty(last) or nil
        if first then return last and ('%s %s'):format(first, last) or first end
        local okName, name = try(data.getName)
        if okName and nonEmpty(name) then return name end
    elseif data then
        local name = formatCharName(data.charinfo)
        if name then return name end
    end
    return GetPlayerName(src) or ('#' .. src)
end

function framework.meta(src, key)
    if not nonEmpty(key) then return nil end
    local data, current = playerData(src)
    if not data then return nil end
    if current == 'esx' then
        if not data.getMeta then return nil end
        local ok, value = try(data.getMeta, key)
        if ok then return value end
        return nil
    end
    if type(data.metadata) ~= 'table' then return nil end
    return data.metadata[key]
end

function framework.setMeta(src, key, value)
    src = validSource(src)
    if not src or not nonEmpty(key) then return false end
    local found, current = player(src)
    if not found then return false end
    if current == 'qbx' then
        return (try(function() exports.qbx_core:SetMetadata(src, key, value) end))
    elseif current == 'qb' then
        if type(found.Functions) == 'table' and found.Functions.SetMetaData then
            return (try(found.Functions.SetMetaData, key, value))
        end
    elseif current == 'esx' then
        if found.setMeta then
            return (try(found.setMeta, key, value))
        end
    end
    return false
end

function framework.sourceOf(characterId)
    if not nonEmpty(characterId) then return nil end
    local current = kind()
    local ok, found
    if current == 'qbx' then
        ok, found = try(function() return exports.qbx_core:GetPlayerByCitizenId(characterId) end)
    elseif current == 'qb' then
        local object = core()
        if not object or type(object.Functions) ~= 'table' then return nil end
        ok, found = try(object.Functions.GetPlayerByCitizenId, characterId)
    elseif current == 'esx' then
        local object = core()
        if not object then return nil end
        ok, found = try(object.GetPlayerFromIdentifier, characterId)
    end
    if not ok or type(found) ~= 'table' or found.Offline then return nil end
    local src = current == 'esx' and found.source or (type(found.PlayerData) == 'table' and found.PlayerData.source)
    src = validSource(src)
    if not src or GetPlayerName(src) == nil then return nil end
    return src
end

local function probeEsxUsers()
    if esxUsersCols ~= nil then return esxUsersCols end
    esxUsersCols = {}
    local ok, rows = dbCall('query_async', "SELECT COLUMN_NAME AS c FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'users'")
    if ok and type(rows) == 'table' then
        for i = 1, #rows do
            local col = rows[i].c
            if type(col) == 'string' then esxUsersCols[col:lower()] = true end
        end
    end
    return esxUsersCols
end

function framework.exists(characterId)
    if not nonEmpty(characterId) then return false end
    if framework.sourceOf(characterId) ~= nil then return true end
    local current = kind()
    if current == 'qbx' or current == 'qb' then
        local ok, row = dbCall('single_async', 'SELECT 1 AS ok FROM `players` WHERE `citizenid` = ?', { characterId })
        return ok and row ~= nil
    elseif current == 'esx' then
        local ok, row = dbCall('single_async', 'SELECT 1 AS ok FROM `users` WHERE `identifier` = ?', { characterId })
        return ok and row ~= nil
    end
    return false
end

function framework.nameOf(characterId)
    if not nonEmpty(characterId) then return 'Unknown' end
    local online = framework.sourceOf(characterId)
    if online then return framework.characterName(online) end
    local cached = nameCache[characterId]
    if cached and os.time() - cached.at < 600 then return cached.name end
    local current = kind()
    local name
    if current == 'qbx' or current == 'qb' then
        local ok, row = dbCall('single_async', 'SELECT `charinfo` FROM `players` WHERE `citizenid` = ?', { characterId })
        if ok and row and row.charinfo then
            local decodedOk, info = pcall(json.decode, row.charinfo)
            name = decodedOk and formatCharName(info) or nil
        end
    elseif current == 'esx' then
        local cols = probeEsxUsers()
        if cols.firstname and cols.lastname then
            local ok, row = dbCall('single_async', 'SELECT `firstname`, `lastname` FROM `users` WHERE `identifier` = ?', { characterId })
            if ok and row then name = formatCharName(row) end
        elseif cols.name then
            local ok, row = dbCall('single_async', 'SELECT `name` FROM `users` WHERE `identifier` = ?', { characterId })
            if ok and row and nonEmpty(row.name) then name = row.name:sub(1, 64) end
        end
    end
    nameCache[characterId] = { name = name or characterId, at = os.time() }
    return name or characterId
end

function framework.searchCharacters(query, limit)
    query = nonEmpty(query)
    if not query then return {} end
    limit = math.min(math.max(math.floor(tonumber(limit) or 25), 1), 50)
    local like = '%' .. query:gsub('[%%_\\]', '\\%0') .. '%'
    local current = kind()
    local out = {}
    if current == 'qbx' or current == 'qb' then
        local ok, rows = dbCall('query_async',
            "SELECT `citizenid`, `charinfo` FROM `players` WHERE `citizenid` = ? OR CONCAT(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(`charinfo`, '$.firstname')), ''), ' ', COALESCE(JSON_UNQUOTE(JSON_EXTRACT(`charinfo`, '$.lastname')), '')) LIKE ? LIMIT ?",
            { query, like, limit })
        if ok and type(rows) == 'table' then
            for i = 1, #rows do
                local okDec, info = pcall(json.decode, rows[i].charinfo or '{}')
                local name = okDec and formatCharName(info) or rows[i].citizenid
                out[#out + 1] = { id = rows[i].citizenid, name = name }
            end
        end
    elseif current == 'esx' then
        local cols = probeEsxUsers()
        if cols.firstname and cols.lastname then
            local ok, rows = dbCall('query_async',
                "SELECT `identifier`, `firstname`, `lastname` FROM `users` WHERE `identifier` = ? OR CONCAT(COALESCE(`firstname`, ''), ' ', COALESCE(`lastname`, '')) LIKE ? LIMIT ?",
                { query, like, limit })
            if ok and type(rows) == 'table' then
                for i = 1, #rows do
                    out[#out + 1] = { id = rows[i].identifier, name = formatCharName(rows[i]) or rows[i].identifier }
                end
            end
        elseif cols.name then
            local ok, rows = dbCall('query_async',
                'SELECT `identifier`, `name` FROM `users` WHERE `identifier` = ? OR `name` LIKE ? LIMIT ?',
                { query, like, limit })
            if ok and type(rows) == 'table' then
                for i = 1, #rows do
                    out[#out + 1] = { id = rows[i].identifier, name = nonEmpty(rows[i].name) or rows[i].identifier }
                end
            end
        end
    end
    return out
end

local function jobOf(src)
    local data, current = playerData(src)
    if not data then return nil end
    local job
    if current == 'esx' then
        local ok, value = try(data.getJob)
        job = ok and value or data.job
    else
        job = data.job
    end
    if type(job) ~= 'table' or not nonEmpty(job.name) then return nil end
    return job, current, data
end

local function syncEsxDuty(src, job)
    if type(job) ~= 'table' or type(job.onDuty) ~= 'boolean' then return end
    try(function()
        local state = Player(src).state
        if state['cortex:onDuty'] ~= job.onDuty then state:set('cortex:onDuty', job.onDuty, true) end
    end)
end

local function esxDutyState(src, job)
    local ok, bag = try(function() return Player(src).state['cortex:onDuty'] end)
    if ok and type(bag) == 'boolean' then return bag end
    if type(job) == 'table' and type(job.onDuty) == 'boolean' then return job.onDuty end
    return true
end

function framework.job(src)
    local job, current = jobOf(src)
    if not job then return nil, 0, false, nil, nil end
    local grade, onDuty
    if current == 'esx' then
        grade = tonumber(job.grade) or 0
        onDuty = esxDutyState(validSource(src), job)
    else
        grade = type(job.grade) == 'table' and (job.grade.level or 0) or tonumber(job.grade) or 0
        onDuty = job.onduty == true
    end
    grade = tonumber(grade) or 0
    return job.name, math.tointeger(grade) or math.floor(grade), onDuty, nonEmpty(job.label), nonEmpty(job.type)
end

local function loadEsxJobs()
    if esxJobsCache and os.time() - esxJobsAt < 300 then return esxJobsCache end
    local object = core()
    if object and object.GetJobs then
        local ok, list = try(object.GetJobs)
        if ok and type(list) == 'table' and next(list) ~= nil then
            esxJobsCache = list
            esxJobsAt = os.time()
            return list
        end
    end
    local okJobs, jobRows = dbCall('query_async', 'SELECT `name`, `label` FROM `jobs`')
    local okGrades, gradeRows = dbCall('query_async', 'SELECT `job_name`, `grade`, `name`, `label` FROM `job_grades`')
    local out = {}
    if okJobs and type(jobRows) == 'table' then
        for i = 1, #jobRows do
            local r = jobRows[i]
            if nonEmpty(r.name) then out[r.name] = { name = r.name, label = r.label or r.name, grades = {} } end
        end
    end
    if okGrades and type(gradeRows) == 'table' then
        for i = 1, #gradeRows do
            local r = gradeRows[i]
            local j = r.job_name and out[r.job_name]
            local g = tonumber(r.grade)
            if j and g ~= nil then
                j.grades[tostring(g)] = { name = r.name or r.label or tostring(g), label = r.label or r.name or tostring(g), grade = g, isboss = r.name == 'boss' }
            end
        end
    end
    esxJobsCache = out
    esxJobsAt = os.time()
    return out
end

function framework.jobs()
    local current = kind()
    if current == 'qbx' then
        local ok, jobs = try(function() return exports.qbx_core:GetJobs() end)
        return ok and type(jobs) == 'table' and jobs or {}
    elseif current == 'qb' then
        local object = core()
        local jobs = object and type(object.Shared) == 'table' and object.Shared.Jobs
        return type(jobs) == 'table' and jobs or {}
    elseif current == 'esx' then
        return loadEsxJobs()
    end
    return {}
end

function framework.gangs()
    local current = kind()
    if current == 'qbx' then
        local ok, gangs = try(function() return exports.qbx_core:GetGangs() end)
        return ok and type(gangs) == 'table' and gangs or {}
    elseif current == 'qb' then
        local object = core()
        local gangs = object and type(object.Shared) == 'table' and object.Shared.Gangs
        return type(gangs) == 'table' and gangs or {}
    end
    return {}
end

function framework.gradeOf(definition, level)
    local grades = type(definition) == 'table' and definition.grades
    if type(grades) ~= 'table' then return nil end
    local num = tonumber(level)
    return grades[level] or (num ~= nil and grades[num]) or grades[tostring(level)] or (num ~= nil and grades[tostring(math.floor(num))]) or nil
end

function framework.isBossGrade(grade)
    if type(grade) ~= 'table' then return false end
    if grade.isboss == true then return true end
    return type(grade.name) == 'string' and grade.name:lower() == 'boss'
end

function framework.memberships(srcOrPlayer)
    local out, seen = {}, {}
    local current = kind()
    local found
    if type(srcOrPlayer) == 'number' then
        found = player(srcOrPlayer)
    elseif type(srcOrPlayer) == 'table' then
        found = srcOrPlayer
    end
    if not found then return out end
    local jobs, gangs = framework.jobs(), framework.gangs()
    local function add(groupKind, name, level, definitions, rawGradeName)
        if not nonEmpty(name) or name == 'unemployed' or name == 'none' then return end
        local key = groupKind .. ':' .. name
        if seen[key] then return end
        seen[key] = true
        local definition = definitions[name]
        local grade = framework.gradeOf(definition, level) or {}
        local bankAuth
        if grade.bankAuth ~= nil then bankAuth = grade.bankAuth == true end
        local gradeName = nonEmpty(grade.label) or nonEmpty(grade.name) or nonEmpty(rawGradeName) or ''
        local isboss = framework.isBossGrade(grade) or (type(rawGradeName) == 'string' and rawGradeName:lower() == 'boss')
        out[#out + 1] = {
            kind = groupKind,
            name = name,
            label = definition and nonEmpty(definition.label) or name,
            level = tonumber(level) or 0,
            gradeName = gradeName,
            isboss = isboss,
            bankAuth = bankAuth,
        }
    end
    if current == 'esx' then
        local ok, j = try(found.getJob)
        local job = ok and j or found.job
        if type(job) == 'table' then
            add('job', job.name, job.grade, jobs, job.grade_name)
        end
        return out
    end
    local data = found.PlayerData
    if type(data) ~= 'table' then return out end
    local job = type(data.job) == 'table' and data.job or {}
    local jobLevel = type(job.grade) == 'table' and job.grade.level or job.grade
    add('job', job.name, jobLevel, jobs, type(job.grade) == 'table' and job.grade.name or nil)
    for name, level in pairs(type(data.jobs) == 'table' and data.jobs or {}) do
        add('job', name, type(level) == 'table' and level.level or level, jobs)
    end
    local gang = type(data.gang) == 'table' and data.gang or {}
    local gangLevel = type(gang.grade) == 'table' and gang.grade.level or gang.grade
    add('gang', gang.name, gangLevel, gangs, type(gang.grade) == 'table' and gang.grade.name or nil)
    for name, level in pairs(type(data.gangs) == 'table' and data.gangs or {}) do
        add('gang', name, type(level) == 'table' and level.level or level, gangs)
    end
    return out
end

local dutyHandlers = {}
local jobHandlers = {}
local moneyHandlers = {}

local function fireHandlers(list, ...)
    for index = 1, #list do
        local ok, err = pcall(list[index], ...)
        if not ok then print(('^1[%s] framework handler failed: %s^0'):format(RESOURCE, tostring(err))) end
    end
end

function framework.setDuty(src, onDuty)
    src = validSource(src)
    if not src then return false end
    onDuty = onDuty == true
    local found, current = player(src)
    if not found then return false end
    if current == 'qbx' then
        return (try(function() exports.qbx_core:SetJobDuty(src, onDuty) end))
    elseif current == 'qb' then
        if type(found.Functions) == 'table' and found.Functions.SetJobDuty then
            local ok = try(found.Functions.SetJobDuty, onDuty)
            if ok then TriggerClientEvent('QBCore:Client:SetDuty', src, onDuty) end
            return ok
        end
    elseif current == 'esx' then
        local job = found.job
        if type(job) == 'table' and type(job.onDuty) == 'boolean' and found.setJob then
            if job.onDuty ~= onDuty then return (try(found.setJob, job.name, job.grade, onDuty)) end
            syncEsxDuty(src, job)
            return true
        end
        local ok = try(function() Player(src).state:set('cortex:onDuty', onDuty, true) end)
        if ok then fireHandlers(dutyHandlers, src, onDuty) end
        return ok
    end
    return false
end

function framework.dutyCount(filter, fallbackJobs)
    local current = kind()
    if current == 'standalone' then return 0 end
    if current == 'qbx' and type(filter) == 'string' then
        local okType, countType = try(function() return exports.qbx_core:GetDutyCountType(filter) end)
        if okType and type(countType) == 'number' and countType > 0 then return countType end
        local okJob, countJob = try(function() return exports.qbx_core:GetDutyCountJob(filter) end)
        if okJob and type(countJob) == 'number' and (countJob > 0 or type(fallbackJobs) ~= 'table') then return countJob end
    end
    local wantedNames = {}
    local wantedType
    if type(filter) == 'string' and filter ~= '' then
        wantedNames[filter] = true
        wantedType = filter
        local defaults = DEFAULT_JOB_TYPES[filter]
        if defaults then
            for name in pairs(defaults) do wantedNames[name] = true end
        end
    elseif type(filter) == 'table' then
        for k, v in pairs(filter) do
            if type(k) == 'number' and type(v) == 'string' then wantedNames[v] = true
            elseif type(k) == 'string' and v then wantedNames[k] = true end
        end
    end
    if type(fallbackJobs) == 'table' then
        for k, v in pairs(fallbackJobs) do
            if type(k) == 'number' and type(v) == 'string' then wantedNames[v] = true
            elseif type(k) == 'string' and v then wantedNames[k] = true end
        end
    end
    local count = 0
    for _, id in ipairs(GetPlayers()) do
        local src = validSource(id)
        if src then
            local name, _, onDuty, _, jobType = framework.job(src)
            if onDuty and name and ((wantedType and jobType == wantedType) or wantedNames[name]) then
                count = count + 1
            end
        end
    end
    return count
end

function framework.dutyPlayers(jobName)
    if not nonEmpty(jobName) then return nil end
    local current = kind()
    if current == 'standalone' then return nil end
    local jobs = framework.jobs()
    local def = jobs[jobName]
    local out = {}
    for _, id in ipairs(GetPlayers()) do
        local src = validSource(id)
        if src then
            local name, grade, onDuty = framework.job(src)
            if name == jobName and onDuty then
                local gInfo = framework.gradeOf(def, grade) or {}
                out[#out + 1] = {
                    src = src,
                    name = framework.characterName(src):sub(1, 32),
                    grade = (nonEmpty(gInfo.label) or nonEmpty(gInfo.name) or ''):sub(1, 32),
                    level = grade,
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        return a.name < b.name
    end)
    return (def and nonEmpty(def.label)) or jobName, out
end

function framework.isIncapacitated(src)
    src = validSource(src)
    if not src then return false end
    local okState, st = try(function() return Player(src).state end)
    if okState and st then
        if st.isDead == true or st.dead == true or st.inLaststand == true or st.laststand == true
            or st.isCuffed == true or st.isHandcuffed == true or st.handcuffed == true or st.cuffed == true then
            return true
        end
    end
    local data, current = playerData(src)
    if data and current == 'esx' then
        if data.getMeta then
            local okDead, isDead = try(data.getMeta, 'isDead')
            if okDead and isDead == true then return true end
            local okCuff, isCuffed = try(data.getMeta, 'isHandcuffed')
            if okCuff and isCuffed == true then return true end
        end
    elseif data and type(data.metadata) == 'table' then
        local meta = data.metadata
        if meta.isdead == true or meta.inlaststand == true or meta.ishandcuffed == true then return true end
    end
    local ped = GetPlayerPed(src)
    return ped ~= 0 and GetEntityHealth(ped) <= 0
end

function framework.vehicleCategory(modelHash)
    local current = kind()
    if current == 'qbx' then
        local ok, v = try(function() return exports.qbx_core:GetVehiclesByHash(modelHash) end)
        return ok and type(v) == 'table' and nonEmpty(v.category) or nil
    elseif current == 'qb' then
        local object = core()
        local map = object and type(object.Shared) == 'table' and object.Shared.VehicleHashes
        local v = type(map) == 'table' and map[modelHash]
        return type(v) == 'table' and nonEmpty(v.category) or nil
    end
    return nil
end

function framework.hasVehicleKeySystem()
    return started('qbx_vehiclekeys') or started('qb-vehiclekeys')
end

function framework.hasVehicleKeys(src, vehicle)
    src = validSource(src)
    if not src or not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then return false end
    if started('qbx_vehiclekeys') then
        local ok, has = try(function() return exports.qbx_vehiclekeys:HasKeys(src, vehicle) end)
        return ok and has == true
    elseif started('qb-vehiclekeys') then
        local plate = GetVehicleNumberPlateText(vehicle)
        plate = type(plate) == 'string' and plate:match('^%s*(.-)%s*$') or ''
        if plate == '' then return false end
        local ok, has = try(function() return exports['qb-vehiclekeys']:HasKeys(src, plate) end)
        return ok and has == true
    end
    return true
end

function framework.setVehicleLock(vehicle, locked)
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then return false end
    if started('qbx_vehiclekeys') then
        return (try(function() exports.qbx_vehiclekeys:SetLockState(vehicle, locked and 'lock' or 'unlock') end))
    elseif started('qb-vehiclekeys') then
        SetVehicleDoorsLocked(vehicle, locked and 2 or 1)
        Entity(vehicle).state:set('doorslockstate', locked and 2 or 1, true)
        return true
    end
    return false
end

local function groupFilter(filter)
    local wanted = {}
    if type(filter) == 'string' then
        if filter ~= '' then wanted[filter] = 0 end
    elseif type(filter) == 'table' then
        for key, value in pairs(filter) do
            if type(key) == 'number' and type(value) == 'string' and value ~= '' then
                wanted[value] = 0
            elseif type(key) == 'string' and key ~= '' then
                wanted[key] = tonumber(value) or 0
            end
        end
    end
    return next(wanted) and wanted or nil
end

function framework.hasGroup(src, filter)
    src = validSource(src)
    local wanted = groupFilter(filter)
    if not src or not wanted then return false end
    local found, current = player(src)
    if not found then return false end
    if current == 'qbx' then
        local ok, allowed = try(function() return exports.qbx_core:HasGroup(src, wanted) end)
        return ok and allowed == true
    end
    local name, grade = framework.job(src)
    if name and wanted[name] and grade >= wanted[name] then return true end
    if current == 'qb' then
        local gang = type(found.PlayerData) == 'table' and found.PlayerData.gang
        if type(gang) == 'table' and nonEmpty(gang.name) and wanted[gang.name] then
            local gangGrade = type(gang.grade) == 'table' and (gang.grade.level or 0) or tonumber(gang.grade) or 0
            return (tonumber(gangGrade) or 0) >= wanted[gang.name]
        end
    end
    return false
end

local function balance(src, account)
    local names = ACCOUNTS[account]
    if not names then return nil, 'bad_account' end
    local found, current = player(src)
    if current == 'standalone' then return nil, 'no_framework' end
    if not found then return nil, 'no_player' end
    local colName = names[current]
    if not colName then return nil, 'bad_account' end
    local ok, value
    if current == 'qbx' then
        ok, value = try(function() return exports.qbx_core:GetMoney(validSource(src), colName) end)
    elseif current == 'qb' then
        if type(found.Functions) == 'table' and found.Functions.GetMoney then
            ok, value = try(found.Functions.GetMoney, colName)
        end
        if (not ok or type(value) ~= 'number') and type(found.PlayerData) == 'table' and type(found.PlayerData.money) == 'table' then
            ok, value = true, found.PlayerData.money[colName]
        end
    else
        local okAccount, entry = try(found.getAccount, colName)
        ok, value = okAccount, okAccount and type(entry) == 'table' and entry.money or nil
    end
    if not ok or type(value) ~= 'number' then return nil, 'error' end
    return value, nil, found, current, colName
end

function framework.money.get(src, account)
    local value = balance(src, account)
    return value
end

function framework.money.save(src)
    src = validSource(src)
    if not src then return false end
    local found, current = player(src)
    if not found then return false end
    if current == 'qbx' then
        return (try(function() exports.qbx_core:Save(src) end))
    elseif current == 'qb' then
        if type(found.Functions) == 'table' and found.Functions.Save then
            return (try(found.Functions.Save))
        end
    elseif current == 'esx' then
        local object = core()
        if object and object.SavePlayer then
            return (try(object.SavePlayer, found))
        end
    end
    return false
end

local function settled(direction, src, account, before, amount)
    local after = balance(src, account)
    if type(after) ~= 'number' then return false, 'unknown' end
    local expected = direction == 'add' and before + amount or before - amount
    if math.abs(after - expected) < 0.01 then return true end
    return false, 'unknown'
end

local function moveMoney(direction, src, account, amount, reason, operationId)
    amount = wholeAmount(amount)
    if not amount then return false, 'bad_amount' end
    local before, code, found, current, colName = balance(src, account)
    if not before then return false, code end
    if direction == 'remove' and before < amount then return false, 'insufficient' end
    reason = reasonText(reason)
    local ok, result, receipt
    if current == 'qbx' then
        local id = validSource(src)
        if direction == 'add' then
            ok, result, receipt = try(function() return exports.qbx_core:AddMoney(id, colName, amount, reason, operationId) end)
        else
            ok, result, receipt = try(function() return exports.qbx_core:RemoveMoney(id, colName, amount, reason, operationId) end)
        end
        if not ok then return settled(direction, src, account, before, amount) end
        if result == true then return true, nil, receipt end
        if type(receipt) == 'table' and receipt.status ~= 'rejected' then
            if account == 'cash' then receipt.idempotent = true end
            return false, 'unknown', receipt
        end
        return false, 'rejected', receipt
    end
    if current == 'qb' then
        local method = type(found.Functions) == 'table' and found.Functions[direction == 'add' and 'AddMoney' or 'RemoveMoney']
        if not method then return false, 'error' end
        ok, result = try(method, colName, amount, reason)
        if not ok then return settled(direction, src, account, before, amount) end
        if result == true then return true end
        return false, 'rejected'
    end
    local method = found[direction == 'add' and 'addAccountMoney' or 'removeAccountMoney']
    if not method then return false, 'error' end
    ok, result = try(method, colName, amount, reason)
    if ok and type(result) == 'boolean' then
        if result then return true end
        return false, 'rejected'
    end
    return settled(direction, src, account, before, amount)
end

function framework.money.add(src, account, amount, reason, operationId)
    return moveMoney('add', src, account, amount, reason, operationId)
end

function framework.money.remove(src, account, amount, reason, operationId)
    return moveMoney('remove', src, account, amount, reason, operationId)
end

local function ensureOwedTable()
    if owedReady then return true end
    local ok = dbCall('query_async', [[CREATE TABLE IF NOT EXISTS `cortex_fw_owed` (
        `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
        `ref` VARCHAR(64) NULL,
        `cid` VARCHAR(64) NOT NULL,
        `account` VARCHAR(16) NOT NULL,
        `amount` BIGINT NOT NULL,
        `reason` VARCHAR(120) NOT NULL DEFAULT '',
        `status` VARCHAR(12) NOT NULL DEFAULT 'pending',
        `created_at` INT UNSIGNED NOT NULL,
        `paid_at` INT UNSIGNED NULL,
        PRIMARY KEY (`id`),
        UNIQUE KEY `ref` (`ref`),
        KEY `cid_status` (`cid`, `status`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
    if ok then owedReady = true end
    return ok
end

local function pendingOwedSum(cid, account)
    if not started('oxmysql') or not ensureOwedTable() then return 0 end
    local ok, row = dbCall('single_async',
        "SELECT COALESCE(SUM(`amount`), 0) AS total FROM `cortex_fw_owed` WHERE `cid` = ? AND `account` = ? AND `status` = 'pending'",
        { cid, account })
    return ok and row and math.floor(tonumber(row.total) or 0) or 0
end

function framework.money.settleOwed(src)
    src = validSource(src)
    if not src or not started('oxmysql') then return 0 end
    local current = kind()
    if current == 'standalone' then return 0 end
    local cid = framework.characterId(src)
    if not cid or not ensureOwedTable() then return 0 end
    local ok, rows = dbCall('query_async',
        "SELECT `id`, `account`, `amount`, `reason` FROM `cortex_fw_owed` WHERE `cid` = ? AND `status` = 'pending' ORDER BY `id` LIMIT 50",
        { cid })
    if not ok or type(rows) ~= 'table' or #rows == 0 then return 0 end
    local settledCount = 0
    for i = 1, #rows do
        if framework.characterId(src) ~= cid then break end
        local r = rows[i]
        local claimedOk, affected = dbCall('update_async',
            "UPDATE `cortex_fw_owed` SET `status` = 'sending' WHERE `id` = ? AND `status` = 'pending'",
            { r.id })
        if claimedOk and affected == 1 then
            local paid, code = framework.money.add(src, r.account, math.floor(tonumber(r.amount) or 0), r.reason)
            if paid then
                dbCall('update_async', "UPDATE `cortex_fw_owed` SET `status` = 'paid', `paid_at` = ? WHERE `id` = ?", { os.time(), r.id })
                settledCount = settledCount + 1
            elseif code ~= 'unknown' then
                dbCall('update_async', "UPDATE `cortex_fw_owed` SET `status` = 'pending' WHERE `id` = ? AND `status` = 'sending'", { r.id })
            end
        end
    end
    return settledCount
end

function framework.money.owe(cid, account, amount, reason, ref)
    wire()
    cid = nonEmpty(cid)
    amount = wholeAmount(amount)
    if not cid then return false, 'no_player' end
    if account ~= 'bank' then return false, 'bad_account' end
    if not amount then return false, 'bad_amount' end
    if not ensureOwedTable() then return false, 'db_unavailable' end
    reason = reasonText(reason)
    ref = nonEmpty(ref) and ref:sub(1, 64) or nil
    if ref then
        local existsOk, existing = dbCall('single_async', 'SELECT `id`, `status` FROM `cortex_fw_owed` WHERE `ref` = ?', { ref })
        if existsOk and existing then return true end
    end
    local ok, inserted = dbCall('insert_async',
        "INSERT INTO `cortex_fw_owed` (`ref`, `cid`, `account`, `amount`, `reason`, `status`, `created_at`) VALUES (?, ?, ?, ?, ?, 'pending', ?)",
        { ref, cid, account, amount, reason, os.time() })
    if not ok or not inserted then return false, 'db_error' end
    local onlineSrc = framework.sourceOf(cid)
    if onlineSrc then
        CreateThread(function() framework.money.settleOwed(onlineSrc) end)
    end
    return true
end

function framework.money.getOffline(cid, account)
    cid = nonEmpty(cid)
    if not cid then return nil, 'no_player' end
    local onlineSrc = framework.sourceOf(cid)
    if onlineSrc then return framework.money.get(onlineSrc, account) end
    local current = kind()
    if current == 'standalone' then return nil, 'no_framework' end
    local names = ACCOUNTS[account]
    if not names or not names[current] then return nil, 'bad_account' end
    if current == 'qbx' then
        local ok, value = try(function() return exports.qbx_core:GetMoney(cid, names.qbx) end)
        return ok and type(value) == 'number' and math.floor(value) or nil
    end
    if account ~= 'bank' then return nil, 'offline' end
    local tableName = current == 'qb' and 'players' or 'users'
    local idCol = current == 'qb' and 'citizenid' or 'identifier'
    local jsonCol = current == 'qb' and 'money' or 'accounts'
    local ok, row = dbCall('single_async', ('SELECT `%s` AS raw FROM `%s` WHERE `%s` = ?'):format(jsonCol, tableName, idCol), { cid })
    if not ok or not row or type(row.raw) ~= 'string' then return nil, 'no_player' end
    local decOk, parsed = pcall(json.decode, row.raw)
    if not decOk or type(parsed) ~= 'table' then return nil, 'invalid_data' end
    local base = math.floor(tonumber(parsed[names[current]]) or 0)
    return base + pendingOwedSum(cid, 'bank')
end

function framework.money.addOffline(cid, account, amount, reason, operationId)
    cid = nonEmpty(cid)
    amount = wholeAmount(amount)
    if not cid then return false, 'no_player' end
    if not amount then return false, 'bad_amount' end
    local onlineSrc = framework.sourceOf(cid)
    if onlineSrc then return framework.money.add(onlineSrc, account, amount, reason, operationId) end
    local current = kind()
    if current == 'standalone' then return false, 'no_framework' end
    local names = ACCOUNTS[account]
    if not names or not names[current] then return false, 'bad_account' end
    reason = reasonText(reason)
    if current == 'qbx' then
        local ok, result, receipt = try(function() return exports.qbx_core:AddMoney(cid, names.qbx, amount, reason, operationId) end)
        if not ok then return false, 'error' end
        if result == true then return true, nil, receipt end
        if type(receipt) == 'table' and receipt.status ~= 'rejected' then return false, 'unknown', receipt end
        return false, 'rejected', receipt
    end
    if account ~= 'bank' then return false, 'offline' end
    return framework.money.owe(cid, 'bank', amount, reason, operationId)
end

function framework.money.removeOffline(cid, account, amount, reason, operationId)
    wire()
    cid = nonEmpty(cid)
    amount = wholeAmount(amount)
    if not cid then return false, 'no_player' end
    if not amount then return false, 'bad_amount' end
    local onlineSrc = framework.sourceOf(cid)
    if onlineSrc then return framework.money.remove(onlineSrc, account, amount, reason, operationId) end
    local current = kind()
    if current == 'standalone' then return false, 'no_framework' end
    local names = ACCOUNTS[account]
    if not names or not names[current] then return false, 'bad_account' end
    reason = reasonText(reason)
    if current == 'qbx' then
        local bal = framework.money.getOffline(cid, account)
        if not bal or bal < amount then return false, 'insufficient' end
        local ok, result, receipt = try(function() return exports.qbx_core:RemoveMoney(cid, names.qbx, amount, reason, operationId) end)
        if not ok then return false, 'error' end
        if result == true then return true, nil, receipt end
        if type(receipt) == 'table' and receipt.status ~= 'rejected' then return false, 'unknown', receipt end
        return false, 'rejected', receipt
    end
    if account ~= 'bank' then return false, 'offline' end
    local unloadedAt = lastUnloaded[cid]
    if unloadedAt and GetGameTimer() - unloadedAt < UNLOAD_COOLDOWN_MS then
        return false, 'busy'
    end
    local tableName = current == 'qb' and 'players' or 'users'
    local idCol = current == 'qb' and 'citizenid' or 'identifier'
    local jsonCol = current == 'qb' and 'money' or 'accounts'
    local field = names[current]
    for _ = 1, 3 do
        local nowOnline = framework.sourceOf(cid)
        if nowOnline then return framework.money.remove(nowOnline, account, amount, reason, operationId) end
        local okRead, row = dbCall('single_async', ('SELECT `%s` AS raw FROM `%s` WHERE `%s` = ?'):format(jsonCol, tableName, idCol), { cid })
        if not okRead or not row or type(row.raw) ~= 'string' then return false, 'no_player' end
        local rawBefore = row.raw
        local decOk, parsed = pcall(json.decode, rawBefore)
        if not decOk or type(parsed) ~= 'table' then return false, 'invalid_data' end
        local cur = math.floor(tonumber(parsed[field]) or 0)
        if cur < amount then return false, 'insufficient' end
        parsed[field] = cur - amount
        local encOk, rawAfter = pcall(json.encode, parsed)
        if not encOk or type(rawAfter) ~= 'string' then return false, 'error' end
        local midOnline = framework.sourceOf(cid)
        if midOnline then return framework.money.remove(midOnline, account, amount, reason, operationId) end
        local okUpd, affected = dbCall('update_async',
            ('UPDATE `%s` SET `%s` = ? WHERE `%s` = ? AND `%s` = ?'):format(tableName, jsonCol, idCol, jsonCol),
            { rawAfter, cid, rawBefore })
        if okUpd and affected == 1 then
            if framework.sourceOf(cid) then
                print(('^3[%s] offline debit for %s raced with login; verify balance^0'):format(RESOURCE, cid))
            end
            return true
        end
    end
    return false, 'busy'
end

function framework.money.totalChecking()
    local current = kind()
    if current == 'standalone' then return 0 end
    local tableName = (current == 'qbx' or current == 'qb') and 'players' or 'users'
    local jsonCol = (current == 'qbx' or current == 'qb') and 'money' or 'accounts'
    local ok, row = dbCall('single_async',
        ("SELECT COALESCE(SUM(FLOOR(CAST(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(`%s`, '$.bank')), 0) AS DECIMAL(20, 2)))), 0) AS n FROM `%s` WHERE JSON_VALID(`%s`)"):format(jsonCol, tableName, jsonCol))
    local base = ok and row and math.floor(tonumber(row.n) or 0) or 0
    local owed = 0
    if owedReady or started('oxmysql') then
        local okOwed, owedRow = dbCall('single_async', "SELECT COALESCE(SUM(`amount`), 0) AS n FROM `cortex_fw_owed` WHERE `account` = 'bank' AND `status` = 'pending'")
        if okOwed and owedRow then owed = math.floor(tonumber(owedRow.n) or 0) end
    end
    return base + owed
end

local function itemName(item)
    if type(item) ~= 'string' or item == '' or #item > 64 then return nil end
    return item
end

local function stackAmount(stack)
    if type(stack) ~= 'table' then return 0 end
    return math.max(0, math.floor(tonumber(stack.amount) or tonumber(stack.count) or 0))
end

local function qbInventoryV2()
    if not started('qb-inventory') then return false end
    if qbV2Checked then return qbV2Available end
    qbV2Checked = true
    local ok, err = pcall(function() return exports['qb-inventory']:GetItemsByName(0, '__cortex_probe__') end)
    qbV2Available = ok or not tostring(err):find('No such export', 1, true)
    return qbV2Available
end

local function qbMethod(found, name)
    return type(found.Functions) == 'table' and found.Functions[name] or nil
end

local function qbAdd(src, found, item, amount, slot, metadata)
    if qbInventoryV2() then
        return try(function() return exports['qb-inventory']:AddItem(src, item, amount, slot, metadata, RESOURCE) end)
    end
    return try(qbMethod(found, 'AddItem'), item, amount, slot, metadata, RESOURCE)
end

local function qbRemove(src, found, item, amount, slot)
    if qbInventoryV2() then
        return try(function() return exports['qb-inventory']:RemoveItem(src, item, amount, slot, RESOURCE) end)
    end
    return try(qbMethod(found, 'RemoveItem'), item, amount, slot, RESOURCE)
end

local function qbUsable(found)
    return qbInventoryV2() or (qbMethod(found, 'AddItem') ~= nil and qbMethod(found, 'RemoveItem') ~= nil)
end

local function qbStacks(src, found, item)
    if qbInventoryV2() then
        local ok, stacks = try(function() return exports['qb-inventory']:GetItemsByName(src, item) end)
        if ok and type(stacks) == 'table' then return stacks end
        return nil
    end
    if type(found.Functions) ~= 'table' then return nil end
    if found.Functions.GetItemsByName then
        local ok, stacks = try(found.Functions.GetItemsByName, item)
        if ok and type(stacks) == 'table' then return stacks end
    end
    if found.Functions.GetItemByName then
        local ok, stack = try(found.Functions.GetItemByName, item)
        if ok then return type(stack) == 'table' and { stack } or {} end
    end
    return nil
end

local function metaMatches(actual, match)
    if match == nil then return true end
    if type(actual) ~= 'table' then return false end
    for k, v in pairs(match) do
        if actual[k] ~= v then return false end
    end
    return true
end

local function count(src, item)
    src = validSource(src)
    item = itemName(item)
    if not src or not item then return 0 end
    local current = inventory()
    if current == 'ox' then
        local ok, value = try(function() return exports.ox_inventory:GetItemCount(src, item) end)
        return ok and math.max(0, math.floor(tonumber(value) or 0)) or 0
    end
    local found = player(src)
    if not found then return 0 end
    if current == 'qb' then
        local total = 0
        for _, stack in pairs(qbStacks(src, found, item) or {}) do
            total = total + stackAmount(stack)
        end
        if total == 0 and item ~= item:lower() then
            for _, stack in pairs(qbStacks(src, found, item:lower()) or {}) do
                total = total + stackAmount(stack)
            end
        end
        return total
    end
    if current == 'esx' then
        local upper = item:upper()
        if upper:sub(1, 7) == 'WEAPON_' and found.hasWeapon then
            local okWep, hasWep = try(found.hasWeapon, upper)
            if okWep and hasWep then return 1 end
        end
        if found.getInventoryItem then
            local ok, entry = try(found.getInventoryItem, item)
            return ok and stackAmount(entry) or 0
        end
    end
    return 0
end

local function canCarry(src, item, amount, metadata)
    local current = inventory()
    if current == 'ox' then
        local ok, value = try(function() return exports.ox_inventory:CanCarryItem(src, item, amount, metadata) end)
        return ok and value == true
    end
    local found = player(src)
    if not found then return false end
    if current == 'qb' then
        if qbInventoryV2() then
            local ok, value = try(function() return exports['qb-inventory']:CanAddItem(src, item, amount) end)
            if ok and type(value) == 'boolean' then return value end
        end
        return qbUsable(found)
    end
    if current == 'esx' and found.canCarryItem then
        local ok, value = try(found.canCarryItem, item, amount)
        return ok and value == true
    end
    return false
end

function framework.items.hasMetadata()
    local current = inventory()
    return current == 'ox' or current == 'qb'
end

function framework.items.count(src, item)
    return count(src, item)
end

function framework.items.counts(src, names)
    src = validSource(src)
    if not src or type(names) ~= 'table' or #names == 0 then return {} end
    local out = {}
    if inventory() == 'ox' then
        local ok, res = try(function() return exports.ox_inventory:Search(src, 'count', names) end)
        if ok and type(res) == 'table' then
            for _, name in ipairs(names) do out[name] = math.floor(tonumber(res[name]) or 0) end
            return out
        elseif ok and #names == 1 and type(res) == 'number' then
            out[names[1]] = math.floor(res)
            return out
        end
    end
    for _, name in ipairs(names) do out[name] = count(src, name) end
    return out
end

function framework.items.definition(name)
    name = itemName(name)
    if not name then return nil end
    local current = inventory()
    if current == 'ox' then
        local ok, def = try(function() return exports.ox_inventory:Items(name) end)
        return ok and type(def) == 'table' and def or nil
    elseif current == 'qb' then
        local object = core()
        local items = object and type(object.Shared) == 'table' and object.Shared.Items
        if type(items) == 'table' then
            local def = items[name] or items[name:lower()]
            return type(def) == 'table' and def or nil
        end
    elseif current == 'esx' then
        local object = core()
        if object and object.GetItemLabel then
            local ok, label = try(object.GetItemLabel, name)
            if ok and nonEmpty(label) then return { name = name, label = label } end
        end
    end
    return nil
end

function framework.items.slots(src, name)
    src = validSource(src)
    name = itemName(name)
    if not src or not name then return {} end
    local current = inventory()
    local out = {}
    if current == 'ox' then
        local ok, slots = try(function() return exports.ox_inventory:Search(src, 'slots', name) end)
        if not ok or type(slots) ~= 'table' then return out end
        for _, entry in pairs(slots) do
            if type(entry) == 'table' and #out < 64 then
                out[#out + 1] = {
                    slot = tonumber(entry.slot),
                    count = stackAmount(entry),
                    metadata = type(entry.metadata) == 'table' and entry.metadata or {},
                }
            end
        end
        return out
    elseif current == 'qb' then
        local found = player(src)
        if not found then return out end
        local stacks = qbStacks(src, found, name)
        if (not stacks or next(stacks) == nil) and name ~= name:lower() then
            stacks = qbStacks(src, found, name:lower())
        end
        for _, entry in pairs(stacks or {}) do
            if type(entry) == 'table' and #out < 64 then
                out[#out + 1] = {
                    slot = tonumber(entry.slot),
                    count = stackAmount(entry),
                    metadata = type(entry.info) == 'table' and entry.info or (type(entry.metadata) == 'table' and entry.metadata or {}),
                }
            end
        end
    end
    return out
end

function framework.items.setMetadata(src, slot, name, metadata, match)
    src = validSource(src)
    name = itemName(name)
    slot = math.tointeger(tonumber(slot) or -1)
    if not src or not name or not slot or slot < 1 or type(metadata) ~= 'table' then return false, 'bad_item' end
    local current = inventory()
    if current == 'ox' then
        local okSlot, entry = try(function() return exports.ox_inventory:GetSlot(src, slot) end)
        if not okSlot or type(entry) ~= 'table' then return false, 'not_found' end
        if type(entry.name) ~= 'string' or entry.name:lower() ~= name:lower() then return false, 'mismatch' end
        if not metaMatches(entry.metadata, match) then return false, 'mismatch' end
        local ok = try(function() exports.ox_inventory:SetMetadata(src, slot, metadata) end)
        return ok
    elseif current == 'qb' then
        local found = player(src)
        if not found or type(found.PlayerData) ~= 'table' or type(found.PlayerData.items) ~= 'table' then return false, 'no_player' end
        local entry = found.PlayerData.items[slot] or found.PlayerData.items[tostring(slot)]
        if type(entry) ~= 'table' or type(entry.name) ~= 'string' or entry.name:lower() ~= name:lower() then return false, 'mismatch' end
        if not metaMatches(entry.info, match) then return false, 'mismatch' end
        local prev = entry.info
        entry.info = metadata
        if type(found.Functions) == 'table' and found.Functions.SetInventory then
            return (try(found.Functions.SetInventory, found.PlayerData.items, true))
        end
        if qbInventoryV2() then
            local ok = try(function() exports['qb-inventory']:SetInventory(src, found.PlayerData.items) end)
            if ok then return true end
        end
        if type(found.Functions) == 'table' and found.Functions.SetPlayerData then
            return (try(found.Functions.SetPlayerData, 'items', found.PlayerData.items))
        end
        entry.info = prev
        return false, 'unsupported'
    end
    return false, 'unsupported'
end

function framework.items.removeSlot(src, name, slot, amount, match)
    src = validSource(src)
    name = itemName(name)
    slot = math.tointeger(tonumber(slot) or -1)
    if amount == nil then amount = 1 else amount = wholeAmount(amount) end
    if not src or not name or not slot or slot < 1 or not amount then return false, 'bad_item' end
    local current = inventory()
    if current == 'ox' then
        local ok, removed, response = try(function() return exports.ox_inventory:RemoveItem(src, name, amount, match, slot, nil, false) end)
        if not ok or response == 'unknown_outcome' then return false, 'unknown' end
        if removed == true then return true end
        return false, 'rejected'
    elseif current == 'qb' then
        local found = player(src)
        if not found or type(found.PlayerData) ~= 'table' or type(found.PlayerData.items) ~= 'table' then return false, 'no_player' end
        local entry = found.PlayerData.items[slot] or found.PlayerData.items[tostring(slot)]
        if type(entry) ~= 'table' or type(entry.name) ~= 'string' or entry.name:lower() ~= name:lower() then return false, 'mismatch' end
        if stackAmount(entry) < amount then return false, 'insufficient' end
        if not metaMatches(entry.info, match) then return false, 'mismatch' end
        local ok, removed = qbRemove(src, found, entry.name, amount, slot)
        if ok and removed == true then return true end
        return false, 'rejected'
    end
    return false, 'unsupported'
end

function framework.items.has(src, item, amount)
    if amount == nil then amount = 1 else amount = wholeAmount(amount) end
    if not amount then return false end
    return count(src, item) >= amount
end

function framework.items.canCarry(src, item, amount, metadata)
    src = validSource(src)
    item = itemName(item)
    if amount == nil then amount = 1 else amount = wholeAmount(amount) end
    if not src or not item or not amount then return false end
    return canCarry(src, item, amount, metadata)
end

local function itemBox(src, item, direction, amount)
    if kind() ~= 'qb' or not started('qb-inventory') then return end
    local object = core()
    local definitions = object and type(object.Shared) == 'table' and object.Shared.Items
    local definition = type(definitions) == 'table' and (definitions[item] or definitions[item:lower()])
    if definition then TriggerClientEvent('qb-inventory:client:ItemBox', src, definition, direction, amount) end
end

local function countSettled(direction, src, item, before, amount)
    local after = count(src, item)
    local expected = direction == 'add' and before + amount or before - amount
    if after == expected then return true end
    return false, 'unknown'
end

function framework.items.add(src, item, amount, metadata)
    src = validSource(src)
    item = itemName(item)
    if amount == nil then amount = 1 else amount = wholeAmount(amount) end
    if not src then return false, 'no_player' end
    if not item then return false, 'bad_item' end
    if not amount then return false, 'bad_amount' end
    if metadata ~= nil and type(metadata) ~= 'table' then return false, 'bad_item' end
    local current = inventory()
    if current == 'none' then return false, 'no_inventory' end
    if current == 'ox' then
        local ok, added, response = try(function() return exports.ox_inventory:AddItem(src, item, amount, metadata) end)
        if not ok or response == 'unknown_outcome' then return false, 'unknown' end
        if added == true then return true end
        return false, 'rejected'
    end
    local found = player(src)
    if not found then return false, 'no_player' end
    if current == 'qb' then
        if not qbUsable(found) then return false, 'no_inventory' end
        local before = count(src, item)
        local ok, added = qbAdd(src, found, item, amount, false, metadata)
        if not ok then return countSettled('add', src, item, before, amount) end
        if added ~= true then return false, 'rejected' end
        itemBox(src, item, 'add', amount)
        return true
    end
    if metadata ~= nil then return false, 'unsupported' end
    if not found.addInventoryItem then return false, 'no_inventory' end
    if not canCarry(src, item, amount) then return false, 'rejected' end
    local before = count(src, item)
    local ok, added = try(found.addInventoryItem, item, amount)
    if ok and type(added) == 'boolean' then
        if added then return true end
        return false, 'rejected'
    end
    return countSettled('add', src, item, before, amount)
end

local function removeQb(src, found, item, amount, slot)
    if not qbUsable(found) then return false, 'no_inventory' end
    local before = count(src, item)
    if slot ~= nil then
        local ok, removed = qbRemove(src, found, item, amount, slot)
        if not ok then return countSettled('remove', src, item, before, amount) end
        if removed ~= true then return false, 'rejected' end
        return true
    end
    local stacks = qbStacks(src, found, item)
    if (not stacks or next(stacks) == nil) and item ~= item:lower() then
        item = item:lower()
        stacks = qbStacks(src, found, item)
    end
    if not stacks then return false, 'no_inventory' end
    local plan, planned = {}, 0
    for _, stack in pairs(stacks) do
        if planned >= amount then break end
        local held = stackAmount(stack)
        local stackSlot = type(stack) == 'table' and tonumber(stack.slot)
        if held > 0 and stackSlot then
            local take = math.min(held, amount - planned)
            plan[#plan + 1] = { slot = stackSlot, take = take, info = stack.info }
            planned = planned + take
        end
    end
    if planned < amount then return false, 'insufficient' end
    local done = {}
    for _, step in ipairs(plan) do
        local ok, removed = qbRemove(src, found, item, step.take, step.slot)
        if not ok or removed ~= true then
            for _, undo in ipairs(done) do
                qbAdd(src, found, item, undo.take, undo.slot, undo.info)
            end
            if count(src, item) == before then return false, 'rejected' end
            return false, 'unknown'
        end
        done[#done + 1] = step
    end
    return true
end

function framework.items.remove(src, item, amount, metadata, slot)
    src = validSource(src)
    item = itemName(item)
    if amount == nil then amount = 1 else amount = wholeAmount(amount) end
    if not src then return false, 'no_player' end
    if not item then return false, 'bad_item' end
    if not amount then return false, 'bad_amount' end
    if metadata ~= nil and type(metadata) ~= 'table' then return false, 'bad_item' end
    if slot ~= nil then
        slot = math.tointeger(tonumber(slot) or -1)
        if not slot or slot < 1 then return false, 'bad_item' end
    end
    local current = inventory()
    if current == 'none' then return false, 'no_inventory' end
    if current == 'ox' then
        if slot == nil then
            local counted, held = try(function() return exports.ox_inventory:GetItemCount(src, item, metadata) end)
            if counted and (tonumber(held) or 0) < amount then return false, 'insufficient' end
        end
        local ok, removed, response = try(function() return exports.ox_inventory:RemoveItem(src, item, amount, metadata, slot) end)
        if not ok or response == 'unknown_outcome' then return false, 'unknown' end
        if removed == true then return true end
        return false, 'rejected'
    end
    if metadata ~= nil then
        if slot ~= nil then return framework.items.removeSlot(src, item, slot, amount, metadata) end
        return false, 'unsupported'
    end
    local found = player(src)
    if not found then return false, 'no_player' end
    if current == 'qb' then
        local ok, code = removeQb(src, found, item, amount, slot)
        if ok then itemBox(src, item, 'remove', amount) end
        return ok, code
    end
    if slot ~= nil then return false, 'unsupported' end
    if not found.removeInventoryItem then return false, 'no_inventory' end
    local before = count(src, item)
    if before < amount then return false, 'insufficient' end
    local ok, removed = try(found.removeInventoryItem, item, amount)
    if ok and type(removed) == 'boolean' then
        if removed then return true end
        return false, 'rejected'
    end
    return countSettled('remove', src, item, before, amount)
end

local usableHandlers = {}
local usableBound = {}

local function usedItem(item, data, extra)
    if type(data) ~= 'table' and type(extra) == 'table' then data = extra end
    if type(data) == 'table' then
        return {
            name = nonEmpty(data.name) or item,
            slot = tonumber(data.slot),
            metadata = type(data.metadata) == 'table' and data.metadata or type(data.info) == 'table' and data.info or {},
        }
    end
    return { name = item, metadata = {} }
end

local function usableOwner(item, current)
    local ok, owner
    if current == 'qbx' then
        ok, owner = try(function() return exports.qbx_core:CanUseItem(item) end)
    elseif current == 'qb' then
        local object = core()
        if object and type(object.Functions) == 'table' and object.Functions.CanUseItem then
            ok, owner = try(object.Functions.CanUseItem, item)
        end
        if ok and type(owner) == 'table' and type(owner.resource) == 'string' then
            if owner.resource == RESOURCE then return false, true end
            if owner.resource ~= 'qb-core' and GetResourceState(owner.resource) == 'started' then return true, true end
        end
    elseif current == 'esx' then
        local object = core()
        if object and object.GetUsableItems then
            local listed, items = try(object.GetUsableItems)
            ok, owner = listed, listed and type(items) == 'table' and items[item] or nil
        end
    end
    return ok and owner ~= nil and owner ~= false, false
end

local function ownClaim(item, current)
    local stored = GetResourceKvpString(USABLE_KVP .. item)
    if type(stored) ~= 'string' then return false end
    local claimedKind, claimedAt = stored:match('^(%a+)|(%d+)$')
    if claimedKind ~= current then return false end
    local uptime = GetGameTimer()
    if type(uptime) ~= 'number' or uptime < 0 then return true end
    local bootedAt = os.time() - uptime // 1000
    return tonumber(claimedAt) >= bootedAt - 5
end

local function bindUsable(item, force)
    local current = kind()
    if current == 'standalone' then return false, 'no_framework' end
    if not force and usableBound[item] ~= current then
        local owned, certain = usableOwner(item, current)
        if owned and (certain or not ownClaim(item, current)) then return false, 'taken' end
    end
    local function onUse(src, data, extra)
        local handler = usableHandlers[item]
        src = validSource(src)
        if not handler or not src then return end
        local ok, err = pcall(handler, src, usedItem(item, data, extra))
        if not ok then print(('^1[%s] usable item %s failed: %s^0'):format(RESOURCE, item, tostring(err))) end
    end
    local ok = false
    if current == 'qbx' then
        ok = try(function() exports.qbx_core:CreateUseableItem(item, onUse) end)
    elseif current == 'qb' then
        local object = core()
        if object and type(object.Functions) == 'table' then ok = try(object.Functions.CreateUseableItem, item, onUse) end
    elseif current == 'esx' then
        local object = core()
        if object and object.RegisterUsableItem then ok = try(object.RegisterUsableItem, item, onUse) end
    end
    if not ok then return false, 'error' end
    usableBound[item] = current
    SetResourceKvp(USABLE_KVP .. item, ('%s|%d'):format(current, os.time()))
    return true
end

local function unbindUsable(item)
    local current = usableBound[item]
    usableBound[item] = nil
    if not current then return end
    local cleared = false
    if current == 'qbx' and started('qbx_core') then
        cleared = try(function() exports.qbx_core:CreateUseableItem(item, nil) end)
    elseif current == 'esx' and started('es_extended') then
        local object = core()
        if object and object.RegisterUsableItem then cleared = try(object.RegisterUsableItem, item, nil) end
    end
    if cleared then DeleteResourceKvp(USABLE_KVP .. item) end
end

function framework.items.usable(item, handler, options)
    item = itemName(item)
    if not item or type(handler) ~= 'function' then return false, 'bad_item' end
    local ok, code = bindUsable(item, type(options) == 'table' and options.force == true)
    if ok or code == 'no_framework' or code == 'error' then usableHandlers[item] = handler end
    return ok, code
end

function framework.items.releaseUsable(item)
    if type(item) ~= 'string' then return end
    usableHandlers[item] = nil
    unbindUsable(item)
end

local loadedHandlers = {}
local unloadedHandlers = {}
local loaded = {}
local loadedCid = {}
local wired = false

local function runHandler(handler, src, reason)
    local ok, err = pcall(handler, src, reason)
    if not ok then print(('^1[%s] framework handler failed: %s^0'):format(RESOURCE, tostring(err))) end
end

local function seedMoney(src)
    local cash = framework.money.get(src, 'cash')
    local bank = framework.money.get(src, 'bank')
    lastMoney[src] = {
        cash = type(cash) == 'number' and math.floor(cash) or nil,
        bank = type(bank) == 'number' and math.floor(bank) or nil,
    }
end

local function emitMoneyChange(src, account, delta, afterBalance, reason, actionType)
    if #moneyHandlers == 0 then return end
    src = validSource(src)
    if not src then return end
    lastMoney[src] = lastMoney[src] or {}
    local before = lastMoney[src][account]
    local bal = type(afterBalance) == 'number' and math.floor(afterBalance) or framework.money.get(src, account)
    if type(bal) ~= 'number' then return end
    bal = math.floor(bal)
    local signed = delta
    if signed == nil then
        signed = before ~= nil and (bal - before) or 0
    elseif before ~= nil and bal == before then
        signed = 0
    end
    lastMoney[src][account] = bal
    if signed == 0 then return end
    fireHandlers(moneyHandlers, src, account, signed, bal, reason, actionType)
end

local function markLoaded(src)
    src = validSource(src)
    if not src then return end
    SetTimeout(0, function()
        if loaded[src] or not framework.isLoaded(src) then return end
        loaded[src] = true
        local cid = framework.characterId(src)
        if cid then
            loadedCid[src] = cid
            lastUnloaded[cid] = nil
        end
        seedMoney(src)
        for index = 1, #loadedHandlers do runHandler(loadedHandlers[index], src) end
        if cid and (kind() == 'qb' or kind() == 'esx') then
            SetTimeout(1000, function()
                if loaded[src] and framework.characterId(src) == cid then
                    framework.money.settleOwed(src)
                end
            end)
        end
    end)
end

local function markUnloaded(src, reason)
    src = validSource(src)
    if not src then return end
    local cid = loadedCid[src] or framework.characterId(src)
    if cid then lastUnloaded[cid] = GetGameTimer() end
    loadedCid[src] = nil
    lastMoney[src] = nil
    if not loaded[src] then return end
    loaded[src] = nil
    for index = 1, #unloadedHandlers do runHandler(unloadedHandlers[index], src, reason) end
end

local function trusted(src)
    local origin = source
    if origin == nil or origin == '' or origin == 0 then return true end
    return validSource(origin) ~= nil and validSource(origin) == validSource(src)
end

wire = function()
    if wired then return end
    wired = true

    AddEventHandler('QBCore:Server:PlayerLoaded', function(loadedPlayer)
        local current = kind()
        if current ~= 'qbx' and current ~= 'qb' then return end
        local data = type(loadedPlayer) == 'table' and loadedPlayer.PlayerData
        local src = type(data) == 'table' and data.source or nil
        if trusted(src) then markLoaded(src) end
    end)
    AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
        local current = kind()
        if (current == 'qbx' or current == 'qb') and trusted(src) then markUnloaded(src, 'logout') end
    end)
    AddEventHandler('qbx_core:server:playerLoggedOut', function(src)
        if kind() == 'qbx' and trusted(src) then markUnloaded(src, 'logout') end
    end)
    AddEventHandler('QBCore:Server:OnJobUpdate', function(src, job)
        local current = kind()
        if (current == 'qbx' or current == 'qb') and trusted(src) then
            fireHandlers(jobHandlers, validSource(src), job)
        end
    end)
    AddEventHandler('QBCore:Server:SetDuty', function(src, onDuty)
        local current = kind()
        if (current == 'qbx' or current == 'qb') and trusted(src) then
            fireHandlers(dutyHandlers, validSource(src), onDuty == true)
        end
    end)
    AddEventHandler('QBCore:Server:OnMoneyChange', function(src, moneyType, amount, actionType, reason)
        local current = kind()
        if (current ~= 'qbx' and current ~= 'qb') or not trusted(src) then return end
        if moneyType ~= 'bank' and moneyType ~= 'cash' then return end
        local delta
        if actionType == 'add' then delta = math.floor(tonumber(amount) or 0)
        elseif actionType == 'remove' then delta = -math.floor(tonumber(amount) or 0) end
        emitMoneyChange(src, moneyType, delta, nil, reason, actionType)
    end)

    AddEventHandler('esx:playerLoaded', function(src, loadedPlayer)
        if kind() == 'esx' and trusted(src) then
            syncEsxDuty(validSource(src), type(loadedPlayer) == 'table' and loadedPlayer.job or nil)
            markLoaded(src)
        end
    end)
    AddEventHandler('esx:playerLogout', function(src)
        if kind() == 'esx' and trusted(src) then markUnloaded(src, 'logout') end
    end)
    AddEventHandler('esx:playerDropped', function(src, reason)
        if kind() == 'esx' and trusted(src) then markUnloaded(src, reason == 'esx_player_logout' and 'logout' or 'drop') end
    end)
    AddEventHandler('esx:setJob', function(src, job, lastJob)
        if kind() == 'esx' and trusted(src) then
            syncEsxDuty(validSource(src), job)
            fireHandlers(jobHandlers, validSource(src), job)
            if type(job) == 'table' and type(lastJob) == 'table' and type(job.onDuty) == 'boolean' and job.onDuty ~= lastJob.onDuty then
                fireHandlers(dutyHandlers, validSource(src), job.onDuty)
            end
        end
    end)
    AddEventHandler('esx:addAccountMoney', function(src, accountName, amount, reason)
        if kind() ~= 'esx' or not trusted(src) then return end
        local acct = accountName == 'money' and 'cash' or (accountName == 'bank' and 'bank' or nil)
        if not acct then return end
        emitMoneyChange(src, acct, math.floor(tonumber(amount) or 0), nil, reason, 'add')
    end)
    AddEventHandler('esx:removeAccountMoney', function(src, accountName, amount, reason)
        if kind() ~= 'esx' or not trusted(src) then return end
        local acct = accountName == 'money' and 'cash' or (accountName == 'bank' and 'bank' or nil)
        if not acct then return end
        emitMoneyChange(src, acct, -math.floor(tonumber(amount) or 0), nil, reason, 'remove')
    end)
    AddEventHandler('esx:setAccountMoney', function(src, accountName, newMoney, reason)
        if kind() ~= 'esx' or not trusted(src) then return end
        local acct = accountName == 'money' and 'cash' or (accountName == 'bank' and 'bank' or nil)
        if not acct then return end
        emitMoneyChange(src, acct, nil, tonumber(newMoney), reason, 'set')
    end)

    AddEventHandler('playerJoining', function()
        if kind() == 'standalone' then markLoaded(source) end
    end)
    AddEventHandler('playerDropped', function()
        markUnloaded(source, 'drop')
    end)

    for _, id in ipairs(GetPlayers()) do
        local src = validSource(id)
        if src and framework.isLoaded(src) then
            loaded[src] = true
            loadedCid[src] = framework.characterId(src)
            seedMoney(src)
        end
    end
end

function framework.onLoaded(handler)
    if type(handler) ~= 'function' then return false end
    wire()
    loadedHandlers[#loadedHandlers + 1] = handler
    local already = {}
    for src in pairs(loaded) do already[#already + 1] = src end
    SetTimeout(0, function()
        for index = 1, #already do
            if loaded[already[index]] then runHandler(handler, already[index]) end
        end
    end)
    return true
end

function framework.onUnloaded(handler)
    if type(handler) ~= 'function' then return false end
    wire()
    unloadedHandlers[#unloadedHandlers + 1] = handler
    return true
end

function framework.onJobChanged(handler)
    if type(handler) ~= 'function' then return false end
    wire()
    jobHandlers[#jobHandlers + 1] = handler
    return true
end

function framework.onDutyChanged(handler)
    if type(handler) ~= 'function' then return false end
    wire()
    dutyHandlers[#dutyHandlers + 1] = handler
    return true
end

function framework.onMoneyChanged(handler)
    if type(handler) ~= 'function' then return false end
    wire()
    moneyHandlers[#moneyHandlers + 1] = handler
    return true
end

local function forget(name)
    if not FRAMEWORK_RESOURCES[name] and not INVENTORY_RESOURCES[name] then return false end
    detectedKind = nil
    detectedInventory = nil
    coreObject = nil
    qbV2Checked = false
    qbV2Available = false
    esxJobsCache = nil
    return FRAMEWORK_RESOURCES[name] == true
end

AddEventHandler('onResourceStart', forget)
AddEventHandler('onServerResourceStop', forget)
AddEventHandler('onResourceStop', function(name)
    if name == RESOURCE then
        for item in pairs(usableBound) do unbindUsable(item) end
        return
    end
    if forget(name) then usableBound = {} end
end)
AddEventHandler('onServerResourceStart', function(name)
    if not forget(name) then return end
    usableBound = {}
    SetTimeout(500, function()
        for item in pairs(usableHandlers) do bindUsable(item, true) end
    end)
end)
AddEventHandler('QBCore:Server:UpdateObject', function()
    local origin = source
    if origin == nil or origin == '' or origin == 0 then coreObject = nil end
end)

CortexFramework = framework
if type(lib) == 'table' then rawset(lib, 'framework', framework) end

return framework
