import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { execFileSync, spawnSync } from 'node:child_process';

function findLuaBin() {
    for (const bin of ['lua5.4', 'lua']) {
        const probe = spawnSync(bin, ['-v'], { encoding: 'utf8' });
        if (!probe.error && probe.status === 0) return bin;
    }
    return 'lua';
}
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const testDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.join(testDir, '..');
const read = (...parts) => readFileSync(path.join(repoRoot, ...parts), 'utf8').replace(/\r\n/g, '\n');

const dialogsJs = read('ui', 'surfaces', 'dialogs.js');
const dialogsCss = read('ui', 'surfaces', 'dialogs.css');
const notifyLua = read('imports', 'notify', 'client.lua');
const oxDialogsLua = read('oxbridge', 'dialogs.lua');

function loadDialogHelpers() {
    const names = [
        'normalizeDialogNumber',
        'normalizeContextOption',
        'normalizeContextField',
        'contextOptionValue',
        'parseDialogNumber',
        'formatDialogNumber',
        'stepDialogNumber',
        'describeDialogRange',
        'validateContextValues',
        'contextResultValues',
        'dialogTodayMs',
        'parseDialogDate',
        'formatDialogDate',
        'parseDialogTime',
        'parseDialogColor',
        'formatDialogColor',
        'renderDialogInline',
        'parseDialogBlocks'
    ];
    const bodies = names.map(name => {
        const match = dialogsJs.match(new RegExp(`function ${name}\\([\\s\\S]*?\\n\\}`));
        assert.ok(match, `helper ${name} must be discoverable in dialogs.js`);
        return match[0];
    }).join('\n');

    const constants = [
        'const DIALOG_NUMBER_LIMIT = 1e9;',
        'const DIALOG_NUMBER_PATTERN = /^[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:e[-+]?\\d+)?$/i;',
        'const DIALOG_MAX_PARAGRAPHS = 64;'
    ].join('\n');

    const mockReact = {
        createElement: (type, props, ...children) => ({
            type,
            props: props || {},
            children: children.flat()
        })
    };

    return Function('React', 'isRecord', 'boundedText', 'isSafeObjectKey',
        `${constants}\n${bodies}\nreturn { ${names.join(', ')} };`)(
        mockReact,
        value => value !== null && typeof value === 'object' && !Array.isArray(value),
        (value, fallback = '', maxLength = 4096) => typeof value === 'string'
            ? value.slice(0, maxLength)
            : (typeof value === 'number' || typeof value === 'boolean' ? String(value).slice(0, maxLength) : fallback),
        value => typeof value === 'string' && value.length > 0 && !['__proto__', 'prototype', 'constructor'].includes(value)
    );
}

const h = loadDialogHelpers();

test('alert dialog safe inline formatting renders React elements without dangerouslySetInnerHTML', () => {
    assert.doesNotMatch(dialogsJs, /dangerouslySetInnerHTML/, 'dialogs must never use dangerouslySetInnerHTML');

    const blocks = h.parseDialogBlocks('## Heading\n\nFirst **bold** and *italic* and `code` line\nSecond ***both*** line\n\n- Bullet **one**\n- Bullet two\n\n<script>alert(1)</script>');
    assert.equal(blocks.length, 4);
    assert.deepEqual(blocks[0], { kind: 'h', text: 'Heading' });
    assert.equal(blocks[1].kind, 'p');
    assert.equal(blocks[1].lines.length, 2);
    assert.deepEqual(blocks[2], { kind: 'ul', items: ['Bullet **one**', 'Bullet two'] });
    assert.equal(blocks[3].lines[0], '<script>alert(1)</script>');

    const inline = h.renderDialogInline('A **bold** *italic* ***both*** `id=4` 2 * 3');
    assert.ok(Array.isArray(inline));
    assert.equal(inline.find(node => node?.type === 'strong' && node.children[0] === 'bold').children[0], 'bold');
    assert.equal(inline.find(node => node?.type === 'em' && node.children[0] === 'italic').children[0], 'italic');
    assert.equal(inline.find(node => node?.type === 'code').children[0], 'id=4');
    assert.equal(inline[inline.length - 1], ' 2 * 3', 'unmatched asterisks stay literal text');
});

test('normalizeContextField supports all 11 ox_lib field types, bounds, options cap, and disabled/clearable', () => {
    const types = ['input', 'text', 'checkbox', 'select', 'textarea', 'slider', 'multi-select', 'date', 'date-range', 'time', 'color'];
    for (const type of types) {
        const normalized = h.normalizeContextField({ type, name: `f_${type.replace('-', '_')}`, label: type });
        assert.ok(normalized, `${type} must be accepted`);
        assert.equal(normalized.type, type);
    }

    const manyOptions = Array.from({ length: 250 }, (_, i) => ({ value: `nat_${i}`, label: `Nation ${i}` }));
    const bigSelect = h.normalizeContextField({
        type: 'select',
        name: 'nationality',
        searchable: true,
        clearable: true,
        options: manyOptions
    });
    assert.equal(bigSelect.options.length, 250, 'select options must support large lists such as 207 Qbox nationalities');
    assert.equal(bigSelect.searchable, true);
    assert.equal(bigSelect.clearable, true);

    const dateField = h.normalizeContextField({
        type: 'date',
        name: 'dob',
        format: 'YYYY-MM-DD',
        min: '1900-01-01',
        max: '2006-12-31',
        returnString: true,
        clearable: true
    });
    assert.equal(dateField.min, '1900-01-01');
    assert.equal(dateField.max, '2006-12-31');
    assert.equal(dateField.returnString, true);

    const numPrec = h.normalizeContextField({
        type: 'input',
        name: 'price',
        inputType: 'number',
        min: 0,
        max: 100,
        step: 0.25,
        precision: 2
    });
    assert.equal(numPrec.precision, 2);
    assert.equal(h.stepDialogNumber(numPrec, '1.111', 1), '1.36');

    const badText = h.normalizeContextField({ type: 'textarea', name: 'bio', minLength: 20, maxLength: 5 });
    assert.deepEqual([badText.minLength, badText.maxLength], [undefined, undefined], 'inverted length bounds are dropped');
});

test('validation and serialization handle textarea, slider, multi-select, date, date-range, time, color, and disabled', () => {
    const fields = [
        h.normalizeContextField({ type: 'textarea', name: 'note', required: true, minLength: 3, maxLength: 10 }),
        h.normalizeContextField({ type: 'slider', name: 'vol', min: 10, max: 50, step: 5 }),
        h.normalizeContextField({ type: 'multi-select', name: 'tags', required: true, maxSelectedValues: 2, options: ['a', 'b', 'c'] }),
        h.normalizeContextField({ type: 'date', name: 'dob', required: true, format: 'YYYY-MM-DD', min: '1900-01-01', max: '2006-12-31', returnString: true }),
        h.normalizeContextField({ type: 'date', name: 'when', format: 'DD/MM/YYYY', returnString: false }),
        h.normalizeContextField({ type: 'date-range', name: 'trip', required: true, format: 'YYYY-MM-DD', returnString: true }),
        h.normalizeContextField({ type: 'time', name: 'alarm', required: true, format: '24', returnString: true }),
        h.normalizeContextField({ type: 'time', name: 'shift', format: '12', returnString: false }),
        h.normalizeContextField({ type: 'color', name: 'tint', required: true, format: 'rgba' }),
        h.normalizeContextField({ type: 'input', name: 'locked', required: true, disabled: true }),
        h.normalizeContextField({ type: 'input', name: 'ratio', inputType: 'number', precision: 2 })
    ];

    const invalid = h.validateContextValues(fields, {
        note: 'hi',
        vol: 99,
        tags: ['a', 'b', 'c'],
        dob: '2010-01-01',
        trip: ['2026-05-10', '2026-05-01'],
        alarm: 'bad',
        tint: 'not-a-color'
    });
    assert.match(invalid.note, /Minimum length is 3/);
    assert.match(invalid.vol, /Maximum is 50/);
    assert.match(invalid.tags, /at most 2/);
    assert.match(invalid.dob, /Latest date/);
    assert.match(invalid.trip, /End date/);
    assert.match(invalid.alarm, /valid time/);
    assert.match(invalid.tint, /valid colour/);
    assert.equal(invalid.locked, undefined, 'disabled fields do not block confirm');

    const badCalendar = h.validateContextValues([fields[3]], { dob: '2000-02-31' });
    assert.match(badCalendar.dob, /valid date/);

    const validValues = {
        note: 'hello',
        vol: 25,
        tags: ['a', 'c'],
        dob: h.parseDialogDate('1995-04-12', 'YYYY-MM-DD'),
        when: h.parseDialogDate('15/06/2025', 'DD/MM/YYYY'),
        trip: [h.parseDialogDate('2026-05-01', 'YYYY-MM-DD'), h.parseDialogDate('2026-05-07', 'YYYY-MM-DD')],
        alarm: { hours: 14, minutes: 30 },
        shift: { hours: 9, minutes: 15 },
        tint: '#8fcbbf',
        locked: 'keep',
        ratio: ' 3.14159 '
    };
    assert.deepEqual(h.validateContextValues(fields, validValues), {});

    const out = h.contextResultValues(fields, validValues);
    assert.equal(out.note, 'hello');
    assert.equal(out.vol, 25);
    assert.deepEqual(out.tags, ['a', 'c']);
    assert.equal(out.dob, '1995-04-12');
    assert.equal(typeof out.when, 'number');
    assert.equal(h.formatDialogDate(out.when, 'DD/MM/YYYY'), '15/06/2025');
    assert.deepEqual(out.trip, ['2026-05-01', '2026-05-07']);
    assert.equal(out.alarm, '14:30');
    assert.equal(typeof out.shift, 'number');
    assert.equal(new Date(out.shift).getHours(), 9);
    assert.equal(new Date(out.shift).getMinutes(), 15);
    assert.equal(out.tint, 'rgba(143, 203, 191, 1)');
    assert.equal(out.ratio, '3.14');
});

test('color parser and formatter round-trip all 6 ox_lib formats', () => {
    const base = h.parseDialogColor('#8fcbbf');
    assert.deepEqual(base, { r: 143, g: 203, b: 191, a: 1 });
    assert.equal(h.formatDialogColor(base, 'hex'), '#8fcbbf');
    assert.equal(h.formatDialogColor({ ...base, a: 0.5 }, 'hexa'), '#8fcbbf80');
    assert.equal(h.formatDialogColor(base, 'rgb'), 'rgb(143, 203, 191)');
    assert.equal(h.formatDialogColor({ ...base, a: 0.75 }, 'rgba'), 'rgba(143, 203, 191, 0.75)');
    const hsl = h.formatDialogColor(base, 'hsl');
    assert.match(hsl, /^hsl\(\d+, \d+%, \d+%\)$/);
    const reparsed = h.parseDialogColor(hsl);
    assert.ok(Math.abs(reparsed.r - base.r) <= 2 && Math.abs(reparsed.g - base.g) <= 2 && Math.abs(reparsed.b - base.b) <= 2);
    const hsla = h.formatDialogColor({ ...base, a: 0.4 }, 'hsla');
    assert.match(hsla, /^hsla\(\d+, \d+%, \d+%, 0\.4\)$/);
    assert.equal(h.parseDialogColor(hsla).a, 0.4);
});

test('dialogs UI obeys Cortex Design DNA: no native pickers, no raw px, no gradients, no raw hex in CSS', () => {
    assert.doesNotMatch(dialogsJs, /createElement\('select'|type:\s*'(?:checkbox|date|time|color|range)'/,
        'dialogs must use custom Cortex controls, never native select/checkbox/date/time/color/range');
    assert.match(dialogsJs, /canCancel = allowCancel !== false[\s\S]*?if \(pendingRef\.current \|\| !canCancel\) return;/,
        'allowCancel=false must block escape and scrim cancellation');
    assert.match(dialogsJs, /showCancel: canCancel/, 'allowCancel=false must hide the cancel action');

    const strippedCss = dialogsCss.replace(/@media[^{]*/g, '');
    assert.doesNotMatch(strippedCss, /gradient\(|backdrop-filter|outline:|\d+px/,
        'dialogs.css must not use gradients, backdrop-filter, outline, or raw px');
    assert.doesNotMatch(dialogsCss, /#[0-9a-f]{3,8}\b/i,
        'dialogs.css must use design tokens only, never raw hex colors');
    assert.doesNotMatch(dialogsCss, /143\s*,\s*203\s*,\s*191/,
        'dialogs.css must use var(--accent-rgb), never hardcoded mint RGB');
    assert.match(notifyLua, /exports\('closeAlertDialog', closeAlertDialog\)/);
    assert.match(notifyLua, /lib\.closeAlertDialog = closeAlertDialog/);
    assert.match(oxDialogsLua, /OxBridge\.define\('alert', 'alertDialog'/);
    assert.match(oxDialogsLua, /OxBridge\.define\('alert', 'closeAlertDialog'/);
    assert.match(oxDialogsLua, /OxBridge\.define\('input', 'inputDialog'/);
    assert.match(oxDialogsLua, /OxBridge\.define\('input', 'closeInputDialog'/);
});

test('Lua end-to-end: notify/client.lua + oxbridge/dialogs.lua bridge all alert and input contracts', () => {
    const luaSpec = `
        local invoking = 'qbx_core'
        local callbacks, messages, timeouts = {}, {}, {}
        local generation, activeSurface, activeSession = 0, nil, nil
        local awaitHook = nil
        local fallbackCalls = {}
        local oxState = 'started'
        local convarValue = 'all'

        function GetCurrentResourceName() return 'cortex-lib' end
        function GetInvokingResource() return invoking end
        function GetResourceState(name)
            if name == 'ox_lib' then return oxState end
            if name == 'cortex-oxbridge' then return 'missing' end
            return 'started'
        end
        function GetConvar(key, def)
            if key == 'cortex_ox_replace' then return convarValue end
            return def or ''
        end
        function RegisterNUICallback(name, cb) callbacks[name] = cb end
        function RegisterNetEvent() end
        function AddEventHandler() end
        function TriggerEvent() end
        function SendNUIMessage(msg) messages[#messages + 1] = msg end
        function SetTimeout(delay, cb) timeouts[#timeouts + 1] = { delay = delay, cb = cb } end
        function GetGameTimer() return 1000 end
        function SetNuiFocus() end
        function Wait() end

        promise = {
            new = function()
                return {
                    resolve = function(self, value)
                        self.value = value
                        self.resolved = true
                    end
                }
            end
        }
        Citizen = {
            Await = function(p)
                if awaitHook then
                    local fn = awaitHook
                    awaitHook = nil
                    fn()
                end
                assert(p.resolved, 'promise must resolve')
                return p.value
            end
        }

        local exported = {}
        exports = function(name, fn) exported[name] = fn end
        lib = {
            cache = { ped = 0 },
            _acquireModal = function(surface)
                generation = generation + 1
                activeSurface, activeSession = surface, generation
                return generation
            end,
            _focusModal = function(surface, session) return activeSurface == surface and activeSession == session end,
            _matchesModal = function(surface, session, supplied)
                return activeSurface == surface and activeSession == session and supplied == session
            end,
            _releaseModal = function(surface, session)
                if activeSurface ~= surface or activeSession ~= session then return false end
                activeSurface, activeSession = nil, nil
                return true
            end,
            _registerModalSurface = function() end
        }

        assert(dofile('imports/notify/client.lua'))
        assert(type(exported.closeAlertDialog) == 'function' and type(lib.closeAlertDialog) == 'function')

        local bridgeDefs = {}
        OxBridge = {
            ready = function(surface) return convarValue == 'all' and oxState == 'started' end,
            define = function(surface, name, fn) bridgeDefs[name] = fn end,
            fallback = function(name, ...)
                fallbackCalls[#fallbackCalls + 1] = { name = name, args = { ... } }
                return 'fallback:' .. name
            end,
            normalizeIcon = function(icon)
                if type(icon) == 'table' then return 'fa-solid fa-' .. icon[2], nil end
                if type(icon) == 'string' then return icon, nil end
                return nil, nil
            end
        }
        dofile('oxbridge/dialogs.lua')

        -- 1. Alert dialog confirm + single return value + timeout forwarding + default cancel=false
        awaitHook = function()
            local sent = messages[#messages]
            assert(sent.action == 'alertDialog')
            assert(sent.data.cancel == false, 'ox_lib alertDialog omits cancel => cancel=false')
            assert(sent.data.overflow == true and sent.data.size == 'lg')
            assert(timeouts[#timeouts].delay == 5000, '2nd arg timeout must forward to alertDialog')
            callbacks.alertDialogResult({ session = activeSession, result = 'confirm' }, function() end)
        end
        local r1, r2 = bridgeDefs.alertDialog({ header = 'Notice', content = '**Hello**', overflow = true, size = 'lg' }, 5000)
        assert(r1 == 'confirm' and r2 == nil, 'oxbridge alertDialog must return a single value')

        -- 2. Alert dialog closeAlertDialog ownership & nil return
        awaitHook = function()
            invoking = 'other_script'
            assert(lib.closeAlertDialog('hijack') == false, 'unrelated resource must not close alert')
            invoking = 'qbx_core'
            assert(bridgeDefs.closeAlertDialog('manual') == true)
        end
        local closedResult = bridgeDefs.alertDialog({ header = 'Wait', content = 'Closing', cancel = true })
        assert(closedResult == nil, 'programmatically closed alert must return nil in ox_lib bridge')

        -- 3. Alert timeout returns nil
        awaitHook = function()
            timeouts[#timeouts].cb()
        end
        assert(bridgeDefs.alertDialog({ header = 'Slow', content = 'Timeout' }, 2000) == nil)

        -- 4. Input dialog string shorthand + all 11 row types + positional decoding
        local manyOptions = {}
        for i = 1, 207 do manyOptions[i] = { value = 'N' .. i } end

        awaitHook = function()
            local sent = messages[#messages]
            assert(sent.action == 'contextMenu')
            assert(sent.data.allowCancel == false and sent.data.size == 'md')
            assert(#sent.data.fields == 13)
            assert(sent.data.fields[1].type == 'input' and sent.data.fields[1].label == 'Shorthand')
            assert(sent.data.fields[2].inputType == 'password')
            assert(sent.data.fields[5].options and #sent.data.fields[5].options == 207)

            local cancelReply
            callbacks.contextMenuResult({ session = activeSession, result = 'cancel' }, function(v) cancelReply = v end)
            assert(cancelReply.ok == false and cancelReply.error == 'cancel_not_allowed', 'allowCancel=false must reject forged cancel')

            local okReply
            callbacks.contextMenuResult({
                session = activeSession,
                result = 'confirm',
                values = {
                    f1 = 'Hank',
                    f2 = 'secret',
                    f3 = '42.567',
                    f4 = true,
                    f5 = 'N42',
                    f6 = 75,
                    f7 = { 'alpha', 'gamma' },
                    f8 = '1995-04-12',
                    f9 = 1700000000000,
                    f10 = { '2026-01-01', '2026-01-05' },
                    f11 = 1700003600000,
                    f12 = 'Multi\\nline',
                    f13 = '#8fcbbf',
                }
            }, function(v) okReply = v end)
            assert(okReply.ok == true, 'valid all-type submission must pass Lua validation')
        end

        local inputResult = bridgeDefs.inputDialog('Registration', {
            'Shorthand',
            { type = 'input', label = 'Pass', password = true, icon = { 'fas', 'key' }, required = true },
            { type = 'number', label = 'Amount', min = 0, max = 100, precision = 2 },
            { type = 'checkbox', label = 'Agree', checked = false },
            { type = 'select', label = 'Nationality', options = manyOptions, searchable = true, default = 'N1' },
            { type = 'slider', label = 'Volume', min = 0, max = 100, step = 5, default = 25 },
            { type = 'multi-select', label = 'Tags', options = { { value = 'alpha', label = 'Alpha' }, { value = 'beta' }, { value = 'gamma' } }, maxSelectedValues = 2 },
            { type = 'date', label = 'DOB', format = 'YYYY-MM-DD', min = '1900-01-01', max = '2006-12-31', default = '2006-12-31', returnString = true },
            { type = 'date', label = 'Timestamp Date' },
            { type = 'date-range', label = 'Stay', format = 'YYYY-MM-DD', returnString = true },
            { type = 'time', label = 'Meeting', format = '24', default = true },
            { type = 'textarea', label = 'Notes', autosize = true, min = 2, max = 6 },
            { type = 'color', label = 'Accent', format = 'hex', default = '#8fcbbf' },
        }, { allowCancel = false, size = 'md' })

        assert(type(inputResult) == 'table')
        assert(inputResult[1] == 'Hank')
        assert(inputResult[2] == 'secret')
        assert(type(inputResult[3]) == 'number' and inputResult[3] == 42.57, 'number must be Lua number rounded to precision')
        assert(type(inputResult[4]) == 'boolean' and inputResult[4] == true)
        assert(inputResult[5] == 'N42')
        assert(type(inputResult[6]) == 'number' and inputResult[6] == 75)
        assert(type(inputResult[7]) == 'table' and inputResult[7][1] == 'alpha' and inputResult[7][2] == 'gamma')
        assert(inputResult[8] == '1995-04-12')
        assert(type(inputResult[9]) == 'number' and inputResult[9] == 1700000000000)
        assert(type(inputResult[10]) == 'table' and inputResult[10][1] == '2026-01-01' and inputResult[10][2] == '2026-01-05')
        assert(type(inputResult[11]) == 'number' and inputResult[11] == 1700003600000)
        assert(inputResult[12] == 'Multi\\nline')
        assert(inputResult[13] == '#8fcbbf')

        -- 5. Disabled field tamper protection + optional blank number => nil, blank input => ''
        awaitHook = function()
            callbacks.contextMenuResult({
                session = activeSession,
                result = 'confirm',
                values = { f1 = 'HACKED', f2 = '', f3 = '', f4 = false }
            }, function(v) assert(v.ok == true) end)
        end
        local edgeResult = bridgeDefs.inputDialog('Edge', {
            { type = 'input', label = 'Locked', default = 'SAFE_ID', disabled = true },
            { type = 'input', label = 'Optional Text' },
            { type = 'number', label = 'Optional Num' },
            { type = 'select', label = 'Bool Select', options = { { value = false, label = 'No' }, { value = true, label = 'Yes' } }, default = false },
        })
        assert(edgeResult[1] == 'SAFE_ID', 'disabled field must ignore tampered NUI value')
        assert(edgeResult[2] == '', 'optional blank input returns empty string')
        assert(edgeResult[3] == nil, 'optional blank number returns nil')
        assert(type(edgeResult[4]) == 'boolean' and edgeResult[4] == false, 'false select default/value preserved')

        -- 6. closeInputDialog closes active dialog and resolves nil
        awaitHook = function()
            assert(bridgeDefs.closeInputDialog() == true)
        end
        assert(bridgeDefs.inputDialog('Close me', { 'Name' }) == nil)

        -- 7. Fallback when OxBridge.ready is false
        convarValue = 'off'
        assert(bridgeDefs.alertDialog({ header = 'Off' }) == 'fallback:alertDialog')
        assert(bridgeDefs.closeAlertDialog() == 'fallback:closeAlertDialog')
        assert(bridgeDefs.inputDialog('Off', { 'A' }) == 'fallback:inputDialog')
        assert(bridgeDefs.closeInputDialog() == 'fallback:closeInputDialog')
        assert(#fallbackCalls == 4)
        print('LUA_OX_DIALOGS_OK')
    `;

    const output = execFileSync(findLuaBin(), ['-e', luaSpec], { cwd: repoRoot, encoding: 'utf8' });
    assert.match(output, /LUA_OX_DIALOGS_OK/);
});

test('Lua real OxBridge integration: shared.lua + hijack.lua + icons.lua + dialogs.lua wire all 4 ox_lib exports', () => {
    const luaIntegration = `
        local handlers = {}
        function GetCurrentResourceName() return 'cortex-lib' end
        function GetInvokingResource() return 'qbx_core' end
        function GetResourceState(name)
            if name == 'ox_lib' then return 'started' end
            if name == 'cortex-oxbridge' then return 'missing' end
            return 'started'
        end
        function GetConvar(key, def) return def or '' end
        function AddEventHandler(name, fn) handlers[name] = fn end
        function TriggerEvent() end
        function SetTimeout() end
        lib = {
            alertDialog = function(p) return 'confirm', 'chosen' end,
            closeAlertDialog = function(r) return true end,
            contextMenu = function(p) return { f1 = 'Test' } end,
            hideContextMenu = function() return true end,
        }
        dofile('oxbridge/shared.lua')
        dofile('oxbridge/hijack.lua')
        dofile('oxbridge/icons.lua')
        dofile('oxbridge/dialogs.lua')

        for _, exportName in ipairs({ 'alertDialog', 'closeAlertDialog', 'inputDialog', 'closeInputDialog' }) do
            local ev = '__cfx_export_ox_lib_' .. exportName
            assert(type(handlers[ev]) == 'function', 'missing export hijack for ' .. exportName)
        end

        local capturedAlert
        handlers['__cfx_export_ox_lib_alertDialog'](function(fn) capturedAlert = fn end)
        assert(capturedAlert({ header = 'Hi', content = 'Body' }) == 'confirm')

        local capturedInput
        handlers['__cfx_export_ox_lib_inputDialog'](function(fn) capturedInput = fn end)
        local out = capturedInput('Title', { 'Field' })
        assert(type(out) == 'table' and out[1] == 'Test')
        print('REAL_OXBRIDGE_OK')
    `;
    const output = execFileSync(findLuaBin(), ['-e', luaIntegration], { cwd: repoRoot, encoding: 'utf8' });
    assert.match(output, /REAL_OXBRIDGE_OK/);
});
