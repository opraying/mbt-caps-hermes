///|
/// Generic Hermes mounting of an `opraying/caps` `CapMount`.

///|
/// Hermes engine extension serving `mount` as `__host.<ns>`.
///
/// - The host is created on the first read of `__host.<ns>` (lazy cap), or at
///   install for an `eager` mount; ops
///   are the table's ops, arguments checked against their descriptors.
///   Structured arguments (`Record` / `List` / `Tagged`) travel as JSON
///   text: a small setup script stringifies objects the guest passes. An
///   `Err` becomes a JS exception `"<code>: <message>"`.
/// - Each frame (`on_begin_frame`) the host is pumped and its events are
///   emitted on the session's host-event router as one JSON-array batch per
///   channel. While the guest has no `__hostEvent` listener the router keeps
///   them; this glue bounds a channel to its `EventSpec::buffer` events
///   (oldest dropped) and keeps only the latest for a `State` channel.
/// - A channel's `poll_op` returns what has not been pushed yet (router
///   backlog, then the host), so push and pull never split one stream.
/// - Each channel gets `__host.<ns>.on<Channel>Event(cb)`: `cb` receives
///   every payload; it returns the unsubscribe function. It chains onto
///   `globalThis.__hostEvent` (keeping a listener already there); a guest
///   that assigns `__hostEvent` itself afterwards replaces the chain.
/// - Reload applies `mount.on_reload`; undelivered events of channels with
///   `survives_reload` are re-emitted after the reload, the rest dropped.
///   Destroy closes the host.
pub fn[H] extension_of(
  mount : @cap_mount.CapMount[H],
) -> @extension.EngineExtension {
  let table = mount.table
  let ns = table.ns
  let cap = mount.instance()
  let router : Ref[@extension.HostEventRouter?] = { val: None, }
  // Undelivered events of reload-surviving channels, re-emitted next frame.
  let stash : Array[@cap_mount.CapEvent] = []
  let emit = fn(
    r : @extension.HostEventRouter,
    events : Array[@cap_mount.CapEvent],
  ) {
    for channel in event_channels(events) {
      let fresh = events
        .filter(fn(e) { e.channel == channel })
        .map(fn(e) { e.payload })
      emit_channel(r, table.event(channel), channel, fresh)
    }
  }
  let pull = fn(r : @extension.HostEventRouter?, channel : String) -> String {
    let items : Array[Json] = []
    if r is Some(r) {
      items.append(batch_items(r.take_channel(channel)))
    }
    let others : Array[@cap_mount.CapEvent] = []
    for e in cap.pump() {
      if e.channel == channel {
        items.push(e.payload)
      } else {
        others.push(e)
      }
    }
    if r is Some(r) {
      emit(r, others)
    }
    Json::array(items).stringify()
  }
  @extension.EngineExtension::new(
    ns,
    install=fn(session, ctx) {
      router.val = Some(ctx.host_events)
      if mount.eager {
        ignore(cap.host())
      }
      session.install_lazy_cap(
        ns,
        fn() {
          ignore(cap.host())
          let svc = @HostSession.CapService::system(ns, table.names(), fn(
            op,
            args,
            _ctx,
          ) {
            for ev in table.events {
              if ev.poll_op == Some(op) {
                return Ok(Str(pull(router.val, ev.channel)))
              }
            }
            match cap.dispatch(op, args) {
              Ok(ret) => Ok(ret)
              Err(e) => Err(e.to_string())
            }
          })
          (svc, None)
        },
        setup_js=cap_setup_js(table),
      ) catch {
        e => return Err("install \{ns} cap failed: \{e}")
      }
      Ok(())
    },
    on_begin_frame=fn() {
      guard router.val is Some(r) else { return }
      if !stash.is_empty() {
        let saved = stash.copy()
        stash.clear()
        emit(r, saved)
      }
      let events = cap.pump()
      if !events.is_empty() {
        emit(r, events)
      }
    },
    has_pending_io=fn() { !stash.is_empty() || cap.has_pending() },
    on_reload=fn() {
      for ev in table.events {
        if ev.survives_reload && router.val is Some(r) {
          for p in batch_items(r.take_channel(ev.channel)) {
            stash.push({ channel: ev.channel, payload: p, })
          }
        }
      }
      cap.reload()
      if cap.is_live() {
        for e in (mount.take_events)(cap.host()) {
          if table.event(e.channel) is Some(ev) && ev.survives_reload {
            stash.push(e)
          }
        }
      }
    },
    on_destroy=fn() {
      stash.clear()
      cap.close()
    },
  )
}

///|
/// Distinct channels of `events`, in first-seen order.
fn event_channels(events : Array[@cap_mount.CapEvent]) -> Array[String] {
  let out : Array[String] = []
  for e in events {
    if !out.contains(e.channel) {
      out.push(e.channel)
    }
  }
  out
}

///|
/// Items of JSON-array batches (non-array batches are kept as one item).
fn batch_items(batches : Array[String]) -> Array[Json] {
  let items : Array[Json] = []
  for b in batches {
    let parsed : Json? = Some(@json.parse(b)) catch { _ => None }
    match parsed {
      Some(Array(xs)) => items.append(xs)
      Some(other) => items.push(other)
      None => ()
    }
  }
  items
}

///|
/// Emit `fresh` on `channel` as one batch, merged with what is still
/// undelivered and bounded by the channel's spec.
fn emit_channel(
  r : @extension.HostEventRouter,
  spec : @cap_table.EventSpec?,
  channel : String,
  fresh : Array[Json],
) -> Unit {
  let backlog = r.take_channel(channel)
  let items : Array[Json] = match spec {
    Some({ kind: State, .. }) => []
    _ => batch_items(backlog)
  }
  items.append(fresh)
  let keep = match spec {
    Some({ kind: State, .. }) => 1
    Some(s) => s.buffer.max(1)
    None => 256
  }
  let start = (items.length() - keep).max(0)
  r.emit(channel, Json::array(items[start:].to_owned()).stringify())
}

///|
/// Setup script run when `__host.<ns>` materializes: JSON-stringify object
/// arguments of structured parameters and add the `on<Channel>Event`
/// helpers. Empty when the table needs neither.
fn[H] cap_setup_js(table : @cap_table.CapTable[H]) -> String {
  let wraps = StringBuilder()
  for op in table.ops {
    let idx : Array[String] = []
    for i, a in op.args {
      if a.1.is_structured(types=table.types) {
        idx.push(i.to_string())
      }
    }
    if !idx.is_empty() {
      wraps.write_string(
        "  wrap(\{Json::string(op.name).stringify()}, [\{idx.join(", ")}]);\n",
      )
    }
  }
  let helpers = StringBuilder()
  for ev in table.events {
    helpers.write_string(
      "  ns[\{Json::string(ev.helper_name()).stringify()}] = (cb) => on(\{Json::string(ev.channel).stringify()}, cb);\n",
    )
  }
  if wraps.is_empty() && helpers.is_empty() {
    return ""
  }
  let ns_lit = Json::string(table.ns).stringify()
  (
    $|(() => {
    $|  const g = globalThis;
    $|  const ns = g.__host && g.__host[\{ns_lit}];
    $|  if (!ns) return;
    $|  const wrap = (name, idx) => {
    $|    const f = ns[name];
    $|    ns[name] = function (...a) {
    $|      for (const i of idx) {
    $|        const v = a[i];
    $|        if (v !== null && typeof v === "object" && !ArrayBuffer.isView(v) && !(v instanceof ArrayBuffer)) a[i] = JSON.stringify(v);
    $|      }
    $|      return f.apply(this, a);
    $|    };
    $|  };
    $|  const on = (channel, cb) => {
    $|    if (typeof cb !== "function") throw new TypeError("listener must be a function");
    $|    const bus = g.__hostEventSubs || (g.__hostEventSubs = { channels: new Map(), prev: undefined, fn: undefined, busy: false });
    $|    if (g.__hostEvent !== bus.fn || !bus.fn) {
    $|      bus.prev = typeof g.__hostEvent === "function" ? g.__hostEvent : undefined;
    $|      bus.fn = (ch, payload) => {
    $|        if (bus.busy) return;
    $|        bus.busy = true;
    $|        try { if (bus.prev) bus.prev(ch, payload); } finally { bus.busy = false; }
    $|        const set = bus.channels.get(ch);
    $|        if (set) for (const f of Array.from(set)) f(payload);
    $|      };
    $|      g.__hostEvent = bus.fn;
    $|    }
    $|    let set = bus.channels.get(channel);
    $|    if (!set) bus.channels.set(channel, (set = new Set()));
    $|    const fn = (payload) => {
    $|      let items;
    $|      try { items = JSON.parse(payload); } catch (_) { return; }
    $|      for (const item of Array.isArray(items) ? items : [items]) cb(item);
    $|    };
    $|    set.add(fn);
    $|    return () => { set.delete(fn); };
    $|  };
    $|\{wraps.to_string()}\{helpers.to_string()}})();
  )
}
