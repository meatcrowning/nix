(() => {
  // Local addition to Xbox 360 Blades (added by sys/gme/steam-millennium.nix).
  // The theme's CSS targets readable class names (.contextMenuContents,
  // html.ContextMenuPopup, .NotificationsMenu...), but this Steam build puts
  // only the hashed CSS-module names on elements. Mirror each hashed class
  // with its readable name, taken from Steam's own webpack class modules.
  if (window.__x360Readable) return;
  window.__x360Readable = true;

  const HASH = /^[A-Za-z0-9_-]{16,32}$/;
  function buildMap() {
    const contexts = [window];
    try { if (window.opener) contexts.push(window.opener); } catch { }
    try { if (window.top && window.top !== window) contexts.push(window.top); } catch { }
    for (const context of contexts) {
      let chunk;
      try { chunk = context.webpackChunksteamui; } catch { continue; }
      if (!chunk || typeof chunk.push !== 'function') continue;
      let require;
      try { chunk.push([[Symbol('x360-readable')], {}, r => { require = r; }]); } catch { continue; }
      if (!require || !require.c) continue;
      const map = new Map();
      for (const id of Object.keys(require.c)) {
        const exports = require.c[id] && require.c[id].exports;
        if (!exports || typeof exports !== 'object') continue;
        let keys;
        try { keys = Object.keys(exports); } catch { continue; }
        if (keys.length === 0 || keys.length > 1000) continue;
        for (const key of keys) {
          let value;
          try { value = exports[key]; } catch { continue; }
          if (typeof value === 'string' && value !== key && HASH.test(value) && /[A-Z0-9_-]/.test(value)) {
            map.set(value, key);
          }
        }
      }
      if (map.size) return map;
    }
    return null;
  }

  const added = new WeakMap();
  let map = null;

  function tag(el) {
    if (!el.classList) return;
    const want = new Set();
    for (const name of Array.from(el.classList)) {
      const readable = map.get(name);
      if (readable) want.add(readable);
    }
    // Only names this shim added are ever removed; Steam's own literal
    // classes (contextMenuItem, DialogButton...) stay untouched.
    const ours = added.get(el) || new Set();
    for (const name of ours) {
      if (!want.has(name)) { el.classList.remove(name); ours.delete(name); }
    }
    for (const name of want) {
      if (!el.classList.contains(name)) { el.classList.add(name); ours.add(name); }
    }
    if (ours.size) added.set(el, ours);
    else added.delete(el);
  }

  function sweep(root) {
    if (!root || root.nodeType !== 1) return;
    tag(root);
    for (const el of root.querySelectorAll('[class]')) tag(el);
  }

  function start() {
    map = buildMap();
    if (!map) return false;
    sweep(document.documentElement);
    new MutationObserver(records => {
      for (const record of records) {
        if (record.type === 'attributes') tag(record.target);
        else for (const node of record.addedNodes) sweep(node);
      }
    }).observe(document.documentElement, {
      subtree: true, childList: true, attributes: true, attributeFilter: ['class'],
    });
    return true;
  }

  if (!start()) {
    let tries = 0;
    const timer = setInterval(() => { if (start() || ++tries >= 120) clearInterval(timer); }, 250);
  }
})();
