local scriptPath = arg[1] or 'imports/radial/client.lua'

local invoking = nil
local callbacks, events, messages = {}, {}, {}
local generation, activeSession = 0, nil
local lastAllowForeignFocus = nil
local focusSucceeds = true

function GetCurrentResourceName() return 'cortex-lib' end
function GetInvokingResource() return invoking end
function RegisterNUICallback(name, callback) callbacks[name] = callback end
function AddEventHandler(name, callback) events[name] = callback end
function SendNUIMessage(message) messages[#messages + 1] = message end
function IsPauseMenuActive() return false end
function SetCursorLocation() end
function CreateThread() end
function DisablePlayerFiring() end
function DisableControlAction() end
function PlayerId() return 1 end
function Wait() end
function SetNuiFocus() end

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
local selected = 0
local hostileError = setmetatable({}, { __tostring = function() error('hostile tostring') end })

invoking = 'owner-a'
api.addRadialItem({
    id = 'leaf-a', label = 'A', iconColor = 'var(--state-focus)', keepOpen = true,
    onSelect = function() selected = selected + 1 end,
})
local invalidColor = pcall(api.addRadialItem, { id = 'bad-color', label = 'Bad', iconColor = 'red;position:fixed' })
assert(invalidColor == false, 'radial icon colors must reject arbitrary CSS')
assert(pcall(api.addRadialItem, { id = 'bad-desc', label = 'Bad', description = 42 }) == false,
    'radial descriptions must be strings')
assert(pcall(api.addRadialItem, { id = 'bad-desc-long', label = 'Bad', description = ('x'):rep(257) }) == false,
    'radial descriptions are bounded')
assert(pcall(api.addRadialItem, { id = 'bad-disabled', label = 'Bad', disabled = 'yes' }) == false,
    'radial disabled must be boolean')
local invalidAppearance, invalidAppearanceError = api.registerRadial({ id = 'bad-appearance', appearance = 'unknown', items = {} })
assert(invalidAppearance == false and invalidAppearanceError == 'invalid_appearance',
    'radial menus must reject unsupported nonnil appearances')
api.registerRadial({ id = 'sub', items = { { id = 'sub-leaf', label = 'Sub', keepOpen = true } } })
api.addRadialItem({ id = 'to-sub', label = 'Submenu', menu = 'sub' })
api.addRadialItem({ id = 'hostile', label = 'Hostile', keepOpen = true,
    onSelect = function() error(hostileError, 0) end })

invoking = 'owner-b'
api.addRadialItem({ id = 'leaf-b', label = 'B' })
local collision, collisionError = api.addRadialItem({ id = 'leaf-a', label = 'Collision' })
assert(collision == false and collisionError == 'owned_by_other_resource', 'root item IDs must be owner scoped')

invoking = 'owner-a'
assert(api.showRadial())
local session = messages[#messages].data.session
assert(messages[#messages].data.items[1].iconColor == 'var(--state-focus)',
    'safe radial icon colors must be forwarded to NUI')

invoking = 'owner-b'
assert(api.hideRadial() == false and api.isRadialOpen(), 'unrelated owners must not hide the active radial')
local disableOk, disableError = api.disableRadial('false')
assert(disableOk == false and disableError == 'invalid_state' and api.isRadialOpen(),
    'disableRadial must reject non-boolean state')
api.disableRadial(true)
assert(not api.isRadialOpen() and api.isRadialDisabled(), 'any owner inhibitor must close and globally disable the shared radial')

invoking = 'owner-a'
assert(api.showRadial() == false, 'a different owner must remain blocked by the global inhibitor')
events.onResourceStop('owner-b')
assert(not api.isRadialDisabled(), 'a stopped owner must release its radial inhibitor')

assert(api.showRadial())
session = messages[#messages].data.session
local response
callbacks.radialClick({ index = 0, itemId = 'wrong', menuId = nil, session = session }, function(value) response = value end)
assert(response and response.ok == false and selected == 0, 'shifted/stale radial item IDs must be rejected')
callbacks.radialClick({ index = 0, itemId = 'leaf-a', menuId = nil, session = session }, function(value) response = value end)
assert(response and response.ok == true and selected == 1, 'the exact rendered radial item must execute')
local hostileReplies = 0
callbacks.radialClick({ index = 2, itemId = 'hostile', menuId = nil, session = session }, function(value)
    response = value; hostileReplies = hostileReplies + 1
end)
assert(hostileReplies == 1 and response.ok == false and response.error == 'handler_error',
    'hostile error tostring handlers must still receive exactly one radial callback reply')

callbacks.radialClick({ index = 1, itemId = 'to-sub', menuId = nil, session = session }, function(value) response = value end)
assert(response and response.ok == true, 'root submenu transition must succeed')
local entered = messages[#messages]
assert(entered.action == 'radialTransitionIn' and #entered.data.trail == 1 and entered.data.trail[1] == 'Submenu',
    'entering a submenu must send the breadcrumb of the item that opened it')
callbacks.radialBack({ menuId = nil, session = session }, function(value) response = value end)
assert(response and response.ok == false and api.getCurrentRadialId() == 'sub',
    'queued same-session events from the prior radial menu must be rejected')
callbacks.radialBack({ menuId = 'sub', session = session }, function(value) response = value end)
assert(response and response.ok == true, 'submenu back must succeed')
local transition = messages[#messages]
assert(transition.action == 'radialTransitionIn' and transition.data.menuId == nil,
    'root sentinel must return to the shared root instead of a fake menu ID')
assert(transition.data.focusIndex == 1 and #transition.data.trail == 0,
    'back must re-select the zero-based item that opened the submenu and clear the breadcrumb')

api.hideRadial(true)
local disabledHits = 0
api.addRadialItem({ id = 'locked', label = 'Locked', disabled = true, description = 'Hands full',
    onSelect = function() disabledHits = disabledHits + 1 end })
assert(api.showRadial())
session = messages[#messages].data.session
local lockedIndex
for index, item in ipairs(messages[#messages].data.items) do
    if item.id == 'locked' then lockedIndex = index - 1; assert(item.disabled == true and item.description == 'Hands full') end
end
assert(lockedIndex, 'disabled items and descriptions must be forwarded to NUI')
callbacks.radialClick({ index = lockedIndex, itemId = 'locked', menuId = nil, session = session }, function(value) response = value end)
assert(response.ok == false and response.error == 'disabled_item' and disabledHits == 0 and api.isRadialOpen(),
    'a disabled item must never run its handler, even from a forged NUI click')

api.hideRadial(true)
focusSucceeds = false
assert(api.showRadial() == false and activeSession == nil, 'radial focus failure must release the modal session')

-- releaseSelect is opt-in, boolean only, and reaches the NUI only for the menu that asked for it.
focusSucceeds = true
invoking = 'owner-a'
local badRelease, badReleaseError = api.registerRadial({ id = 'bad-release', releaseSelect = 'yes', items = {} })
assert(badRelease == false and badReleaseError == 'invalid_release_select', 'releaseSelect must be boolean')
api.registerRadial({ id = 'hold', releaseSelect = true, items = { { id = 'hold-leaf', label = 'Hold' } } })
assert(api.showRadial('hold'))
assert(messages[#messages].action == 'radialShow' and messages[#messages].data.releaseSelect == true,
    'a releaseSelect menu must tell the NUI to pick on the opening button release')
api.hideRadial(true)
api.registerRadial({ id = 'plain', items = { { id = 'plain-leaf', label = 'Plain' } } })
assert(api.showRadial('plain'))
assert(messages[#messages].data.releaseSelect ~= true, 'other radials keep right-click = back/close')
assert(lastAllowForeignFocus == true, 'showRadial must opt in to opening over foreign NUI focus')
api.hideRadial(true)

-- unregisterRadial / clearRadials: owner-scoped cleanup, open & history safety, >32 capacity.
invoking = 'owner-a'
assert(api.registerRadial({ id = 'parent-r', items = { { id = 'go-child', label = 'Child', menu = 'child-r' } } }) == true,
    'registerRadial must return true on success')
assert(api.registerRadial({ id = 'child-r', items = { { id = 'leaf', label = 'Leaf' } } }) == true)
assert(api.showRadial('parent-r'))
session = messages[#messages].data.session
callbacks.radialClick({ index = 0, itemId = 'go-child', menuId = 'parent-r', session = session }, function(value) response = value end)
assert(response and response.ok == true and api.getCurrentRadialId() == 'child-r')

invoking = 'owner-b'
assert(api.unregisterRadial('child-r') == false and api.isRadialOpen(),
    'unrelated owner must not unregister another resource radial')
invoking = 'owner-a'
assert(api.unregisterRadial('parent-r') == true and api.isRadialOpen() and api.getCurrentRadialId() == 'child-r',
    'unregistering an ancestor radial must prune history without closing the active child')
callbacks.radialBack({ menuId = 'child-r', session = session }, function(value) response = value end)
assert(response and response.ok == true and not api.isRadialOpen(),
    'backing out after the only ancestor was unregistered must close cleanly')

assert(api.showRadial('child-r'))
assert(api.unregisterRadial('child-r') == true and not api.isRadialOpen() and activeSession == nil,
    'unregistering the currently open radial must close it and release modal focus')
assert(api.unregisterRadial('child-r') == false, 'unregistering a missing radial must return false')

for index = 1, 40 do
    assert(api.registerRadial({ id = 'bulk-r-' .. index, items = { { id = 'i', label = 'Item' } } }) == true,
        'radial registry must hold more than 32 menus')
end
invoking = 'owner-b'
assert(api.registerRadial({ id = 'keep-rb', items = { { id = 'i', label = 'Keep' } } }) == true)
invoking = 'owner-a'
local removedRadials = api.clearRadials()
assert(removedRadials >= 40, 'clearRadials must remove all radials owned by invoking resource')
assert(api.showRadial('bulk-r-1') == false, 'cleared radials must no longer open')
invoking = 'owner-b'
assert(api.showRadial('keep-rb') == true, 'clearRadials must not remove another resource radials')
api.hideRadial(true)
assert(api.clearRadials() == 1)

-- Submenu targeting (addRadialItem / removeRadialItem / clearRadialItems with parentMenuId & shared).
invoking = 'owner-a'
assert(select(2, api.registerRadial({ id = 'bad-shared', shared = 'yes', items = {} })) == 'invalid_shared')
assert(select(2, api.registerRadial({ id = 'bad-unreg', unregisterOnClose = 'yes', items = {} })) == 'invalid_unregister_on_close')
assert(api.registerRadial({ id = 'private-sub', items = { { id = 'base', label = 'Base' } } }) == true)
assert(api.registerRadial({ id = 'shared-sub', shared = true, items = { { id = 'host', label = 'Host' } } }) == true)

invoking = 'owner-b'
local addPriv, addPrivErr = api.addRadialItem({ id = 'intruder', label = 'Nope' }, 'private-sub')
assert(addPriv == false and addPrivErr == 'owned_by_other_resource',
    'other resources must not add items to a non-shared radial submenu')
assert(api.addRadialItem({ id = 'b-item', label = 'From B' }, 'shared-sub') == true,
    'other resources may add owner-scoped items to a shared radial submenu')
assert(api.removeRadialItem('host', 'shared-sub') == false,
    'a contributor must not remove another resource item from a shared submenu')
assert(api.showRadial('shared-sub') == true and #messages[#messages].data.items == 2,
    'other resources may open a shared radial submenu and see contributed items')
assert(api.addRadialItem({ id = 'b-live', label = 'Live B' }, 'shared-sub') == true)
assert(messages[#messages].action == 'radialRefresh' and #messages[#messages].data.items == 3,
    'adding to the currently open submenu must refresh NUI')
assert(api.removeRadialItem('b-live', 'shared-sub') == true)
assert(messages[#messages].action == 'radialRefresh' and #messages[#messages].data.items == 2)
api.hideRadial(true)
events.onResourceStop('owner-b')
invoking = 'owner-a'
assert(api.showRadial('shared-sub') == true and #messages[#messages].data.items == 1,
    'stopping a contributor must remove its items from shared submenus')
api.hideRadial(true)
assert(api.clearRadials() == 2)

-- unregisterOnClose auto-cleanup on radial close (and preserved on focus_failed).
assert(api.registerRadial({
    id = 'ephemeral-rad', unregisterOnClose = true, items = { { id = 'x', label = 'X' } },
}) == true)
focusSucceeds = false
assert(api.showRadial('ephemeral-rad') == false)
focusSucceeds = true
assert(api.showRadial('ephemeral-rad') == true, 'focus_failed must not destroy an unregisterOnClose radial')
api.hideRadial(true)
assert(api.showRadial('ephemeral-rad') == false, 'unregisterOnClose radial must be removed on close')

print('radial registry lifecycle: PASS')
