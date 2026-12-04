/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

// Veilryn scriptlets. Filter lists call scriptlets by name ("##+js(name,
// args)"); these are Veilryn's own implementations, written from the names
// and parameters documented in uBlock Origin's wiki ("Resources library").
// No uBlock Origin code is used.
//
// Runs in the page's JavaScript world at document start, in every frame.
// ContentBlocker appends: veilrynScriptlets(<entries for this site>);

var veilrynScriptlets = (function () {
  'use strict';

  // Natives, captured before any page script runs.
  const win = window;
  const doc = document;
  const ObjectDefineProperty = Object.defineProperty;
  const ObjectGetOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
  const ReflectApply = Reflect.apply;
  const JSONparse = JSON.parse;
  const JSONstringify = JSON.stringify;
  const RegExpCtor = RegExp;
  const ProxyCtor = Proxy;
  const StringCtor = String;
  const setTimeoutNative = win.setTimeout.bind(win);
  const MutationObserverCtor = win.MutationObserver;
  const fetchNative = win.fetch;
  const ResponseCtor = win.Response;
  const XHR = win.XMLHttpRequest;

  // ---------------------------------------------------------------- helpers

  /** "/re/flags" -> RegExp; anything else matches as a literal substring. Empty matches everything. */
  function toRegex(pattern, flags) {
    if (pattern === undefined || pattern === '') return /^/;
    const m = /^\/(.+)\/([gimsu]*)$/.exec(pattern);
    if (m) {
      try { return new RegExpCtor(m[1], flags || m[2]); } catch (e) { return /(?!)/; }
    }
    return new RegExpCtor(pattern.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), flags || '');
  }

  /** "!needle" negates. */
  function needleMatcher(raw) {
    let not = false;
    let s = raw === undefined ? '' : StringCtor(raw);
    if (s.startsWith('!')) { not = true; s = s.slice(1); }
    const re = toRegex(s);
    return (value) => re.test(StringCtor(value)) !== not;
  }

  /** Trailing "name, value" pairs after the positional arguments. */
  function extras(args, from) {
    const out = Object.create(null);
    for (let i = from; i + 1 < args.length; i += 2) out[args[i]] = args[i + 1];
    return out;
  }

  function onReady(when, fn) {
    const states = { loading: 0, interactive: 1, end: 1, complete: 2, idle: 2 };
    const target = states[when] ?? 0;
    const current = () => states[doc.readyState] ?? 0;
    if (current() >= target) { fn(); return; }
    const listener = () => {
      if (current() < target) return;
      doc.removeEventListener('readystatechange', listener, true);
      fn();
    };
    doc.addEventListener('readystatechange', listener, true);
  }

  /** Calls fn now and whenever the DOM changes (throttled). */
  function observe(fn, options) {
    let pending = false;
    const run = () => { pending = false; try { fn(); } catch (e) {} };
    run();
    if (!MutationObserverCtor) return () => {};
    const mo = new MutationObserverCtor(() => {
      if (pending) return;
      pending = true;
      setTimeoutNative(run, 1);
    });
    const start = () => mo.observe(doc.documentElement || doc, options || { childList: true, subtree: true });
    if (doc.documentElement) start(); else onReady('interactive', start);
    return () => mo.disconnect();
  }

  /** Values a non-trusted list may set (uBO's documented set). */
  function safeValue(raw) {
    const map = {
      'undefined': undefined, 'false': false, 'true': true, 'null': null, "''": '', '""': '', '': '',
      'emptyStr': '', 'noopFunc': function () {}, 'trueFunc': function () { return true; },
      'falseFunc': function () { return false; }, 'throwFunc': function () { throw new Error(); },
      'emptyArr': [], 'emptyObj': {}, '[]': [], '{}': {},
      'noopCallbackFunc': function () { return function () {}; },
      'yes': 'yes', 'no': 'no', 'on': 'on', 'off': 'off', 'ok': 'ok',
      'accept': 'accept', 'reject': 'reject', 'accepted': 'accepted', 'rejected': 'rejected',
      'allow': 'allow', 'deny': 'deny', 'necessary': 'necessary', 'required': 'required',
      'essential': 'essential', 'nonessential': 'nonessential', 'checked': 'checked', 'unchecked': 'unchecked',
    };
    if (raw in map) {
      const v = map[raw];
      if (raw === 'emptyArr' || raw === '[]') return { ok: true, get value() { return []; } };
      if (raw === 'emptyObj' || raw === '{}') return { ok: true, get value() { return {}; } };
      return { ok: true, value: v };
    }
    if (/^-?\d+$/.test(raw)) {
      const n = parseInt(raw, 10);
      if (n >= -32767 && n <= 32767) return { ok: true, value: n };
    }
    return { ok: false };
  }

  /** Trusted lists may set any JSON value or string. */
  function trustedValue(raw) {
    const s = safeValue(raw);
    if (s.ok) return s;
    try { return { ok: true, value: JSONparse(raw) }; } catch (e) {}
    return { ok: true, value: raw };
  }

  /**
   * Waits for each object along "a.b.c" to exist, then calls install(owner, prop)
   * for the last property. Intermediate objects set later are trapped.
   */
  function onChain(chain, install) {
    const parts = chain.split('.');
    if (parts[0] === 'window') parts.shift();
    function step(owner, i) {
      const prop = parts[i];
      if (i === parts.length - 1) { install(owner, prop); return; }
      let value = owner[prop];
      if (value !== undefined && value !== null && (typeof value === 'object' || typeof value === 'function')) {
        step(value, i + 1);
        return;
      }
      const desc = ObjectGetOwnPropertyDescriptor(owner, prop);
      if (desc && (desc.configurable === false || desc.get || desc.set)) return;
      ObjectDefineProperty(owner, prop, {
        configurable: true,
        enumerable: true,
        get() { return value; },
        set(v) {
          value = v;
          if (v !== undefined && v !== null && (typeof v === 'object' || typeof v === 'function')) step(v, i + 1);
        },
      });
    }
    try { step(win, 0); } catch (e) {}
  }

  function defineValue(owner, prop, value, options) {
    const desc = ObjectGetOwnPropertyDescriptor(owner, prop);
    if (desc && desc.configurable === false) return;
    const wrap = options?.wrap;
    const out = wrap === 'asFunction' ? function () { return value; }
      : wrap === 'asCallback' ? function () { return function () { return value; }; }
      : wrap === 'asResolved' ? Promise.resolve(value)
      : wrap === 'asRejected' ? Promise.reject(value)
      : value;
    if (out instanceof Promise && wrap === 'asRejected') out.catch(() => {});
    ObjectDefineProperty(owner, prop, {
      configurable: true,
      enumerable: desc ? desc.enumerable : true,
      get() {
        if (options?.stack && !options.stack(new Error().stack || '')) return desc && 'value' in desc ? desc.value : undefined;
        return out;
      },
      set() {},
    });
  }

  const magic = 'veilryn' + Math.random().toString(36).slice(2, 10);
  function abort() {
    const e = new ReferenceError(magic);
    throw e;
  }
  // Hide our own aborts from the page's error handlers and the console.
  win.addEventListener('error', (ev) => {
    if (ev && typeof ev.message === 'string' && ev.message.includes(magic)) {
      ev.preventDefault();
      ev.stopImmediatePropagation();
    }
  }, true);

  function wrapFunction(owner, name, handler) {
    const original = owner && owner[name];
    if (typeof original !== 'function') return;
    owner[name] = new ProxyCtor(original, { apply: handler });
  }

  function resolvePath(path) {
    const parts = path.split('.');
    if (parts[0] === 'window') parts.shift();
    let owner = win;
    for (let i = 0; i < parts.length - 1; i++) {
      owner = owner?.[parts[i]];
      if (owner === undefined || owner === null) return null;
    }
    return { owner, prop: parts[parts.length - 1] };
  }

  function wrapPath(path, handler) {
    const r = resolvePath(path);
    if (!r || typeof r.owner[r.prop] !== 'function') return false;
    r.owner[r.prop] = new ProxyCtor(r.owner[r.prop], { apply: handler });
    return true;
  }

  // Request matching for fetch/XHR scriptlets: "url:x method:POST" or a bare url pattern.
  function propsMatcher(raw) {
    if (!raw) return null;
    const needles = [];
    for (const part of raw.split(/\s+/)) {
      if (!part) continue;
      const colon = part.indexOf(':');
      let key = 'url', value = part;
      if (colon > 0 && !/^https?:/.test(part) && !part.startsWith('/')) {
        key = part.slice(0, colon);
        value = part.slice(colon + 1);
      }
      needles.push([key, toRegex(value)]);
    }
    return (details) => needles.every(([k, re]) => re.test(StringCtor(details[k] ?? '')));
  }

  function fetchDetails(args) {
    const input = args[0];
    const init = args[1] || {};
    const details = { url: '', method: 'GET' };
    if (input instanceof win.Request) {
      details.url = input.url;
      details.method = input.method;
    } else {
      details.url = StringCtor(input);
    }
    for (const k of Object.keys(init)) details[k] = init[k];
    if (init.method) details.method = init.method;
    return details;
  }

  function fakeResponse(body, url, type) {
    const response = new ResponseCtor(body, { status: 200, statusText: 'OK', headers: { 'Content-Length': StringCtor(body.length) } });
    ObjectDefineProperty(response, 'url', { value: url });
    if (type) ObjectDefineProperty(response, 'type', { value: type });
    return response;
  }

  function responseBody(kind) {
    switch (kind) {
      case 'emptyObj': return '{}';
      case 'emptyArr': return '[]';
      case 'emptyStr': case '': case undefined: return '';
      case 'true': return 'true';
      default: return null;
    }
  }

  // Edits text responses of fetch and XHR that match a request pattern.
  function editResponses(requestPattern, edit) {
    const matches = propsMatcher(requestPattern) || (() => true);
    if (fetchNative) {
      win.fetch = new ProxyCtor(fetchNative, {
        apply(target, thisArg, args) {
          const details = fetchDetails(args);
          const promise = ReflectApply(target, thisArg, args);
          if (!matches(details)) return promise;
          return promise.then((response) => response.clone().text().then((text) => {
            const edited = edit(text, details.url);
            if (edited === text) return response;
            const out = new ResponseCtor(edited, { status: response.status, statusText: response.statusText, headers: response.headers });
            ObjectDefineProperty(out, 'url', { value: response.url });
            ObjectDefineProperty(out, 'type', { value: response.type });
            return out;
          }).catch(() => response));
        },
      });
    }
    const open = XHR.prototype.open;
    XHR.prototype.open = new ProxyCtor(open, {
      apply(target, thisArg, args) {
        thisArg.__veilrynDetails = { method: args[0], url: StringCtor(args[1]) };
        return ReflectApply(target, thisArg, args);
      },
    });
    for (const prop of ['response', 'responseText']) {
      const desc = ObjectGetOwnPropertyDescriptor(XHR.prototype, prop);
      if (!desc || !desc.get) continue;
      ObjectDefineProperty(XHR.prototype, prop, {
        configurable: true,
        enumerable: desc.enumerable,
        get() {
          const value = ReflectApply(desc.get, this, []);
          if (this.readyState !== 4 || typeof value !== 'string') return value;
          const details = this.__veilrynDetails;
          if (!details || !matches(details)) return value;
          if (this.__veilrynEdited === undefined || this.__veilrynSource !== value) {
            this.__veilrynSource = value;
            this.__veilrynEdited = edit(value, details.url);
          }
          return this.__veilrynEdited;
        },
      });
    }
  }

  function storageValue(raw, trusted) {
    const allowed = ['undefined', 'false', 'true', 'null', '', 'yes', 'no', 'on', 'off', 'accept', 'reject',
      'accepted', 'rejected', 'allow', 'deny', 'emptyArr', 'emptyObj', '$remove$', 'ok', 'necessary', 'required'];
    if (raw === 'emptyArr') return '[]';
    if (raw === 'emptyObj') return '{}';
    if (raw === '$now$' && trusted) return StringCtor(Date.now());
    if (raw === '$currentDate$' && trusted) return StringCtor(new Date());
    if (raw === '$currentISODate$' && trusted) return new Date().toISOString();
    if (allowed.includes(raw) || /^\d{1,5}$/.test(raw) || trusted) return raw;
    return null;
  }

  function setStorage(store, key, raw, trusted) {
    if (!key) return;
    const value = storageValue(raw, trusted);
    if (value === null) return;
    try {
      const storage = win[store];
      if (value === '$remove$') {
        const re = toRegex(key);
        for (let i = storage.length - 1; i >= 0; i--) {
          const k = storage.key(i);
          if (k === key || (key.startsWith('/') && re.test(k))) storage.removeItem(k);
        }
      } else {
        storage.setItem(key, value);
      }
    } catch (e) {}
  }

  function setCookie(name, value, path, extra) {
    let cookie = encodeURIComponent(name) + '=' + encodeURIComponent(value);
    if (path !== 'none') cookie += '; path=' + (path || '/');
    if (extra) cookie += extra;
    try { doc.cookie = cookie; } catch (e) {}
  }

  const cookieValues = ['', 'true', 'false', 'yes', 'no', 'y', 'n', 'on', 'off', 'ok', 'accept', 'reject', 'accepted',
    'rejected', 'allow', 'deny', 'allowed', 'denied', 'necessary', 'required', 'hide', 'hidden', 'essential',
    'nonessential', 'checked', 'unchecked', 'forbidden', 'forever', 'enable', 'enabled', 'disable', 'disabled', 'dismiss', 'dismissed'];

  // -------------------------------------------------------------- registry

  const registry = Object.create(null);
  const trustedOnly = new Set();
  function define(names, fn, trusted) {
    for (const n of names) {
      registry[n] = fn;
      if (trusted) trustedOnly.add(n);
    }
  }

  // set-constant: replace a property with a fixed value.
  function setConstant(trusted, chain, rawValue, ...rest) {
    if (!chain) return;
    const parsed = trusted ? trustedValue(rawValue) : safeValue(rawValue);
    if (!parsed.ok) return;
    const opts = {};
    let positional = rest[0];
    if (['asFunction', 'asCallback', 'asResolved', 'asRejected'].includes(positional)) { opts.wrap = positional; rest = rest.slice(1); }
    const extra = extras(rest, rest.length % 2);
    if (rest.length % 2 === 1 && rest[0]) opts.stack = needleMatcher(rest[0]);
    if (extra.stackNeedle) opts.stack = needleMatcher(extra.stackNeedle);
    const install = () => onChain(chain, (owner, prop) => defineValue(owner, prop, parsed.value, opts));
    if (extra.runAt) onReady(extra.runAt, install); else install();
  }
  define(['set-constant', 'set'], (...a) => setConstant(false, ...a));
  define(['trusted-set-constant', 'trusted-set'], (...a) => setConstant(true, ...a), true);

  // abort-on-property-read / -write
  define(['abort-on-property-read', 'aopr'], (chain) => {
    if (!chain) return;
    onChain(chain, (owner, prop) => {
      const desc = ObjectGetOwnPropertyDescriptor(owner, prop);
      if (desc && desc.configurable === false) return;
      ObjectDefineProperty(owner, prop, { configurable: true, get: abort, set() {} });
    });
  });
  define(['abort-on-property-write', 'aopw'], (chain) => {
    if (!chain) return;
    onChain(chain, (owner, prop) => {
      const desc = ObjectGetOwnPropertyDescriptor(owner, prop);
      if (desc && desc.configurable === false) return;
      let value = owner[prop];
      ObjectDefineProperty(owner, prop, { configurable: true, get() { return value; }, set: abort });
    });
  });

  // abort-current-script: abort when the given property is used by a script whose code matches.
  function abortCurrentScript(inlineOnly, chain, needle, context) {
    if (!chain) return;
    const matches = needle ? toRegex(needle) : /^/;
    const ctx = context ? toRegex(context) : null;
    const scriptMatches = () => {
      const script = doc.currentScript;
      if (!(script instanceof HTMLScriptElement)) return false;
      if (inlineOnly && script.src) return false;
      const text = script.src && !script.textContent ? script.src : (script.textContent || script.src || '');
      if (ctx && !ctx.test(script.src || text)) return false;
      return matches.test(text);
    };
    onChain(chain, (owner, prop) => {
      const desc = ObjectGetOwnPropertyDescriptor(owner, prop);
      if (desc && desc.configurable === false) return;
      let value = desc && 'value' in desc ? desc.value : undefined;
      const getter = desc && desc.get, setter = desc && desc.set;
      ObjectDefineProperty(owner, prop, {
        configurable: true,
        get() {
          if (scriptMatches()) abort();
          return getter ? ReflectApply(getter, this, []) : value;
        },
        set(v) {
          if (scriptMatches()) abort();
          if (setter) ReflectApply(setter, this, [v]); else value = v;
        },
      });
    });
  }
  define(['abort-current-script', 'acs', 'abort-current-inline-script'], (...a) => abortCurrentScript(false, ...a));
  define(['acis'], (...a) => abortCurrentScript(true, ...a));

  // abort-on-stack-trace: abort when the property is used from code matching the needle.
  define(['abort-on-stack-trace', 'aost'], (chain, needle) => {
    if (!chain) return;
    const page = location.href.split('#')[0];
    const special = needle === 'inlineScript' ? (s) => s.includes(page)
      : needle === 'injectedScript' ? (s) => /\(<anonymous>|\beval\b/.test(s)
      : null;
    const test = special || needleMatcher(needle || '');
    const check = () => {
      const stack = new Error().stack || '';
      // Drop our own frames.
      const lines = stack.split('\n').slice(2).join('\n');
      if (test(lines)) abort();
    };
    onChain(chain, (owner, prop) => {
      const desc = ObjectGetOwnPropertyDescriptor(owner, prop);
      if (desc && desc.configurable === false) return;
      let value = desc && 'value' in desc ? desc.value : undefined;
      const getter = desc && desc.get, setter = desc && desc.set;
      ObjectDefineProperty(owner, prop, {
        configurable: true,
        get() { check(); return getter ? ReflectApply(getter, this, []) : value; },
        set(v) { check(); if (setter) ReflectApply(setter, this, [v]); else value = v; },
      });
    });
  });

  // no-window-open-if: block window.open for matching addresses.
  function noWindowOpen(pattern, delay, decoy) {
    const matches = needleMatcher(pattern || '');
    const seconds = parseFloat(delay);
    wrapFunction(win, 'open', (target, thisArg, args) => {
      const url = args[0] === undefined ? '' : StringCtor(args[0]);
      if (!matches(url)) return ReflectApply(target, thisArg, args);
      if (!isNaN(seconds) || decoy) {
        // A throwaway window the page can talk to, removed after the delay.
        const frame = doc.createElement(decoy === 'obj' ? 'object' : 'iframe');
        frame.style.setProperty('display', 'none', 'important');
        if (decoy === 'obj') frame.setAttribute('data', url); else frame.setAttribute('src', 'about:blank');
        (doc.body || doc.documentElement).appendChild(frame);
        setTimeoutNative(() => frame.remove(), (isNaN(seconds) ? 1 : seconds) * 1000);
        return frame.contentWindow;
      }
      return null;
    });
  }
  define(['no-window-open-if', 'nowoif', 'prevent-window-open'], noWindowOpen);
  // Older syntax: window.open-defuser, [0|1], pattern (0 = block the non-matching ones).
  define(['window.open-defuser'], (flag, pattern) => {
    if (flag === '0') noWindowOpen('!' + (pattern || '')); else noWindowOpen(pattern || '');
  });

  // Text of nodes: remove or replace.
  function editNodeText(nodeName, pattern, replacement, extra) {
    if (!nodeName) return;
    const nameRe = toRegex(nodeName.startsWith('/') ? nodeName : '/^' + nodeName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '$/i');
    const re = toRegex(pattern, pattern && pattern.startsWith('/') ? undefined : 'g');
    const condition = extra?.condition ? toRegex(extra.condition) : null;
    let quitAfter = extra?.quitAfter ? parseInt(extra.quitAfter, 10) : 0;
    const handle = (node) => {
      if (!nameRe.test(node.nodeName)) return;
      const text = node.textContent;
      if (!text || (condition && !condition.test(text)) || !re.test(text)) return;
      re.lastIndex = 0;
      node.textContent = replacement === undefined ? '' : text.replace(re, replacement);
    };
    const scan = (root) => {
      if (!root) return;
      handle(root);
      const walker = doc.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
      let n;
      while ((n = walker.nextNode())) handle(n);
    };
    scan(doc.documentElement);
    if (!MutationObserverCtor) return;
    const mo = new MutationObserverCtor((records) => {
      for (const r of records) for (const n of r.addedNodes) scan(n);
    });
    mo.observe(doc, { childList: true, subtree: true });
    if (quitAfter > 0) setTimeoutNative(() => mo.disconnect(), quitAfter);
    else onReady('complete', () => setTimeoutNative(() => mo.disconnect(), 20000));
  }
  define(['remove-node-text', 'rmnt'], (name, pattern, ...rest) => editNodeText(name, pattern || '', undefined, extras(rest, 0)));
  define(['replace-node-text', 'rpnt', 'trusted-replace-node-text', 'trusted-rpnt'],
    (name, pattern, replacement, ...rest) => editNodeText(name, pattern || '', replacement ?? '', extras(rest, 0)), true);

  // Timers
  function noTimer(kind, needle, delay) {
    const matchesCode = needleMatcher(needle || '');
    let delayNot = false, delayValue = null;
    if (delay !== undefined && delay !== '') {
      let d = StringCtor(delay);
      if (d.startsWith('!')) { delayNot = true; d = d.slice(1); }
      delayValue = parseInt(d, 10);
    }
    wrapFunction(win, kind, (target, thisArg, args) => {
      const code = StringCtor(args[0]);
      const ms = args[1];
      const delayMatches = delayValue === null || ((ms === delayValue) !== delayNot);
      if (matchesCode(code) && delayMatches) {
        args = [function () {}, ms];
      }
      return ReflectApply(target, thisArg, args);
    });
  }
  define(['no-setTimeout-if', 'nostif', 'setTimeout-defuser'], (n, d) => noTimer('setTimeout', n, d));
  define(['no-setInterval-if', 'nosiif', 'setInterval-defuser'], (n, d) => noTimer('setInterval', n, d));

  function boostTimer(kind, needle, delay, boost) {
    const re = toRegex(needle === '*' ? '' : (needle || ''));
    const want = delay === undefined || delay === '' || delay === '*' ? 1000 : parseInt(delay, 10);
    let ratio = boost === undefined || boost === '' ? 0.05 : parseFloat(boost);
    if (isNaN(ratio)) ratio = 0.05;
    ratio = Math.min(Math.max(ratio, 0.001), 50);
    wrapFunction(win, kind, (target, thisArg, args) => {
      if (re.test(StringCtor(args[0])) && (delay === '*' || args[1] === want)) args[1] = args[1] * ratio;
      return ReflectApply(target, thisArg, args);
    });
  }
  define(['nano-setInterval-booster', 'nano-sib', 'adjust-setInterval'], (n, d, b) => boostTimer('setInterval', n, d, b));
  define(['nano-setTimeout-booster', 'nano-stb', 'adjust-setTimeout'], (n, d, b) => boostTimer('setTimeout', n, d, b));

  define(['no-requestAnimationFrame-if', 'norafif'], (needle) => {
    const matches = needleMatcher(needle || '');
    wrapFunction(win, 'requestAnimationFrame', (target, thisArg, args) => {
      if (matches(StringCtor(args[0]))) args[0] = function () {};
      return ReflectApply(target, thisArg, args);
    });
  });

  // addEventListener-defuser
  define(['addEventListener-defuser', 'aeld', 'prevent-addEventListener'], (type, pattern, ...rest) => {
    const typeRe = toRegex(type || '');
    const handlerRe = toRegex(pattern || '');
    const extra = extras(rest, 0);
    const elements = extra.elements;
    const proto = win.EventTarget.prototype;
    const install = () => wrapFunction(proto, 'addEventListener', (target, thisArg, args) => {
      let handler = '';
      try {
        const fn = args[1];
        handler = typeof fn === 'function' ? StringCtor(fn) : (fn && typeof fn.handleEvent === 'function' ? StringCtor(fn.handleEvent) : StringCtor(fn));
      } catch (e) {}
      let elementMatches = true;
      if (elements) {
        elementMatches = elements === 'window' ? thisArg === win
          : elements === 'document' ? thisArg === doc
          : (thisArg instanceof Element && thisArg.matches(elements));
      }
      if (elementMatches && typeRe.test(StringCtor(args[0])) && handlerRe.test(handler)) return undefined;
      return ReflectApply(target, thisArg, args);
    });
    if (extra.runAt) onReady(extra.runAt, install); else install();
  });

  // fetch / XHR
  function preventFetch(trusted, props, body, type) {
    const matches = propsMatcher(props);
    if (!matches || !fetchNative) return;
    let text = responseBody(body);
    if (text === null) {
      if (!trusted) return;
      text = body;
    }
    win.fetch = new ProxyCtor(win.fetch, {
      apply(target, thisArg, args) {
        const details = fetchDetails(args);
        if (!matches(details)) return ReflectApply(target, thisArg, args);
        return Promise.resolve(fakeResponse(text, details.url, ['basic', 'cors', 'opaque'].includes(type) ? type : undefined));
      },
    });
  }
  define(['no-fetch-if', 'prevent-fetch'], (p, b, t) => preventFetch(false, p, b, t));
  define(['trusted-prevent-fetch'], (p, b, t) => preventFetch(true, p, b, t), true);

  function preventXhr(trusted, props, directive) {
    const matches = propsMatcher(props);
    if (!matches) return;
    let text = directive === 'true' ? 'true' : responseBody(directive);
    if (text === null) {
      if (!trusted) return;
      text = directive;
    }
    const proto = XHR.prototype;
    const open = proto.open, send = proto.send;
    proto.open = new ProxyCtor(open, {
      apply(target, thisArg, args) {
        thisArg.__veilrynBlocked = matches({ method: StringCtor(args[0]).toUpperCase(), url: StringCtor(args[1]) });
        thisArg.__veilrynUrl = StringCtor(args[1]);
        return ReflectApply(target, thisArg, args);
      },
    });
    proto.send = new ProxyCtor(send, {
      apply(target, thisArg, args) {
        if (!thisArg.__veilrynBlocked) return ReflectApply(target, thisArg, args);
        const xhr = thisArg;
        const type = xhr.responseType;
        const response = type === 'json' ? (text ? (() => { try { return JSONparse(text); } catch (e) { return null; } })() : null)
          : type === 'document' ? null
          : type === 'arraybuffer' ? new ArrayBuffer(0)
          : type === 'blob' ? new Blob([])
          : text;
        ObjectDefineProperties(xhr, {
          readyState: { value: 4, configurable: true },
          status: { value: 200, configurable: true },
          statusText: { value: 'OK', configurable: true },
          response: { value: response, configurable: true },
          responseText: { value: typeof response === 'string' ? response : '', configurable: true },
          responseURL: { value: xhr.__veilrynUrl, configurable: true },
        });
        setTimeoutNative(() => {
          for (const ev of ['readystatechange', 'load', 'loadend']) {
            xhr.dispatchEvent(new Event(ev));
          }
        }, 1);
        return undefined;
      },
    });
  }
  const ObjectDefineProperties = Object.defineProperties;
  define(['no-xhr-if', 'prevent-xhr'], (p, d) => preventXhr(false, p, d));
  define(['trusted-prevent-xhr'], (p, d) => preventXhr(true, p, d), true);

  // eval
  define(['noeval-if', 'prevent-eval-if'], (needle) => {
    const matches = needleMatcher(needle || '');
    wrapFunction(win, 'eval', (target, thisArg, args) => {
      if (matches(StringCtor(args[0]))) return undefined;
      return ReflectApply(target, thisArg, args);
    });
  });
  define(['noeval', 'silent-noeval', 'noeval-silent'], () => {
    wrapFunction(win, 'eval', () => undefined);
  });

  // JSON pruning
  function pathParts(path) { return path.split('.').filter((p) => p !== ''); }

  function hasPath(obj, parts) {
    if (parts.length === 0) return true;
    if (obj === null || typeof obj !== 'object') return false;
    const [head, ...rest] = parts;
    if (head === '[]' || head === '*') return Object.keys(obj).some((k) => hasPath(obj[k], rest));
    if (head.startsWith('[-]')) return false;
    return Object.prototype.hasOwnProperty.call(obj, head) && hasPath(obj[head], rest);
  }

  function prunePath(obj, parts) {
    if (obj === null || typeof obj !== 'object' || parts.length === 0) return false;
    const [head, ...rest] = parts;
    if (rest.length === 0) {
      if (head === '[]' || head === '*') {
        if (Array.isArray(obj)) { const had = obj.length > 0; obj.length = 0; return had; }
        const keys = Object.keys(obj);
        for (const k of keys) delete obj[k];
        return keys.length > 0;
      }
      if (Object.prototype.hasOwnProperty.call(obj, head)) { delete obj[head]; return true; }
      return false;
    }
    let pruned = false;
    if (head === '[]' || head === '*') {
      for (const k of Object.keys(obj)) pruned = prunePath(obj[k], rest) || pruned;
      return pruned;
    }
    return prunePath(obj[head], rest);
  }

  function makePruner(rawPrune, rawNeedles, stackNeedle) {
    const prune = (rawPrune || '').split(/ +/).filter(Boolean).map(pathParts);
    const needles = (rawNeedles || '').split(/ +/).filter(Boolean).map(pathParts);
    const stack = stackNeedle ? needleMatcher(stackNeedle) : null;
    if (prune.length === 0) return null;
    return (obj) => {
      if (obj === null || typeof obj !== 'object') return obj;
      if (needles.length && !needles.every((n) => hasPath(obj, n))) return obj;
      if (stack && !stack(new Error().stack || '')) return obj;
      for (const p of prune) prunePath(obj, p);
      return obj;
    };
  }

  define(['json-prune'], (rawPrune, rawNeedles, ...rest) => {
    const extra = extras(rest, rest.length % 2);
    const pruner = makePruner(rawPrune, rawNeedles, rest.length % 2 ? rest[0] : extra.stackNeedle);
    if (!pruner) return;
    hookJSONParse((obj) => pruner(obj));
    if (ResponseCtor) {
      wrapFunction(ResponseCtor.prototype, 'json', (target, thisArg, args) =>
        ReflectApply(target, thisArg, args).then((o) => pruner(o)));
    }
  });

  function pruneResponses(rawPrune, rawNeedles, rest) {
    const extra = extras(rest, 0);
    const pruner = makePruner(rawPrune, rawNeedles, null);
    if (!pruner) return;
    editResponses(extra.propsToMatch || '', (text) => {
      let obj;
      try { obj = JSONparse(text); } catch (e) { return text; }
      const before = JSONstringify(obj);
      const after = JSONstringify(pruner(obj));
      return before === after ? text : after;
    });
  }
  define(['json-prune-fetch-response'], (p, n, ...rest) => pruneResponses(p, n, rest));
  define(['json-prune-xhr-response'], (p, n, ...rest) => pruneResponses(p, n, rest));

  // ------------------------------------------------------------ JSON edits
  // Query syntax: "a.b" (property), "..k" (k at any depth), "[]" or "*" (each
  // child), "[?.p]" / "[?.p=v]" (guard on the current value), then one of
  // nothing (delete), "=json" (set), "+=json" (merge) or "=repl({...})".
  // Edits change the object in place. Only trusted scriptlets may assign.

  function hookJSONParse(edit) {
    const previous = JSON.parse;
    JSON.parse = new ProxyCtor(previous, {
      apply(target, thisArg, args) { return edit(ReflectApply(target, thisArg, args), args); },
    });
  }

  function isObj(v) { return v !== null && typeof v === 'object'; }
  function hasOwn(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }

  /** "/re/flags" or a plain pattern, as a RegExp. */
  function rxSource(src) {
    const m = /^\/(.+)\/([gimsu]*)$/.exec(src);
    return m ? new RegExpCtor(m[1], m[2]) : new RegExpCtor(src);
  }

  function parseValue(s) {
    if (/^\/.+\/[gimsu]*$/.test(s)) return { re: rxSource(s) };
    try { return JSONparse(s); } catch (e) { return s; }
  }

  function parseGuard(text) {
    let c = text;
    let neg = false;
    if (c.startsWith('!')) { neg = true; c = c.slice(1); }
    const m = /^\.([^=*^$]+?)(?:(\*=|\^=|\$=|==|=)(.*))?$/.exec(c);
    if (!m) return null;
    return { t: 'guard', neg, names: m[1].split('.'), op: m[2] || '', value: m[3] === undefined ? undefined : parseValue(m[3]) };
  }

  function guardOK(node, g) {
    let v = node;
    for (const name of g.names) v = isObj(v) ? v[name] : undefined;
    let ok;
    if (g.op === '') {
      ok = v !== undefined;
    } else if (v === undefined) {
      ok = false;
    } else if (g.value && g.value.re) {
      ok = g.value.re.test(StringCtor(v));
    } else {
      const s = StringCtor(v);
      const t = StringCtor(g.value);
      ok = g.op === '*=' ? s.includes(t) : g.op === '^=' ? s.startsWith(t) : g.op === '$=' ? s.endsWith(t) : s === t;
    }
    return g.neg ? !ok : ok;
  }

  /** Splits a query into segments. Returns null when it uses syntax this engine lacks. */
  function parseSegments(q) {
    const segs = [];
    let i = 0;
    const readName = () => {
      let j = i;
      while (j < q.length && q[j] !== '.' && q[j] !== '[') j++;
      const name = q.slice(i, j);
      i = j;
      return name;
    };
    while (i < q.length) {
      if (q.startsWith('..', i)) {
        i += 2;
        segs.push({ t: 'rec', name: readName() });
      } else if (q[i] === '.') {
        i++;
        if (q[i] === '*') { i++; segs.push({ t: 'iter' }); } else { segs.push({ t: 'prop', name: readName() }); }
      } else if (q.startsWith('[]', i)) {
        i += 2;
        segs.push({ t: 'iter' });
      } else if (q[i] === '*') {
        i++;
        segs.push({ t: 'iter' });
      } else if (q.startsWith('[?', i)) {
        let depth = 0;
        let end = -1;
        for (let k = i; k < q.length && end < 0; k++) {
          if (q[k] === '[') depth++;
          else if (q[k] === ']' && --depth === 0) end = k;
        }
        if (end < 0) return null;
        const g = parseGuard(q.slice(i + 2, end));
        if (!g) return null;
        segs.push(g);
        i = end + 1;
      } else if (q[i] === '[' || q[i] === ']') {
        return null;
      } else {
        segs.push({ t: 'prop', name: readName() });
      }
    }
    return segs.length ? segs : null;
  }

  /** Splits "path op value" at the first top-level "=" (not inside [], {}, () or quotes). */
  function splitEdit(q) {
    let depth = 0;
    let quoted = false;
    for (let i = 0; i < q.length; i++) {
      const c = q[i];
      if (quoted) {
        if (c === '\\') i++;
        else if (c === '"') quoted = false;
      } else if (c === '"') quoted = true;
      else if (c === '[' || c === '{' || c === '(') depth++;
      else if (c === ']' || c === '}' || c === ')') depth--;
      else if (c === '=' && depth === 0) {
        const merge = q[i - 1] === '+';
        return { path: q.slice(0, merge ? i - 1 : i), op: merge ? 'merge' : 'set', rhs: q.slice(i + 1) };
      }
    }
    return { path: q, op: 'del', rhs: '' };
  }

  /** Parses a whole edit. Assignments need trust. Returns null for anything unusable. */
  function parseEdit(q, trusted) {
    const split = splitEdit(q.trim());
    const segs = parseSegments(split.path.trim());
    if (!segs) return null;
    const edit = { segs, op: split.op };
    if (split.op === 'del') return edit;
    if (!trusted) return null;
    const rhs = split.rhs.trim();
    if (rhs.startsWith('repl(') && rhs.endsWith(')')) {
      // Raw strings: the regex keeps its backslashes (\b is a word boundary, not backspace).
      const body = rhs.slice(5, -1);
      const grab = (key) => {
        const m = new RegExpCtor('"' + key + '"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"').exec(body);
        return m ? m[1].replace(/\\"/g, '"') : undefined;
      };
      const regex = grab('regex');
      const replacement = grab('replacement');
      if (regex === undefined || replacement === undefined) return null;
      edit.repl = { regex: rxSource(regex), replacement };
      return edit;
    }
    try {
      edit.value = JSONparse(rhs);
    } catch (e) {
      return null;
    }
    if (split.op === 'merge' && !isObj(edit.value)) return null;
    return edit;
  }

  /** Calls cb(parent, key) for each node the query selects. A trailing guard selects the node itself. */
  function editWalk(node, parent, key, segs, i, cb, depth) {
    if (!isObj(node) && i < segs.length && segs[i].t !== 'guard') return;
    const seg = segs[i];
    const last = i === segs.length - 1;
    if (seg.t === 'guard') {
      if (!guardOK(node, seg)) return;
      if (last) cb(parent, key);
      else editWalk(node, parent, key, segs, i + 1, cb, depth);
    } else if (seg.t === 'prop') {
      if (last) cb(node, seg.name);
      else if (hasOwn(node, seg.name)) editWalk(node[seg.name], node, seg.name, segs, i + 1, cb, depth);
    } else if (seg.t === 'iter') {
      for (const k of Object.keys(node)) {
        if (last) cb(node, k);
        else editWalk(node[k], node, k, segs, i + 1, cb, depth);
      }
    } else if (seg.t === 'rec') {
      if (depth > 64) return;
      if (hasOwn(node, seg.name)) {
        if (last) cb(node, seg.name);
        else editWalk(node[seg.name], node, seg.name, segs, i + 1, cb, depth);
      }
      for (const k of Object.keys(node)) {
        if (isObj(node[k])) editWalk(node[k], node, k, segs, i, cb, depth + 1);
      }
    }
  }

  function applyEdit(root, edit) {
    if (!isObj(root)) return root;
    const holder = { v: root };
    editWalk(root, holder, 'v', edit.segs, 0, (parent, key) => {
      if (edit.op === 'del') {
        if (hasOwn(parent, key)) delete parent[key];
      } else if (edit.op === 'set') {
        if (edit.repl) {
          if (typeof parent[key] === 'string') parent[key] = parent[key].replace(edit.repl.regex, edit.repl.replacement);
        } else {
          parent[key] = JSONparse(JSONstringify(edit.value));
        }
      } else if (isObj(parent[key])) {
        Object.assign(parent[key], JSONparse(JSONstringify(edit.value)));
      }
    }, 0);
    return holder.v;
  }

  define(['json-edit'], (jsonq, ...rest) => {
    const edit = parseEdit(jsonq || '', false);
    if (!edit) return;
    const extra = extras(rest, 0);
    const matches = extra.matches ? toRegex(extra.matches) : null;
    hookJSONParse((obj, args) => {
      if (matches && typeof args[0] === 'string' && !matches.test(args[0])) return obj;
      return applyEdit(obj, edit);
    });
  });
  define(['trusted-json-edit'], (jsonq, ...rest) => {
    const edit = parseEdit(jsonq || '', true);
    if (!edit) return;
    const extra = extras(rest, 0);
    const matches = extra.matches ? toRegex(extra.matches) : null;
    hookJSONParse((obj, args) => {
      if (matches && typeof args[0] === 'string' && !matches.test(args[0])) return obj;
      return applyEdit(obj, edit);
    });
  }, true);

  function editResponsesWith(trusted, jsonq, rest) {
    const edit = parseEdit(jsonq || '', trusted);
    if (!edit) return;
    const extra = extras(rest, 0);
    editResponses(extra.propsToMatch || '', (text) => {
      let obj;
      try { obj = JSONparse(text); } catch (e) { return text; }
      const before = JSONstringify(obj);
      const after = JSONstringify(applyEdit(obj, edit));
      return before === after ? text : after;
    });
  }
  define(['json-edit-fetch-response', 'json-edit-xhr-response'], (q, ...rest) => editResponsesWith(false, q, rest));
  define(['trusted-json-edit-fetch-response', 'trusted-json-edit-xhr-response'], (q, ...rest) => editResponsesWith(true, q, rest), true);

  // Inbound objects: edit the argument at argPos before the page's call (e.g. JSON.stringify).
  define(['trusted-edit-inbound-object'], (chain, argPos, ...rest) => {
    const edit = parseEdit(rest.join(',').replace(/\\,/g, ','), true);
    if (!edit) return;
    const pos = parseInt(argPos, 10) || 0;
    wrapPath(chain, (target, thisArg, args) => {
      if (isObj(args[pos])) applyEdit(args[pos], edit);
      return ReflectApply(target, thisArg, args);
    });
  }, true);

  // XML (ad playlists): remove nodes matching an XPath.
  define(['xml-prune'], (selector, selectorCheck, urlPattern) => {
    if (!selector) return;
    const urlRe = toRegex(urlPattern || '');
    editResponses('', (text, url) => {
      if (!urlRe.test(url) || !/^\s*</.test(text)) return text;
      try {
        const xml = new DOMParser().parseFromString(text, 'text/xml');
        if (xml.querySelector('parsererror')) return text;
        if (selectorCheck && xml.evaluate(selectorCheck, xml, null, XPathResult.ANY_UNORDERED_NODE_TYPE, null).singleNodeValue === null) return text;
        const found = xml.evaluate(selector, xml, null, XPathResult.UNORDERED_NODE_SNAPSHOT_TYPE, null);
        if (found.snapshotLength === 0) return text;
        for (let i = 0; i < found.snapshotLength; i++) {
          const node = found.snapshotItem(i);
          if (node.nodeType === Node.ATTRIBUTE_NODE) node.ownerElement.removeAttribute(node.name);
          else node.remove();
        }
        return new XMLSerializer().serializeToString(xml);
      } catch (e) { return text; }
    });
  });

  // HLS playlists: drop matching segments.
  define(['m3u-prune'], (pattern, urlPattern) => {
    if (!pattern) return;
    const re = toRegex(pattern);
    const urlRe = toRegex(urlPattern || '');
    editResponses('', (text, url) => {
      if (!urlRe.test(url) || !text.startsWith('#EXTM3U')) return text;
      if (re.flags.includes('s') || re.source.includes('\\n')) return text.replace(new RegExpCtor(re.source, re.flags.includes('g') ? re.flags : re.flags + 'g'), '');
      const lines = text.split('\n');
      const out = [];
      for (let i = 0; i < lines.length; i++) {
        if (re.test(lines[i])) {
          if (out.length && out[out.length - 1].startsWith('#EXTINF')) out.pop();
          continue;
        }
        out.push(lines[i]);
      }
      return out.join('\n');
    });
  });

  // Replace text in responses (trusted).
  define(['trusted-replace-fetch-response', 'trusted-rpfr'], (pattern, replacement, props) => {
    if (!pattern) return;
    const re = toRegex(pattern, pattern.startsWith('/') ? undefined : 'g');
    editResponses(props === '*' ? '' : (props || ''), (text) => text.replace(re, replacement ?? ''));
  }, true);
  define(['trusted-replace-xhr-response'], (pattern, replacement, props) => {
    if (!pattern) return;
    const re = toRegex(pattern, pattern.startsWith('/') ? undefined : 'g');
    editResponses(props === '*' ? '' : (props || ''), (text) => text.replace(re, replacement ?? ''));
  }, true);

  // DOM attributes and classes
  function domTask(selector, behavior, fn) {
    if (!selector) return;
    const apply = () => {
      let nodes;
      try { nodes = doc.querySelectorAll(selector); } catch (e) { return; }
      for (const n of nodes) fn(n);
    };
    const stay = behavior && behavior.includes('stay');
    const start = () => {
      const stop = observe(apply, { childList: true, subtree: true, attributes: true });
      if (!stay) onReady('complete', () => setTimeoutNative(stop, 3000));
    };
    if (behavior && behavior.includes('complete')) onReady('complete', start);
    else if (behavior && behavior.includes('asap')) start();
    else onReady('interactive', start);
  }

  define(['remove-attr', 'ra'], (attrs, selector, behavior) => {
    if (!attrs) return;
    const list = attrs.split(/\s*\|\s*/).filter(Boolean);
    domTask(selector || list.map((a) => `[${CSS.escape(a)}]`).join(','), behavior, (n) => {
      for (const a of list) n.removeAttribute(a);
    });
  });
  define(['remove-class', 'rc'], (classes, selector, behavior) => {
    if (!classes) return;
    const list = classes.split(/\s*\|\s*/).filter(Boolean);
    domTask(selector || list.map((c) => '.' + CSS.escape(c)).join(','), behavior, (n) => {
      for (const c of list) n.classList.remove(c);
    });
  });
  function setAttr(trusted, selector, attr, value) {
    if (!selector || !attr) return;
    const v = value ?? '';
    let copyFrom = null;
    if (/^\[.+\]$/.test(v)) copyFrom = v.slice(1, -1);
    else if (!trusted && !['', 'true', 'false'].includes(v) && !/^\d{1,5}$/.test(v)) return;
    if (!trusted && /^on/i.test(attr)) return;  // no event handlers from untrusted lists
    domTask(selector, 'stay', (n) => {
      const next = copyFrom ? n.getAttribute(copyFrom) : v;
      if (next !== null && n.getAttribute(attr) !== next) n.setAttribute(attr, next);
    });
  }
  define(['set-attr'], (s, a, v) => setAttr(false, s, a, v));
  define(['trusted-set-attr'], (s, a, v) => setAttr(true, s, a, v), true);

  // Links: replace tracking redirects with their real destination.
  define(['href-sanitizer'], (selector, source) => {
    if (!selector) return;
    const src = source || 'text';
    const clean = (a) => {
      let url = null;
      if (src === 'text') url = a.textContent.trim();
      else if (src.startsWith('[') && src.endsWith(']')) url = a.getAttribute(src.slice(1, -1));
      else if (src.startsWith('?')) {
        try { url = new URL(a.href).searchParams.get(src.slice(1)); } catch (e) {}
      }
      if (!url) return;
      try {
        const u = new URL(url, location.href);
        if (u.protocol !== 'https:' && u.protocol !== 'http:') return;
        if (a.href !== u.href) a.setAttribute('href', u.href);
      } catch (e) {}
    };
    onReady('interactive', () => observe(() => {
      let nodes;
      try { nodes = doc.querySelectorAll(selector); } catch (e) { return; }
      nodes.forEach(clean);
    }));
  });

  define(['disable-newtab-links'], () => {
    doc.addEventListener('click', (ev) => {
      const a = ev.target instanceof Element ? ev.target.closest('a[target]') : null;
      if (a && a.target !== '_self' && a.target !== '_top' && a.target !== '_parent') {
        ev.preventDefault();
        location.href = a.href;
      }
    }, true);
  });

  // Storage and cookies
  define(['set-local-storage-item'], (k, v) => setStorage('localStorage', k, v ?? '', false));
  define(['set-session-storage-item'], (k, v) => setStorage('sessionStorage', k, v ?? '', false));
  define(['trusted-set-local-storage-item'], (k, v) => setStorage('localStorage', k, v ?? '', true), true);
  define(['trusted-set-session-storage-item'], (k, v) => setStorage('sessionStorage', k, v ?? '', true), true);

  define(['remove-cookie', 'cookie-remover'], (needle) => {
    const re = toRegex(needle || '');
    const remove = () => {
      const names = doc.cookie.split(';').map((c) => c.split('=')[0].trim()).filter(Boolean);
      for (const name of names) {
        if (!re.test(name)) continue;
        const domains = ['', location.hostname, '.' + location.hostname];
        const parts = location.hostname.split('.');
        if (parts.length > 2) domains.push('.' + parts.slice(-2).join('.'));
        for (const d of domains) {
          for (const p of ['/', location.pathname]) {
            doc.cookie = `${name}=; max-age=0; path=${p}` + (d ? `; domain=${d}` : '');
          }
        }
      }
    };
    remove();
    win.addEventListener('beforeunload', remove);
    doc.addEventListener('visibilitychange', remove);
  });

  function setCookieScriptlet(trusted, reload, name, value, ...rest) {
    if (!name) return;
    let v = value ?? '';
    if (!trusted) {
      if (!cookieValues.includes(v.toLowerCase()) && !/^\d{1,5}$/.test(v)) return;
      const path = rest[0];
      if (doc.cookie.split(';').some((c) => c.trim() === `${encodeURIComponent(name)}=${encodeURIComponent(v)}`)) return;
      setCookie(name, v, path === 'none' ? 'none' : '/');
    } else {
      if (v === '$now$') v = StringCtor(Date.now());
      else if (v === '$currentDate$') v = new Date().toUTCString();
      const offset = rest[0];
      let extra = '';
      if (offset) {
        const m = /^(\d+)\s*(years?|days?|hours?|minutes?|seconds?)?$/.exec(offset);
        if (m) {
          const unit = { year: 31536000, day: 86400, hour: 3600, minute: 60, second: 1 }[(m[2] || 'second').replace(/s$/, '')];
          extra = `; max-age=${parseInt(m[1], 10) * unit}`;
        }
      }
      const path = rest[1];
      if (doc.cookie.split(';').some((c) => c.trim() === `${encodeURIComponent(name)}=${encodeURIComponent(v)}`)) return;
      setCookie(name, v, path === 'none' ? 'none' : (path || '/'), extra);
    }
    if (reload) location.reload();
  }
  define(['set-cookie'], (...a) => setCookieScriptlet(false, false, ...a));
  define(['set-cookie-reload'], (...a) => setCookieScriptlet(false, true, ...a));
  define(['trusted-set-cookie'], (...a) => setCookieScriptlet(true, false, ...a), true);
  define(['trusted-set-cookie-reload'], (...a) => setCookieScriptlet(true, true, ...a), true);

  // WebRTC: a peer connection that can't connect (stops IP leaks and ad beacons).
  define(['nowebrtc'], () => {
    const names = ['RTCPeerConnection', 'webkitRTCPeerConnection'];
    for (const name of names) {
      if (!(name in win)) continue;
      const Fake = function () {};
      Fake.prototype = {
        close() {}, createDataChannel() { return { close() {}, send() {} }; }, createOffer() { return Promise.reject(new Error()); },
        createAnswer() { return Promise.reject(new Error()); }, setLocalDescription() { return Promise.reject(new Error()); },
        setRemoteDescription() { return Promise.reject(new Error()); }, addIceCandidate() { return Promise.reject(new Error()); },
        addEventListener() {}, removeEventListener() {}, getStats() { return Promise.resolve(new Map()); },
      };
      win[name] = Fake;
    }
  });

  // Known anti-adblock libraries: answer "no ad blocker".
  function adblockDetectorStub(name) {
    const Stub = function () {};
    Stub.prototype = {
      check() { return false; }, clearEvent() {}, emitEvent() { return this; },
      on(detected, fn) { if (!detected && typeof fn === 'function') setTimeoutNative(fn, 1); return this; },
      onDetected() { return this; }, onNotDetected(fn) { if (typeof fn === 'function') setTimeoutNative(fn, 1); return this; },
      setOption() { return this; }, options: { set() { return this; }, get() { return this; } },
    };
    const instance = new Stub();
    try {
      ObjectDefineProperty(win, name, { configurable: true, get() { return Stub; }, set() {} });
      const lower = name.charAt(0).toLowerCase() + name.slice(1);
      ObjectDefineProperty(win, lower, { configurable: true, get() { return instance; }, set() {} });
    } catch (e) {}
  }
  define(['nofab', 'fuckadblock.js-3.2.0'], () => { adblockDetectorStub('FuckAdBlock'); adblockDetectorStub('BlockAdBlock'); });
  define(['nobab', 'bab-defuser'], () => { adblockDetectorStub('BlockAdBlock'); });
  define(['nobab2'], () => { adblockDetectorStub('BlockAdBlock'); });

  define(['popads-dummy', 'popads.net'], () => {
    for (const name of ['PopAds', 'popns']) {
      try { ObjectDefineProperty(win, name, { configurable: true, get: abort, set() {} }); } catch (e) {}
    }
  });

  define(['refresh-defuser'], (delay) => {
    onReady('interactive', () => {
      const meta = doc.querySelector('meta[http-equiv="refresh" i][content]');
      if (!meta) return;
      if (delay !== undefined && delay !== '') {
        const content = meta.getAttribute('content');
        meta.setAttribute('content', content.replace(/^\s*\d+/, StringCtor(parseInt(delay, 10) || 0)));
      } else {
        meta.remove();
      }
    });
  });

  define(['alert-buster'], () => { win.alert = function () {}; });

  define(['window-close-if'], (pattern) => {
    const re = toRegex(pattern || '');
    if (re.test(location.href)) {
      win.close();
      setTimeoutNative(() => { location.replace('about:blank'); }, 1);
    }
  });

  define(['prevent-canvas'], (needle) => {
    const matches = needleMatcher(needle || '');
    wrapFunction(HTMLCanvasElement.prototype, 'getContext', (target, thisArg, args) => {
      if (matches(StringCtor(args[0]))) return null;
      return ReflectApply(target, thisArg, args);
    });
  });

  define(['prevent-navigation'], (pattern) => {
    if (!win.navigation) return;
    const href = location.href;
    const re = pattern === 'location.href' ? null : toRegex(pattern || '');
    win.navigation.addEventListener('navigate', (ev) => {
      const url = ev.destination && ev.destination.url;
      if (!url) return;
      if (re ? re.test(url) : url === href) ev.preventDefault();
    });
  });

  define(['prevent-innerHTML'], (selector, pattern) => {
    const re = toRegex(pattern || '');
    const desc = ObjectGetOwnPropertyDescriptor(Element.prototype, 'innerHTML');
    if (!desc || !desc.set) return;
    ObjectDefineProperty(Element.prototype, 'innerHTML', {
      configurable: true, enumerable: desc.enumerable, get: desc.get,
      set(value) {
        if ((!selector || this.matches(selector)) && re.test(StringCtor(value))) return;
        ReflectApply(desc.set, this, [value]);
      },
    });
  });

  // Functions: arguments and return values (trusted).
  define(['trusted-replace-argument'], (path, position, rawValue, ...rest) => {
    if (!path) return;
    const extra = extras(rest, 0);
    const pos = parseInt(position || '0', 10);
    const condition = extra.condition ? toRegex(extra.condition) : null;
    let replace;
    if (rawValue && rawValue.startsWith('repl:/')) {
      const m = /^repl:\/(.+)\/(.*)\/([gimsu]*)$/.exec(rawValue);
      if (!m) return;
      const re = new RegExpCtor(m[1], m[3]);
      replace = (old) => StringCtor(old).replace(re, m[2]);
    } else if (rawValue && rawValue.startsWith('{') && rawValue.includes('"value"')) {
      try { const v = JSONparse(rawValue).value; replace = () => v; } catch (e) { return; }
    } else {
      const v = trustedValue(rawValue ?? '').value;
      replace = () => v;
    }
    const install = () => wrapPath(path, (target, thisArg, args) => {
      const index = pos >= 0 ? pos : args.length + pos;
      if (index >= 0 && index < args.length && (!condition || condition.test(StringCtor(args[index])))) {
        args[index] = replace(args[index]);
      }
      return ReflectApply(target, thisArg, args);
    });
    if (!install()) onReady('interactive', install);
  }, true);

  define(['trusted-replace-outbound-text'], (path, pattern, replacement, ...rest) => {
    if (!path) return;
    const extra = extras(rest, 0);
    const re = toRegex(pattern || '', pattern && pattern.startsWith('/') ? undefined : 'g');
    const condition = extra.condition ? toRegex(extra.condition) : null;
    wrapPath(path, (target, thisArg, args) => {
      const out = ReflectApply(target, thisArg, args);
      if (typeof out !== 'string' || (condition && !condition.test(out))) return out;
      if (extra.encoding === 'base64') {
        try { return btoa(atob(out).replace(re, replacement ?? '')); } catch (e) { return out; }
      }
      return out.replace(re, replacement ?? '');
    });
  }, true);

  define(['trusted-suppress-native-method'], (path, signature, how, stack) => {
    if (!path) return;
    const matchers = (signature || '').split('|').map((s) => s === '' ? null : toRegex(s.startsWith('"') ? s.slice(1, -1) : s));
    const stackTest = stack ? needleMatcher(stack) : null;
    wrapPath(path, (target, thisArg, args) => {
      const matches = matchers.every((m, i) => m === null || m.test(StringCtor(args[i])))
        && (!stackTest || stackTest(new Error().stack || ''));
      if (!matches) return ReflectApply(target, thisArg, args);
      if (how === 'abort') abort();
      return undefined;
    });
  }, true);

  define(['trusted-override-element-method'], (path, selector, disposition) => {
    if (!path || !selector) return;
    wrapPath(path, (target, thisArg, args) => {
      if (thisArg instanceof Element && thisArg.matches(selector)) {
        if (disposition === undefined || disposition === '' || disposition === 'throw') abort();
        return trustedValue(disposition).value;
      }
      return ReflectApply(target, thisArg, args);
    });
  }, true);

  // A fresh iframe's window would give the page untouched built-ins; hand back ours.
  define(['trusted-prevent-dom-bypass'], (path, targetProp) => {
    if (!path) return;
    wrapPath(path, (target, thisArg, args) => {
      const out = ReflectApply(target, thisArg, args);
      for (const node of args) {
        if (!(node instanceof HTMLIFrameElement)) continue;
        try {
          const frameWin = node.contentWindow;
          if (!frameWin) continue;
          if (targetProp) {
            const r = resolvePath(targetProp);
            if (r) ObjectDefineProperty(frameWin, targetProp.split('.').pop(), { value: r.owner[r.prop] });
          } else {
            ObjectDefineProperty(node, 'contentWindow', { get() { return win; } });
          }
        } catch (e) {}
      }
      return out;
    });
  }, true);

  define(['trusted-click-element'], (selectors, extraMatch, delay) => {
    if (!selectors) return;
    const list = selectors.split(/\s*,\s*/).filter(Boolean);
    const wait = parseInt(delay || '0', 10) || 0;
    const deadline = Date.now() + 10000;
    let index = 0;
    const tick = () => {
      if (index >= list.length || Date.now() > deadline) return;
      const el = doc.querySelector(list[index]);
      if (el) {
        el.click();
        index++;
        setTimeoutNative(tick, wait || 1);
        return;
      }
      setTimeoutNative(tick, 200);
    };
    onReady('complete', () => setTimeoutNative(tick, wait));
  }, true);

  define(['trusted-create-html'], (parentSelector, html, duration) => {
    if (!parentSelector || !html) return;
    onReady('interactive', () => {
      const parent = doc.querySelector(parentSelector);
      if (!parent) return;
      const t = doc.createElement('template');
      t.innerHTML = html;
      const nodes = Array.from(t.content.childNodes);
      parent.append(...nodes);
      const ms = parseInt(duration || '0', 10);
      if (ms > 0) setTimeoutNative(() => nodes.forEach((n) => n.remove()), ms);
    });
  }, true);

  define(['spoof-css'], (selector, ...pairs) => {
    if (!selector || pairs.length < 2) return;
    const props = Object.create(null);
    for (let i = 0; i + 1 < pairs.length; i += 2) props[pairs[i]] = pairs[i + 1];
    const camel = (s) => s.replace(/-([a-z])/g, (_, c) => c.toUpperCase());
    wrapFunction(win, 'getComputedStyle', (target, thisArg, args) => {
      const style = ReflectApply(target, thisArg, args);
      const el = args[0];
      if (!(el instanceof Element) || !el.matches(selector)) return style;
      return new ProxyCtor(style, {
        get(obj, prop) {
          if (typeof prop === 'string') {
            for (const k in props) if (k === prop || camel(k) === prop) return props[k];
          }
          const v = Reflect.get(obj, prop);
          if (prop === 'getPropertyValue') return (name) => (name in props ? props[name] : obj.getPropertyValue(name));
          return typeof v === 'function' ? v.bind(obj) : v;
        },
      });
    });
  });

  // ----------------------------------------------------------------- runner

  /** "name, a, b": commas inside quotes or escaped with "\," stay in the argument. */
  function parseCall(body) {
    const args = [];
    let current = '';
    let quote = '';
    for (let i = 0; i < body.length; i++) {
      const c = body[i];
      if (c === '\\' && i + 1 < body.length && body[i + 1] === ',') { current += ','; i++; continue; }
      if (quote) {
        if (c === quote) { quote = ''; continue; }
        current += c;
        continue;
      }
      if ((c === '"' || c === "'" || c === '`') && current.trim() === '') { quote = c; current = ''; continue; }
      if (c === ',') { args.push(current.trim()); current = ''; continue; }
      current += c;
    }
    args.push(current.trim());
    let name = args.shift() || '';
    if (name.endsWith('.js')) name = name.slice(0, -3);
    return { name, args };
  }

  function hostMatches(host, list) {
    for (const h of list) {
      if (h.endsWith('.*')) {
        const label = h.slice(0, -1);
        const parts = host.split('.');
        for (let i = 0; i < parts.length - 1; i++) if (parts.slice(i).join('.').startsWith(label)) return true;
      } else if (host === h || host.endsWith('.' + h)) {
        return true;
      }
    }
    return false;
  }

  /** entries: [{b: "name, args", h: [hosts], n: [not hosts], t: trusted list}] */
  return function run(entries) {
    const host = location.hostname;
    const done = new Set();
    for (const e of entries) {
      if (e.h.length && !hostMatches(host, e.h)) continue;
      if (e.n.length && hostMatches(host, e.n)) continue;
      if (done.has(e.b)) continue;
      done.add(e.b);
      const { name, args } = parseCall(e.b);
      const fn = registry[name];
      if (!fn) continue;
      if (trustedOnly.has(name) && !e.t) continue;
      try { fn(...args); } catch (err) {}
    }
  };
})();
