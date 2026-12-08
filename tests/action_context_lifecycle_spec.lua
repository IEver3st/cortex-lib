local scriptPath = arg[1] or 'imports/actionContext/client.lua'

local invoking = 'owner-a'
local callbacks, events, messages = {}, {}, {}
local generation, activeSession, lastAllowForeignFocus = 0, nil, nil
local focusSucceeds = true

function GetCurrentResourceName() return 'cortex-lib' end
function GetInvokingResource() return invoking end
function RegisterNUICallback(name, callback) callbacks[name] = callback end
function AddEventHandler(name, callback) events[name] = callback end
function SendNUIMessage(message) messages[#messages + 1] = message end
function TriggerEvent() end
function TriggerServerEvent() end
function SetNuiFocus() end
function SetNuiFocusKeepInput() end

exports = function() end
lib = {
    _acquireModal = function(_, _, allowForeignFocus)
        lastAllowForeignFocus = allowForeignFocus
        generation = generation + 1
        activeSession = generation
        return generation
    end,
    _focusModal = function(_, session) return focusSucceeds and activeSession == session end,
    _matchesModal = function(_, session, supplied) return activeSession == session and supplied == session end,
    _releaseModal = function(_, session)
        if activeSession ~= session then return false end
        activeSession = nil
        return true
    end,
    _registerModalSurface = function() end,
}

local api = assert(dofile(scriptPath))

local exited = false
assert(api.registerActionContext({
    id = 'ctx-main',
    title = 'Main Context',
    options = { { title = 'Action', onSelect = function() end } },
    onExit = function() exited = true end,
}) == true)
assert(api.showActionContext('ctx-main') == true)
assert(lastAllowForeignFocus == true, 'showActionContext must opt in to opening over foreign NUI focus')

invoking = 'owner-b'
assert(api.unregisterActionContext('ctx-main') == false and api.getOpenActionContext() == 'ctx-main',
    'unrelated resource must not unregister another resource action context')
invoking = 'owner-a'
assert(api.unregisterActionContext('ctx-main') == true and api.getOpenActionContext() == nil and activeSession == nil and exited == true,
    'unregisterActionContext must close open context, release focus, and fire onExit')
assert(api.showActionContext('ctx-main') == false, 'unregistered action context must not reopen')

-- unregisterOnClose auto-cleanup across parent -> child navigation and focus_failed safety.
assert(select(2, api.registerActionContext({
    id = 'bad-unreg', title = 'Bad', unregisterOnClose = 'yes', options = {},
})) == 'invalid_unregister_on_close')

assert(api.registerActionContext({
    id = 'eph-parent', title = 'Parent', unregisterOnClose = true,
    options = { { title = 'Go Child', menu = 'eph-child' } },
}) == true)
assert(api.registerActionContext({
    id = 'eph-child', title = 'Child', menu = 'eph-parent', unregisterOnClose = true,
    options = { { title = 'Done', onSelect = function() end } },
}) == true)
focusSucceeds = false
assert(api.showActionContext('eph-parent') == false)
focusSucceeds = true
assert(api.showActionContext('eph-parent') == true, 'focus_failed must not destroy an unregisterOnClose context')
local open = messages[#messages]
local response
callbacks.cortex_ox_context_select({
    id = 'eph-parent', session = open.data.session, revision = open.data.revision, index = 1,
}, function(v) response = v end)
assert(response and response.ok == true and api.getOpenActionContext() == 'eph-child')
assert(api.hideActionContext(false) == 'eph-child')
assert(api.showActionContext('eph-parent') == false and api.showActionContext('eph-child') == false,
    'closing a session must unregister all visited unregisterOnClose contexts')

-- clearActionContexts owner scoping.
invoking = 'owner-a'
assert(api.registerActionContext({ id = 'a-1', title = 'A1', options = {} }) == true)
assert(api.registerActionContext({ id = 'a-2', title = 'A2', options = {} }) == true)
invoking = 'owner-b'
assert(api.registerActionContext({ id = 'b-1', title = 'B1', options = {} }) == true)
invoking = 'owner-a'
assert(api.clearActionContexts() == 2)
assert(api.showActionContext('a-1') == false)
invoking = 'owner-b'
assert(api.showActionContext('b-1') == true)
assert(api.hideActionContext(false) == 'b-1')
assert(api.clearActionContexts() == 1)

print('action context lifecycle: PASS')
