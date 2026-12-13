// Generic guest-side glue of CapsHermes `extension_of`, shared by every
// CapTable. Shipped as Hermes bytecode (lean slices cannot parse JS source):
// `scripts/gen-prelude-hbc.sh` regenerates CapsHermes/cap_helpers_hbc.mbt.
//
// Evaluated once per runtime; the completion value (also kept as the
// non-enumerable `globalThis.__hostCapHelpers`) is the helper object. When
// `__host.<ns>` materializes, the host calls
// `__hostCapHelpers.setup(ns, specJson)` with
// `{"wrap": [[op, [argIndex, ...]], ...], "on": [[helperName, channel], ...]}`:
// - wrap: object arguments of structured parameters travel as JSON text;
// - on: `__host.<ns>[helperName](cb)` calls `cb` once per payload of
//   `channel` and returns the unsubscribe function. It chains onto
//   `globalThis.__hostEvent` (keeping a listener already there); a guest
//   that assigns `__hostEvent` itself afterwards replaces the chain.
(function () {
  const g = globalThis;
  if (g.__hostCapHelpers !== undefined) return g.__hostCapHelpers;
  function wrap(ns, name, idx) {
    const f = ns[name];
    ns[name] = function (...a) {
      for (const i of idx) {
        const v = a[i];
        if (v !== null && typeof v === "object" && !ArrayBuffer.isView(v) && !(v instanceof ArrayBuffer)) a[i] = JSON.stringify(v);
      }
      return f.apply(this, a);
    };
  }
  function parseRet(ns, name) {
    const f = ns[name];
    if (typeof f !== "function") return;
    const wrapped = function (...a) {
      const r = f.apply(this, a);
      if (r === undefined || r === null) return null;
      if (typeof r === "string") {
        if (r === "") throw new Error("invalid empty JSON return from " + name);
        return JSON.parse(r);
      }
      return r;
    };
    wrapped.__raw = f;
    ns[name] = wrapped;
  }
  function optRet(ns, name) {
    const f = ns[name];
    if (typeof f !== "function") return;
    const wrapped = function (...a) {
      const r = f.apply(this, a);
      return r === undefined ? null : r;
    };
    wrapped.__raw = f.__raw || f;
    ns[name] = wrapped;
  }
  function attachBus(channel, subscriber) {
    const bus = g.__hostEventSubs || (g.__hostEventSubs = { channels: new Map(), prev: undefined, fn: undefined, busy: false });
    if (g.__hostEvent !== bus.fn || !bus.fn) {
      bus.prev = typeof g.__hostEvent === "function" ? g.__hostEvent : undefined;
      bus.fn = (ch, payload) => {
        if (bus.busy) return;
        bus.busy = true;
        try { if (bus.prev) bus.prev(ch, payload); } finally { bus.busy = false; }
        const set = bus.channels.get(ch);
        if (set) for (const f of Array.from(set)) f(payload);
      };
      g.__hostEvent = bus.fn;
    }
    let set = bus.channels.get(channel);
    if (!set) bus.channels.set(channel, (set = new Set()));
    set.add(subscriber);
    return () => { set.delete(subscriber); };
  }
  function on(channel, cb) {
    if (typeof cb !== "function") throw new TypeError("listener must be a function");
    return attachBus(channel, (payload) => {
      let items;
      try { items = JSON.parse(payload); } catch (_) { return; }
      for (const item of Array.isArray(items) ? items : [items]) cb(item);
    });
  }
  function onRawBatch(channel, cb) {
    if (typeof cb !== "function") throw new TypeError("listener must be a function");
    return attachBus(channel, (payload) => {
      cb(typeof payload === "string" ? payload : JSON.stringify(payload));
    });
  }
  function setup(nsName, specJson) {
    const ns = g.__host && g.__host[nsName];
    if (!ns) return;
    const spec = JSON.parse(specJson);
    if (spec.wrap) spec.wrap.forEach((w) => wrap(ns, w[0], w[1]));
    if (spec.parse) spec.parse.forEach((p) => parseRet(ns, p));
    if (spec.opt) spec.opt.forEach((o) => optRet(ns, o));
    if (spec.on) spec.on.forEach((e) => {
      const channel = e[1];
      const fn = (cb) => on(channel, cb);
      fn.__rawBatch = (cb) => onRawBatch(channel, cb);
      ns[e[0]] = fn;
    });
  }
  const helpers = Object.freeze({ setup: setup });
  Object.defineProperty(g, "__hostCapHelpers", { value: helpers, writable: false, enumerable: false, configurable: true });
  return helpers;
})();
