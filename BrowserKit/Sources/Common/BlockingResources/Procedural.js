/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

// Veilryn procedural cosmetic filters: the selector operators uBlock Origin
// documents ("Procedural cosmetic filters" in its wiki) that a stylesheet
// can't express, plus the :style() and :remove() actions. Written for
// Veilryn; no uBlock Origin code.
//
// Runs in an isolated world (the page can't see or change this code) at
// document start, in every frame. ContentBlocker appends:
//   veilrynProcedural(<entries for this site>);

var veilrynProcedural = (function () {
  'use strict';

  const doc = document;
  const token = 'v' + Math.random().toString(36).slice(2, 10);

  function toRegex(arg) {
    const m = /^\/(.+)\/([imsu]*)$/.exec(arg);
    if (m) { try { return new RegExp(m[1], m[2]); } catch (e) { return /(?!)/; } }
    return new RegExp(arg.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
  }

  // ------------------------------------------------------------- parsing

  const operators = ['has-text', 'upward', 'xpath', 'matches-css', 'matches-css-before', 'matches-css-after',
    'matches-attr', 'matches-path', 'matches-prop', 'min-text-length', 'watch-attr', 'others', 'if', 'if-not',
    'has', 'not', 'nth-ancestor', 'shadow', 'remove', 'style', 'remove-attr', 'remove-class'];
  const proceduralNames = new Set(operators.filter((o) => o !== 'has' && o !== 'not'));
  const actions = new Set(['remove', 'style', 'remove-attr', 'remove-class']);

  /** Finds ":op(" at the top level (outside brackets, parentheses and quotes). */
  function findOperator(s, from) {
    let depth = 0, bracket = 0, quote = '';
    for (let i = from; i < s.length; i++) {
      const c = s[i];
      if (quote) { if (c === '\\') { i++; continue; } if (c === quote) quote = ''; continue; }
      if (c === '"' || c === "'") { quote = c; continue; }
      if (c === '[') bracket++;
      else if (c === ']') bracket--;
      else if (c === '(') depth++;
      else if (c === ')') depth--;
      else if (c === ':' && depth === 0 && bracket === 0) {
        const m = /^:([a-z-]+)\(/.exec(s.slice(i));
        if (m && operators.includes(m[1])) {
          // :has() and :not() are plain CSS unless their argument is procedural.
          if ((m[1] === 'has' || m[1] === 'not')) {
            const end = closeParen(s, i + m[0].length - 1);
            if (end < 0) return null;
            const inner = s.slice(i + m[0].length, end);
            if (!isProcedural(inner)) continue;
          }
          return { index: i, name: m[1], open: i + m[0].length - 1 };
        }
      }
    }
    return null;
  }

  function closeParen(s, open) {
    let depth = 0, quote = '';
    for (let i = open; i < s.length; i++) {
      const c = s[i];
      if (quote) { if (c === '\\') { i++; continue; } if (c === quote) quote = ''; continue; }
      if (c === '"' || c === "'") { quote = c; continue; }
      if (c === '(') depth++;
      else if (c === ')') { depth--; if (depth === 0) return i; }
    }
    return -1;
  }

  function isProcedural(s) {
    for (const name of proceduralNames) if (s.includes(':' + name + '(')) return true;
    return /:(has|not)\(/.test(s) && /:(has-text|upward|xpath|matches-|min-text-length|watch-attr|others|if|if-not|nth-ancestor|shadow)\(/.test(s);
  }

  /** "base:op(arg):op(arg)..." -> { base, steps: [{name, arg}], action } */
  function compile(selector) {
    const steps = [];
    let first = findOperator(selector, 0);
    const base = (first ? selector.slice(0, first.index) : selector).trim();
    let pos = first ? first.index : selector.length;
    while (first) {
      const end = closeParen(selector, first.open);
      if (end < 0) return null;
      const arg = selector.slice(first.open + 1, end).trim();
      steps.push({ name: first.name, arg });
      pos = end + 1;
      first = findOperator(selector, pos);
      // CSS after an operator (e.g. ":upward(2) > .ad") continues as a relative selector.
      const between = selector.slice(pos, first ? first.index : selector.length).trim();
      if (between) steps.push({ name: 'spath', arg: between });
    }
    let action = null;
    if (steps.length && actions.has(steps[steps.length - 1].name)) action = steps.pop();
    const program = { base, steps, action };
    for (const step of steps) {
      if (['has', 'not', 'if', 'if-not'].includes(step.name)) step.sub = compile(step.arg);
      if (step.name === 'has-text' || step.name === 'matches-path') step.re = toRegex(step.arg);
      if (step.name === 'matches-css' || step.name === 'matches-css-before' || step.name === 'matches-css-after') {
        const colon = step.arg.indexOf(':');
        step.prop = step.arg.slice(0, colon).trim();
        step.re = toRegex(step.arg.slice(colon + 1).trim());
        step.pseudo = step.name.endsWith('before') ? '::before' : step.name.endsWith('after') ? '::after' : null;
      }
      if (step.name === 'matches-attr' || step.name === 'matches-prop') {
        const eq = step.arg.indexOf('=');
        const unquote = (s) => s.trim().replace(/^"(.*)"$/, '$1');
        step.key = toRegex(unquote(eq < 0 ? step.arg : step.arg.slice(0, eq)));
        step.keyRaw = unquote(eq < 0 ? step.arg : step.arg.slice(0, eq));
        step.value = eq < 0 ? null : toRegex(unquote(step.arg.slice(eq + 1)));
      }
    }
    return program;
  }

  // ------------------------------------------------------------ matching

  function query(root, selector) {
    try {
      if (/^\s*[>+~]/.test(selector)) return Array.from(root.querySelectorAll(':scope ' + selector));
      return Array.from(root.querySelectorAll(selector));
    } catch (e) { return []; }
  }

  function run(program, roots) {
    let nodes = program.base ? roots.flatMap((r) => query(r, program.base)) : roots.slice();
    if (!program.base && roots.length === 1 && roots[0] === doc && program.steps.length && program.steps[0].name !== 'xpath') {
      nodes = [doc.documentElement];
    }
    for (const step of program.steps) {
      nodes = apply(step, nodes);
      if (nodes.length === 0) break;
    }
    return Array.from(new Set(nodes));
  }

  function textOf(n) { return n.textContent || ''; }

  function apply(step, nodes) {
    switch (step.name) {
      case 'has-text': return nodes.filter((n) => step.re.test(textOf(n)));
      case 'min-text-length': { const min = parseInt(step.arg, 10) || 0; return nodes.filter((n) => textOf(n).length >= min); }
      case 'upward':
      case 'nth-ancestor': {
        const count = /^\d+$/.test(step.arg) ? parseInt(step.arg, 10) : null;
        return nodes.map((n) => {
          if (count !== null) { let p = n; for (let i = 0; i < count && p; i++) p = p.parentElement; return p; }
          return n.parentElement ? n.parentElement.closest(step.arg) : null;
        }).filter(Boolean);
      }
      case 'xpath': {
        const out = [];
        const contexts = nodes.length ? nodes : [doc];
        for (const ctx of contexts) {
          try {
            const r = doc.evaluate(step.arg, ctx, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null);
            for (let i = 0; i < r.snapshotLength; i++) {
              const n = r.snapshotItem(i);
              if (n.nodeType === 1) out.push(n);
            }
          } catch (e) {}
        }
        return out;
      }
      case 'matches-css':
      case 'matches-css-before':
      case 'matches-css-after':
        return nodes.filter((n) => {
          const v = getComputedStyle(n, step.pseudo).getPropertyValue(step.prop);
          return step.re.test(v);
        });
      case 'matches-attr':
        return nodes.filter((n) => Array.from(n.attributes).some((a) =>
          (step.keyRaw.startsWith('/') ? step.key.test(a.name) : a.name === step.keyRaw)
          && (step.value === null || step.value.test(a.value))));
      case 'matches-prop':
        return nodes.filter((n) => {
          let v = n;
          for (const p of step.keyRaw.split('.')) { if (v === null || v === undefined) return false; v = v[p]; }
          return step.value === null ? v !== undefined : step.value.test(String(v));
        });
      case 'matches-path':
        return step.re.test(location.pathname + location.search) ? nodes : [];
      case 'has':
      case 'if':
        return nodes.filter((n) => step.sub && run(step.sub, [n]).length > 0);
      case 'not':
      case 'if-not':
        return nodes.filter((n) => step.sub && run(step.sub, [n]).length === 0);
      case 'shadow':
        return nodes.flatMap((n) => (n.shadowRoot ? query(n.shadowRoot, step.arg) : []));
      case 'spath':
        return nodes.flatMap((n) => query(n, step.arg.startsWith('>') || step.arg.startsWith('+') || step.arg.startsWith('~') ? step.arg : ' ' + step.arg));
      case 'others': {
        // Everything but the matched elements, their ancestors and descendants.
        const keep = new Set();
        for (const n of nodes) { let p = n; while (p) { keep.add(p); p = p.parentElement; } }
        const out = [];
        for (const n of nodes) {
          let p = n;
          while (p && p.parentElement) {
            for (const sib of p.parentElement.children) if (!keep.has(sib)) out.push(sib);
            p = p.parentElement;
          }
        }
        return out;
      }
      case 'watch-attr':
        return nodes;  // the observer watches attributes for every filter
      default:
        return [];
    }
  }

  // -------------------------------------------------------------- actions

  let sheet = null;
  let cssText = '';
  function addCSS(rule) {
    cssText += rule + '\n';
    if (!sheet) {
      sheet = doc.createElement('style');
      sheet.setAttribute('data-' + token, '');
    }
    sheet.textContent = cssText;
    attachSheet();
  }
  function attachSheet() {
    if (!sheet) return;
    const parent = doc.head || doc.documentElement;
    if (parent && sheet.parentNode !== parent) parent.appendChild(sheet);
  }

  const styleTokens = new Map();
  function act(program, nodes) {
    const action = program.action;
    if (!action) {
      for (const n of nodes) n.setAttribute(token, '');
      return;
    }
    switch (action.name) {
      case 'remove': for (const n of nodes) n.remove(); break;
      case 'remove-attr': {
        const re = toRegex(action.arg);
        for (const n of nodes) for (const a of Array.from(n.attributes)) {
          if (action.arg.startsWith('/') ? re.test(a.name) : a.name === action.arg) n.removeAttribute(a.name);
        }
        break;
      }
      case 'remove-class': {
        const re = toRegex(action.arg);
        for (const n of nodes) for (const c of Array.from(n.classList)) {
          if (action.arg.startsWith('/') ? re.test(c) : c === action.arg) n.classList.remove(c);
        }
        break;
      }
      case 'style': {
        let attr = styleTokens.get(program);
        if (!attr) {
          attr = token + styleTokens.size;
          styleTokens.set(program, attr);
          addCSS(`[${attr}] { ${safeDeclarations(action.arg)} }`);
        }
        for (const n of nodes) n.setAttribute(attr, '');
        break;
      }
    }
  }

  /** :style() must not load anything or run code. */
  function safeDeclarations(decl) {
    if (/url\s*\(|expression\s*\(|javascript:|@import|[{}<\\]/i.test(decl)) return '';
    return decl;
  }

  // ---------------------------------------------------------------- start

  return function start(entries) {
    const host = location.hostname;
    const programs = [];
    const seen = new Set();
    for (const e of entries) {
      if (seen.has(e.s)) continue;
      if (e.h.length && !matchesHost(host, e.h)) continue;
      if (e.n.length && matchesHost(host, e.n)) continue;
      seen.add(e.s);
      const program = compile(e.s);
      if (!program) continue;
      // Plain CSS with :style(): a stylesheet rule is enough.
      if (program.steps.length === 0 && program.action && program.action.name === 'style' && program.base) {
        const d = safeDeclarations(program.action.arg);
        if (d) addCSS(`${program.base} { ${d} }`);
        continue;
      }
      // HTML filters (##^): remove matching elements as early as possible.
      if (e.k === 'html' && !program.action) program.action = { name: 'remove', arg: '' };
      programs.push(program);
    }
    if (programs.length === 0 && !sheet) return;
    addCSS(`[${token}] { display: none !important; }`);

    const pass = () => {
      attachSheet();
      for (const p of programs) {
        let nodes;
        try { nodes = run(p, [doc]); } catch (e) { continue; }
        if (nodes.length) act(p, nodes);
      }
    };
    let scheduled = false;
    const schedule = () => {
      if (scheduled) return;
      scheduled = true;
      setTimeout(() => { scheduled = false; pass(); }, 50);
    };
    const observer = new MutationObserver((records) => {
      // HTML filters act at once, before inserted scripts can run.
      if (programs.some((p) => p.action && p.action.name === 'remove')) {
        for (const r of records) for (const n of r.addedNodes) {
          if (n.nodeType !== 1) continue;
          for (const p of programs) {
            if (p.action?.name !== 'remove' || !p.base) continue;
            try { if (n.matches(p.base) && run({ ...p, base: '' }, [n]).length) n.remove(); } catch (e) {}
          }
        }
      }
      schedule();
    });
    const watchAttrs = programs.some((p) => p.steps.some((s) => s.name === 'watch-attr' || s.name.startsWith('matches-')));
    const begin = () => observer.observe(doc.documentElement || doc, { childList: true, subtree: true, attributes: watchAttrs, characterData: false });
    if (doc.documentElement) begin(); else doc.addEventListener('readystatechange', begin, { once: true });
    if (doc.readyState === 'loading') doc.addEventListener('DOMContentLoaded', pass, { once: true });
    pass();
  };

  function matchesHost(host, list) {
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
})();
