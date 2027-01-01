local RESOURCE = GetCurrentResourceName()

local FRAMEWORK_ORDER = { { 'qbx_core', 'qbx' }, { 'qb-core', 'qb' }, { 'es_extended', 'esx' } }
local FRAMEWORK_RESOURCES = { qbx_core = true, ['qb-core'] = true, es_extended = true }
local INVENTORY_RESOURCES = { ox_inventory = true, ['cortex-inventory'] = true, ['qb-inventory'] = true, ['ps-inventory'] = true }
local FORCED_FRAMEWORKS = { qbx = true, qb = true, esx = true, standalone = true }
local FORCED_INVENTORIES = { ox = true, qb = true, esx = true, none = true }

local framework = { version = 2 }

local detectedKind
local detectedInventory
local coreObject
local esxVitals = {}
local esxMoney = {}
local wire

local function started(name)
    return GetResourceState(name) == 'started'
end

local function try(fn, ...)
    local results = table.pack(pcall(fn, ...))
    if not results[1] then return false end
    return true, table.unpack(results, 2, results.n)
end

local function nonEmpty(value)
    return type(value) == 'string' and value ~= '' and value or nil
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
        local state = GetResourceState(FRAMEWORK_ORDER[index][1])
        if state == 'starting' or state == 'stopping' then return FRAMEWORK_ORDER[index][2] end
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
    if detectedKind then detectedInventory = found end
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

local function isLoaded()
    local current = kind()
    if current == 'standalone' then return NetworkIsPlayerActive(PlayerId()) end
    if current == 'qbx' or current == 'qb' then return LocalPlayer.state.isLoggedIn == true end
    local object = core()
    if not object then return false end
    if object.IsPlayerLoaded then
        local ok, value = try(object.IsPlayerLoaded)
        return ok and value == true
    end
    local ok, fresh = try(function() return exports.es_extended:getSharedObject() end)
    return ok and type(fresh) == 'table' and fresh.PlayerLoaded == true
end

local function rawData()
    local current = kind()
    if not isLoaded() then return nil, current end
    local ok, data
    if current == 'qbx' then
        ok, data = try(function() return exports.qbx_core:GetPlayerData() end)
    elseif current == 'qb' then
        local object = core()
        if not object or type(object.Functions) ~= 'table' then return nil, current end
        ok, data = try(object.Functions.GetPlayerData)
    elseif current == 'esx' then
        local object = core()
        if not object then return nil, current end
        ok, data = try(object.GetPlayerData)
    end
    if ok and type(data) == 'table' and next(data) ~= nil then return data, current end
    return nil, current
end

local function normalJob(job, current)
    if type(job) ~= 'table' or not nonEmpty(job.name) then return nil end
    local grade, onDuty, gradeName
    if current == 'esx' then
        grade = tonumber(job.grade) or 0
        local bag = LocalPlayer and LocalPlayer.state and LocalPlayer.state['cortex:onDuty']
        if type(bag) == 'boolean' then onDuty = bag else onDuty = job.onDuty ~= false end
        gradeName = nonEmpty(job.grade_label) or nonEmpty(job.grade_name)
    else
        grade = type(job.grade) == 'table' and (job.grade.level or 0) or tonumber(job.grade) or 0
        onDuty = job.onduty == true
        gradeName = type(job.grade) == 'table' and nonEmpty(job.grade.name) or nil
    end
    grade = tonumber(grade) or 0
    return {
        name = job.name,
        grade = math.tointeger(grade) or math.floor(grade),
        gradeName = gradeName,
        onDuty = onDuty,
        label = nonEmpty(job.label),
        type = nonEmpty(job.type),
    }
end

function framework.kind()
    return kind()
end

function framework.inventory()
    return inventory()
end

function framework.raw()
    return (rawData())
end

function framework.isLoaded()
    return isLoaded()
end

function framework.playerData()
    local data, current = rawData()
    if not data then return nil end
    if current == 'esx' then
        local first, last = nonEmpty(data.firstName), nonEmpty(data.lastName)
        return {
            characterId = nonEmpty(data.identifier),
            name = first and (last and ('%s %s'):format(first, last) or first) or nonEmpty(data.name),
            job = normalJob(data.job, current),
        }
    end
    local info = type(data.charinfo) == 'table' and data.charinfo or {}
    local first, last = nonEmpty(info.firstname), nonEmpty(info.lastname)
    return {
        characterId = nonEmpty(data.citizenid),
        name = first and (last and ('%s %s'):format(first, last) or first) or nil,
        job = normalJob(data.job, current),
    }
end

function framework.job()
    local data, current = rawData()
    local job = data and normalJob(data.job, current)
    if not job then return nil, 0, false, nil, nil end
    return job.name, job.grade, job.onDuty, job.label, job.type
end

function framework.gang()
    local data, current = rawData()
    if not data or current == 'esx' or current == 'standalone' then return nil end
    local gang = type(data.gang) == 'table' and data.gang or nil
    if not gang or not nonEmpty(gang.name) or gang.name == 'none' then return nil end
    local grade = type(gang.grade) == 'table' and (gang.grade.level or 0) or tonumber(gang.grade) or 0
    return {
        name = gang.name,
        label = nonEmpty(gang.label) or gang.name,
        grade = math.tointeger(tonumber(grade) or 0) or 0,
        gradeName = type(gang.grade) == 'table' and nonEmpty(gang.grade.name) or nil,
    }
end

local function readEsxAccounts(data)
    if type(data) ~= 'table' or type(data.accounts) ~= 'table' then return esxMoney.cash, esxMoney.bank end
    local cash, bank = esxMoney.cash, esxMoney.bank
    for _, acct in pairs(data.accounts) do
        if type(acct) == 'table' then
            if acct.name == 'money' then cash = tonumber(acct.money) end
            if acct.name == 'bank' then bank = tonumber(acct.money) end
        end
    end
    esxMoney.cash, esxMoney.bank = cash, bank
    return cash, bank
end

function framework.money()
    local data, current = rawData()
    if not data then return nil, nil end
    if current == 'esx' then return readEsxAccounts(data) end
    local money = type(data.money) == 'table' and data.money or nil
    if not money then return nil, nil end
    return tonumber(money.cash), tonumber(money.bank)
end

local function clampPercent(value)
    value = tonumber(value)
    if not value then return nil end
    if value < 0 then return 0 end
    if value > 100 then return 100 end
    return value
end

function framework.vitals()
    local current = kind()
    local state = LocalPlayer and LocalPlayer.state
    if current == 'esx' then
        wire()
        local hunger = esxVitals.hunger
        local thirst = esxVitals.thirst
        local stress = esxVitals.stress
        if hunger == nil and state then hunger = state.hunger end
        if thirst == nil and state then thirst = state.thirst end
        if stress == nil and state then stress = state.stress end
        return clampPercent(hunger), clampPercent(thirst), clampPercent(stress)
    end
    local hunger = state and state.hunger
    local thirst = state and state.thirst
    local stress = state and state.stress
    if (current == 'qbx' or current == 'qb') and (hunger == nil or thirst == nil) then
        local data = rawData()
        local meta = data and data.metadata
        if type(meta) == 'table' then
            hunger = hunger or meta.hunger
            thirst = thirst or meta.thirst
            stress = stress or meta.stress
        end
    end
    return tonumber(hunger), tonumber(thirst), tonumber(stress)
end

local CONDITION_KEYS = { 'isdead', 'inlaststand', 'ishandcuffed' }
local CONDITION_MS = 5000
local condition

RegisterNetEvent('qbx_core:client:onSetMetaData', function(key, _, value)
    if condition and condition[key] ~= nil then condition[key] = value == true end
end)
RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function() condition = nil end)
RegisterNetEvent('QBCore:Client:OnPlayerUnload', function() condition = nil end)
RegisterNetEvent('qbx_core:client:playerLoggedOut', function() condition = nil end)

local FLAGS = { 'isDead', 'dead', 'inLaststand', 'laststand', 'isCuffed', 'isHandcuffed', 'handcuffed', 'cuffed', 'isEscorted' }
local flags

local function flagged()
    if not flags then
        local me = GetPlayerServerId(PlayerId())
        if not LocalPlayer or me <= 0 then return false end
        local state = LocalPlayer.state
        flags = {}
        for index = 1, #FLAGS do
            local name = FLAGS[index]
            flags[name] = state[name] == true
            AddStateBagChangeHandler(name, ('player:%d'):format(me), function(_, _, value) flags[name] = value == true end)
        end
    end
    for index = 1, #FLAGS do
        if flags[FLAGS[index]] then return true end
    end
    return false
end

local function impaired()
    if kind() == 'qbx' and condition and GetGameTimer() - condition.at < CONDITION_MS and isLoaded() then
        return condition.isdead or condition.inlaststand or condition.ishandcuffed
    end
    condition = nil
    local data, current = rawData()
    if not data or (current ~= 'qbx' and current ~= 'qb') or type(data.metadata) ~= 'table' then return false end
    local fresh = { at = GetGameTimer() }
    for _, key in ipairs(CONDITION_KEYS) do fresh[key] = data.metadata[key] == true end
    if current == 'qbx' then condition = fresh end
    return fresh.isdead or fresh.inlaststand or fresh.ishandcuffed
end

function framework.isIncapacitated()
    local ped = PlayerPedId()
    if ped ~= 0 and (IsEntityDead(ped) or IsPedFatallyInjured(ped)) then return true end
    return flagged() or impaired()
end

function framework.itemCount(name)
    if not nonEmpty(name) then return 0 end
    local current = inventory()
    if current == 'ox' then
        local ok, n = try(function() return exports.ox_inventory:Search('count', name) end)
        return ok and math.max(0, math.floor(tonumber(n) or 0)) or 0
    end
    local data = rawData()
    if not data then return 0 end
    local needle = name:lower()
    if current == 'qb' then
        local total = 0
        for _, item in pairs(type(data.items) == 'table' and data.items or {}) do
            if type(item) == 'table' and type(item.name) == 'string' and item.name:lower() == needle then
                total = total + math.max(0, math.floor(tonumber(item.amount) or tonumber(item.count) or 0))
            end
        end
        return total
    elseif current == 'esx' then
        local upper = name:upper()
        if upper:sub(1, 7) == 'WEAPON_' and type(data.loadout) == 'table' then
            for _, weapon in pairs(data.loadout) do
                if type(weapon) == 'table' and type(weapon.name) == 'string' and weapon.name:upper() == upper then
                    return 1
                end
            end
        end
        for _, item in pairs(type(data.inventory) == 'table' and data.inventory or {}) do
            if type(item) == 'table' and type(item.name) == 'string' and item.name:lower() == needle then
                return math.max(0, math.floor(tonumber(item.count) or 0))
            end
        end
    end
    return 0
end

function framework.playerItems()
    local current = inventory()
    local out = {}
    if current == 'ox' then
        local ok, items = try(function() return exports.ox_inventory:GetPlayerItems() end)
        if not ok or type(items) ~= 'table' then return out end
        for _, item in pairs(items) do
            if type(item) == 'table' and nonEmpty(item.name) then
                local n = math.floor(tonumber(item.count) or 0)
                if n > 0 then
                    local meta = type(item.metadata) == 'table' and item.metadata or {}
                    out[#out + 1] = {
                        name = item.name,
                        label = nonEmpty(meta.label) or nonEmpty(item.label) or item.name,
                        count = n,
                        slot = tonumber(item.slot),
                        image = nonEmpty(meta.imageurl) or ('nui://ox_inventory/web/images/%s.png'):format(nonEmpty(meta.image) or item.name),
                        metadata = meta,
                    }
                end
            end
        end
        table.sort(out, function(a, b) return (a.slot or 0) < (b.slot or 0) end)
        return out
    end
    local data = rawData()
    if not data then return out end
    if current == 'qb' then
        local invRes = started('ps-inventory') and 'ps-inventory' or 'qb-inventory'
        for _, item in pairs(type(data.items) == 'table' and data.items or {}) do
            if type(item) == 'table' and nonEmpty(item.name) then
                local n = math.floor(tonumber(item.amount) or tonumber(item.count) or 0)
                if n > 0 then
                    local img = nonEmpty(item.image)
                    out[#out + 1] = {
                        name = item.name,
                        label = nonEmpty(item.label) or item.name,
                        count = n,
                        slot = tonumber(item.slot),
                        image = img and ('nui://%s/html/images/%s'):format(invRes, img) or ('nui://%s/html/images/%s.png'):format(invRes, item.name),
                        metadata = type(item.info) == 'table' and item.info or {},
                    }
                end
            end
        end
        table.sort(out, function(a, b) return (a.slot or 0) < (b.slot or 0) end)
    elseif current == 'esx' then
        for _, item in pairs(type(data.inventory) == 'table' and data.inventory or {}) do
            if type(item) == 'table' and nonEmpty(item.name) then
                local n = math.floor(tonumber(item.count) or 0)
                if n > 0 and item.usable ~= false then
                    out[#out + 1] = {
                        name = item.name,
                        label = nonEmpty(item.label) or item.name,
                        count = n,
                        slot = nil,
                        image = nil,
                        metadata = {},
                    }
                end
            end
        end
    end
    return out
end

function framework.useItem(entry)
    if type(entry) ~= 'table' then return false end
    local current = inventory()
    if current == 'ox' and entry.slot then
        return (try(function() exports.ox_inventory:useSlot(entry.slot) end))
    elseif current == 'qb' and entry.slot then
        local slot = tonumber(entry.slot) or entry.slot
        local ver = started('qb-inventory') and GetResourceMetadata('qb-inventory', 'version', 0) or ''
        if type(ver) == 'string' and ver:match('^2%.') then
            local data = rawData()
            local items = data and data.items
            local raw = type(items) == 'table' and (items[slot] or items[tostring(slot)])
            TriggerServerEvent('qb-inventory:server:useItem', type(raw) == 'table' and raw or { slot = slot })
            return true
        end
        TriggerServerEvent('inventory:server:UseItemSlot', slot)
        return true
    elseif current == 'esx' and nonEmpty(entry.itemName or entry.name) then
        TriggerServerEvent('esx:useItem', entry.itemName or entry.name)
        return true
    end
    return false
end

function framework.closeInventory()
    local current = inventory()
    if current == 'ox' then
        TriggerEvent('ox_inventory:closeInventory')
    elseif current == 'qb' then
        TriggerEvent('qb-inventory:client:closeinv')
        TriggerEvent('inventory:client:CloseInventory')
    end
end

local loadedHandlers = {}
local unloadedHandlers = {}
local jobHandlers = {}
local moneyHandlers = {}
local lastJob
local lastCash
local lastBank
local wired = false

local function run(handlers, ...)
    for index = 1, #handlers do
        local ok, err = pcall(handlers[index], ...)
        if not ok then print(('^1[%s] framework handler failed: %s^0'):format(RESOURCE, tostring(err))) end
    end
end

local function jobChanged(job, duty)
    local current = kind()
    local changed = normalJob(job, current)
    if not changed then
        local data = rawData()
        changed = data and normalJob(data.job, current)
    end
    if not changed then return end
    if type(duty) == 'boolean' then changed.onDuty = duty end
    local signature = ('%s|%s|%s'):format(changed.name, changed.grade, tostring(changed.onDuty))
    if signature == lastJob then return end
    lastJob = signature
    run(jobHandlers, changed.name, changed.grade, changed.onDuty, changed.label, changed.type)
end

local function moneyChanged(cash, bank)
    if cash == lastCash and bank == lastBank then return end
    lastCash = cash
    lastBank = bank
    if #moneyHandlers == 0 then return end
    run(moneyHandlers, cash, bank)
end

local loadGeneration = 0
local loadWaiting = false
local loadedFor

local function characterKey(data)
    return data and (nonEmpty(data.citizenid) or nonEmpty(data.identifier)) or nil
end

local function runWhenLoaded()
    if loadedFor and characterKey((rawData())) == loadedFor then return end
    loadGeneration = loadGeneration + 1
    local generation = loadGeneration
    loadWaiting = true
    CreateThread(function()
        local deadline = GetGameTimer() + 30000
        local data = rawData()
        while not data and generation == loadGeneration and GetGameTimer() < deadline do
            Wait(50)
            data = rawData()
        end
        if generation ~= loadGeneration then return end
        loadWaiting = false
        if not data then
            print(('^3[%s] the character did not finish loading on %s within 30 seconds, so its load handlers did not run^0'):format(RESOURCE, kind()))
            return
        end
        loadedFor = characterKey(data) or true
        run(loadedHandlers)
        local cash, bank = framework.money()
        if cash ~= nil or bank ~= nil then moneyChanged(cash, bank) end
    end)
end

local function runUnloaded()
    loadGeneration = loadGeneration + 1
    loadWaiting = false
    loadedFor = nil
    lastJob = nil
    esxMoney = {}
    esxVitals = {}
    run(unloadedHandlers)
    moneyChanged(nil, nil)
end

wire = function()
    if wired then return end
    wired = true

    RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
        local current = kind()
        if current == 'qbx' or current == 'qb' then runWhenLoaded() end
    end)
    RegisterNetEvent('QBCore:Client:OnPlayerUnload', function()
        local current = kind()
        if current == 'qbx' or current == 'qb' then runUnloaded() end
    end)
    RegisterNetEvent('qbx_core:client:playerLoggedOut', function()
        if kind() == 'qbx' then runUnloaded() end
    end)
    RegisterNetEvent('QBCore:Client:OnJobUpdate', function(job)
        local current = kind()
        if current == 'qbx' or current == 'qb' then jobChanged(job) end
    end)
    RegisterNetEvent('QBCore:Client:SetDuty', function(duty)
        local current = kind()
        if current == 'qbx' or current == 'qb' then jobChanged(nil, duty == true) end
    end)
    RegisterNetEvent('QBCore:Player:SetPlayerData', function(data)
        local current = kind()
        if current ~= 'qbx' and current ~= 'qb' then return end
        if type(data) == 'table' and type(data.money) == 'table' then
            moneyChanged(tonumber(data.money.cash), tonumber(data.money.bank))
        end
    end)

    RegisterNetEvent('esx:playerLoaded', function(xPlayer)
        if kind() ~= 'esx' then return end
        if type(xPlayer) == 'table' then readEsxAccounts(xPlayer) end
        runWhenLoaded()
    end)
    RegisterNetEvent('esx:onPlayerLogout', function()
        if kind() == 'esx' then runUnloaded() end
    end)
    RegisterNetEvent('esx:setJob', function(job)
        if kind() == 'esx' then jobChanged(job) end
    end)
    RegisterNetEvent('esx:setAccountMoney', function(account)
        if kind() ~= 'esx' or type(account) ~= 'table' then return end
        if account.name == 'money' then esxMoney.cash = tonumber(account.money)
        elseif account.name == 'bank' then esxMoney.bank = tonumber(account.money)
        else return end
        moneyChanged(esxMoney.cash, esxMoney.bank)
    end)
    AddEventHandler('esx_status:onTick', function(statuses)
        if kind() ~= 'esx' or type(statuses) ~= 'table' then return end
        for i = 1, #statuses do
            local entry = statuses[i]
            if type(entry) == 'table' and type(entry.name) == 'string' then
                local pct = tonumber(entry.percent)
                if not pct and tonumber(entry.val) then pct = tonumber(entry.val) / 10000 end
                if pct then esxVitals[entry.name] = clampPercent(pct) end
            end
        end
    end)
    AddStateBagChangeHandler('cortex:onDuty', nil, function(bagName, _, value)
        if kind() ~= 'esx' then return end
        if bagName ~= ('player:%s'):format(GetPlayerServerId(PlayerId())) then return end
        if type(value) == 'boolean' then jobChanged(nil, value) end
    end)
end

function framework.onLoaded(handler)
    if type(handler) ~= 'function' then return false end
    wire()
    loadedHandlers[#loadedHandlers + 1] = handler
    if loadWaiting then return true end
    local data = rawData()
    if data then
        loadedFor = loadedFor or characterKey(data) or true
        SetTimeout(0, function()
            local ok, err = pcall(handler)
            if not ok then print(('^1[%s] framework handler failed: %s^0'):format(RESOURCE, tostring(err))) end
        end)
    elseif isLoaded() then
        runWhenLoaded()
    end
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

function framework.onMoneyChanged(handler)
    if type(handler) ~= 'function' then return false end
    wire()
    moneyHandlers[#moneyHandlers + 1] = handler
    local cash, bank = framework.money()
    if cash ~= nil or bank ~= nil then
        lastCash = cash
        lastBank = bank
        SetTimeout(0, function()
            local ok, err = pcall(handler, cash, bank)
            if not ok then print(('^1[%s] framework handler failed: %s^0'):format(RESOURCE, tostring(err))) end
        end)
    end
    return true
end

local function forget(name)
    if not FRAMEWORK_RESOURCES[name] and not INVENTORY_RESOURCES[name] then return end
    detectedKind = nil
    detectedInventory = nil
    coreObject = nil
    lastJob = nil
    lastCash = nil
    lastBank = nil
    loadedFor = nil
end

AddEventHandler('onClientResourceStart', forget)
AddEventHandler('onClientResourceStop', forget)

CortexFramework = framework
if type(lib) == 'table' then rawset(lib, 'framework', framework) end

return framework
