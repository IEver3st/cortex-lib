/* Action Context Menu (lib.registerActionContext / ox_lib registerContext).
 * A right-anchored --slip action list with an adjacent metadata/preview slip.
 * Selected actionable rows flip to paper with ink text. Self-listens to
 * `oxContextOpen` / `oxContextClose` so app.js mounts a single Surface node. */
(function (root) {
    'use strict';

    const h = React.createElement;
    const { useState, useEffect, useLayoutEffect, useCallback, useRef } = React;

    const OX_CONTEXT_LEAVE_MS = 180;
    const OX_CONTEXT_MAX_OPTIONS = 128;
    const OX_CONTEXT_MAX_METADATA = 32;
    const OX_CONTEXT_MAX_TOKENS = 128;
    const OX_CONTEXT_MAX_URL = 512;

    const VALID_TONES = new Set(['accent', 'paper', 'warning', 'error', 'info', 'success']);
    const VALID_ANIMATIONS = new Set([
        'spin', 'spinPulse', 'spinReverse', 'pulse', 'beat', 'fade', 'beatFade', 'bounce', 'shake'
    ]);

    const COLOR_SCHEME_TONES = Object.freeze({
        accent: 'accent', mint: 'accent', primary: 'accent', violet: 'accent',
        lavender: 'accent', purple: 'accent', grape: 'accent', dark: 'accent',
        paper: 'paper', white: 'paper', gray: 'paper', grey: 'paper', slate: 'paper', neutral: 'paper',
        green: 'success', teal: 'success', lime: 'success', emerald: 'success', success: 'success',
        yellow: 'warning', orange: 'warning', amber: 'warning', sand: 'warning', warning: 'warning',
        red: 'error', pink: 'error', rose: 'error', crimson: 'error', error: 'error', danger: 'error',
        blue: 'info', cyan: 'info', sky: 'info', indigo: 'info', info: 'info'
    });

    const NAMED_COLORS = Object.freeze({
        accent: 'var(--accent)', mint: 'var(--accent)', primary: 'var(--accent)',
        paper: 'var(--paper)', white: 'var(--paper)', muted: 'var(--muted)',
        gray: 'var(--muted)', grey: 'var(--muted)', dim: 'var(--dim)',
        green: 'var(--success)', teal: 'var(--success)', lime: 'var(--success)',
        emerald: 'var(--success)', success: 'var(--success)',
        yellow: 'var(--warning)', orange: 'var(--warning)', amber: 'var(--warning)',
        sand: 'var(--warning)', warning: 'var(--warning)',
        red: 'var(--error)', rose: 'var(--error)', pink: 'var(--error)',
        crimson: 'var(--error)', error: 'var(--error)', danger: 'var(--error)',
        blue: 'var(--info)', cyan: 'var(--info)', sky: 'var(--info)',
        indigo: 'var(--info)', info: 'var(--info)',
        violet: '#bea9de', lavender: '#bea9de', purple: '#bea9de', grape: '#bea9de'
    });

    // Safe local helpers with fallback when loaded standalone outside index.html.
    const isRec = value => (typeof isRecord === 'function'
        ? isRecord(value)
        : value !== null && typeof value === 'object' && !Array.isArray(value));

    const boundText = (value, fallback = '', max = 4096) => {
        if (typeof boundedText === 'function') return boundedText(value, fallback, max);
        if (typeof value === 'string') return value.slice(0, max);
        if (typeof value === 'number' || typeof value === 'boolean') return String(value).slice(0, max);
        return fallback;
    };

    const normSession = value => {
        if (typeof normalizeSession === 'function') return normalizeSession(value);
        if (typeof value === 'string') return value.slice(0, 128);
        if (typeof value === 'number' && Number.isFinite(value)) return value;
        return null;
    };

    const normRevision = value => {
        if (typeof normalizeRevision === 'function') return normalizeRevision(value);
        return Number.isSafeInteger(value) && value > 0 ? value : null;
    };

    const safeColorValue = value => {
        const raw = boundText(value, '', 64).trim();
        if (!raw) return null;
        if (typeof normalizeIconColor === 'function') {
            const direct = normalizeIconColor(raw);
            if (direct) return direct;
        } else if (/^(?:var\(--[a-z0-9-]+\)|#(?:[0-9a-f]{3}|[0-9a-f]{4}|[0-9a-f]{6}|[0-9a-f]{8}))$/i.test(raw)) {
            return raw;
        }
        const named = raw.toLowerCase().replace(/\.\d+$/, '');
        return NAMED_COLORS[named] || null;
    };

    function sanitizeContextUrl(value) {
        const raw = typeof value === 'string' ? value.trim() : '';
        if (!raw || raw.length > OX_CONTEXT_MAX_URL) return null;
        if (/[\x00-\x1f\s"'<>\\]/.test(raw)) return null;
        if (/^https?:\/\/[^/\s]+/i.test(raw)) return raw;
        const nuiMatch = /^nui:\/\/([\w-]+)\/(.+)$/i.exec(raw);
        if (nuiMatch && !nuiMatch[2].includes('..')) {
            return `https://cfx-nui-${nuiMatch[1]}/${nuiMatch[2]}`;
        }
        return null;
    }

    function resolveOxContextColorScheme(value) {
        const raw = boundText(value, '', 64).trim();
        if (!raw) return { tone: 'accent', customColor: null };
        const stripped = raw.toLowerCase().replace(/\.\d+$/, '');
        if (VALID_TONES.has(stripped)) return { tone: stripped, customColor: null };
        if (COLOR_SCHEME_TONES[stripped]) return { tone: COLOR_SCHEME_TONES[stripped], customColor: null };
        const safe = safeColorValue(raw);
        if (safe) return { tone: 'accent', customColor: safe };
        return { tone: 'accent', customColor: null };
    }

    function normalizeAnimation(value) {
        const raw = boundText(value, '', 32).trim();
        if (!raw) return null;
        if (VALID_ANIMATIONS.has(raw)) return raw;
        const compact = raw.toLowerCase().replace(/-/g, '');
        for (const candidate of VALID_ANIMATIONS) {
            if (candidate.toLowerCase() === compact) return candidate;
        }
        return null;
    }

    function normalizeProgressValue(value) {
        if (typeof value !== 'number' || !Number.isFinite(value)) return null;
        return Math.max(0, Math.min(100, value));
    }

    function normalizeOxContextMetadata(meta) {
        if (meta == null) return [];

        if (typeof meta === 'string' || typeof meta === 'number' || typeof meta === 'boolean') {
            const text = boundText(meta, '', 512);
            return text ? [{ text, label: null, value: null, progress: null, colorScheme: null }] : [];
        }

        const entries = [];
        if (Array.isArray(meta)) {
            for (const item of meta.slice(0, OX_CONTEXT_MAX_METADATA)) {
                if (typeof item === 'string' || typeof item === 'number' || typeof item === 'boolean') {
                    const text = boundText(item, '', 512);
                    if (text) entries.push({ text, label: null, value: null, progress: null, colorScheme: null });
                } else if (isRec(item)) {
                    const text = item.text != null ? boundText(item.text, '', 512) : null;
                    const label = item.label != null ? boundText(item.label, '', 128) : null;
                    const value = item.value != null ? boundText(item.value, '', 512) : null;
                    const progress = normalizeProgressValue(item.progress);
                    const colorScheme = item.colorScheme != null ? boundText(item.colorScheme, '', 64) || null : null;
                    if (text || label !== null || value !== null || progress !== null) {
                        entries.push({ text, label, value, progress, colorScheme });
                    }
                }
            }
            return entries;
        }

        if (isRec(meta)) {
            const keys = Object.keys(meta).sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
            for (const key of keys.slice(0, OX_CONTEXT_MAX_METADATA)) {
                if (key === '__proto__' || key === 'prototype' || key === 'constructor') continue;
                const rawVal = meta[key];
                const label = boundText(key, '', 128);
                if (!label) continue;
                if (isRec(rawVal)) {
                    const value = rawVal.value != null ? boundText(rawVal.value, '', 512) : null;
                    const progress = normalizeProgressValue(rawVal.progress);
                    const colorScheme = rawVal.colorScheme != null ? boundText(rawVal.colorScheme, '', 64) || null : null;
                    entries.push({
                        text: null,
                        label: rawVal.label != null ? boundText(rawVal.label, label, 128) : label,
                        value,
                        progress,
                        colorScheme
                    });
                } else if (typeof rawVal === 'string' || typeof rawVal === 'number' || typeof rawVal === 'boolean') {
                    entries.push({
                        text: null,
                        label,
                        value: boundText(rawVal, '', 512),
                        progress: null,
                        colorScheme: null
                    });
                }
            }
        }
        return entries;
    }

    function normalizeIconFields(rawIcon, rawIconImage) {
        let iconImage = sanitizeContextUrl(rawIconImage);
        let icon = null;

        if (Array.isArray(rawIcon) && rawIcon.length >= 2) {
            const prefix = boundText(rawIcon[0], '', 32).trim();
            const name = boundText(rawIcon[1], '', 96).trim();
            if (name) {
                const faName = name.startsWith('fa-') ? name : `fa-${name}`;
                icon = prefix ? `${prefix} ${faName}` : name;
            }
        } else if (typeof rawIcon === 'string') {
            const trimmed = rawIcon.trim();
            if (/^(?:https?|nui):\/\//i.test(trimmed)) {
                iconImage = sanitizeContextUrl(trimmed) || iconImage;
            } else if (trimmed) {
                icon = trimmed.slice(0, 128);
            }
        }

        return { icon, iconImage };
    }

    function normalizeOxContextOption(rawOption, index, fallbackTitle) {
        const opt = isRec(rawOption) ? rawOption : {};
        const { icon, iconImage } = normalizeIconFields(opt.icon, opt.iconImage);
        const disabled = opt.disabled === true;
        const readOnly = opt.readOnly === true;
        const hasMenu = opt.hasMenu === true || (typeof opt.menu === 'string' && opt.menu.length > 0);
        const arrow = (hasMenu || opt.arrow === true) && opt.arrow !== false;
        const actionable = typeof opt.actionable === 'boolean'
            ? (opt.actionable && !disabled && !readOnly)
            : (!disabled && !readOnly && (hasMenu || Boolean(opt.event || opt.serverEvent || opt.onSelect)));
        const title = opt.title != null
            ? boundText(opt.title, '', 256)
            : (fallbackTitle != null ? boundText(fallbackTitle, '', 256) : '');

        return {
            index: Number.isInteger(opt.index) && opt.index >= 1 ? opt.index : index,
            title,
            description: opt.description != null ? boundText(opt.description, '', 2048) : '',
            icon,
            iconImage,
            iconColor: safeColorValue(opt.iconColor),
            iconAnimation: normalizeAnimation(opt.iconAnimation),
            image: sanitizeContextUrl(opt.image),
            progress: normalizeProgressValue(opt.progress),
            colorScheme: opt.colorScheme != null ? boundText(opt.colorScheme, '', 64) || null : null,
            arrow,
            hasMenu,
            disabled,
            readOnly,
            actionable,
            metadata: normalizeOxContextMetadata(opt.metadata)
        };
    }

    function normalizeOxContextData(data) {
        if (!isRec(data)) return null;
        const options = [];

        if (Array.isArray(data.options)) {
            const list = data.options.slice(0, OX_CONTEXT_MAX_OPTIONS);
            for (let i = 0; i < list.length; i += 1) {
                options.push(normalizeOxContextOption(list[i], i + 1, null));
            }
        } else if (isRec(data.options)) {
            const keys = Object.keys(data.options).sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
            for (let i = 0; i < keys.length && options.length < OX_CONTEXT_MAX_OPTIONS; i += 1) {
                const key = keys[i];
                if (key === '__proto__' || key === 'prototype' || key === 'constructor') continue;
                if (!isRec(data.options[key])) continue;
                options.push(normalizeOxContextOption(data.options[key], options.length + 1, key));
            }
        }

        return {
            id: boundText(data.id, '', 128) || null,
            session: normSession(data.session),
            revision: normRevision(data.revision),
            title: boundText(data.title, '', 256),
            menu: boundText(data.menu, '', 128) || null,
            canClose: data.canClose !== false,
            options
        };
    }

    // ------------------------------------------------------------------------
    // Safe inline markdown tokenizer: newlines, **bold**, *italic*, `code`.
    // Produces pure token records rendered as React elements (never HTML).
    // ------------------------------------------------------------------------
    function parseInlineMarkdown(source) {
        const text = String(source ?? '').replace(/\r\n/g, '\n');
        if (!text) return [];

        const tokens = [];
        const lines = text.split('\n');
        const inlineRe = /\*\*([^*\n]+?)\*\*|__([^_\n]+?)__|`([^`\n]+?)`|\*([^*\s\n](?:[^*\n]*?[^*\s\n])?)\*|(?<![\w])_([^_\s\n](?:[^_\n]*?[^_\s\n])?)_(?![\w])/g;

        for (let lineIdx = 0; lineIdx < lines.length && tokens.length < OX_CONTEXT_MAX_TOKENS; lineIdx += 1) {
            if (lineIdx > 0) tokens.push({ type: 'br' });
            const line = lines[lineIdx].replace(/ {2,}$/, '');
            let last = 0;
            inlineRe.lastIndex = 0;
            let match;
            while ((match = inlineRe.exec(line)) !== null && tokens.length < OX_CONTEXT_MAX_TOKENS) {
                if (match.index > last) {
                    tokens.push({ type: 'text', value: line.slice(last, match.index) });
                }
                if (match[1] !== undefined || match[2] !== undefined) {
                    tokens.push({ type: 'bold', value: match[1] !== undefined ? match[1] : match[2] });
                } else if (match[3] !== undefined) {
                    tokens.push({ type: 'code', value: match[3] });
                } else if (match[4] !== undefined || match[5] !== undefined) {
                    tokens.push({ type: 'italic', value: match[4] !== undefined ? match[4] : match[5] });
                }
                last = inlineRe.lastIndex;
            }
            if (last < line.length && tokens.length < OX_CONTEXT_MAX_TOKENS) {
                tokens.push({ type: 'text', value: line.slice(last) });
            }
        }
        return tokens;
    }

    function RichText({ text }) {
        const tokens = parseInlineMarkdown(text);
        if (!tokens.length) return null;
        return tokens.map((token, idx) => {
            if (token.type === 'br') return h('br', { key: idx });
            if (token.type === 'bold') return h('strong', { key: idx }, token.value);
            if (token.type === 'italic') return h('em', { key: idx }, token.value);
            if (token.type === 'code') return h('code', { key: idx, className: 'cx-oxctx-code' }, token.value);
            return token.value;
        });
    }

    // ------------------------------------------------------------------------
    // Icons: extends Cortex's 20-unit stroked glyph family (2.6 stroke) so
    // common ox_lib / Qbox / RP icons render cleanly even standalone.
    // ------------------------------------------------------------------------
    const OX_ICON_PATHS = Object.freeze({
        briefcase: 'M3.5 7.5h13v9h-13ZM7.5 7.5V5a1.5 1.5 0 0 1 1.5-1.5h2A1.5 1.5 0 0 1 12.5 5v2.5M3.5 11.5h13',
        store: 'M3 8.5 4.5 4h11L17 8.5M4.5 8.5v7.5h11V8.5M8.5 16v-4h3v4',
        landmark: 'M3 16.5h14M4 8h12L10 3.5ZM5.5 8v8.5M10 8v8.5M14.5 8v8.5',
        clipboard: 'M6 4.5h8v12.5H6ZM8 3h4v3H8Z',
        file: 'M5.5 3.5h6l3 3v10h-9ZM11.5 3.5v3h3',
        folder: 'M3 5.5h5l1.5 2H17v9H3Z',
        rotate: 'M15.5 10a5.5 5.5 0 1 1-1.6-3.9M15.5 3.8v3h-3',
        play: 'M6.5 4.5 15.5 10l-9 5.5Z',
        stop: 'M5.5 5.5h9v9h-9Z',
        power: 'M10 3.5v6M6.2 5.8a5.8 5.8 0 1 0 7.6 0',
        tag: 'M3.5 10.5V4h6.5l6.5 6.5-6.5 6.5ZM7 7.2v.1',
        gift: 'M3.5 8.5h13v8h-13ZM2.8 6h14.4v2.5H2.8ZM10 6v10.5M7 6c0-1.6 1.5-2.5 3-1 1.5-1.5 3-.6 3 1',
        cart: 'M3 4.5h2.4l1.6 8h8.2l1.3-5.5H6.2M8 16a1 1 0 1 1 0 .1M14.5 16a1 1 0 1 1 0 .1',
        bag: 'M4.5 7.5h11l-.8 9H5.3ZM7.5 7.5V6a2.5 2.5 0 0 1 5 0v1.5',
        truck: 'M2.5 6h9.5v8.5H2.5ZM12 8.5h3.5l2 2.5v3.5H12ZM5.8 14.8a1.4 1.4 0 1 1 0 .1M14.5 14.8a1.4 1.4 0 1 1 0 .1',
        motorcycle: 'M5.5 14.5a2.3 2.3 0 1 1 0 .1M15 14.5a2.3 2.3 0 1 1 0 .1M5.5 14.5 8 10h4.5l2.5 4.5M10.5 7h3l1 3',
        plane: 'M10 3v14M3.5 11.5 10 8l6.5 3.5M7.5 16l2.5-1.5 2.5 1.5',
        anchor: 'M10 4v12.5M7 7h6M4.5 12a5.5 5.5 0 0 0 11 0',
        fire: 'M10 3c2.5 2.6 5 4.8 5 8a5 5 0 1 1-10 0c0-2 1.2-3.8 2.5-5 .2 1.4 1 2.2 2 2.2-.2-1.8.1-3.4.5-5.2Z',
        skull: 'M5 11a5 5 0 1 1 10 0c0 1.8-.9 3-2 3.6V16.5H7v-1.9c-1.1-.6-2-1.8-2-3.6ZM8 11v.1M12 11v.1',
        crown: 'M3.5 15 4.5 6.5 8 10l2-4.5 2 4.5 3.5-3.5L16.5 15Z',
        gem: 'M6 4h8l3 4.5L10 16.5 3 8.5ZM3 8.5h14',
        crosshairs: 'M10 3v3M10 14v3M3 10h3M14 10h3M10 6.2a3.8 3.8 0 1 1 0 7.6 3.8 3.8 0 0 1 0-7.6Z',
        shirt: 'M7 4h6l3.5 3-2 2.5-1.5-1V16H7V8.5l-1.5 1-2-2.5Z',
        link: 'M8 12l4-4M6.5 14.5a3.2 3.2 0 0 1 0-4.5l1.5-1.5M13.5 5.5a3.2 3.2 0 0 1 0 4.5L12 11.5',
        gauge: 'M4 14.5a6.5 6.5 0 1 1 12 0M10 12.5l3.5-3.5',
        compass: 'M10 3a7 7 0 1 1 0 14 7 7 0 0 1 0-14ZM8 12l1-3 3-1-1 3Z',
        envelope: 'M3 5.5h14v9H3ZM3.5 6l6.5 4.5L16.5 6',
        comment: 'M3.5 5h13v8.5H8l-3.5 2.5v-2.5h-1Z',
        utensils: 'M6.5 3.5v13M4.5 3.5v4.5a2 2 0 0 0 4 0V3.5M14 3.5v13M14 3.5c2 1 2 4.5 0 6',
        mug: 'M4 6h9v7.5a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2ZM13 7.5h2a1.8 1.8 0 0 1 0 3.6h-2',
        building: 'M4.5 16.5v-13h11v13M8 7h.1M12 7h.1M8 10.5h.1M12 10.5h.1M9 16.5v-3h2v3',
        pill: 'M6 14a3.2 3.2 0 0 1 0-4.5l3.5-3.5a3.2 3.2 0 0 1 4.5 4.5L10.5 14A3.2 3.2 0 0 1 6 14ZM8 8l4 4',
        download: 'M10 3.5v9M6.5 9.5 10 13l3.5-3.5M4 16h12',
        upload: 'M10 13V4M6.5 7.5 10 4l3.5 3.5M4 16h12',
        copy: 'M7 7h9v9.5H7ZM4 13V4h9',
        calendar: 'M3.5 5.5h13v11h-13ZM3.5 9h13M7 3.5v3M13 3.5v3',
        handshake: 'M3 10.5 6.5 7l3.5 2 3.5-2 3.5 3.5-4.5 4.5-2.5-1.5-2.5 1.5Z',
        gavel: 'M4.5 15.5 11 9M9 6l5 5M11.5 3.5l5 5',
        circle: 'M10 4a6 6 0 1 1 0 12 6 6 0 0 1 0-12Z',
        'circle-dot': 'M10 3.5a6.5 6.5 0 1 1 0 13 6.5 6.5 0 0 1 0-13ZM10 9.2a.8.8 0 1 1 0 1.6.8.8 0 0 1 0-1.6Z',
        chart: 'M4.5 16.5v-5M10 16.5v-11M15.5 16.5v-8',
        broom: 'M15.5 3.5 9.5 9.5M6.5 8.5l5 5-4.5 3.5-3.5-3.5Z',
        keyboard: 'M2.5 5.5h15v9h-15ZM5.5 8.5h1M9.5 8.5h1M13.5 8.5h1M6.5 11.5h7',
        hourglass: 'M5.5 3.5h9M5.5 16.5h9M6.5 3.5l3.5 6.5-3.5 6.5M13.5 3.5 10 10l3.5 6.5',
        'bars-staggered': 'M3.5 5.5h10M6.5 10h10M3.5 14.5h10',
        globe: 'M10 3a7 7 0 1 1 0 14 7 7 0 0 1 0-14ZM3.2 10h13.6M10 3c2.2 2 2.2 12 0 14M10 3c-2.2 2-2.2 12 0 14',
        square: 'M4.5 4.5h11v11h-11Z',
        spinner: 'M10 3.5a6.5 6.5 0 1 1-5.6 3.3',
        forward: 'M4 5.5 10 10l-6 4.5ZM10.5 5.5 16.5 10l-6 4.5Z',
        'arrows-move': 'M10 3v14M3 10h14M7.5 5.5 10 3l2.5 2.5M7.5 14.5 10 17l2.5-2.5M5.5 7.5 3 10l2.5 2.5M14.5 7.5 17 10l-2.5 2.5',
        'turn-left': 'M8 6 4 10l4 4M4 10h9a3 3 0 0 1 3 3v3',
        hand: 'M10 3.5v7M7 6v5M13 6.5v4.5M5 10.5v2a5 5 0 0 0 10 0v-2',
        hashtag: 'M7.5 4 6 16M14 4l-1.5 12M4 8h12M3.5 12.5h12',
        window: 'M3.5 4.5h13v11h-13ZM3.5 8h13',
        check: 'M4 10.5 8 14.5 16 5.5',
        xmark: 'M5 5 15 15M15 5 5 15',
        'chevron-right': 'M7.5 4l6 6-6 6',
        'chevron-left': 'M12.5 4l-6 6 6 6'
    });

    const OX_ICON_ALIASES = Object.freeze({
        job: 'briefcase', work: 'briefcase', business: 'briefcase', suit: 'briefcase',
        shop: 'store', market: 'store', 'shopping-bag': 'bag', 'bag-shopping': 'bag',
        'shopping-cart': 'cart', 'cart-shopping': 'cart',
        bank: 'landmark', vault: 'landmark', government: 'landmark', court: 'landmark',
        'clipboard-list': 'clipboard', 'clipboard-check': 'clipboard', report: 'clipboard', notes: 'clipboard',
        'file-lines': 'file', document: 'file', receipt: 'file', invoice: 'file', contract: 'file',
        'folder-open': 'folder',
        'rotate-right': 'rotate', 'rotate-left': 'rotate', 'arrows-rotate': 'rotate', refresh: 'rotate', sync: 'rotate',
        'circle-play': 'play', 'circle-stop': 'stop', 'power-off': 'power', engine: 'power',
        tags: 'tag', ticket: 'tag', label: 'tag',
        'truck-pickup': 'truck', 'truck-fast': 'truck', 'truck-medical': 'truck', van: 'truck',
        bike: 'motorcycle', bicycle: 'motorcycle',
        helicopter: 'plane', jet: 'plane',
        boat: 'anchor', ship: 'anchor',
        flame: 'fire', 'fire-extinguisher': 'fire',
        'skull-crossbones': 'skull', dead: 'skull', death: 'skull',
        vip: 'crown', king: 'crown', diamond: 'gem',
        gun: 'crosshairs', weapon: 'crosshairs', target: 'crosshairs', aim: 'crosshairs',
        tshirt: 'shirt', clothing: 'shirt', outfit: 'shirt', wardrobe: 'shirt',
        handcuffs: 'link', cuff: 'link', chain: 'link',
        'gauge-high': 'gauge', tachometer: 'gauge', speed: 'gauge', speedometer: 'gauge',
        navigation: 'compass', route: 'compass',
        mail: 'envelope', message: 'envelope', 'paper-plane': 'envelope',
        comments: 'comment', 'comment-dots': 'comment', chat: 'comment',
        food: 'utensils', burger: 'utensils', restaurant: 'utensils',
        coffee: 'mug', 'mug-hot': 'mug', drink: 'mug', bottle: 'mug',
        buildings: 'building', apartment: 'building', hotel: 'building', warehouse: 'building', hospital: 'building',
        pills: 'pill', capsules: 'pill', bandage: 'pill', syringe: 'pill', medical: 'pill',
        'arrow-down': 'download', 'arrow-up': 'upload', clone: 'copy',
        'calendar-days': 'calendar', schedule: 'calendar',
        deal: 'handshake', trade: 'handshake',
        law: 'gavel', judge: 'gavel', fine: 'gavel',
        'chart-simple': 'chart', 'chart-bar': 'chart', 'chart-column': 'chart', 'bars-progress': 'chart',
        eraser: 'broom', clean: 'broom', clear: 'broom',
        keypad: 'keyboard', terminal: 'keyboard',
        'hourglass-half': 'hourglass', 'hourglass-start': 'hourglass', 'hourglass-end': 'hourglass',
        earth: 'globe', 'earth-americas': 'globe', world: 'globe',
        'circle-notch': 'spinner', loader: 'spinner', loading: 'spinner',
        'forward-fast': 'forward', 'forward-step': 'forward', skip: 'forward', 'angles-right': 'forward',
        'arrows-up-down-left-right': 'arrows-move', 'up-down-left-right': 'arrows-move', move: 'arrows-move',
        'arrow-turn-left': 'turn-left', reply: 'turn-left', undo: 'turn-left',
        'hand-pointer': 'hand', 'hand-point-up': 'hand',
        'window-maximize': 'window',
        dot: 'circle', bullseye: 'circle-dot', 'dot-circle': 'circle-dot'
    });

    function resolveOxContextIcon(value) {
        const raw = typeof value === 'string' ? value.trim() : '';
        if (!raw) return null;
        const name = raw.toLowerCase().split(/\s+/).filter(Boolean).pop().replace(/^fa[srlbd]?-/, '');

        // Prefer menu.js canonical icon map first when present, then extended RP map.
        if (typeof MENU_ICON_PATHS === 'object' && MENU_ICON_PATHS !== null) {
            const menuKey = MENU_ICON_PATHS[name] ? name : (typeof MENU_ICON_ALIASES === 'object' ? MENU_ICON_ALIASES[name] : null);
            if (menuKey && MENU_ICON_PATHS[menuKey]) {
                return { type: 'path', d: MENU_ICON_PATHS[menuKey] };
            }
        }
        const oxKey = OX_ICON_PATHS[name] ? name : OX_ICON_ALIASES[name];
        if (oxKey) return { type: 'path', d: OX_ICON_PATHS[oxKey] };

        if (typeof resolveMenuIcon === 'function') {
            return resolveMenuIcon(raw);
        }
        if (/\p{Extended_Pictographic}/u.test(raw)) return { type: 'silhouette', text: Array.from(raw)[0] };
        const glyph = Array.from(raw);
        if (glyph.length <= 2) return { type: 'text', text: raw };
        const monogram = Array.from(name || raw)[0];
        return { type: 'text', text: (monogram || glyph[0]).toUpperCase() };
    }

    function OxContextGlyph({ icon, iconImage, animation }) {
        const [imgError, setImgError] = useState(false);
        useEffect(() => { setImgError(false); }, [iconImage]);

        const animClass = animation ? ` cx-oxctx-anim-${animation}` : '';
        if (iconImage && !imgError) {
            return h('img', {
                src: iconImage,
                alt: '',
                className: `cx-oxctx-row-icon-img${animClass}`,
                onError: () => setImgError(true)
            });
        }
        const resolved = resolveOxContextIcon(icon);
        if (!resolved) return null;
        if (resolved.type === 'path') {
            return h('svg', {
                className: `cx-oxctx-glyph${animClass}`,
                viewBox: '0 0 20 20',
                'aria-hidden': 'true',
                focusable: 'false'
            }, h('path', { d: resolved.d }));
        }
        return h('span', {
            className: `cx-oxctx-glyph-text${resolved.type === 'silhouette' ? ' is-silhouette' : ''}${animClass}`
        }, resolved.text);
    }

    function NavChevron({ direction }) {
        const d = direction === 'left' ? 'M12.5 4l-6 6 6 6' : 'M7.5 4l6 6-6 6';
        return h('svg', { viewBox: '0 0 20 20', 'aria-hidden': 'true', focusable: 'false' }, h('path', { d }));
    }

    function CloseGlyph() {
        return h('svg', { viewBox: '0 0 20 20', 'aria-hidden': 'true', focusable: 'false' },
            h('path', { d: 'M5 5 15 15M15 5 5 15' }));
    }

    // ------------------------------------------------------------------------
    // Navigation helper: skips disabled rows and pure-static readOnly rows
    // (while still allowing keyboard inspection of readOnly rows with metadata).
    // ------------------------------------------------------------------------
    function hasInspectableDetails(opt) {
        return Boolean(opt && !opt.disabled && (opt.image || (Array.isArray(opt.metadata) && opt.metadata.length > 0)));
    }

    function isNavigableRow(opt) {
        return Boolean(opt && !opt.disabled && (opt.actionable || hasInspectableDetails(opt)));
    }

    function findInitialActiveIndex(options) {
        if (!Array.isArray(options) || !options.length) return -1;
        const firstActionable = options.findIndex(opt => opt && !opt.disabled && opt.actionable);
        if (firstActionable >= 0) return firstActionable;
        const firstInspectable = options.findIndex(isNavigableRow);
        if (firstInspectable >= 0) return firstInspectable;
        return -1;
    }

    function findOxContextRow(options, fromIndex, direction, wrap) {
        const count = Array.isArray(options) ? options.length : 0;
        if (!count) return -1;
        let idx = fromIndex;
        for (let step = 0; step < count; step += 1) {
            idx += direction;
            if (idx < 0 || idx >= count) {
                if (!wrap) return -1;
                idx = idx < 0 ? count - 1 : 0;
            }
            if (isNavigableRow(options[idx])) return idx;
        }
        return -1;
    }

    // ------------------------------------------------------------------------
    // Adjacent Metadata & Image Preview Slip
    // ------------------------------------------------------------------------
    function MetadataSlip({ option, offsetY, slipRef, onImageLoad }) {
        const [imgFailed, setImgFailed] = useState(false);
        const kit = root.CortexKit;

        useEffect(() => {
            setImgFailed(false);
        }, [option?.image]);

        if (!option || option.disabled) return null;
        const showImage = Boolean(option.image && !imgFailed);
        const items = Array.isArray(option.metadata) ? option.metadata : [];
        if (!showImage && !items.length) return null;

        return h('aside', {
            ref: slipRef,
            className: 'cx-oxctx-meta',
            role: 'region',
            'aria-label': option.title ? `${option.title} details` : 'Option details',
            style: Number.isFinite(offsetY) && offsetY > 0
                ? { transform: `translateY(${Math.round(offsetY)}px)` }
                : undefined
        },
            showImage ? h('div', { className: 'cx-oxctx-meta-image-wrap' },
                h('img', {
                    src: option.image,
                    alt: option.title || 'Preview',
                    className: 'cx-oxctx-meta-image',
                    onLoad: onImageLoad,
                    onError: () => setImgFailed(true)
                })
            ) : null,
            items.length ? h('div', { className: 'cx-oxctx-meta-list' },
                items.map((entry, idx) => {
                    const scheme = resolveOxContextColorScheme(entry.colorScheme || option.colorScheme);
                    const hasKv = entry.label != null || entry.value != null;
                    return h('div', { key: idx, className: 'cx-oxctx-meta-item' },
                        entry.text ? h('div', { className: 'cx-oxctx-meta-text' },
                            h(RichText, { text: entry.text })
                        ) : null,
                        hasKv ? h('div', { className: 'cx-oxctx-meta-kv' },
                            entry.label != null ? h('span', { className: 'cx-oxctx-meta-label' }, entry.label) : null,
                            entry.value != null ? h('span', { className: 'cx-oxctx-meta-value' }, entry.value) : null
                        ) : null,
                        entry.progress != null && kit?.Meter ? h('div', {
                            className: `cx-oxctx-meta-progress${scheme.customColor ? ' has-custom-color' : ''}`,
                            style: scheme.customColor ? { '--cx-oxctx-bar-color': scheme.customColor } : undefined
                        }, h(kit.Meter, {
                            value: entry.progress / 100,
                            tone: scheme.tone,
                            size: 'sm',
                            label: entry.label || undefined
                        })) : null
                    );
                })
            ) : null
        );
    }

    // ------------------------------------------------------------------------
    // Self-listening store so App only renders React.createElement(Surface).
    // ------------------------------------------------------------------------
    const INITIAL_STATE = Object.freeze({
        open: false,
        id: null,
        session: null,
        revision: null,
        title: '',
        menu: null,
        canClose: true,
        options: []
    });

    function useOxContextStore() {
        const [state, setState] = useState(INITIAL_STATE);

        useEffect(() => {
            const onMessage = (event) => {
                const message = typeof normalizeNuiMessage === 'function'
                    ? normalizeNuiMessage(event)
                    : (event && isRec(event.data) && typeof event.data.action === 'string'
                        ? { action: event.data.action, data: isRec(event.data.data) ? event.data.data : {} }
                        : null);
                if (!message) return;

                if (message.action === 'oxContextOpen') {
                    const normalized = normalizeOxContextData(message.data);
                    if (!normalized) return;
                    setState({ open: true, ...normalized });
                } else if (message.action === 'oxContextClose') {
                    const incomingSession = normSession(message.data.session);
                    setState(prev => {
                        if (!prev.open) return prev;
                        if (incomingSession !== null && prev.session !== incomingSession) return prev;
                        return { ...prev, open: false };
                    });
                }
            };

            window.addEventListener('message', onMessage);
            return () => window.removeEventListener('message', onMessage);
        }, []);

        const closeLocal = useCallback((session, revision) => {
            const targetSession = normSession(session);
            const targetRevision = normRevision(revision);
            setState(prev => {
                if (!prev.open) return prev;
                if (targetSession !== null && prev.session !== targetSession) return prev;
                if (targetRevision !== null && prev.revision !== targetRevision) return prev;
                return { ...prev, open: false };
            });
        }, []);

        return [state, closeLocal];
    }

    const useSurfaceModalFocus = typeof useModalFocus === 'function'
        ? useModalFocus
        : () => {};

    // ------------------------------------------------------------------------
    // Main Surface Component
    // ------------------------------------------------------------------------
    function OxContextMenu() {
        const [state, closeLocal] = useOxContextStore();
        const { open, id, session, revision, title, menu, canClose, options } = state;
        const kit = root.CortexKit;
        const prefs = kit?.usePrefs ? kit.usePrefs() : { showPercent: true, controlHints: true };

        const menuKey = `${id ?? ''}:${session ?? ''}:${revision ?? 0}`;
        const [present, setPresent] = useState(open);
        const [activeState, setActiveState] = useState(() => ({
            key: menuKey,
            options,
            index: open ? findInitialActiveIndex(options) : -1
        }));
        const activeIndex = (activeState.key === menuKey && activeState.options === options)
            ? activeState.index
            : (open ? findInitialActiveIndex(options) : -1);
        const [pressedRow, setPressedRow] = useState(-1);
        const [pressedHint, setPressedHint] = useState(null);
        const [scrollInfo, setScrollInfo] = useState({
            scrollable: false,
            fadeTop: false,
            fadeBottom: false,
            railSize: 1,
            railOffset: 0
        });
        const [metaOffset, setMetaOffset] = useState(0);

        const panelRef = useRef(null);
        const scrollRef = useRef(null);
        const rowRefs = useRef([]);
        const metaRef = useRef(null);
        const pointerRef = useRef({ x: -1, y: -1 });
        const navSourceRef = useRef('init');
        const pendingRef = useRef(false);
        const pressTimerRef = useRef(null);
        const hintTimerRef = useRef(null);
        const pendingUnlockRef = useRef(null);
        const activeIndexRef = useRef(-1);
        const optionsRef = useRef([]);

        optionsRef.current = options;
        activeIndexRef.current = activeIndex;
        rowRefs.current.length = options.length;

        const setActiveIndex = useCallback((nextIndex) => {
            setActiveState(prev => {
                const currentOptions = optionsRef.current;
                const current = (prev.key === menuKey && prev.options === currentOptions)
                    ? prev.index
                    : findInitialActiveIndex(currentOptions);
                const resolved = typeof nextIndex === 'function' ? nextIndex(current) : nextIndex;
                if (prev.key === menuKey && prev.options === currentOptions && prev.index === resolved) {
                    return prev;
                }
                return { key: menuKey, options: currentOptions, index: resolved };
            });
        }, [menuKey]);

        // Keep mounted during short exit animation.
        useEffect(() => {
            if (open) {
                setPresent(true);
                return undefined;
            }
            const timer = window.setTimeout(() => setPresent(false), OX_CONTEXT_LEAVE_MS);
            return () => window.clearTimeout(timer);
        }, [open]);

        // Reset selection, scroll, and lock whenever a new menu or revision opens.
        useEffect(() => {
            if (!open) return;
            pendingRef.current = false;
            window.clearTimeout(pendingUnlockRef.current);
            navSourceRef.current = 'init';
            setPressedRow(-1);
            setPressedHint(null);
            setActiveState({ key: menuKey, options, index: findInitialActiveIndex(options) });
            if (scrollRef.current) scrollRef.current.scrollTop = 0;
        }, [open, menuKey, options]);

        useEffect(() => () => {
            window.clearTimeout(pressTimerRef.current);
            window.clearTimeout(hintTimerRef.current);
            window.clearTimeout(pendingUnlockRef.current);
        }, []);

        const focusKey = `${session ?? 'oxctx'}:${id ?? ''}:${revision ?? 0}`;
        useSurfaceModalFocus(open, panelRef, null, focusKey);

        const flashHint = useCallback((hintId) => {
            setPressedHint(hintId);
            window.clearTimeout(hintTimerRef.current);
            hintTimerRef.current = window.setTimeout(() => setPressedHint(null), 140);
        }, []);

        const flashRow = useCallback((index) => {
            setPressedRow(index);
            window.clearTimeout(pressTimerRef.current);
            pressTimerRef.current = window.setTimeout(() => setPressedRow(-1), 140);
        }, []);

        const measureScrollAndMeta = useCallback(() => {
            const scroller = scrollRef.current;
            if (scroller) {
                const { scrollTop, scrollHeight, clientHeight } = scroller;
                const scrollable = scrollHeight > clientHeight + 2;
                const fadeTop = scrollTop > 2;
                const fadeBottom = scrollTop + clientHeight < scrollHeight - 2;
                const ratio = scrollable ? Math.max(0.12, Math.min(1, clientHeight / scrollHeight)) : 1;
                const maxScroll = Math.max(1, scrollHeight - clientHeight);
                const progress = scrollable ? Math.max(0, Math.min(1, scrollTop / maxScroll)) : 0;
                const railOffset = scrollable ? (progress * (1 - ratio)) / ratio : 0;
                setScrollInfo(prev => (
                    prev.scrollable === scrollable
                    && prev.fadeTop === fadeTop
                    && prev.fadeBottom === fadeBottom
                    && Math.abs(prev.railSize - ratio) < 0.002
                    && Math.abs(prev.railOffset - railOffset) < 0.002
                ) ? prev : { scrollable, fadeTop, fadeBottom, railSize: ratio, railOffset });
            }

            const panel = panelRef.current;
            const slip = metaRef.current;
            const idx = activeIndexRef.current;
            const row = idx >= 0 ? rowRefs.current[idx] : null;
            if (panel && slip && row) {
                const panelRect = panel.getBoundingClientRect();
                const rowRect = row.getBoundingClientRect();
                const slipRect = slip.getBoundingClientRect();
                const desired = rowRect.top - panelRect.top;
                const panelMax = Math.max(0, panelRect.height - slipRect.height);
                const viewportMax = Math.max(0, (window.innerHeight || 1080) - panelRect.top - slipRect.height - 24);
                const maxOffset = Math.min(panelMax, viewportMax);
                const clamped = Math.max(0, Math.min(desired, maxOffset));
                setMetaOffset(prev => Math.abs(prev - clamped) < 1 ? prev : clamped);
            } else {
                setMetaOffset(0);
            }
        }, []);

        useLayoutEffect(() => {
            if (!present || !open) return undefined;
            let frame = 0;
            const schedule = () => {
                if (!frame) frame = window.requestAnimationFrame(() => {
                    frame = 0;
                    measureScrollAndMeta();
                });
            };
            schedule();
            const scroller = scrollRef.current;
            scroller?.addEventListener('scroll', schedule, { passive: true });
            window.addEventListener('resize', schedule);
            const observer = typeof ResizeObserver === 'function' ? new ResizeObserver(schedule) : null;
            if (observer) {
                if (scroller) observer.observe(scroller);
                if (panelRef.current) observer.observe(panelRef.current);
                if (metaRef.current) observer.observe(metaRef.current);
            }
            return () => {
                if (frame) window.cancelAnimationFrame(frame);
                scroller?.removeEventListener('scroll', schedule);
                window.removeEventListener('resize', schedule);
                observer?.disconnect();
            };
        }, [present, open, id, session, revision, activeIndex, options, measureScrollAndMeta]);

        // Keep keyboard-selected row scrolled into view and focused without fighting pointer hover.
        useEffect(() => {
            if (!open || navSourceRef.current !== 'key' || activeIndex < 0) return;
            const row = rowRefs.current[activeIndex];
            row?.scrollIntoView?.({ block: 'nearest' });
            if (row && typeof document !== 'undefined' && document.activeElement !== row) {
                try {
                    row.focus?.({ preventScroll: true });
                } catch (_) {
                    row.focus?.();
                }
            }
        }, [open, activeIndex, menuKey]);

        const armPendingUnlock = useCallback(() => {
            window.clearTimeout(pendingUnlockRef.current);
            pendingUnlockRef.current = window.setTimeout(() => {
                pendingRef.current = false;
            }, 250);
        }, []);

        const handleClose = useCallback(async () => {
            if (!canClose || pendingRef.current) return;
            pendingRef.current = true;
            flashHint('close');
            const response = await nuiPost('cortex_ox_context_close', { id, session, revision });
            pendingRef.current = false;
            if (response?.ok === true) {
                closeLocal(session, revision);
            }
        }, [canClose, id, session, revision, closeLocal, flashHint]);

        const handleBack = useCallback(async () => {
            if (!menu || pendingRef.current) return;
            pendingRef.current = true;
            flashHint('back');
            const response = await nuiPost('cortex_ox_context_back', { id, session, revision });
            if (response?.ok !== true) {
                pendingRef.current = false;
            } else {
                armPendingUnlock();
            }
        }, [menu, id, session, revision, flashHint, armPendingUnlock]);

        const handleSelect = useCallback(async (opt, idx) => {
            if (!opt || opt.disabled || opt.readOnly || !opt.actionable || pendingRef.current) return;
            pendingRef.current = true;
            flashRow(idx);
            flashHint('select');
            const response = await nuiPost('cortex_ox_context_select', {
                id,
                session,
                revision,
                index: opt.index
            });
            if (response?.ok === true && response.close === true) {
                pendingRef.current = false;
                closeLocal(session, revision);
            } else if (response?.ok !== true) {
                pendingRef.current = false;
            } else {
                armPendingUnlock();
            }
        }, [id, session, revision, closeLocal, flashRow, flashHint, armPendingUnlock]);

        const moveSelection = useCallback((direction, mode = 'step') => {
            const list = optionsRef.current;
            if (!list.length) return;
            const current = activeIndexRef.current;
            let next = -1;
            if (mode === 'first') {
                next = findOxContextRow(list, -1, 1, false);
            } else if (mode === 'last') {
                next = findOxContextRow(list, list.length, -1, false);
            } else if (mode === 'page') {
                const start = current >= 0 ? current : (direction > 0 ? 0 : list.length - 1);
                const landing = Math.max(0, Math.min(list.length - 1, start + direction * 5));
                next = isNavigableRow(list[landing])
                    ? landing
                    : (findOxContextRow(list, landing, direction, false)
                        >= 0 ? findOxContextRow(list, landing, direction, false)
                        : findOxContextRow(list, landing, -direction, false));
            } else {
                const start = current >= 0 ? current : (direction > 0 ? -1 : list.length);
                next = findOxContextRow(list, start, direction, true);
            }
            if (next >= 0) {
                navSourceRef.current = 'key';
                setActiveIndex(next);
            }
        }, []);

        useEffect(() => {
            if (!open) return undefined;

            const onKeyDown = (event) => {
                if (event.defaultPrevented) return;
                const key = event.key;

                if (key === 'ArrowDown') {
                    event.preventDefault();
                    flashHint('move');
                    moveSelection(1);
                    return;
                }
                if (key === 'ArrowUp') {
                    event.preventDefault();
                    flashHint('move');
                    moveSelection(-1);
                    return;
                }
                if (key === 'Home') {
                    event.preventDefault();
                    flashHint('move');
                    moveSelection(1, 'first');
                    return;
                }
                if (key === 'End') {
                    event.preventDefault();
                    flashHint('move');
                    moveSelection(-1, 'last');
                    return;
                }
                if (key === 'PageDown') {
                    event.preventDefault();
                    flashHint('move');
                    moveSelection(1, 'page');
                    return;
                }
                if (key === 'PageUp') {
                    event.preventDefault();
                    flashHint('move');
                    moveSelection(-1, 'page');
                    return;
                }
                if (key === 'Enter' || key === ' ') {
                    if (event.target?.dataset?.oxNavBtn === 'true') return;
                    event.preventDefault();
                    if (event.repeat) return;
                    const idx = activeIndexRef.current;
                    const opt = idx >= 0 ? optionsRef.current[idx] : null;
                    if (opt && opt.actionable) void handleSelect(opt, idx);
                    return;
                }
                if (key === 'Backspace') {
                    event.preventDefault();
                    if (event.repeat) return;
                    if (menu) void handleBack();
                    else if (canClose) void handleClose();
                    return;
                }
                if (key === 'Escape') {
                    event.preventDefault();
                    if (event.repeat) return;
                    if (canClose) void handleClose();
                }
            };

            window.addEventListener('keydown', onKeyDown, { passive: false });
            return () => window.removeEventListener('keydown', onKeyDown);
        }, [open, menu, canClose, moveSelection, handleSelect, handleBack, handleClose, flashHint]);

        if (!open && !present) return null;

        const count = options.length;
        const activeOption = activeIndex >= 0 && activeIndex < count ? options[activeIndex] : null;
        const navigableCount = options.filter(isNavigableRow).length;
        const hasIcons = options.some(opt => Boolean(opt.icon || opt.iconImage));

        const legendItems = [
            navigableCount > 1 ? { id: 'move', keys: 'ARROWS', label: 'Move' } : null,
            {
                id: 'select',
                keys: 'ENTER',
                label: activeOption?.hasMenu ? 'Open' : 'Select',
                disabled: !activeOption || !activeOption.actionable
            },
            menu ? { id: 'back', keys: 'BKSP', label: 'Back' } : null,
            canClose ? { id: 'close', keys: 'ESC', label: 'Close' } : null
        ].filter(Boolean);

        const scrollClass = `cx-oxctx-scroll${scrollInfo.fadeTop ? ' fade-top' : ''}${scrollInfo.fadeBottom ? ' fade-bottom' : ''}`;

        return h('div', {
            className: `cx-oxctx-root${open ? '' : ' is-leaving'}`
        },
            h(MetadataSlip, {
                option: activeOption,
                offsetY: metaOffset,
                slipRef: metaRef,
                onImageLoad: measureScrollAndMeta
            }),
            h('div', {
                key: `${session ?? 'oxctx'}:${id ?? ''}`,
                ref: panelRef,
                className: `cx-oxctx-panel${hasIcons ? ' has-icons' : ''}`,
                role: 'dialog',
                'aria-modal': true,
                'aria-labelledby': title ? 'cortex-oxctx-title' : undefined,
                'aria-label': title ? undefined : 'Context menu',
                tabIndex: -1,
                onContextMenu: (event) => {
                    event.preventDefault();
                    if (menu) void handleBack();
                    else if (canClose) void handleClose();
                }
            },
                h('header', { className: 'cx-oxctx-header' },
                    menu ? h('button', {
                        type: 'button',
                        className: `cx-oxctx-nav-btn cx-oxctx-nav-btn--back${pressedHint === 'back' ? ' is-pressed' : ''}`,
                        'aria-label': 'Back',
                        'data-ox-nav-btn': 'true',
                        onClick: () => void handleBack()
                    },
                        h(NavChevron, { direction: 'left' }),
                        kit?.Keycap ? h(kit.Keycap, {
                            value: 'BKSP',
                            size: 'sm',
                            pressed: pressedHint === 'back'
                        }) : null
                    ) : null,
                    h('div', { className: 'cx-oxctx-title-wrap' },
                        h('h2', { id: 'cortex-oxctx-title', className: 'cx-oxctx-title' },
                            title ? h(RichText, { text: title }) : 'ACTIONS'
                        ),
                        count > 0 ? h('span', { className: 'cx-oxctx-count' },
                            activeIndex >= 0 ? h('b', null, activeIndex + 1) : h('b', null, '–'),
                            ` / ${count}`
                        ) : null
                    ),
                    canClose ? h('button', {
                        type: 'button',
                        className: `cx-oxctx-nav-btn cx-oxctx-nav-btn--close${pressedHint === 'close' ? ' is-pressed' : ''}`,
                        'aria-label': 'Close',
                        'data-ox-nav-btn': 'true',
                        onClick: () => void handleClose()
                    }, h(CloseGlyph)) : null
                ),
                h('div', { className: 'cx-oxctx-body' },
                    count === 0 ? h('div', { className: 'cx-oxctx-empty', role: 'status' },
                        h('span', { className: 'cx-oxctx-empty-title' }, 'Nothing here'),
                        h('span', { className: 'cx-oxctx-empty-copy' }, 'No actions available')
                    ) : h('div', {
                        ref: scrollRef,
                        className: scrollClass,
                        role: 'listbox',
                        'aria-label': title || 'Context options'
                    },
                        h('div', { className: 'cx-oxctx-list' },
                            options.map((opt, idx) => {
                                const isActive = idx === activeIndex;
                                const isDisabled = opt.disabled;
                                const isActionable = opt.actionable;
                                const isReadOnly = !isDisabled && !isActionable;
                                const scheme = resolveOxContextColorScheme(opt.colorScheme);
                                const progressPct = opt.progress != null ? Math.round(opt.progress) : null;

                                const rowClass = [
                                    'cx-oxctx-row',
                                    isActive ? 'is-active' : '',
                                    isActionable ? 'is-actionable' : '',
                                    isReadOnly ? 'is-readonly' : '',
                                    isDisabled ? 'is-disabled' : '',
                                    pressedRow === idx ? 'is-pressed' : ''
                                ].filter(Boolean).join(' ');

                                return h('button', {
                                    key: `${id || 'ctx'}:${opt.index}:${idx}`,
                                    ref: el => { rowRefs.current[idx] = el; },
                                    type: 'button',
                                    className: rowClass,
                                    role: 'option',
                                    'aria-selected': isActive,
                                    'aria-disabled': isDisabled || isReadOnly ? 'true' : undefined,
                                    tabIndex: isActive ? 0 : -1,
                                    'data-autofocus': isActive ? 'true' : undefined,
                                    onMouseMove: (event) => {
                                        if (isDisabled) return;
                                        const last = pointerRef.current;
                                        if (last.x === event.clientX && last.y === event.clientY) return;
                                        pointerRef.current = { x: event.clientX, y: event.clientY };
                                        if (activeIndexRef.current !== idx && (isActionable || hasInspectableDetails(opt))) {
                                            navSourceRef.current = 'mouse';
                                            setActiveIndex(idx);
                                        }
                                    },
                                    onFocus: () => {
                                        if (!isDisabled && activeIndexRef.current !== idx && (isActionable || hasInspectableDetails(opt))) {
                                            setActiveIndex(idx);
                                        }
                                    },
                                    onMouseDown: (event) => {
                                        event.preventDefault();
                                        event.stopPropagation();
                                    },
                                    onClick: (event) => {
                                        event.preventDefault();
                                        event.stopPropagation();
                                        if (isDisabled || !isActionable) return;
                                        navSourceRef.current = 'mouse';
                                        setActiveIndex(idx);
                                        void handleSelect(opt, idx);
                                    }
                                },
                                    (opt.icon || opt.iconImage) ? h('span', {
                                        className: 'cx-oxctx-row-icon',
                                        style: opt.iconColor ? { '--cx-oxctx-icon-color': opt.iconColor } : undefined,
                                        'aria-hidden': 'true'
                                    }, h(OxContextGlyph, {
                                        icon: opt.icon,
                                        iconImage: opt.iconImage,
                                        animation: opt.iconAnimation
                                    })) : null,
                                    h('span', { className: 'cx-oxctx-row-main' },
                                        opt.title ? h('span', { className: 'cx-oxctx-row-title' },
                                            h(RichText, { text: opt.title })
                                        ) : null,
                                        opt.description ? h('span', { className: 'cx-oxctx-row-desc' },
                                            h(RichText, { text: opt.description })
                                        ) : null,
                                        progressPct != null && kit?.Meter ? h('span', {
                                            className: `cx-oxctx-progress${scheme.customColor ? ' has-custom-color' : ''}`,
                                            style: scheme.customColor ? { '--cx-oxctx-bar-color': scheme.customColor } : undefined
                                        },
                                            h(kit.Meter, {
                                                value: opt.progress / 100,
                                                tone: scheme.tone,
                                                size: 'sm',
                                                label: opt.title || 'Progress'
                                            }),
                                            prefs.showPercent !== false
                                                ? h('span', { className: 'cx-oxctx-progress-pct' }, `${progressPct}%`)
                                                : null
                                        ) : null
                                    ),
                                    opt.arrow ? h('span', {
                                        className: 'cx-oxctx-row-arrow',
                                        'aria-hidden': 'true'
                                    }, h(NavChevron, { direction: 'right' })) : null
                                );
                            })
                        )
                    ),
                    scrollInfo.scrollable ? h('span', {
                        className: 'cx-oxctx-rail',
                        'aria-hidden': 'true',
                        style: {
                            '--cx-rail-size': scrollInfo.railSize,
                            '--cx-rail-offset': scrollInfo.railOffset
                        }
                    }, h('i', null)) : null
                ),
                legendItems.length && kit?.KeyHint ? h('footer', { className: 'cx-oxctx-footer' },
                    h('div', {
                        className: 'cx-legend cx-oxctx-legend',
                        role: 'group',
                        'aria-label': 'Context menu controls'
                    }, legendItems.map(item => h(kit.KeyHint, {
                        key: item.id,
                        keys: item.keys,
                        label: item.label,
                        size: 'sm',
                        pressed: pressedHint === item.id,
                        disabled: item.disabled === true
                    })))
                ) : null
            )
        );
    }

    root.CortexOxContext = Object.freeze({
        Surface: OxContextMenu,
        normalize: normalizeOxContextData,
        normalizeOption: normalizeOxContextOption,
        normalizeMetadata: normalizeOxContextMetadata,
        parseInlineMarkdown,
        sanitizeUrl: sanitizeContextUrl,
        resolveColorScheme: resolveOxContextColorScheme,
        resolveIcon: resolveOxContextIcon,
        findNextRow: findOxContextRow
    });
})(typeof window !== 'undefined' ? window : globalThis);
