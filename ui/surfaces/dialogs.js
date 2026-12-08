/* Dialogs: the alert (lib.alertDialog) and the input form (lib.contextMenu).
 * One 520u slip placed centre-low over a light ink scrim that exists only while
 * a dialog owns focus. Keyboard first: Enter confirms, Escape cancels, the
 * focused action flips to paper. Results always echo the session; app.js owns
 * the transport and the stale-session guards. */

const DIALOG_LEAVE_MS = 180;
const DIALOG_NUMBER_LIMIT = 1e9;
const DIALOG_NUMBER_PATTERN = /^[-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?$/i;
const DIALOG_MAX_PARAGRAPHS = 64;
const DIALOG_MAX_OPTIONS = 512;
const DIALOG_MAX_TEXTAREA = 4096;
const DIALOG_SIZES = ['xs', 'sm', 'md', 'lg', 'xl'];
const DIALOG_WEEKDAYS = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
const DIALOG_MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
const DIALOG_COLOR_PRESETS = [
    { label: 'Paper', hex: '#f0f0e9' },
    { label: 'Ink', hex: '#0f1012' },
    { label: 'Mint', hex: '#8fcbbf' },
    { label: 'Sky', hex: '#9bbcd3' },
    { label: 'Lavender', hex: '#ab9cf2' },
    { label: 'Sand', hex: '#d8ba82' },
    { label: 'Soft Red', hex: '#df918d' },
    { label: 'Sage', hex: '#9bc2ae' },
    { label: 'Coral', hex: '#ef8f8a' },
    { label: 'Gold', hex: '#f0d472' },
    { label: 'Cobalt', hex: '#4c8bf5' },
    { label: 'Slate', hex: '#6c757d' }
];

function normalizeDialogNumber(value) {
    return typeof value === 'number' && Number.isFinite(value) && Math.abs(value) <= DIALOG_NUMBER_LIMIT ? value : undefined;
}

function normalizeContextOption(option) {
    if (isRecord(option)) {
        const value = typeof option.value === 'string' || typeof option.value === 'number' || typeof option.value === 'boolean'
            ? option.value
            : '';
        return { value, label: boundedText(option.label, boundedText(value), 160) };
    }
    if (typeof option === 'string' || typeof option === 'number' || typeof option === 'boolean') return option;
    return null;
}

function normalizeContextField(field) {
    if (!isRecord(field)) return null;
    const validTypes = ['checkbox', 'select', 'input', 'text', 'textarea', 'slider', 'multi-select', 'date', 'date-range', 'time', 'color'];
    const type = validTypes.includes(field.type) ? field.type : null;
    const name = boundedText(field.name, '', 96);
    if (!type || !isSafeObjectKey(name)) return null;

    const isDateType = type === 'date' || type === 'date-range';
    let min;
    let max;
    if (isDateType) {
        const dateBound = value => {
            if (typeof value === 'number' && Number.isFinite(value) && Math.abs(value) <= 8.64e15) return value;
            if (typeof value === 'string' && value.trim()) return boundedText(value.trim(), '', 64);
            return undefined;
        };
        min = dateBound(field.min);
        max = dateBound(field.max);
    } else {
        // Optional number bounds: finite, bounded, min <= max, step > 0. Invalid bounds are dropped.
        min = normalizeDialogNumber(field.min);
        max = normalizeDialogNumber(field.max);
        if (min !== undefined && max !== undefined && min > max) {
            min = undefined;
            max = undefined;
        }
    }
    const step = normalizeDialogNumber(field.step);
    let minLength = Number.isInteger(field.minLength) && field.minLength >= 0 && field.minLength <= 4096 ? field.minLength : undefined;
    let maxLength = Number.isInteger(field.maxLength) && field.maxLength >= 1 && field.maxLength <= 4096 ? field.maxLength : undefined;
    if (minLength !== undefined && maxLength !== undefined && minLength > maxLength) {
        minLength = undefined;
        maxLength = undefined;
    }
    const precision = Number.isInteger(field.precision) && field.precision >= 0 && field.precision <= 6 ? field.precision : undefined;
    const maxSelectedValues = Number.isInteger(field.maxSelectedValues) && field.maxSelectedValues >= 1 && field.maxSelectedValues <= 512
        ? field.maxSelectedValues
        : undefined;

    let format;
    if (typeof field.format === 'string' && field.format.trim()) {
        const rawFormat = boundedText(field.format.trim(), '', 32);
        if (type === 'color') {
            format = ['hex', 'hexa', 'rgb', 'rgba', 'hsl', 'hsla'].includes(rawFormat) ? rawFormat : 'hex';
        } else if (type === 'time') {
            format = rawFormat === '24' ? '24' : '12';
        } else {
            format = rawFormat;
        }
    } else if (type === 'color') {
        format = 'hex';
    } else if (type === 'time') {
        format = '12';
    }

    return {
        type,
        name,
        label: boundedText(field.label, name, 160),
        description: boundedText(field.description, '', 512),
        placeholder: boundedText(field.placeholder, '', 256),
        inputType: ['text', 'number', 'email', 'password', 'search', 'url'].includes(field.inputType) ? field.inputType : 'text',
        required: field.required === true,
        disabled: field.disabled === true,
        icon: boundedText(field.icon, '', 64),
        options: Array.isArray(field.options)
            ? field.options.slice(0, 512).map(normalizeContextOption).filter(option => option !== null)
            : [],
        min,
        max,
        step: step !== undefined && step > 0 ? step : undefined,
        minLength,
        maxLength,
        precision,
        autosize: field.autosize === true,
        searchable: field.searchable === true,
        clearable: field.clearable === true,
        maxSelectedValues,
        format,
        returnString: field.returnString === true,
        defaultToday: field.defaultToday === true
    };
}

// ============================================================================
// FORM VALUES: parsing, stepping, validation (pure; covered by contract tests)
// ============================================================================

function contextOptionValue(option) {
    return isRecord(option) ? option.value : option;
}

function parseDialogNumber(value) {
    const text = String(value ?? '').trim();
    if (!DIALOG_NUMBER_PATTERN.test(text)) return null;
    const number = Number(text);
    return Number.isFinite(number) ? number : null;
}

function formatDialogNumber(value) {
    return String(Number(Number(value).toFixed(6)));
}

function stepDialogNumber(field, text, direction, multiplier = 1) {
    const step = field.step !== undefined ? field.step : 1;
    const current = parseDialogNumber(text);
    let next;
    if (current === null) {
        next = field.min !== undefined ? field.min : (field.max !== undefined && field.max < 0 ? field.max : 0);
    } else {
        next = current + direction * step * multiplier;
    }
    if (field.min !== undefined) next = Math.max(field.min, next);
    if (field.max !== undefined) next = Math.min(field.max, next);
    if (Number.isInteger(field.precision) && field.precision >= 0 && field.precision <= 6) {
        return String(Number(Number(next).toFixed(field.precision)));
    }
    return formatDialogNumber(next);
}

function describeDialogRange(field, currentValue) {
    if (field.type === 'slider') {
        const min = field.min !== undefined ? field.min : 0;
        const max = field.max !== undefined ? field.max : 100;
        return `${formatDialogNumber(min)} – ${formatDialogNumber(max)}`;
    }
    if (field.type === 'multi-select' && field.maxSelectedValues !== undefined) {
        const count = Array.isArray(currentValue) ? currentValue.length : 0;
        return `${count} / ${field.maxSelectedValues}`;
    }
    if ((field.type === 'textarea' || (field.type !== 'select' && field.inputType !== 'number')) && field.maxLength !== undefined) {
        const len = typeof currentValue === 'string' ? currentValue.length : 0;
        return `${len} / ${field.maxLength}`;
    }
    if (field.inputType !== 'number') return '';
    if (field.min !== undefined && field.max !== undefined) return `${formatDialogNumber(field.min)} – ${formatDialogNumber(field.max)}`;
    if (field.min !== undefined) return `Min ${formatDialogNumber(field.min)}`;
    if (field.max !== undefined) return `Max ${formatDialogNumber(field.max)}`;
    return '';
}

/** Returns { [fieldName]: message } for every field that blocks Confirm. */
function validateContextValues(fields, values) {
    const errors = {};
    const source = isRecord(values) ? values : {};
    const parseDateLocal = (input, format) => {
        if (typeof input === 'number' && Number.isFinite(input) && Math.abs(input) <= 8.64e15) {
            const d = new Date(input);
            return Number.isNaN(d.getTime()) ? null : new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
        }
        if (typeof input !== 'string') return null;
        const text = input.trim();
        if (!text) return null;
        const build = (y, m, day) => {
            if (!Number.isInteger(y) || !Number.isInteger(m) || !Number.isInteger(day)) return null;
            if (y < 1000 || y > 9999 || m < 1 || m > 12 || day < 1 || day > 31) return null;
            const d = new Date(y, m - 1, day);
            if (d.getFullYear() !== y || d.getMonth() !== m - 1 || d.getDate() !== day) return null;
            return d.getTime();
        };
        const fmt = typeof format === 'string' && format.trim() ? format.trim() : 'DD/MM/YYYY';
        const tokens = [];
        const pattern = fmt.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/YYYY|YY|MM|M|DD|D/g, token => {
            tokens.push(token);
            if (token === 'YYYY') return '(\\d{4})';
            if (token === 'YY') return '(\\d{2})';
            return '(\\d{1,2})';
        });
        const match = new RegExp(`^${pattern}$`).exec(text);
        if (match && tokens.length >= 3) {
            let y, m, day;
            tokens.forEach((tok, idx) => {
                const n = Number(match[idx + 1]);
                if (tok === 'YYYY') y = n;
                else if (tok === 'YY') y = n >= 70 ? 1900 + n : 2000 + n;
                else if (tok === 'MM' || tok === 'M') m = n;
                else if (tok === 'DD' || tok === 'D') day = n;
            });
            const ms = build(y, m, day);
            if (ms !== null) return ms;
        }
        const iso = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T\s].*)?$/.exec(text);
        if (iso) return build(Number(iso[1]), Number(iso[2]), Number(iso[3]));
        return null;
    };
    const isValidColor = (value) => {
        const text = String(value ?? '').trim();
        return /^#(?:[0-9a-f]{3}|[0-9a-f]{4}|[0-9a-f]{6}|[0-9a-f]{8})$/i.test(text)
            || /^rgb\(\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}\s*\)$/i.test(text)
            || /^rgba\(\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*(?:0?\.\d+|1(?:\.0+)?|0)\s*\)$/i.test(text)
            || /^hsl\(\s*\d{1,3}(?:\.\d+)?\s*,\s*\d{1,3}(?:\.\d+)?%\s*,\s*\d{1,3}(?:\.\d+)?%\s*\)$/i.test(text)
            || /^hsla\(\s*\d{1,3}(?:\.\d+)?\s*,\s*\d{1,3}(?:\.\d+)?%\s*,\s*\d{1,3}(?:\.\d+)?%\s*,\s*(?:0?\.\d+|1(?:\.0+)?|0)\s*\)$/i.test(text);
    };

    for (const field of Array.isArray(fields) ? fields : []) {
        if (!isRecord(field) || !isSafeObjectKey(field.name) || field.type === 'checkbox' || field.disabled) continue;
        const value = Object.prototype.hasOwnProperty.call(source, field.name) ? source[field.name] : undefined;

        if (field.type === 'select') {
            const options = Array.isArray(field.options) ? field.options : [];
            const chosen = value !== undefined && options.some(option => Object.is(contextOptionValue(option), value));
            if (field.required && !chosen) errors[field.name] = 'Choose an option to continue.';
            continue;
        }

        if (field.type === 'multi-select') {
            const options = Array.isArray(field.options) ? field.options : [];
            const chosen = Array.isArray(value)
                ? value.filter(item => options.some(option => Object.is(contextOptionValue(option), item)))
                : [];
            if (field.required && chosen.length === 0) errors[field.name] = 'Choose at least one option.';
            else if (field.maxSelectedValues !== undefined && chosen.length > field.maxSelectedValues) {
                errors[field.name] = `Choose at most ${field.maxSelectedValues}.`;
            }
            continue;
        }

        if (field.type === 'slider') {
            const number = typeof value === 'number' && Number.isFinite(value) ? value : parseDialogNumber(value);
            const min = field.min !== undefined ? field.min : 0;
            const max = field.max !== undefined && field.max > min ? field.max : Math.max(min + 1, 100);
            if (number === null) {
                if (field.required) errors[field.name] = 'Choose a value.';
            } else if (number < min) errors[field.name] = `Minimum is ${formatDialogNumber(min)}.`;
            else if (number > max) errors[field.name] = `Maximum is ${formatDialogNumber(max)}.`;
            continue;
        }

        if (field.type === 'date') {
            const raw = isRecord(value) ? value.raw : value;
            const empty = raw === undefined || raw === null || (typeof raw === 'string' && !raw.trim());
            if (empty) {
                if (field.required) errors[field.name] = 'Choose a date to continue.';
                continue;
            }
            const ms = isRecord(value) && typeof value.ms === 'number' ? value.ms : parseDateLocal(raw, field.format);
            if (ms === null) {
                errors[field.name] = `Enter a valid date (${field.format || 'DD/MM/YYYY'}).`;
                continue;
            }
            const minMs = field.min !== undefined ? parseDateLocal(field.min, field.format) : null;
            const maxMs = field.max !== undefined ? parseDateLocal(field.max, field.format) : null;
            if (minMs !== null && ms < minMs) errors[field.name] = `Earliest date is ${String(field.min)}.`;
            else if (maxMs !== null && ms > maxMs) errors[field.name] = `Latest date is ${String(field.max)}.`;
            continue;
        }

        if (field.type === 'date-range') {
            const pair = Array.isArray(value) ? value : [];
            const startRaw = pair[0];
            const endRaw = pair[1];
            const startEmpty = startRaw === undefined || startRaw === null || (typeof startRaw === 'string' && !startRaw.trim());
            const endEmpty = endRaw === undefined || endRaw === null || (typeof endRaw === 'string' && !endRaw.trim());
            if (startEmpty && endEmpty) {
                if (field.required) errors[field.name] = 'Choose a start and end date.';
                continue;
            }
            if (startEmpty || endEmpty) {
                errors[field.name] = 'Choose both start and end dates.';
                continue;
            }
            const startMs = parseDateLocal(startRaw, field.format);
            const endMs = parseDateLocal(endRaw, field.format);
            if (startMs === null || endMs === null) {
                errors[field.name] = `Enter valid dates (${field.format || 'DD/MM/YYYY'}).`;
                continue;
            }
            if (startMs > endMs) {
                errors[field.name] = 'End date must be on or after start date.';
                continue;
            }
            const minMs = field.min !== undefined ? parseDateLocal(field.min, field.format) : null;
            const maxMs = field.max !== undefined ? parseDateLocal(field.max, field.format) : null;
            if (minMs !== null && startMs < minMs) errors[field.name] = `Earliest date is ${String(field.min)}.`;
            else if (maxMs !== null && endMs > maxMs) errors[field.name] = `Latest date is ${String(field.max)}.`;
            continue;
        }

        if (field.type === 'time') {
            const empty = value === undefined || value === null || value === '';
            if (empty) {
                if (field.required) errors[field.name] = 'Choose a time to continue.';
                continue;
            }
            const validObj = isRecord(value) && Number.isInteger(value.hours) && Number.isInteger(value.minutes)
                && value.hours >= 0 && value.hours <= 23 && value.minutes >= 0 && value.minutes <= 59;
            const validNum = typeof value === 'number' && Number.isFinite(value);
            const validStr = typeof value === 'string' && /^\d{1,2}:\d{2}(?:\s*[AP]M)?$/i.test(value.trim());
            if (!validObj && !validNum && !validStr) errors[field.name] = 'Enter a valid time.';
            continue;
        }

        if (field.type === 'color') {
            const text = value === undefined || value === null ? '' : String(value).trim();
            if (!text) {
                if (field.required) errors[field.name] = 'Choose a colour to continue.';
                continue;
            }
            if (!isValidColor(text)) errors[field.name] = 'Enter a valid colour.';
            continue;
        }

        const text = value === undefined || value === null ? '' : String(value);
        if (!text.trim()) {
            if (field.required) errors[field.name] = 'Enter a value to continue.';
            continue;
        }
        if (field.type !== 'textarea' && field.inputType === 'number') {
            const number = parseDialogNumber(text);
            if (number === null) errors[field.name] = 'Enter a number.';
            else if (field.min !== undefined && number < field.min) errors[field.name] = `Minimum is ${formatDialogNumber(field.min)}.`;
            else if (field.max !== undefined && number > field.max) errors[field.name] = `Maximum is ${formatDialogNumber(field.max)}.`;
            continue;
        }
        if (field.minLength !== undefined && text.length < field.minLength) {
            errors[field.name] = `Minimum length is ${field.minLength} characters.`;
        } else if (field.maxLength !== undefined && text.length > field.maxLength) {
            errors[field.name] = `Maximum length is ${field.maxLength} characters.`;
        }
    }
    return errors;
}

/** Declared fields only; number text is trimmed so Lua parses what the player saw. */
function contextResultValues(fields, values) {
    const result = {};
    const source = isRecord(values) ? values : {};
    const formatDateLocal = (ms, format) => {
        const d = new Date(ms);
        const fmt = typeof format === 'string' && format.trim() ? format.trim() : 'DD/MM/YYYY';
        const pad = n => String(n).padStart(2, '0');
        return fmt.replace(/YYYY|YY|MM|M|DD|D/g, token => {
            if (token === 'YYYY') return String(d.getFullYear()).padStart(4, '0');
            if (token === 'YY') return String(d.getFullYear() % 100).padStart(2, '0');
            if (token === 'MM') return pad(d.getMonth() + 1);
            if (token === 'M') return String(d.getMonth() + 1);
            if (token === 'DD') return pad(d.getDate());
            return String(d.getDate());
        });
    };
    const parseDateLocal = (input, format) => {
        if (typeof input === 'number' && Number.isFinite(input)) {
            const d = new Date(input);
            return Number.isNaN(d.getTime()) ? null : new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
        }
        if (typeof input !== 'string' || !input.trim()) return null;
        const text = input.trim();
        const build = (y, m, day) => {
            const d = new Date(y, m - 1, day);
            if (d.getFullYear() !== y || d.getMonth() !== m - 1 || d.getDate() !== day) return null;
            return d.getTime();
        };
        const fmt = typeof format === 'string' && format.trim() ? format.trim() : 'DD/MM/YYYY';
        const tokens = [];
        const pattern = fmt.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/YYYY|YY|MM|M|DD|D/g, token => {
            tokens.push(token);
            if (token === 'YYYY') return '(\\d{4})';
            if (token === 'YY') return '(\\d{2})';
            return '(\\d{1,2})';
        });
        const match = new RegExp(`^${pattern}$`).exec(text);
        if (match && tokens.length >= 3) {
            let y, m, day;
            tokens.forEach((tok, idx) => {
                const n = Number(match[idx + 1]);
                if (tok === 'YYYY') y = n;
                else if (tok === 'YY') y = n >= 70 ? 1900 + n : 2000 + n;
                else if (tok === 'MM' || tok === 'M') m = n;
                else if (tok === 'DD' || tok === 'D') day = n;
            });
            const ms = build(y, m, day);
            if (ms !== null) return ms;
        }
        const iso = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T\s].*)?$/.exec(text);
        return iso ? build(Number(iso[1]), Number(iso[2]), Number(iso[3])) : null;
    };

    for (const field of Array.isArray(fields) ? fields : []) {
        if (!isRecord(field) || !isSafeObjectKey(field.name)) continue;
        if (!Object.prototype.hasOwnProperty.call(source, field.name)) continue;
        const value = source[field.name];
        if (value === undefined || value === null) continue;

        if (field.type === 'select') {
            const options = Array.isArray(field.options) ? field.options : [];
            if (options.some(option => Object.is(contextOptionValue(option), value))) {
                result[field.name] = value;
            }
            continue;
        }
        if (field.type === 'multi-select') {
            if (Array.isArray(value)) result[field.name] = value.slice(0);
            continue;
        }
        if (field.type === 'slider') {
            const number = typeof value === 'number' && Number.isFinite(value) ? value : parseDialogNumber(value);
            if (number !== null) result[field.name] = number;
            continue;
        }
        if (field.type === 'date') {
            const ms = isRecord(value) && typeof value.ms === 'number' ? value.ms : parseDateLocal(value, field.format);
            if (ms !== null) result[field.name] = field.returnString ? formatDateLocal(ms, field.format) : ms;
            continue;
        }
        if (field.type === 'date-range') {
            if (Array.isArray(value) && value.length === 2) {
                const startMs = parseDateLocal(value[0], field.format);
                const endMs = parseDateLocal(value[1], field.format);
                if (startMs !== null && endMs !== null) {
                    result[field.name] = field.returnString
                        ? [formatDateLocal(startMs, field.format), formatDateLocal(endMs, field.format)]
                        : [startMs, endMs];
                }
            }
            continue;
        }
        if (field.type === 'time') {
            let hours = null;
            let minutes = null;
            if (isRecord(value) && Number.isInteger(value.hours) && Number.isInteger(value.minutes)) {
                hours = value.hours;
                minutes = value.minutes;
            } else if (typeof value === 'number' && Number.isFinite(value)) {
                const d = new Date(value);
                if (!Number.isNaN(d.getTime())) {
                    hours = d.getHours();
                    minutes = d.getMinutes();
                }
            } else if (typeof value === 'string') {
                const match = /^(\d{1,2}):(\d{2})(?:\s*([AP]M))?$/i.exec(value.trim());
                if (match) {
                    let h = Number(match[1]);
                    const m = Number(match[2]);
                    const meridiem = match[3] ? match[3].toUpperCase() : null;
                    if (meridiem === 'PM' && h < 12) h += 12;
                    else if (meridiem === 'AM' && h === 12) h = 0;
                    if (h >= 0 && h <= 23 && m >= 0 && m <= 59) {
                        hours = h;
                        minutes = m;
                    }
                }
            }
            if (hours !== null && minutes !== null) {
                if (field.returnString) {
                    const pad = n => String(n).padStart(2, '0');
                    if (field.format === '24') {
                        result[field.name] = `${pad(hours)}:${pad(minutes)}`;
                    } else {
                        const period = hours >= 12 ? 'PM' : 'AM';
                        const h12 = hours % 12 || 12;
                        result[field.name] = `${pad(h12)}:${pad(minutes)} ${period}`;
                    }
                } else {
                    const now = new Date();
                    result[field.name] = new Date(now.getFullYear(), now.getMonth(), now.getDate(), hours, minutes, 0, 0).getTime();
                }
            }
            continue;
        }
        if (field.type === 'color') {
            const text = String(value).trim();
            if (text) {
                if (typeof parseDialogColor === 'function' && typeof formatDialogColor === 'function') {
                    const parsedColor = parseDialogColor(text);
                    result[field.name] = parsedColor ? formatDialogColor(parsedColor, field.format || 'hex') : text;
                } else {
                    result[field.name] = text;
                }
            }
            continue;
        }
        if (field.type === 'textarea') {
            result[field.name] = String(value);
            continue;
        }
        if (field.type !== 'select' && field.type !== 'checkbox' && field.inputType === 'number' && typeof value === 'string') {
            const trimmed = value.trim();
            if (trimmed !== '' && Number.isInteger(field.precision) && field.precision >= 0 && field.precision <= 6) {
                const parsedNum = parseDialogNumber(trimmed);
                result[field.name] = parsedNum !== null ? String(Number(parsedNum.toFixed(field.precision))) : trimmed;
            } else {
                result[field.name] = trimmed;
            }
            continue;
        }
        result[field.name] = value;
    }
    return result;
}

// ============================================================================
// DATE, TIME, COLOR & INLINE FORMATTING HELPERS
// ============================================================================

function dialogTodayMs() {
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
}

function parseDialogDate(input, format) {
    if (input === true) return dialogTodayMs();
    if (typeof input === 'number' && Number.isFinite(input) && Math.abs(input) <= 8.64e15) {
        const d = new Date(input);
        return Number.isNaN(d.getTime()) ? null : new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
    }
    if (typeof input !== 'string') return null;
    const text = input.trim();
    if (!text) return null;
    const build = (y, m, day) => {
        if (!Number.isInteger(y) || !Number.isInteger(m) || !Number.isInteger(day)) return null;
        if (y < 1000 || y > 9999 || m < 1 || m > 12 || day < 1 || day > 31) return null;
        const d = new Date(y, m - 1, day);
        if (d.getFullYear() !== y || d.getMonth() !== m - 1 || d.getDate() !== day) return null;
        return d.getTime();
    };
    const fmt = typeof format === 'string' && format.trim() ? format.trim() : 'DD/MM/YYYY';
    const tokens = [];
    const pattern = fmt.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/YYYY|YY|MM|M|DD|D/g, token => {
        tokens.push(token);
        if (token === 'YYYY') return '(\\d{4})';
        if (token === 'YY') return '(\\d{2})';
        return '(\\d{1,2})';
    });
    const match = new RegExp(`^${pattern}$`).exec(text);
    if (match && tokens.length >= 3) {
        let y, m, day;
        tokens.forEach((tok, idx) => {
            const n = Number(match[idx + 1]);
            if (tok === 'YYYY') y = n;
            else if (tok === 'YY') y = n >= 70 ? 1900 + n : 2000 + n;
            else if (tok === 'MM' || tok === 'M') m = n;
            else if (tok === 'DD' || tok === 'D') day = n;
        });
        const ms = build(y, m, day);
        if (ms !== null) return ms;
    }
    const iso = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T\s].*)?$/.exec(text);
    return iso ? build(Number(iso[1]), Number(iso[2]), Number(iso[3])) : null;
}

function formatDialogDate(ms, format) {
    if (typeof ms !== 'number' || !Number.isFinite(ms)) return '';
    const d = new Date(ms);
    if (Number.isNaN(d.getTime())) return '';
    const fmt = typeof format === 'string' && format.trim() ? format.trim() : 'DD/MM/YYYY';
    const pad = n => String(n).padStart(2, '0');
    return fmt.replace(/YYYY|YY|MM|M|DD|D/g, token => {
        if (token === 'YYYY') return String(d.getFullYear()).padStart(4, '0');
        if (token === 'YY') return String(d.getFullYear() % 100).padStart(2, '0');
        if (token === 'MM') return pad(d.getMonth() + 1);
        if (token === 'M') return String(d.getMonth() + 1);
        if (token === 'DD') return pad(d.getDate());
        return String(d.getDate());
    });
}

function parseDialogTime(input) {
    if (input === true) {
        const now = new Date();
        return { hours: now.getHours(), minutes: now.getMinutes() };
    }
    if (isRecord(input) && Number.isInteger(input.hours) && Number.isInteger(input.minutes)) {
        if (input.hours >= 0 && input.hours <= 23 && input.minutes >= 0 && input.minutes <= 59) {
            return { hours: input.hours, minutes: input.minutes };
        }
        return null;
    }
    if (typeof input === 'number' && Number.isFinite(input)) {
        const d = new Date(input);
        return Number.isNaN(d.getTime()) ? null : { hours: d.getHours(), minutes: d.getMinutes() };
    }
    if (typeof input === 'string' && input.trim()) {
        const text = input.trim();
        const match = /^(\d{1,2}):(\d{2})(?::\d{2})?(?:\s*([AP]M))?$/i.exec(text);
        if (match) {
            let h = Number(match[1]);
            const m = Number(match[2]);
            const meridiem = match[3] ? match[3].toUpperCase() : null;
            if (meridiem) {
                if (h < 1 || h > 12 || m < 0 || m > 59) return null;
                if (meridiem === 'PM' && h < 12) h += 12;
                else if (meridiem === 'AM' && h === 12) h = 0;
            } else if (h < 0 || h > 23 || m < 0 || m > 59) {
                return null;
            }
            return { hours: h, minutes: m };
        }
        const d = new Date(text);
        if (!Number.isNaN(d.getTime())) return { hours: d.getHours(), minutes: d.getMinutes() };
    }
    return null;
}

function parseDialogColor(value) {
    if (typeof value !== 'string') return null;
    const text = value.trim();
    const hexMatch = /^#([0-9a-f]{3}|[0-9a-f]{4}|[0-9a-f]{6}|[0-9a-f]{8})$/i.exec(text);
    if (hexMatch) {
        const hex = hexMatch[1];
        if (hex.length === 3 || hex.length === 4) {
            const r = parseInt(hex[0] + hex[0], 16);
            const g = parseInt(hex[1] + hex[1], 16);
            const b = parseInt(hex[2] + hex[2], 16);
            const a = hex.length === 4 ? Math.round((parseInt(hex[3] + hex[3], 16) / 255) * 100) / 100 : 1;
            return { r, g, b, a };
        }
        const r = parseInt(hex.slice(0, 2), 16);
        const g = parseInt(hex.slice(2, 4), 16);
        const b = parseInt(hex.slice(4, 6), 16);
        const a = hex.length === 8 ? Math.round((parseInt(hex.slice(6, 8), 16) / 255) * 100) / 100 : 1;
        return { r, g, b, a };
    }
    const rgbMatch = /^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*(0?\.\d+|1(?:\.0+)?|0))?\s*\)$/i.exec(text);
    if (rgbMatch) {
        const r = Math.min(255, Number(rgbMatch[1]));
        const g = Math.min(255, Number(rgbMatch[2]));
        const b = Math.min(255, Number(rgbMatch[3]));
        const a = rgbMatch[4] !== undefined ? Math.max(0, Math.min(1, Number(rgbMatch[4]))) : 1;
        return { r, g, b, a: Math.round(a * 100) / 100 };
    }
    const hslMatch = /^hsla?\(\s*(\d{1,3}(?:\.\d+)?)\s*,\s*(\d{1,3}(?:\.\d+)?)%\s*,\s*(\d{1,3}(?:\.\d+)?)%(?:\s*,\s*(0?\.\d+|1(?:\.0+)?|0))?\s*\)$/i.exec(text);
    if (hslMatch) {
        const h = ((Number(hslMatch[1]) % 360) + 360) % 360;
        const s = Math.max(0, Math.min(100, Number(hslMatch[2]))) / 100;
        const l = Math.max(0, Math.min(100, Number(hslMatch[3]))) / 100;
        const a = hslMatch[4] !== undefined ? Math.max(0, Math.min(1, Number(hslMatch[4]))) : 1;
        const c = (1 - Math.abs(2 * l - 1)) * s;
        const x = c * (1 - Math.abs(((h / 60) % 2) - 1));
        const m = l - c / 2;
        let r1 = 0, g1 = 0, b1 = 0;
        if (h < 60) [r1, g1, b1] = [c, x, 0];
        else if (h < 120) [r1, g1, b1] = [x, c, 0];
        else if (h < 180) [r1, g1, b1] = [0, c, x];
        else if (h < 240) [r1, g1, b1] = [0, x, c];
        else if (h < 300) [r1, g1, b1] = [x, 0, c];
        else [r1, g1, b1] = [c, 0, x];
        return {
            r: Math.round((r1 + m) * 255),
            g: Math.round((g1 + m) * 255),
            b: Math.round((b1 + m) * 255),
            a: Math.round(a * 100) / 100
        };
    }
    return null;
}

function formatDialogColor(rgba, format = 'hex') {
    const r = Math.max(0, Math.min(255, Math.round(rgba.r)));
    const g = Math.max(0, Math.min(255, Math.round(rgba.g)));
    const b = Math.max(0, Math.min(255, Math.round(rgba.b)));
    const a = Math.max(0, Math.min(1, Math.round((rgba.a ?? 1) * 100) / 100));
    const hex2 = n => n.toString(16).padStart(2, '0');
    if (format === 'hexa') return `#${hex2(r)}${hex2(g)}${hex2(b)}${hex2(Math.round(a * 255))}`;
    if (format === 'rgb') return `rgb(${r}, ${g}, ${b})`;
    if (format === 'rgba') return `rgba(${r}, ${g}, ${b}, ${a})`;
    if (format === 'hsl' || format === 'hsla') {
        const rn = r / 255, gn = g / 255, bn = b / 255;
        const max = Math.max(rn, gn, bn), min = Math.min(rn, gn, bn);
        const d = max - min;
        const l = (max + min) / 2;
        let h = 0;
        let s = 0;
        if (d !== 0) {
            s = d / (1 - Math.abs(2 * l - 1));
            if (max === rn) h = ((gn - bn) / d) % 6;
            else if (max === gn) h = (bn - rn) / d + 2;
            else h = (rn - gn) / d + 4;
            h = Math.round(h * 60);
            if (h < 0) h += 360;
        }
        const sp = Math.round(s * 100);
        const lp = Math.round(l * 100);
        return format === 'hsla' ? `hsla(${h}, ${sp}%, ${lp}%, ${a})` : `hsl(${h}, ${sp}%, ${lp}%)`;
    }
    return `#${hex2(r)}${hex2(g)}${hex2(b)}`;
}

/** Safe lightweight inline markdown -> React elements only (no raw HTML). */
function renderDialogInline(line, keyPrefix = 'in') {
    const source = String(line ?? '');
    const nodes = [];
    const pattern = /\*\*\*([^\n*]+?)\*\*\*|\*\*([^\n*]+?)\*\*|\*([^\n*]+?)\*|`([^\n`]+?)`/g;
    let last = 0;
    let match;
    let part = 0;
    while ((match = pattern.exec(source)) && part < 128) {
        if (match.index > last) nodes.push(source.slice(last, match.index));
        if (match[1] !== undefined) {
            nodes.push(React.createElement('strong', { key: `${keyPrefix}-${part}` },
                React.createElement('em', null, match[1])));
        } else if (match[2] !== undefined) {
            nodes.push(React.createElement('strong', { key: `${keyPrefix}-${part}` }, match[2]));
        } else if (match[3] !== undefined) {
            nodes.push(React.createElement('em', { key: `${keyPrefix}-${part}` }, match[3]));
        } else if (match[4] !== undefined) {
            nodes.push(React.createElement('code', { key: `${keyPrefix}-${part}`, className: 'cx-dialog-code' }, match[4]));
        }
        last = pattern.lastIndex;
        part += 1;
    }
    if (last < source.length) nodes.push(source.slice(last));
    return nodes.length ? nodes : source;
}

/** Splits text into safe paragraph, subhead and bullet-list blocks. */
function parseDialogBlocks(text) {
    const paragraphs = String(text || '')
        .split(/\n[ \t]*\n+/)
        .map(paragraph => paragraph.replace(/^\n+|\n+$/g, ''))
        .filter(paragraph => paragraph.trim())
        .slice(0, DIALOG_MAX_PARAGRAPHS);

    const blocks = [];
    for (const paragraph of paragraphs) {
        const lines = paragraph.split('\n');
        let textLines = [];
        let listItems = [];
        const flushText = () => {
            if (textLines.length) {
                blocks.push({ kind: 'p', lines: textLines });
                textLines = [];
            }
        };
        const flushList = () => {
            if (listItems.length) {
                blocks.push({ kind: 'ul', items: listItems });
                listItems = [];
            }
        };
        for (const rawLine of lines) {
            const bullet = /^[ \t]*[-*][ \t]+(.+)$/.exec(rawLine);
            const heading = !bullet ? /^[ \t]*#{1,3}[ \t]+(.+)$/.exec(rawLine) : null;
            if (bullet) {
                flushText();
                listItems.push(bullet[1]);
            } else if (heading) {
                flushText();
                flushList();
                blocks.push({ kind: 'h', text: heading[1] });
            } else {
                flushList();
                textLines.push(rawLine);
            }
        }
        flushText();
        flushList();
    }
    return blocks.slice(0, DIALOG_MAX_PARAGRAPHS);
}

// ============================================================================
// SHARED DIALOG PIECES
// ============================================================================

/** Keeps a closing dialog mounted long enough to play its exit. */
function useDialogPresence(open) {
    const [present, setPresent] = useState(open);
    useEffect(() => {
        if (open) {
            setPresent(true);
            return undefined;
        }
        const timer = window.setTimeout(() => setPresent(false), DIALOG_LEAVE_MS);
        return () => window.clearTimeout(timer);
    }, [open]);
    return open || present;
}

/** Tracks whether a scroll region has content above/below, for the fading edges. */
function useDialogScrollEdges(scrollRef, watchKey) {
    const [edges, setEdges] = useState('');
    useEffect(() => {
        const element = scrollRef.current;
        if (!element) {
            setEdges('');
            return undefined;
        }
        let frame = 0;
        const measure = () => {
            frame = 0;
            const top = element.scrollTop > 2;
            const bottom = element.scrollTop + element.clientHeight < element.scrollHeight - 2;
            const next = `${top ? ' fade-top' : ''}${bottom ? ' fade-bottom' : ''}`;
            setEdges(previous => previous === next ? previous : next);
        };
        const schedule = () => {
            if (!frame) frame = window.requestAnimationFrame(measure);
        };
        measure();
        element.addEventListener('scroll', schedule, { passive: true });
        window.addEventListener('resize', schedule);
        const observer = typeof ResizeObserver === 'function' ? new ResizeObserver(schedule) : null;
        if (observer) {
            observer.observe(element);
            Array.from(element.children).forEach(child => observer.observe(child));
        }
        return () => {
            if (frame) window.cancelAnimationFrame(frame);
            element.removeEventListener('scroll', schedule);
            window.removeEventListener('resize', schedule);
            observer?.disconnect();
        };
    }, [scrollRef, watchKey]);
    return edges;
}

/** Computes viewport-aware portal popover placement above/below a trigger element. */
function computePopoverPlacement(anchor, minHeight = 180, maxWidth = 0) {
    if (!anchor) return { visibility: 'hidden' };
    const rect = anchor.getBoundingClientRect();
    const pad = 12;
    const gap = 6;
    const width = Math.min(
        Math.max(rect.width, maxWidth || 200),
        Math.max(180, window.innerWidth - pad * 2)
    );
    const below = window.innerHeight - rect.bottom - pad;
    const above = rect.top - pad;
    const up = below < minHeight && above > below;
    const left = Math.min(Math.max(pad, rect.left), Math.max(pad, window.innerWidth - pad - width));
    const maxHeight = `${Math.max(120, Math.min(window.innerHeight * 0.48, (up ? above : below) - gap))}px`;
    return up
        ? { left: `${left}px`, bottom: `${Math.max(pad, window.innerHeight - rect.top + gap)}px`, width: `${width}px`, maxHeight }
        : { left: `${left}px`, top: `${Math.min(window.innerHeight - pad, rect.bottom + gap)}px`, width: `${width}px`, maxHeight };
}

function stopDialogEvent(event) {
    event.stopPropagation();
}

/** Body copy: paragraphs, inline bold/italic/code, subheads and bullet lists. */
function DialogCopy({ id, text }) {
    const blocks = parseDialogBlocks(text);
    return React.createElement('div', { id, className: 'cx-dialog-copy' },
        blocks.map((block, index) => {
            if (block.kind === 'ul') {
                return React.createElement('ul', { key: index, className: 'cx-dialog-list' },
                    block.items.map((item, itemIndex) => React.createElement('li', { key: itemIndex },
                        renderDialogInline(item, `ul-${index}-${itemIndex}`))));
            }
            if (block.kind === 'h') {
                return React.createElement('p', { key: index, className: 'cx-dialog-subhead' },
                    renderDialogInline(block.text, `h-${index}`));
            }
            const children = [];
            block.lines.forEach((line, lineIndex) => {
                if (lineIndex > 0) children.push(React.createElement('br', { key: `br-${lineIndex}` }));
                const inline = renderDialogInline(line, `p-${index}-${lineIndex}`);
                if (Array.isArray(inline)) children.push(...inline);
                else children.push(inline);
            });
            return React.createElement('p', { key: index }, children);
        })
    );
}

/**
 * Keycap buttons. The primary action wears the paper face (it is what Enter
 * does); when the secondary takes keyboard focus the paper face moves to it.
 */
function DialogActions({ confirmLabel, cancelLabel, showCancel, onConfirm, onCancel, pending, autofocusConfirm }) {
    const kit = window.CortexKit;
    const [focused, setFocused] = useState(null);
    const cancelHasFace = showCancel && focused === 'cancel';

    const action = (kind, key, label, onClick, paper, extra = {}) => React.createElement('button', {
        type: 'button',
        className: `cx-dialog-action cx-dialog-action--${kind}${paper ? ' is-paper' : ''}${kind === 'confirm' && pending ? ' is-pending' : ''}`,
        onClick,
        onFocus: () => setFocused(kind),
        onBlur: () => setFocused(current => current === kind ? null : current),
        ...extra
    },
        React.createElement(kit.Keycap, { value: key, size: 'sm' }),
        React.createElement('span', { className: 'cx-dialog-action-label' }, label)
    );

    return React.createElement('div', { className: 'cx-dialog-actions' },
        showCancel ? action('cancel', 'ESC', cancelLabel, onCancel, cancelHasFace) : null,
        action('confirm', 'ENTER', confirmLabel, onConfirm, !cancelHasFace, {
            'data-autofocus': autofocusConfirm ? 'true' : undefined,
            'aria-busy': pending ? 'true' : undefined
        })
    );
}

function DialogFailure({ message }) {
    if (!message) return null;
    return React.createElement('p', { className: 'cx-dialog-failure', role: 'alert' }, message);
}

function contextFailureMessage(response) {
    if (response?.error === 'invalid_values') return 'Some values were not accepted. Check the fields and try again.';
    return 'Could not submit. Try again.';
}

function DialogClearButton({ onClick, label, disabled }) {
    return React.createElement('button', {
        type: 'button',
        className: 'cx-dialog-clear',
        disabled,
        'aria-label': `Clear ${label}`,
        onMouseDown: (event) => event.preventDefault(),
        onClick: (event) => {
            event.stopPropagation();
            if (!disabled) onClick();
        }
    });
}

// ============================================================================
// ALERT DIALOG COMPONENT
// ============================================================================

function AlertDialog({ open, session, header, content, centered, cancel, overflow, size, labels, style, onClose }) {
    const confirmLabel = labels?.confirm || 'CONFIRM';
    const cancelLabel = labels?.cancel || 'CANCEL';
    const dialogRef = useRef(null);
    const scrollRef = useRef(null);
    const pendingRef = useRef(false);
    const [pending, setPending] = useState(false);
    const [failure, setFailure] = useState('');
    const present = useDialogPresence(open);
    const edges = useDialogScrollEdges(scrollRef, `${present}:${session}:${content}`);
    const sizeClass = DIALOG_SIZES.includes(size) ? ` cx-dialog--${size}` : '';

    useEffect(() => {
        pendingRef.current = false;
        setPending(false);
        setFailure('');
    }, [open, session]);

    const handleCancel = useCallback(() => {
        if (pendingRef.current) return;
        if (cancel) onClose('cancel', session);
    }, [cancel, onClose, session]);

    const handleConfirm = useCallback(async () => {
        if (pendingRef.current) return;
        pendingRef.current = true;
        setPending(true);
        setFailure('');
        const response = await onClose('confirm', session);
        pendingRef.current = false;
        setPending(false);
        if (response && response.ok !== true && response.error !== 'aborted') setFailure('Could not confirm. Try again.');
    }, [onClose, session]);

    useModalFocus(open, dialogRef, cancel ? handleCancel : null, session);

    if (!present) return null;
    const kit = window.CortexKit;

    const handleKeyDown = (event) => {
        if (event.defaultPrevented) return;
        const scroller = scrollRef.current;
        if (event.key === 'Enter' && event.target === event.currentTarget) {
            event.preventDefault();
            void handleConfirm();
        } else if (scroller && ['ArrowDown', 'ArrowUp', 'PageDown', 'PageUp'].includes(event.key) && event.target !== scroller) {
            // Long copy stays readable from the keyboard while focus rests on an action.
            event.preventDefault();
            const page = Math.max(40, scroller.clientHeight - 48);
            const delta = { ArrowDown: 48, ArrowUp: -48, PageDown: page, PageUp: -page }[event.key];
            scroller.scrollBy({ top: delta, behavior: 'smooth' });
        }
    };

    return React.createElement('div', {
        className: `cx-dialog-layer${open ? '' : ' is-leaving'}`,
        onMouseDown: handleCancel
    },
        React.createElement('div', {
            ref: dialogRef,
            className: `cx-dialog cx-dialog--alert${centered ? ' is-centered' : ''}${overflow ? ' is-overflow' : ''}${sizeClass}`,
            role: 'dialog',
            'aria-modal': true,
            'aria-labelledby': header ? 'cortex-alert-title' : undefined,
            'aria-label': header ? undefined : 'Confirmation',
            'aria-describedby': content ? 'cortex-alert-content' : undefined,
            tabIndex: -1,
            style: normalizeAlertStyle(style),
            onMouseDown: stopDialogEvent,
            onClick: stopDialogEvent,
            onContextMenu: (event) => event.preventDefault(),
            onKeyDown: handleKeyDown
        },
            header ? React.createElement('div', { className: 'cx-dialog-head' },
                React.createElement(kit.SlipHeader, { id: 'cortex-alert-title', title: header })
            ) : null,
            content ? React.createElement('div', {
                ref: scrollRef,
                className: `cx-dialog-scroll cx-scroll${edges}`
            }, React.createElement(DialogCopy, { id: 'cortex-alert-content', text: content })) : null,
            React.createElement(DialogFailure, { message: failure }),
            React.createElement(DialogActions, {
                confirmLabel,
                cancelLabel,
                showCancel: cancel,
                onConfirm: () => void handleConfirm(),
                onCancel: handleCancel,
                pending,
                autofocusConfirm: true
            })
        )
    );
}

// ============================================================================
// CONTEXT MENU FIELD CONTROLS
// ============================================================================

function ContextMenuCheckbox({ field, value, onChange, inputId, describedBy, descriptionId }) {
    const kit = window.CortexKit;
    const checked = value === true;
    const disabled = field.disabled === true;
    return React.createElement('button', {
        type: 'button',
        id: inputId,
        className: `cx-dialog-check${checked ? ' is-checked' : ''}${disabled ? ' is-disabled' : ''}`,
        role: 'checkbox',
        'aria-checked': checked,
        'aria-describedby': describedBy,
        disabled,
        onClick: () => { if (!disabled) onChange(field.name, !checked); }
    },
        React.createElement(kit.CheckMark, { checked }),
        React.createElement('span', { className: 'cx-dialog-check-text' },
            React.createElement('span', { className: 'cx-dialog-check-label' }, field.label),
            field.description
                ? React.createElement('span', { id: descriptionId, className: 'cx-dialog-hint' }, field.description)
                : null
        )
    );
}

function ContextMenuInput({ field, value, onChange, inputId, describedBy, invalid, autoFocus }) {
    const [revealed, setRevealed] = useState(false);
    const isPassword = field.inputType === 'password';
    const isNumber = field.inputType === 'number';
    const disabled = field.disabled === true;
    const text = value === undefined || value === null ? '' : String(value);
    const current = isNumber ? parseDialogNumber(text) : null;
    const atMin = disabled || (current !== null && field.min !== undefined && current <= field.min);
    const atMax = disabled || (current !== null && field.max !== undefined && current >= field.max);

    const step = (direction, multiplier = 1) => {
        if (disabled) return;
        onChange(field.name, stepDialogNumber(field, text, direction, multiplier));
    };

    const stepButton = (direction, isDisabled) => React.createElement('button', {
        type: 'button',
        className: `cx-dialog-step cx-dialog-step--${direction > 0 ? 'up' : 'down'}`,
        tabIndex: -1,
        disabled: isDisabled,
        'aria-label': `${direction > 0 ? 'Increase' : 'Decrease'} ${field.label}`,
        onMouseDown: (event) => event.preventDefault(),
        onClick: () => step(direction)
    });

    let inputType = field.inputType || 'text';
    if (isNumber || (isPassword && revealed)) inputType = 'text';

    return React.createElement('span', {
        className: `cx-dialog-well${invalid ? ' is-invalid' : ''}${isNumber ? ' is-number' : ''}${disabled ? ' is-disabled' : ''}`
    },
        React.createElement('input', {
            className: 'cx-dialog-input',
            id: inputId,
            type: inputType,
            inputMode: isNumber ? 'decimal' : undefined,
            placeholder: field.placeholder || '',
            value: text,
            maxLength: field.maxLength !== undefined ? Math.min(512, field.maxLength) : 512,
            disabled,
            autoComplete: 'off',
            spellCheck: false,
            required: field.required === true,
            'aria-required': field.required === true,
            'aria-invalid': invalid ? 'true' : undefined,
            'aria-describedby': describedBy,
            'data-autofocus': autoFocus && !disabled ? 'true' : undefined,
            onChange: (event) => { if (!disabled) onChange(field.name, event.target.value); },
            onKeyDown: isNumber ? (event) => {
                if (event.key !== 'ArrowUp' && event.key !== 'ArrowDown') return;
                event.preventDefault();
                step(event.key === 'ArrowUp' ? 1 : -1, event.shiftKey ? 10 : 1);
            } : undefined
        }),
        isPassword ? React.createElement('button', {
            type: 'button',
            className: 'cx-dialog-reveal',
            disabled,
            'aria-pressed': revealed,
            'aria-label': revealed ? `Hide ${field.label}` : `Show ${field.label}`,
            onMouseDown: (event) => event.preventDefault(),
            onClick: () => { if (!disabled) setRevealed(shown => !shown); }
        }, revealed ? 'Hide' : 'Show') : null,
        isNumber ? React.createElement('span', { className: 'cx-dialog-stepper' },
            stepButton(-1, atMin),
            stepButton(1, atMax)
        ) : null
    );
}

function ContextMenuTextarea({ field, value, onChange, inputId, describedBy, invalid, autoFocus }) {
    const areaRef = useRef(null);
    const disabled = field.disabled === true;
    const text = value === undefined || value === null ? '' : String(value);
    const minRows = Number.isInteger(field.min) && field.min >= 1 ? Math.min(field.min, 20) : 3;
    const maxRows = Number.isInteger(field.max) && field.max >= minRows ? Math.min(field.max, 24) : Math.max(minRows, 8);

    useEffect(() => {
        const element = areaRef.current;
        if (!element || !field.autosize) return;
        element.style.height = 'auto';
        const lineHeight = parseFloat(window.getComputedStyle(element).lineHeight) || 22;
        const pad = 20;
        const minH = minRows * lineHeight + pad;
        const maxH = maxRows * lineHeight + pad;
        const clamped = Math.max(minH, Math.min(maxH, element.scrollHeight));
        element.style.height = `${clamped}px`;
    }, [field.autosize, maxRows, minRows, text]);

    return React.createElement('span', {
        className: `cx-dialog-well is-textarea${invalid ? ' is-invalid' : ''}${disabled ? ' is-disabled' : ''}`
    },
        React.createElement('textarea', {
            ref: areaRef,
            className: 'cx-dialog-textarea cx-scroll',
            id: inputId,
            rows: minRows,
            placeholder: field.placeholder || '',
            value: text,
            maxLength: field.maxLength !== undefined ? Math.min(DIALOG_MAX_TEXTAREA, field.maxLength) : DIALOG_MAX_TEXTAREA,
            disabled,
            spellCheck: false,
            required: field.required === true,
            'aria-required': field.required === true,
            'aria-invalid': invalid ? 'true' : undefined,
            'aria-describedby': describedBy,
            'data-autofocus': autoFocus && !disabled ? 'true' : undefined,
            onChange: (event) => { if (!disabled) onChange(field.name, event.target.value); }
        })
    );
}

function ContextMenuSlider({ field, value, onChange, inputId, labelId, describedBy }) {
    const trackRef = useRef(null);
    const disabled = field.disabled === true;
    const min = field.min !== undefined ? field.min : 0;
    const max = field.max !== undefined && field.max > min ? field.max : Math.max(min + 1, 100);
    const step = field.step !== undefined && field.step > 0 ? field.step : 1;
    const current = typeof value === 'number' && Number.isFinite(value)
        ? Math.max(min, Math.min(max, value))
        : min;
    const pct = max > min ? Math.max(0, Math.min(1, (current - min) / (max - min))) : 0;

    const commit = useCallback((raw) => {
        if (disabled) return;
        const snapped = min + Math.round((raw - min) / step) * step;
        const clamped = Math.max(min, Math.min(max, snapped));
        const clean = Number(clamped.toFixed(6));
        onChange(field.name, clean);
    }, [disabled, field.name, max, min, onChange, step]);

    const updateFromClientX = useCallback((clientX) => {
        const track = trackRef.current;
        if (!track || disabled) return;
        const rect = track.getBoundingClientRect();
        if (rect.width <= 0) return;
        const ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
        commit(min + ratio * (max - min));
    }, [commit, disabled, max, min]);

    const handlePointerDown = (event) => {
        if (disabled || event.button !== 0) return;
        event.preventDefault();
        event.currentTarget.focus?.({ preventScroll: true });
        event.currentTarget.setPointerCapture?.(event.pointerId);
        updateFromClientX(event.clientX);
    };

    const handlePointerMove = (event) => {
        if (disabled || !event.currentTarget.hasPointerCapture?.(event.pointerId)) return;
        updateFromClientX(event.clientX);
    };

    const handleKeyDown = (event) => {
        if (disabled) return;
        const mult = event.shiftKey ? 10 : 1;
        if (event.key === 'ArrowRight' || event.key === 'ArrowUp') {
            event.preventDefault();
            commit(current + step * mult);
        } else if (event.key === 'ArrowLeft' || event.key === 'ArrowDown') {
            event.preventDefault();
            commit(current - step * mult);
        } else if (event.key === 'PageUp') {
            event.preventDefault();
            commit(current + step * 10);
        } else if (event.key === 'PageDown') {
            event.preventDefault();
            commit(current - step * 10);
        } else if (event.key === 'Home') {
            event.preventDefault();
            commit(min);
        } else if (event.key === 'End') {
            event.preventDefault();
            commit(max);
        }
    };

    return React.createElement('div', { className: `cx-dialog-slider${disabled ? ' is-disabled' : ''}` },
        React.createElement('div', { className: 'cx-dialog-slider-row' },
            React.createElement('div', {
                ref: trackRef,
                id: inputId,
                className: 'cx-dialog-slider-hit',
                role: 'slider',
                tabIndex: disabled ? -1 : 0,
                'aria-labelledby': labelId,
                'aria-describedby': describedBy,
                'aria-valuemin': min,
                'aria-valuemax': max,
                'aria-valuenow': current,
                'aria-disabled': disabled ? 'true' : undefined,
                onPointerDown: handlePointerDown,
                onPointerMove: handlePointerMove,
                onKeyDown: handleKeyDown
            },
                React.createElement('span', { className: 'cx-dialog-slider-track', 'aria-hidden': 'true' },
                    React.createElement('i', { className: 'cx-dialog-slider-fill', style: { transform: `scaleX(${pct})` } })
                ),
                React.createElement('span', {
                    className: 'cx-dialog-slider-thumb',
                    'aria-hidden': 'true',
                    style: { left: `${pct * 100}%` }
                })
            ),
            React.createElement('output', {
                className: 'cx-dialog-slider-readout',
                htmlFor: inputId
            }, formatDialogNumber(current))
        ),
        React.createElement('div', { className: 'cx-dialog-slider-bounds', 'aria-hidden': 'true' },
            React.createElement('span', null, formatDialogNumber(min)),
            React.createElement('span', null, formatDialogNumber(max))
        )
    );
}

function ContextMenuSearchSelect({ field, value, onChange, inputId, labelId, describedBy, invalid }) {
    const kit = window.CortexKit;
    const disabled = field.disabled === true;
    const triggerRef = useRef(null);
    const menuRef = useRef(null);
    const searchRef = useRef(null);
    const optionRefs = useRef([]);
    const [open, setOpen] = useState(false);
    const [query, setQuery] = useState('');
    const [activeIndex, setActiveIndex] = useState(0);
    const [menuStyle, setMenuStyle] = useState({});

    const options = Array.isArray(field.options) ? field.options : [];
    const selectedOption = options.find(option => Object.is(contextOptionValue(option), value));
    const hasValue = selectedOption !== undefined;
    const selectedLabel = hasValue ? kit.optionLabel(selectedOption) : (field.placeholder || 'Select');
    const filtered = React.useMemo(() => {
        const needle = query.trim().toLowerCase();
        if (!needle) return options;
        return options.filter(option => kit.optionLabel(option).toLowerCase().includes(needle)
            || String(contextOptionValue(option)).toLowerCase().includes(needle));
    }, [kit, options, query]);

    const place = useCallback(() => {
        setMenuStyle(computePopoverPlacement(triggerRef.current, 200));
    }, []);

    const close = useCallback((restore) => {
        setOpen(false);
        setQuery('');
        if (restore) window.requestAnimationFrame(() => triggerRef.current?.focus({ preventScroll: true }));
    }, []);

    useEffect(() => {
        if (!open) return undefined;
        place();
        window.requestAnimationFrame(() => searchRef.current?.focus({ preventScroll: true }));
        const outside = event => {
            if (triggerRef.current?.contains(event.target) || menuRef.current?.contains(event.target)) return;
            close(false);
        };
        document.addEventListener('mousedown', outside);
        window.addEventListener('resize', place);
        window.addEventListener('scroll', place, true);
        return () => {
            document.removeEventListener('mousedown', outside);
            window.removeEventListener('resize', place);
            window.removeEventListener('scroll', place, true);
        };
    }, [close, open, place]);

    useEffect(() => {
        setActiveIndex(0);
    }, [query]);

    const choose = (option) => {
        if (!option) return;
        onChange(field.name, contextOptionValue(option));
        close(true);
    };

    const handlePopoverKeyDown = (event) => {
        if (event.key === 'Escape') {
            event.preventDefault();
            event.stopPropagation();
            close(true);
        } else if (event.key === 'ArrowDown' && filtered.length) {
            event.preventDefault();
            setActiveIndex(prev => (prev + 1) % filtered.length);
        } else if (event.key === 'ArrowUp' && filtered.length) {
            event.preventDefault();
            setActiveIndex(prev => (prev - 1 + filtered.length) % filtered.length);
        } else if (event.key === 'Enter' && filtered.length) {
            event.preventDefault();
            event.stopPropagation();
            choose(filtered[Math.min(activeIndex, filtered.length - 1)]);
        } else if (event.key === 'Tab') {
            close(false);
        }
    };

    const popover = open ? ReactDOM.createPortal(React.createElement('div', {
        ref: menuRef,
        className: 'cx-dropdown-menu cx-dialog-popover',
        style: menuStyle,
        onMouseDown: stopDialogEvent,
        onKeyDown: handlePopoverKeyDown
    },
        React.createElement('div', { className: 'cx-dialog-popover-head' },
            React.createElement('input', {
                ref: searchRef,
                type: 'text',
                className: 'cx-dialog-popover-search',
                placeholder: 'Filter options...',
                value: query,
                autoComplete: 'off',
                spellCheck: false,
                'data-cx-no-submit': 'true',
                'aria-label': `Filter ${field.label}`,
                onChange: (event) => setQuery(event.target.value)
            })
        ),
        React.createElement('div', { className: 'cx-dialog-popover-list cx-scroll', role: 'listbox', 'aria-labelledby': labelId },
            filtered.length ? filtered.map((option, idx) => {
                const optVal = contextOptionValue(option);
                const selected = Object.is(optVal, value);
                return React.createElement('button', {
                    key: `${String(optVal)}-${idx}`,
                    ref: el => { optionRefs.current[idx] = el; },
                    type: 'button',
                    role: 'option',
                    'aria-selected': selected,
                    className: `cx-dropdown-option${selected ? ' is-selected' : ''}${idx === activeIndex ? ' is-active' : ''}`,
                    onMouseMove: () => { if (activeIndex !== idx) setActiveIndex(idx); },
                    onClick: () => choose(option)
                }, React.createElement('span', null, kit.optionLabel(option)));
            }) : React.createElement('div', { className: 'cx-dialog-popover-empty' }, 'No matches')
        )
    ), document.body) : null;

    return React.createElement('div', { className: `cx-dialog-select-row${invalid ? ' is-invalid' : ''}` },
        React.createElement('button', {
            ref: triggerRef,
            id: inputId,
            type: 'button',
            className: `cx-dropdown-trigger${open ? ' is-open' : ''}${!hasValue ? ' is-placeholder' : ''}`,
            role: 'combobox',
            'aria-labelledby': labelId,
            'aria-describedby': describedBy,
            'aria-haspopup': 'listbox',
            'aria-expanded': open,
            disabled: disabled || options.length === 0,
            onClick: () => { if (!disabled) setOpen(was => !was); },
            onKeyDown: (event) => {
                if ((event.key === 'ArrowDown' || event.key === 'ArrowUp') && !open && !disabled) {
                    event.preventDefault();
                    setOpen(true);
                }
            }
        },
            React.createElement('span', { className: 'cx-dropdown-value' }, selectedLabel),
            React.createElement('span', { className: 'cx-dropdown-caret', 'aria-hidden': 'true' })
        ),
        field.clearable && hasValue && !disabled
            ? React.createElement(DialogClearButton, { label: field.label, onClick: () => onChange(field.name, undefined) })
            : null,
        popover
    );
}

function ContextMenuMultiSelect({ field, value, onChange, inputId, labelId, describedBy, invalid }) {
    const kit = window.CortexKit;
    const disabled = field.disabled === true;
    const triggerRef = useRef(null);
    const menuRef = useRef(null);
    const searchRef = useRef(null);
    const [open, setOpen] = useState(false);
    const [query, setQuery] = useState('');
    const [activeIndex, setActiveIndex] = useState(0);
    const [menuStyle, setMenuStyle] = useState({});

    const options = Array.isArray(field.options) ? field.options : [];
    const selected = Array.isArray(value) ? value : [];
    const atLimit = field.maxSelectedValues !== undefined && selected.length >= field.maxSelectedValues;

    const filtered = React.useMemo(() => {
        const needle = query.trim().toLowerCase();
        if (!needle) return options;
        return options.filter(option => kit.optionLabel(option).toLowerCase().includes(needle)
            || String(contextOptionValue(option)).toLowerCase().includes(needle));
    }, [kit, options, query]);

    const place = useCallback(() => {
        setMenuStyle(computePopoverPlacement(triggerRef.current, 210));
    }, []);

    const close = useCallback((restore) => {
        setOpen(false);
        setQuery('');
        if (restore) window.requestAnimationFrame(() => triggerRef.current?.focus({ preventScroll: true }));
    }, []);

    useEffect(() => {
        if (!open) return undefined;
        place();
        if (field.searchable) {
            window.requestAnimationFrame(() => searchRef.current?.focus({ preventScroll: true }));
        }
        const outside = event => {
            if (triggerRef.current?.contains(event.target) || menuRef.current?.contains(event.target)) return;
            close(false);
        };
        document.addEventListener('mousedown', outside);
        window.addEventListener('resize', place);
        window.addEventListener('scroll', place, true);
        return () => {
            document.removeEventListener('mousedown', outside);
            window.removeEventListener('resize', place);
            window.removeEventListener('scroll', place, true);
        };
    }, [close, field.searchable, open, place]);

    useEffect(() => {
        setActiveIndex(0);
    }, [query]);

    const toggleOption = (option) => {
        if (disabled) return;
        const optVal = contextOptionValue(option);
        const exists = selected.some(item => Object.is(item, optVal));
        if (exists) {
            onChange(field.name, selected.filter(item => !Object.is(item, optVal)));
        } else if (!atLimit) {
            onChange(field.name, [...selected, optVal]);
        }
    };

    const removeValue = (targetVal) => {
        if (disabled) return;
        onChange(field.name, selected.filter(item => !Object.is(item, targetVal)));
    };

    const labelFor = (val) => {
        const found = options.find(option => Object.is(contextOptionValue(option), val));
        return found !== undefined ? kit.optionLabel(found) : String(val);
    };

    const handlePopoverKeyDown = (event) => {
        if (event.key === 'Escape') {
            event.preventDefault();
            event.stopPropagation();
            close(true);
        } else if (event.key === 'ArrowDown' && filtered.length) {
            event.preventDefault();
            setActiveIndex(prev => (prev + 1) % filtered.length);
        } else if (event.key === 'ArrowUp' && filtered.length) {
            event.preventDefault();
            setActiveIndex(prev => (prev - 1 + filtered.length) % filtered.length);
        } else if ((event.key === 'Enter' || (event.key === ' ' && !field.searchable)) && filtered.length) {
            event.preventDefault();
            event.stopPropagation();
            toggleOption(filtered[Math.min(activeIndex, filtered.length - 1)]);
        } else if (event.key === 'Tab') {
            close(false);
        }
    };

    const popover = open ? ReactDOM.createPortal(React.createElement('div', {
        ref: menuRef,
        className: 'cx-dropdown-menu cx-dialog-popover',
        style: menuStyle,
        onMouseDown: stopDialogEvent,
        onKeyDown: handlePopoverKeyDown
    },
        field.searchable ? React.createElement('div', { className: 'cx-dialog-popover-head' },
            React.createElement('input', {
                ref: searchRef,
                type: 'text',
                className: 'cx-dialog-popover-search',
                placeholder: 'Filter options...',
                value: query,
                autoComplete: 'off',
                spellCheck: false,
                'data-cx-no-submit': 'true',
                'aria-label': `Filter ${field.label}`,
                onChange: (event) => setQuery(event.target.value)
            })
        ) : null,
        React.createElement('div', {
            className: 'cx-dialog-popover-list cx-scroll',
            role: 'listbox',
            'aria-multiselectable': 'true',
            'aria-labelledby': labelId
        },
            filtered.length ? filtered.map((option, idx) => {
                const optVal = contextOptionValue(option);
                const isSelected = selected.some(item => Object.is(item, optVal));
                const optDisabled = !isSelected && atLimit;
                return React.createElement('button', {
                    key: `${String(optVal)}-${idx}`,
                    type: 'button',
                    role: 'option',
                    'aria-selected': isSelected,
                    disabled: optDisabled,
                    className: `cx-dropdown-option cx-dialog-multi-opt${isSelected ? ' is-chosen' : ''}${idx === activeIndex ? ' is-active' : ''}${optDisabled ? ' is-disabled' : ''}`,
                    onMouseMove: () => { if (activeIndex !== idx) setActiveIndex(idx); },
                    onClick: () => toggleOption(option)
                },
                    React.createElement(kit.CheckMark, { checked: isSelected }),
                    React.createElement('span', { className: 'cx-dialog-multi-opt-label' }, kit.optionLabel(option))
                );
            }) : React.createElement('div', { className: 'cx-dialog-popover-empty' }, 'No matches')
        )
    ), document.body) : null;

    return React.createElement('div', { className: `cx-dialog-multi${invalid ? ' is-invalid' : ''}${disabled ? ' is-disabled' : ''}` },
        React.createElement('div', {
            ref: triggerRef,
            id: inputId,
            className: `cx-dialog-multi-trigger${open ? ' is-open' : ''}`,
            role: 'combobox',
            tabIndex: disabled ? -1 : 0,
            'aria-labelledby': labelId,
            'aria-describedby': describedBy,
            'aria-haspopup': 'listbox',
            'aria-expanded': open,
            'aria-disabled': disabled ? 'true' : undefined,
            onClick: () => { if (!disabled && options.length) setOpen(was => !was); },
            onKeyDown: (event) => {
                if (disabled) return;
                if (event.key === 'Enter' || event.key === ' ' || event.key === 'ArrowDown') {
                    event.preventDefault();
                    event.stopPropagation();
                    setOpen(was => !was);
                } else if (event.key === 'Escape' && open) {
                    event.preventDefault();
                    event.stopPropagation();
                    close(true);
                }
            }
        },
            React.createElement('div', { className: 'cx-dialog-chips' },
                selected.length ? selected.map((val, idx) => React.createElement('span', {
                    key: `${String(val)}-${idx}`,
                    className: 'cx-dialog-chip'
                },
                    React.createElement('span', { className: 'cx-dialog-chip-text' }, labelFor(val)),
                    !disabled ? React.createElement('button', {
                        type: 'button',
                        className: 'cx-dialog-chip-remove',
                        tabIndex: -1,
                        'aria-label': `Remove ${labelFor(val)}`,
                        onMouseDown: (event) => event.preventDefault(),
                        onClick: (event) => {
                            event.stopPropagation();
                            removeValue(val);
                        }
                    }) : null
                )) : React.createElement('span', { className: 'cx-dialog-multi-placeholder' }, field.placeholder || 'Select options')
            ),
            React.createElement('span', { className: 'cx-dialog-multi-tools' },
                field.clearable && selected.length > 0 && !disabled
                    ? React.createElement(DialogClearButton, { label: field.label, onClick: () => onChange(field.name, []) })
                    : null,
                React.createElement('span', { className: 'cx-dropdown-caret', 'aria-hidden': 'true' })
            )
        ),
        popover
    );
}

function DialogCalendarPopover({ anchorRef, selectedStart, selectedEnd, isRange, minMs, maxMs, clearable, onSelectDay, onClear, onClose }) {
    const initialDate = new Date(selectedStart ?? selectedEnd ?? dialogTodayMs());
    const [viewYear, setViewYear] = useState(initialDate.getFullYear());
    const [viewMonth, setViewMonth] = useState(initialDate.getMonth());
    const [style, setStyle] = useState({});
    const popRef = useRef(null);

    const place = useCallback(() => {
        setStyle(computePopoverPlacement(anchorRef.current, 290, 292));
    }, [anchorRef]);

    useEffect(() => {
        place();
        const outside = event => {
            if (anchorRef.current?.contains(event.target) || popRef.current?.contains(event.target)) return;
            onClose(false);
        };
        const onKey = event => {
            if (event.key === 'Escape') {
                event.preventDefault();
                event.stopPropagation();
                onClose(true);
            }
        };
        document.addEventListener('mousedown', outside);
        document.addEventListener('keydown', onKey, true);
        window.addEventListener('resize', place);
        window.addEventListener('scroll', place, true);
        return () => {
            document.removeEventListener('mousedown', outside);
            document.removeEventListener('keydown', onKey, true);
            window.removeEventListener('resize', place);
            window.removeEventListener('scroll', place, true);
        };
    }, [anchorRef, onClose, place]);

    const shiftMonth = (delta) => {
        const next = new Date(viewYear, viewMonth + delta, 1);
        setViewYear(next.getFullYear());
        setViewMonth(next.getMonth());
    };
    const shiftYear = (delta) => {
        setViewYear(prev => Math.max(1900, Math.min(2199, prev + delta)));
    };

    const firstOfMonth = new Date(viewYear, viewMonth, 1);
    const startOffset = (firstOfMonth.getDay() + 6) % 7; // Monday = 0
    const gridStart = new Date(viewYear, viewMonth, 1 - startOffset);
    const today = dialogTodayMs();
    const cells = [];
    for (let i = 0; i < 42; i += 1) {
        const d = new Date(gridStart.getFullYear(), gridStart.getMonth(), gridStart.getDate() + i);
        const ms = d.getTime();
        const inMonth = d.getMonth() === viewMonth;
        const outOfBounds = (minMs !== null && ms < minMs) || (maxMs !== null && ms > maxMs);
        const isStart = selectedStart !== null && ms === selectedStart;
        const isEnd = isRange && selectedEnd !== null && ms === selectedEnd;
        const inBetween = isRange && selectedStart !== null && selectedEnd !== null && ms > selectedStart && ms < selectedEnd;
        cells.push({ day: d.getDate(), ms, inMonth, outOfBounds, isStart, isEnd, inBetween, isToday: ms === today });
    }
    const todayAllowed = (minMs === null || today >= minMs) && (maxMs === null || today <= maxMs);

    return ReactDOM.createPortal(React.createElement('div', {
        ref: popRef,
        className: 'cx-dropdown-menu cx-dialog-cal',
        style,
        onMouseDown: stopDialogEvent
    },
        React.createElement('div', { className: 'cx-dialog-cal-head' },
            React.createElement('button', { type: 'button', className: 'cx-dialog-cal-nav', 'aria-label': 'Previous year', onClick: () => shiftYear(-1) }, '«'),
            React.createElement('button', { type: 'button', className: 'cx-dialog-cal-nav', 'aria-label': 'Previous month', onClick: () => shiftMonth(-1) }, '‹'),
            React.createElement('span', { className: 'cx-dialog-cal-title' }, `${DIALOG_MONTHS[viewMonth]} ${viewYear}`),
            React.createElement('button', { type: 'button', className: 'cx-dialog-cal-nav', 'aria-label': 'Next month', onClick: () => shiftMonth(1) }, '›'),
            React.createElement('button', { type: 'button', className: 'cx-dialog-cal-nav', 'aria-label': 'Next year', onClick: () => shiftYear(1) }, '»')
        ),
        React.createElement('div', { className: 'cx-dialog-cal-weekdays', 'aria-hidden': 'true' },
            DIALOG_WEEKDAYS.map(day => React.createElement('span', { key: day }, day))
        ),
        React.createElement('div', { className: 'cx-dialog-cal-grid' },
            cells.map(cell => React.createElement('button', {
                key: cell.ms,
                type: 'button',
                disabled: cell.outOfBounds,
                className: `cx-dialog-cal-day${!cell.inMonth ? ' is-out' : ''}${cell.isStart || cell.isEnd ? ' is-selected' : ''}${cell.inBetween ? ' is-range' : ''}${cell.isToday ? ' is-today' : ''}`,
                onClick: () => onSelectDay(cell.ms)
            }, cell.day))
        ),
        React.createElement('div', { className: 'cx-dialog-cal-foot' },
            todayAllowed ? React.createElement('button', {
                type: 'button',
                className: 'cx-dialog-cal-btn',
                onClick: () => onSelectDay(today)
            }, 'TODAY') : React.createElement('span', null),
            clearable ? React.createElement('button', {
                type: 'button',
                className: 'cx-dialog-cal-btn',
                onClick: onClear
            }, 'CLEAR') : null
        )
    ), document.body);
}

function ContextMenuDate({ field, value, onChange, inputId, describedBy, invalid }) {
    const disabled = field.disabled === true;
    const isRange = field.type === 'date-range';
    const format = field.format || 'DD/MM/YYYY';
    const anchorRef = useRef(null);
    const [open, setOpen] = useState(false);
    const [pickingEnd, setPickingEnd] = useState(false);
    const [startDraft, setStartDraft] = useState(null);
    const [endDraft, setEndDraft] = useState(null);

    const minMs = field.min !== undefined ? parseDialogDate(field.min, format) : null;
    const maxMs = field.max !== undefined ? parseDialogDate(field.max, format) : null;

    const toText = (val) => {
        if (val === undefined || val === null || val === '') return '';
        if (typeof val === 'number' && Number.isFinite(val)) return formatDialogDate(val, format);
        return String(val);
    };

    const startVal = isRange ? (Array.isArray(value) ? value[0] : undefined) : value;
    const endVal = isRange ? (Array.isArray(value) ? value[1] : undefined) : undefined;
    const startMs = parseDialogDate(startVal, format);
    const endMs = isRange ? parseDialogDate(endVal, format) : null;

    const handleSelectDay = (ms) => {
        setStartDraft(null);
        setEndDraft(null);
        if (!isRange) {
            onChange(field.name, ms);
            setOpen(false);
            return;
        }
        if (!pickingEnd || startMs === null) {
            onChange(field.name, [ms, endMs !== null && endMs >= ms ? endMs : null]);
            setPickingEnd(true);
        } else {
            const pair = ms < startMs ? [ms, startMs] : [startMs, ms];
            onChange(field.name, pair);
            setPickingEnd(false);
            setOpen(false);
        }
    };

    const handleClear = () => {
        setStartDraft(null);
        setEndDraft(null);
        onChange(field.name, isRange ? [] : undefined);
        setPickingEnd(false);
        setOpen(false);
    };

    const startShown = startDraft !== null ? startDraft : toText(startVal);
    const endShown = endDraft !== null ? endDraft : toText(endVal);
    const hasAnyValue = isRange ? (startShown !== '' || endShown !== '') : startShown !== '';

    const calendarIcon = React.createElement('button', {
        type: 'button',
        className: `cx-dialog-cal-toggle${open ? ' is-open' : ''}`,
        disabled,
        'aria-label': `Open calendar for ${field.label}`,
        'aria-expanded': open,
        onMouseDown: (event) => event.preventDefault(),
        onClick: () => { if (!disabled) setOpen(was => !was); }
    },
        React.createElement('svg', { viewBox: '0 0 18 18', 'aria-hidden': 'true', focusable: 'false' },
            React.createElement('rect', { x: 2, y: 3.5, width: 14, height: 12.5, rx: 2, fill: 'none', stroke: 'currentColor', strokeWidth: 2 }),
            React.createElement('path', { d: 'M2 7.5h14M6 1.8v3M12 1.8v3', fill: 'none', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round' })
        )
    );

    return React.createElement('div', {
        ref: anchorRef,
        className: `cx-dialog-well cx-dialog-date${isRange ? ' is-range' : ''}${invalid ? ' is-invalid' : ''}${disabled ? ' is-disabled' : ''}`
    },
        React.createElement('input', {
            id: inputId,
            type: 'text',
            className: 'cx-dialog-input cx-dialog-date-input',
            placeholder: field.placeholder || format,
            value: startShown,
            disabled,
            autoComplete: 'off',
            spellCheck: false,
            'aria-invalid': invalid ? 'true' : undefined,
            'aria-describedby': describedBy,
            onChange: (event) => {
                if (disabled) return;
                const typed = event.target.value;
                setStartDraft(typed);
                const parsed = parseDialogDate(typed, format);
                const next = parsed !== null ? parsed : (typed === '' ? undefined : typed);
                if (isRange) onChange(field.name, [next ?? null, endVal ?? null]);
                else onChange(field.name, next);
            },
            onBlur: () => setStartDraft(null)
        }),
        isRange ? React.createElement('span', { className: 'cx-dialog-date-sep', 'aria-hidden': 'true' }, '→') : null,
        isRange ? React.createElement('input', {
            type: 'text',
            className: 'cx-dialog-input cx-dialog-date-input',
            placeholder: field.placeholder || format,
            value: endShown,
            disabled,
            autoComplete: 'off',
            spellCheck: false,
            'aria-label': `${field.label} end date`,
            'aria-invalid': invalid ? 'true' : undefined,
            'aria-describedby': describedBy,
            onChange: (event) => {
                if (disabled) return;
                const typed = event.target.value;
                setEndDraft(typed);
                const parsed = parseDialogDate(typed, format);
                const next = parsed !== null ? parsed : (typed === '' ? null : typed);
                onChange(field.name, [startVal ?? null, next]);
            },
            onBlur: () => setEndDraft(null)
        }) : null,
        field.clearable && hasAnyValue && !disabled
            ? React.createElement(DialogClearButton, { label: field.label, onClick: handleClear })
            : null,
        calendarIcon,
        open ? React.createElement(DialogCalendarPopover, {
            anchorRef,
            selectedStart: startMs,
            selectedEnd: endMs,
            isRange,
            minMs,
            maxMs,
            clearable: field.clearable === true,
            onSelectDay: handleSelectDay,
            onClear: handleClear,
            onClose: () => setOpen(false)
        }) : null
    );
}

function ContextMenuTime({ field, value, onChange, inputId, describedBy, invalid }) {
    const disabled = field.disabled === true;
    const is24 = field.format === '24';
    const [hourDraft, setHourDraft] = useState(null);
    const [minDraft, setMinDraft] = useState(null);
    const parsed = parseDialogTime(value);
    const hasValue = parsed !== null;
    const hours24 = hasValue ? parsed.hours : 0;
    const minutes = hasValue ? parsed.minutes : 0;
    const period = hours24 >= 12 ? 'PM' : 'AM';
    const displayHour = is24 ? hours24 : (hours24 % 12 || 12);
    const pad = n => String(n).padStart(2, '0');

    const commit = (h, m) => {
        if (disabled) return;
        const wrappedH = ((h % 24) + 24) % 24;
        const wrappedM = ((m % 60) + 60) % 60;
        onChange(field.name, { hours: wrappedH, minutes: wrappedM });
    };

    const setHourFromInput = (raw) => {
        const digits = raw.replace(/\D/g, '').slice(0, 2);
        setHourDraft(digits);
        if (!digits) return;
        let num = Number(digits);
        if (is24) {
            if (num <= 23) commit(num, minutes);
        } else {
            if (num === 0 && digits.length === 1) return;
            num = Math.max(1, Math.min(12, num));
            const h24 = period === 'PM' ? (num === 12 ? 12 : num + 12) : (num === 12 ? 0 : num);
            commit(h24, minutes);
        }
    };

    const setMinuteFromInput = (raw) => {
        const digits = raw.replace(/\D/g, '').slice(0, 2);
        setMinDraft(digits);
        if (!digits) return;
        const num = Math.min(59, Number(digits));
        commit(hours24, num);
    };

    const togglePeriod = (nextPeriod) => {
        if (disabled) return;
        setHourDraft(null);
        const base = hasValue ? hours24 : 0;
        const h12 = base % 12;
        const h24 = nextPeriod === 'PM' ? h12 + 12 : h12;
        commit(h24, minutes);
    };

    return React.createElement('div', {
        className: `cx-dialog-well cx-dialog-time${invalid ? ' is-invalid' : ''}${disabled ? ' is-disabled' : ''}`
    },
        React.createElement('div', { className: 'cx-dialog-time-fields' },
            React.createElement('input', {
                id: inputId,
                type: 'text',
                inputMode: 'numeric',
                className: 'cx-dialog-time-seg',
                placeholder: '--',
                value: hourDraft !== null ? hourDraft : (hasValue ? pad(displayHour) : ''),
                disabled,
                autoComplete: 'off',
                'aria-label': `${field.label} hours`,
                'aria-invalid': invalid ? 'true' : undefined,
                'aria-describedby': describedBy,
                onChange: (event) => setHourFromInput(event.target.value),
                onBlur: () => setHourDraft(null),
                onKeyDown: (event) => {
                    if (event.key === 'ArrowUp') { event.preventDefault(); setHourDraft(null); commit(hasValue ? hours24 + 1 : 12, minutes); }
                    else if (event.key === 'ArrowDown') { event.preventDefault(); setHourDraft(null); commit(hasValue ? hours24 - 1 : 11, minutes); }
                }
            }),
            React.createElement('span', { className: 'cx-dialog-time-colon', 'aria-hidden': 'true' }, ':'),
            React.createElement('input', {
                type: 'text',
                inputMode: 'numeric',
                className: 'cx-dialog-time-seg',
                placeholder: '--',
                value: minDraft !== null ? minDraft : (hasValue ? pad(minutes) : ''),
                disabled,
                autoComplete: 'off',
                'aria-label': `${field.label} minutes`,
                'aria-invalid': invalid ? 'true' : undefined,
                'aria-describedby': describedBy,
                onChange: (event) => setMinuteFromInput(event.target.value),
                onBlur: () => setMinDraft(null),
                onKeyDown: (event) => {
                    const step = event.shiftKey ? 5 : 1;
                    if (event.key === 'ArrowUp') { event.preventDefault(); setMinDraft(null); commit(hours24, hasValue ? minutes + step : 0); }
                    else if (event.key === 'ArrowDown') { event.preventDefault(); setMinDraft(null); commit(hours24, hasValue ? minutes - step : 55); }
                }
            })
        ),
        !is24 ? React.createElement('div', { className: 'cx-dialog-time-ampm', role: 'group', 'aria-label': 'AM or PM' },
            ['AM', 'PM'].map(tag => React.createElement('button', {
                key: tag,
                type: 'button',
                disabled,
                className: `cx-dialog-ampm-btn${hasValue && period === tag ? ' is-selected' : ''}`,
                'aria-pressed': hasValue && period === tag,
                onClick: () => togglePeriod(tag)
            }, tag))
        ) : null,
        field.clearable && (hasValue || hourDraft || minDraft) && !disabled
            ? React.createElement(DialogClearButton, {
                label: field.label,
                onClick: () => {
                    setHourDraft(null);
                    setMinDraft(null);
                    onChange(field.name, undefined);
                }
            })
            : null
    );
}

function ContextMenuColorChannel({ label, channelKey, value, max, display, disabled, onChange }) {
    const trackRef = useRef(null);
    const pct = max > 0 ? Math.max(0, Math.min(1, value / max)) : 0;

    const updateFromX = (clientX) => {
        const track = trackRef.current;
        if (!track || disabled) return;
        const rect = track.getBoundingClientRect();
        if (rect.width <= 0) return;
        const ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
        onChange(Math.round(ratio * max));
    };

    return React.createElement('div', { className: `cx-dialog-color-ch cx-dialog-color-ch--${channelKey}` },
        React.createElement('span', { className: 'cx-dialog-color-ch-label' }, label),
        React.createElement('div', {
            ref: trackRef,
            className: 'cx-dialog-slider-hit is-compact',
            role: 'slider',
            tabIndex: disabled ? -1 : 0,
            'aria-label': label,
            'aria-valuemin': 0,
            'aria-valuemax': max,
            'aria-valuenow': value,
            'aria-disabled': disabled ? 'true' : undefined,
            onPointerDown: (event) => {
                if (disabled || event.button !== 0) return;
                event.preventDefault();
                event.currentTarget.setPointerCapture?.(event.pointerId);
                updateFromX(event.clientX);
            },
            onPointerMove: (event) => {
                if (disabled || !event.currentTarget.hasPointerCapture?.(event.pointerId)) return;
                updateFromX(event.clientX);
            },
            onKeyDown: (event) => {
                if (disabled) return;
                const step = event.shiftKey ? 10 : 1;
                if (event.key === 'ArrowRight' || event.key === 'ArrowUp') { event.preventDefault(); onChange(Math.min(max, value + step)); }
                else if (event.key === 'ArrowLeft' || event.key === 'ArrowDown') { event.preventDefault(); onChange(Math.max(0, value - step)); }
                else if (event.key === 'Home') { event.preventDefault(); onChange(0); }
                else if (event.key === 'End') { event.preventDefault(); onChange(max); }
            }
        },
            React.createElement('span', { className: 'cx-dialog-slider-track', 'aria-hidden': 'true' },
                React.createElement('i', { className: 'cx-dialog-slider-fill', style: { transform: `scaleX(${pct})` } })
            ),
            React.createElement('span', { className: 'cx-dialog-slider-thumb', 'aria-hidden': 'true', style: { left: `${pct * 100}%` } })
        ),
        React.createElement('span', { className: 'cx-dialog-color-ch-val' }, display)
    );
}

function ContextMenuColor({ field, value, onChange, inputId, describedBy, invalid }) {
    const disabled = field.disabled === true;
    const format = field.format || 'hex';
    const hasAlpha = format === 'hexa' || format === 'rgba' || format === 'hsla';
    const [mixOpen, setMixOpen] = useState(false);
    const text = value === undefined || value === null ? '' : String(value);
    const parsed = parseDialogColor(text) || { r: 143, g: 203, b: 191, a: 1 };
    const previewColor = parseDialogColor(text) ? formatDialogColor(parsed, 'rgba') : 'transparent';

    const commitRgba = (next) => {
        if (disabled) return;
        onChange(field.name, formatDialogColor(next, format));
    };

    const pickPreset = (hex) => {
        if (disabled) return;
        const p = parseDialogColor(hex);
        if (p) onChange(field.name, formatDialogColor({ ...p, a: parsed.a }, format));
    };

    return React.createElement('div', { className: `cx-dialog-color${disabled ? ' is-disabled' : ''}` },
        React.createElement('span', {
            className: `cx-dialog-well cx-dialog-color-well${invalid ? ' is-invalid' : ''}${disabled ? ' is-disabled' : ''}`
        },
            React.createElement('span', {
                className: 'cx-dialog-color-preview',
                'aria-hidden': 'true',
                style: { '--cx-swatch': previewColor }
            }),
            React.createElement('input', {
                id: inputId,
                type: 'text',
                className: 'cx-dialog-input cx-dialog-color-input',
                placeholder: field.placeholder || formatDialogColor({ r: 143, g: 203, b: 191, a: 1 }, format),
                value: text,
                maxLength: 64,
                disabled,
                autoComplete: 'off',
                spellCheck: false,
                'aria-invalid': invalid ? 'true' : undefined,
                'aria-describedby': describedBy,
                onChange: (event) => { if (!disabled) onChange(field.name, event.target.value); },
                onBlur: () => {
                    const p = parseDialogColor(text);
                    if (p && !disabled) onChange(field.name, formatDialogColor(p, format));
                }
            }),
            React.createElement('button', {
                type: 'button',
                className: 'cx-dialog-reveal',
                disabled,
                'aria-pressed': mixOpen,
                onMouseDown: (event) => event.preventDefault(),
                onClick: () => { if (!disabled) setMixOpen(shown => !shown); }
            }, mixOpen ? 'Done' : 'Mix')
        ),
        React.createElement('div', { className: 'cx-dialog-swatches', role: 'group', 'aria-label': `${field.label} presets` },
            DIALOG_COLOR_PRESETS.map(preset => {
                const presetRgba = parseDialogColor(preset.hex);
                const selected = Boolean(parseDialogColor(text)) && presetRgba
                    && presetRgba.r === parsed.r && presetRgba.g === parsed.g && presetRgba.b === parsed.b;
                return React.createElement('button', {
                    key: preset.hex,
                    type: 'button',
                    disabled,
                    className: `cx-dialog-swatch${selected ? ' is-selected' : ''}`,
                    title: preset.label,
                    'aria-label': preset.label,
                    'aria-pressed': selected,
                    style: { '--cx-swatch': preset.hex },
                    onClick: () => pickPreset(preset.hex)
                });
            })
        ),
        mixOpen && !disabled ? React.createElement('div', { className: 'cx-dialog-color-mix' },
            React.createElement(ContextMenuColorChannel, {
                label: 'R', channelKey: 'r', value: parsed.r, max: 255, display: String(parsed.r), disabled,
                onChange: r => commitRgba({ ...parsed, r })
            }),
            React.createElement(ContextMenuColorChannel, {
                label: 'G', channelKey: 'g', value: parsed.g, max: 255, display: String(parsed.g), disabled,
                onChange: g => commitRgba({ ...parsed, g })
            }),
            React.createElement(ContextMenuColorChannel, {
                label: 'B', channelKey: 'b', value: parsed.b, max: 255, display: String(parsed.b), disabled,
                onChange: b => commitRgba({ ...parsed, b })
            }),
            hasAlpha ? React.createElement(ContextMenuColorChannel, {
                label: 'A', channelKey: 'a', value: Math.round(parsed.a * 100), max: 100, display: `${Math.round(parsed.a * 100)}%`, disabled,
                onChange: alphaPct => commitRgba({ ...parsed, a: alphaPct / 100 })
            }) : null
        ) : null
    );
}

// ============================================================================
// CONTEXT MENU FIELD ROUTER & DIALOG COMPONENT
// ============================================================================

function ContextMenuField({ field, index, value, error, onChange, autoFocus }) {
    const kit = window.CortexKit;
    const inputId = `cortex-context-field-${index}`;
    const labelId = `${inputId}-label`;
    const descriptionId = `${inputId}-description`;
    const errorId = `${inputId}-error`;
    const describedBy = [field.description ? descriptionId : null, error ? errorId : null].filter(Boolean).join(' ') || undefined;
    const invalid = Boolean(error);
    const errorNode = error ? React.createElement('p', { id: errorId, className: 'cx-dialog-error' }, error) : null;

    if (field.type === 'checkbox') {
        return React.createElement('div', { className: 'cx-dialog-field cx-dialog-field--check' },
            React.createElement(ContextMenuCheckbox, { field, value, onChange, inputId, describedBy, descriptionId }),
            errorNode
        );
    }

    const range = describeDialogRange(field, value);
    let control = null;
    if (field.type === 'select') {
        if (field.searchable) {
            control = React.createElement(ContextMenuSearchSelect, { field, value, onChange, inputId, labelId, describedBy, invalid });
        } else {
            const hasSelection = (Array.isArray(field.options) ? field.options : [])
                .some(option => Object.is(contextOptionValue(option), value));
            const dropdown = React.createElement(kit.Dropdown, {
                id: inputId,
                options: field.options,
                value,
                label: field.label,
                labelledBy: labelId,
                describedBy,
                disabled: field.disabled === true,
                placeholder: field.placeholder || 'Select',
                scope: 'cx-dialog-menu',
                onChange: (next) => onChange(field.name, next)
            });
            control = field.clearable && hasSelection && !field.disabled
                ? React.createElement('div', { className: 'cx-dialog-select-row' },
                    dropdown,
                    React.createElement(DialogClearButton, { label: field.label, onClick: () => onChange(field.name, undefined) })
                )
                : dropdown;
        }
    } else if (field.type === 'multi-select') {
        control = React.createElement(ContextMenuMultiSelect, { field, value, onChange, inputId, labelId, describedBy, invalid });
    } else if (field.type === 'textarea') {
        control = React.createElement(ContextMenuTextarea, { field, value, onChange, inputId, describedBy, invalid, autoFocus });
    } else if (field.type === 'slider') {
        control = React.createElement(ContextMenuSlider, { field, value, onChange, inputId, labelId, describedBy });
    } else if (field.type === 'date' || field.type === 'date-range') {
        control = React.createElement(ContextMenuDate, { field, value, onChange, inputId, describedBy, invalid });
    } else if (field.type === 'time') {
        control = React.createElement(ContextMenuTime, { field, value, onChange, inputId, describedBy, invalid });
    } else if (field.type === 'color') {
        control = React.createElement(ContextMenuColor, { field, value, onChange, inputId, describedBy, invalid });
    } else {
        control = React.createElement(ContextMenuInput, { field, value, onChange, inputId, describedBy, invalid, autoFocus });
    }

    const unset = field.type === 'select'
        && !(Array.isArray(field.options) ? field.options : []).some(option => Object.is(contextOptionValue(option), value));
    return React.createElement('div', { className: `cx-dialog-field${invalid ? ' is-invalid' : ''}${unset ? ' is-unset' : ''}${field.disabled ? ' is-disabled' : ''}` },
        React.createElement('div', { className: 'cx-dialog-field-head' },
            React.createElement('label', { id: labelId, className: 'cx-dialog-label', htmlFor: inputId },
                React.createElement('span', { className: 'cx-dialog-label-text' }, field.label),
                field.required ? React.createElement('span', { className: 'cx-dialog-required', 'aria-hidden': 'true' }) : null,
                field.required ? React.createElement('span', { className: 'cortex-sr-only' }, ' (required)') : null
            ),
            range ? React.createElement('span', { className: 'cx-dialog-range', 'aria-hidden': 'true' }, range) : null
        ),
        field.description ? React.createElement('p', { id: descriptionId, className: 'cx-dialog-hint' }, field.description) : null,
        control,
        errorNode
    );
}

function focusContextField(dialog, index) {
    const element = dialog?.querySelector(`#cortex-context-field-${index}`);
    if (!element) return;
    focusElement(element);
    element.scrollIntoView?.({ block: 'nearest' });
}

function ContextMenu({ open, session, title, fields, values, labels, allowCancel, size, onClose }) {
    const [formValues, setFormValues] = useState({});
    const [attempted, setAttempted] = useState(false);
    const [pending, setPending] = useState(false);
    const [failure, setFailure] = useState('');
    const pendingRef = useRef(false);
    const dialogRef = useRef(null);
    const scrollRef = useRef(null);
    const confirmLabel = labels?.confirm || 'CONFIRM';
    const cancelLabel = labels?.cancel || 'CANCEL';
    const canCancel = allowCancel !== false;
    const sizeClass = DIALOG_SIZES.includes(size) ? ` cx-dialog--${size}` : '';
    const present = useDialogPresence(open);
    const list = React.useMemo(
        () => (Array.isArray(fields) ? fields : []).filter(field => isRecord(field) && isSafeObjectKey(field.name)),
        [fields]
    );

    useEffect(() => {
        if (open) {
            const nextValues = {};
            const sourceValues = isRecord(values) ? values : {};
            for (const field of fields || []) {
                if (!field || !isSafeObjectKey(field.name)) continue;
                const hasSource = Object.prototype.hasOwnProperty.call(sourceValues, field.name);
                const sourceValue = hasSource ? sourceValues[field.name] : undefined;

                if (field.type === 'checkbox') {
                    if (hasSource) nextValues[field.name] = sourceValue === true;
                } else if (field.type === 'select') {
                    if (hasSource) {
                        const matchedOption = field.options.find(option => {
                            const optionValue = isRecord(option) ? option.value : option;
                            return Object.is(optionValue, sourceValue);
                        });
                        nextValues[field.name] = matchedOption === undefined
                            ? ''
                            : (isRecord(matchedOption) ? matchedOption.value : matchedOption);
                    }
                } else if (field.type === 'multi-select') {
                    if (hasSource && Array.isArray(sourceValue)) {
                        nextValues[field.name] = sourceValue.filter(item =>
                            field.options.some(option => Object.is(contextOptionValue(option), item))
                        );
                    }
                } else if (field.type === 'slider') {
                    const min = field.min !== undefined ? field.min : 0;
                    const max = field.max !== undefined && field.max > min ? field.max : Math.max(min + 1, 100);
                    const raw = hasSource && typeof sourceValue === 'number' && Number.isFinite(sourceValue) ? sourceValue : min;
                    nextValues[field.name] = Math.max(min, Math.min(max, raw));
                } else if (field.type === 'date') {
                    if (hasSource) {
                        const ms = parseDialogDate(sourceValue, field.format);
                        nextValues[field.name] = ms !== null ? ms : String(normalizeScalarValue(sourceValue));
                    } else if (field.defaultToday) {
                        nextValues[field.name] = dialogTodayMs();
                    }
                } else if (field.type === 'date-range') {
                    if (hasSource && Array.isArray(sourceValue) && sourceValue.length === 2) {
                        const s = parseDialogDate(sourceValue[0], field.format);
                        const e = parseDialogDate(sourceValue[1], field.format);
                        nextValues[field.name] = [s !== null ? s : sourceValue[0], e !== null ? e : sourceValue[1]];
                    } else if (field.defaultToday) {
                        const today = dialogTodayMs();
                        nextValues[field.name] = [today, today];
                    }
                } else if (field.type === 'time') {
                    if (hasSource) {
                        const parsed = parseDialogTime(sourceValue);
                        if (parsed) nextValues[field.name] = parsed;
                    } else if (field.defaultToday) {
                        nextValues[field.name] = parseDialogTime(true);
                    }
                } else if (field.type === 'color') {
                    if (hasSource) {
                        const raw = String(normalizeScalarValue(sourceValue)).trim();
                        const parsed = parseDialogColor(raw);
                        nextValues[field.name] = parsed ? formatDialogColor(parsed, field.format || 'hex') : raw;
                    }
                } else if (hasSource) {
                    // Text fields travel as strings (the Lua result contract).
                    nextValues[field.name] = String(normalizeScalarValue(sourceValue));
                }
            }
            setFormValues(nextValues);
            setAttempted(false);
            setFailure('');
            pendingRef.current = false;
            setPending(false);
        }
    }, [fields, open, session, values]);

    const errors = React.useMemo(
        () => (attempted ? validateContextValues(list, formValues) : {}),
        [attempted, list, formValues]
    );
    const edges = useDialogScrollEdges(scrollRef, `${present}:${session}:${list.length}`);

    const handleChange = useCallback((name, value) => {
        setFormValues(prev => {
            if (value === undefined) {
                const next = { ...prev };
                delete next[name];
                return next;
            }
            return { ...prev, [name]: value };
        });
        setFailure('');
    }, []);

    const handleConfirm = useCallback(async () => {
        if (pendingRef.current) return;
        const found = validateContextValues(list, formValues);
        const firstInvalid = list.findIndex(field => Object.prototype.hasOwnProperty.call(found, field.name));
        if (firstInvalid >= 0) {
            setAttempted(true);
            focusContextField(dialogRef.current, firstInvalid);
            return;
        }
        pendingRef.current = true;
        setPending(true);
        setFailure('');
        const response = await onClose('confirm', contextResultValues(list, formValues), session);
        pendingRef.current = false;
        setPending(false);
        if (response && response.ok !== true && response.error !== 'aborted') setFailure(contextFailureMessage(response));
    }, [formValues, list, onClose, session]);

    const handleCancel = useCallback(() => {
        if (pendingRef.current || !canCancel) return;
        onClose('cancel', null, session);
    }, [canCancel, onClose, session]);

    useModalFocus(open, dialogRef, handleCancel, session);

    if (!present) return null;
    const kit = window.CortexKit;
    const firstTextIndex = list.findIndex(field => !field.disabled && (field.type === 'input' || field.type === 'text' || field.type === 'textarea'));
    const hasRequired = list.some(field => field.required && field.type !== 'checkbox');

    const handleKeyDown = (event) => {
        if (event.key !== 'Enter' || event.defaultPrevented || event.altKey || event.shiftKey) return;
        const target = event.target;
        if (target?.dataset?.cxNoSubmit === 'true') return;
        const fromEntry = target === event.currentTarget
            || target?.tagName === 'INPUT'
            || target?.getAttribute?.('role') === 'checkbox';
        if (!fromEntry && !event.ctrlKey) return;
        event.preventDefault();
        void handleConfirm();
    };

    const legend = hasRequired
        ? React.createElement('span', { className: 'cx-dialog-legend' },
            React.createElement('span', { className: 'cx-dialog-required', 'aria-hidden': 'true' }),
            'Required')
        : null;

    return React.createElement('div', {
        className: `cx-dialog-layer${open ? '' : ' is-leaving'}`,
        onMouseDown: handleCancel
    },
        React.createElement('div', {
            ref: dialogRef,
            className: `cx-dialog cx-dialog--form${sizeClass}`,
            role: 'dialog',
            'aria-modal': true,
            'aria-labelledby': title ? 'cortex-context-title' : undefined,
            'aria-label': title ? undefined : 'Context options',
            tabIndex: -1,
            onMouseDown: stopDialogEvent,
            onClick: stopDialogEvent,
            onKeyDown: handleKeyDown
        },
            title ? React.createElement('div', { className: 'cx-dialog-head' },
                React.createElement(kit.SlipHeader, { id: 'cortex-context-title', title, meta: legend })
            ) : null,
            list.length ? React.createElement('div', {
                ref: scrollRef,
                className: `cx-dialog-scroll cx-scroll${edges}`
            },
                React.createElement('div', { className: 'cx-dialog-form' },
                    list.map((field, index) => React.createElement(ContextMenuField, {
                        key: `${field.name}-${index}`,
                        field,
                        index,
                        value: formValues[field.name],
                        error: errors[field.name] || '',
                        onChange: handleChange,
                        autoFocus: index === firstTextIndex
                    }))
                )
            ) : null,
            React.createElement(DialogFailure, { message: failure }),
            React.createElement(DialogActions, {
                confirmLabel,
                cancelLabel,
                showCancel: canCancel,
                onConfirm: () => void handleConfirm(),
                onCancel: handleCancel,
                pending,
                autofocusConfirm: firstTextIndex < 0
            })
        )
    );
}
