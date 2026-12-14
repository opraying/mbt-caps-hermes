///|
/// Generic Hermes mounting of an `opraying/caps` `CapMount`.

///|
/// Wire channel name on Hermes `HostEventRouter` / `globalThis.__hostEvent`.
/// Built-in non-dotted namespaces keep their bare channel name for backwards
/// compatibility (e.g. `"tray"`, `"deep_link"`), while third-party dotted
/// namespaces qualify channels as `"<ns>::<channel>"` so two plugins sharing a
/// short channel name (e.g. `"detection"`) never collide on the JS event bus.
fn hermes_event_channel(ns : String, channel : String) -> String {
  if ns.contains(".") {
    "\{ns}::\{channel}"
  } else {
    channel
  }
}

///|
fn release_quiet(v : @HermesRuntime.Value) -> Unit {
  v.release() catch {
    _ => ()
  }
}

///|
fn check_attached_bytes_view(
  ctx : @HermesRuntime.CallContext,
  out_idx : Int32,
) -> Result[Unit, String] {
  let v = ctx.arg_value(out_idx)
  defer release_quiet(v)
  let ok = v.is_bytes_view() catch { e => return Err("\{e}") }
  if !ok {
    return Err(
      "expected attached ArrayBuffer, TypedArray, or DataView at arg \{out_idx}",
    )
  }
  let has_buf = v.has("buffer") catch { e => return Err("\{e}") }
  if has_buf {
    let buf = v.get("buffer") catch { e => return Err("\{e}") }
    defer release_quiet(buf)
    let buf_ok = buf.is_bytes_view() catch { e => return Err("\{e}") }
    if !buf_ok {
      return Err(
        "detached ArrayBuffer or invalid backing buffer at arg \{out_idx}",
      )
    }
  }
  Ok(())
}

///|
fn make_output_buffer(
  ctx : @HermesRuntime.CallContext,
  out_idx : Int32,
) -> @cap_table.OutputBuffer {
  {
    byte_length: fn() {
      match check_attached_bytes_view(ctx, out_idx) {
        Ok(_) => ()
        Err(msg) => return Err(msg)
      }
      Ok(ctx.arg_byte_length(out_idx)) catch {
        e => Err("\{e}")
      }
    },
    write: fn(data) {
      match check_attached_bytes_view(ctx, out_idx) {
        Ok(_) => ()
        Err(msg) => return Err(msg)
      }
      Ok(ctx.write_output_bytes(out_idx, data)) catch {
        e => Err("\{e}")
      }
    },
  }
}

///|
fn mounted_cap_service(
  cap : @cap_mount.AnyMountedCap,
  pull_channel : (String) -> String,
  before_dispatch~ : (() -> Result[Unit, String])? = None,
) -> @HostSession.CapService {
  let ns = cap.ns
  let poll_channels : Map[Int32, String] = Map([])
  for ev in cap.events {
    if ev.poll_op is Some(pop) {
      for i, op_spec in cap.ops {
        if op_spec.name == pop {
          poll_channels[i] = ev.channel
          break
        }
      }
    }
  }
  let outputs = cap.op_outputs()
  @HostSession.CapService::system(
    ns,
    cap.op_names(),
    outputs=outputs[:],
    dispatch_ord=Some(fn(ord, args, ctx) {
      if before_dispatch is Some(check) {
        match check() {
          Err(msg) => return Err(msg)
          Ok(_) => ()
        }
      }
      if poll_channels.get(ord) is Some(ch) {
        return Ok(Str(pull_channel(ch)))
      }
      let out_buf = if ord >= 0 && ord < outputs.length() && outputs[ord] >= 0 {
        Some(make_output_buffer(ctx, outputs[ord]))
      } else {
        None
      }
      match (cap.dispatch_ordinal_with_output)(ord, args, out_buf) {
        Ok(ret) => Ok(ret)
        Err(e) => Err(e.to_string())
      }
    }),
    fn(op, _args, _ctx) { Err("unsupported op: \{ns}.\{op}") },
  )
}

///|
/// Hermes engine extension serving an erased `AnyMountedCap` as `__host.<ns>`.
pub fn extension_of_erased(
  cap : @cap_mount.AnyMountedCap,
  manage_lifecycle~ : Bool = true,
  install_prelude? : (@HostSession.Session) -> Result[Unit, String],
  on_install? : (@extension.ExtensionContext) -> Unit,
) -> @extension.EngineExtension {
  let ns = cap.ns
  let helper_spec = cap_helper_spec_erased(cap)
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
      emit_channel(
        r,
        cap.event(channel),
        hermes_event_channel(ns, channel),
        fresh,
      )
    }
  }
  let pull = fn(r : @extension.HostEventRouter?, channel : String) -> String {
    let items : Array[Json] = []
    if r is Some(r) {
      items.append(
        batch_items(r.take_channel(hermes_event_channel(ns, channel))),
      )
    }
    let others : Array[@cap_mount.CapEvent] = []
    for e in (cap.pump)() {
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
      if on_install is Some(f) {
        f(ctx)
      }
      if cap.eager {
        (cap.ensure_live)()
      }
      session.install_lazy_cap(
        ns,
        fn() {
          (cap.ensure_live)()
          (mounted_cap_service(cap, fn(ch) { pull(router.val, ch) }), None)
        },
        setup_fn?=helper_spec.map(fn(spec) {
          fn(rt : @HermesRuntime.Runtime) raise {
            install_cap_helpers(rt, ns, spec)
          }
        }),
      ) catch {
        e => return Err("install \{ns} cap failed: \{e}")
      }
      Ok(())
    },
    install_prelude=install_prelude,
    on_begin_frame=fn() {
      guard router.val is Some(r) else { return }
      if !stash.is_empty() {
        let saved = stash.copy()
        stash.clear()
        emit(r, saved)
      }
      let events = (cap.pump)()
      if !events.is_empty() {
        emit(r, events)
      }
    },
    on_step_frame=fn(_rt) {
      if manage_lifecycle {
        (cap.step_frame)()
      } else {
        false
      }
    },
    has_pending_io=fn() { !stash.is_empty() || (cap.has_pending)() },
    on_reload=fn() {
      for ev in cap.events {
        if ev.survives_reload && router.val is Some(r) {
          for
            p in batch_items(
              r.take_channel(hermes_event_channel(ns, ev.channel)),
            ) {
            stash.push({ channel: ev.channel, payload: p, })
          }
        }
      }
      if manage_lifecycle {
        if (cap.is_live)() {
          for e in (cap.take_events)() {
            if cap.event(e.channel) is Some(ev) && ev.survives_reload {
              stash.push(e)
            }
          }
        }
        (cap.reload)()
      }
    },
    on_destroy=fn() {
      stash.clear()
      if manage_lifecycle {
        (cap.close)()
      }
    },
  )
}

///|
/// Hermes engine extension serving `mount` as `__host.<ns>`.
///
/// - The host is created on the first read of `__host.<ns>` (lazy cap), or at
///   install for an `eager` mount; ops
///   are the table's ops, arguments checked against their descriptors.
///   Structured arguments (`Record` / `List` / `Tagged`) travel as JSON
///   text: the bytecode helpers (`js/cap_helpers.js`) stringify objects the
///   guest passes. An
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
  manage_lifecycle~ : Bool = true,
  install_prelude? : (@HostSession.Session) -> Result[Unit, String],
  on_install? : (@extension.ExtensionContext) -> Unit,
) -> @extension.EngineExtension {
  extension_of_erased(
    mount.erase(),
    manage_lifecycle~,
    install_prelude?,
    on_install?,
  )
}

///|
/// Mount an entire `@cap_session.CapSession` onto Hermes: one lifecycle
/// coordinator (`poll_tasks`, `pump`, `step_frame`, `reload`, `close`) plus
/// one `__host.<ns>` lazy extension per mounted capability sharing the exact
/// same `CapSession` event/dispatch pipeline (safe for Mode 2 MoonBit+JS).
pub fn extensions_of_session(
  session : @cap_session.CapSession,
  close_on_destroy~ : Bool = true,
  preludes~ : Map[String, (@HostSession.Session) -> Result[Unit, String]] = Map([]),
  web_preludes~ : CapsPreludes = CapsPreludes::none(),
  extra~ : Array[@extension.EngineExtension] = [],
) -> Array[@extension.EngineExtension] {
  let merged_preludes = default_session_preludes(web_preludes)
  for k, v in preludes {
    merged_preludes[k] = v
  }
  let router : Ref[@extension.HostEventRouter?] = { val: None, }
  let installed : Ref[Bool] = { val: false, }
  let hook_epoch : Ref[Int32] = { val: 0, }
  // Undelivered JS HostEventRouter batches rescued across reloads, kept decoupled
  // from CapSession's MoonBit channel_backlogs so neither side steals from or
  // duplicates into the other.
  let js_stash : Array[(String, String, Json)] = []
  let emit_session_events = fn(
    r : @extension.HostEventRouter,
    events : Array[@cap_session.NamespacedCapEvent],
  ) {
    let seen : Array[(String, String)] = []
    for e in events {
      let pair = (e.ns, e.channel)
      if !seen.contains(pair) {
        seen.push(pair)
      }
    }
    for pair in seen {
      let (ns, ch) = pair
      let fresh = events
        .filter(fn(e) { e.ns == ns && e.channel == ch })
        .map(fn(e) { e.payload })
      let spec = match session.mount_by_ns(ns) {
        Some(m) => m.event(ch)
        None => None
      }
      emit_channel(r, spec, hermes_event_channel(ns, ch), fresh)
    }
  }
  let pull_session = fn(ns : String, channel : String) -> String {
    let items : Array[Json] = []
    let remaining_stash : Array[(String, String, Json)] = []
    for item in js_stash {
      if item.0 == ns && item.1 == channel {
        items.push(item.2)
      } else {
        remaining_stash.push(item)
      }
    }
    js_stash.clear()
    js_stash.append(remaining_stash)
    if router.val is Some(r) {
      items.append(
        batch_items(r.take_channel(hermes_event_channel(ns, channel))),
      )
    }
    let others : Array[@cap_session.NamespacedCapEvent] = []
    for ev in session.pump() {
      if ev.ns == ns && ev.channel == channel {
        items.push(ev.payload)
      } else {
        others.push(ev)
      }
    }
    if router.val is Some(r) && !others.is_empty() {
      emit_session_events(r, others)
    }
    Json::array(items).stringify()
  }
  let out : Array[@extension.EngineExtension] = [
    @extension.EngineExtension::new(
      "__caps_session_lifecycle",
      install=fn(_vm, ctx) {
        router.val = Some(ctx.host_events)
        installed.val = true
        hook_epoch.val = session.attach_runtime_hooks(
          app_id=Some(ctx.app_id),
          cpu_count=Some(ctx.cpu_count),
          fallback_dimensions=Some(fn() {
            match ctx.device {
              Some(hub) => {
                let d = hub.state().dimensions
                (d.width, d.height, d.scale)
              }
              None => (0.0, 0.0, ctx.scale)
            }
          }),
        )
        Ok(())
      },
      on_begin_frame=fn() {
        session.poll_tasks()
        guard router.val is Some(r) else { return }
        if !js_stash.is_empty() {
          let saved_events : Array[@cap_session.NamespacedCapEvent] = js_stash.map(fn(
              s,
            ) {
              { ns: s.0, channel: s.1, payload: s.2, }
            },
          )
          js_stash.clear()
          emit_session_events(r, saved_events)
        }
        let emitted = session.pump()
        if !emitted.is_empty() {
          emit_session_events(r, emitted)
        }
      },
      on_step_frame=fn(_rt) { session.step_frame() },
      has_pending_io=fn() { !js_stash.is_empty() || session.has_pending() },
      on_reload=fn() {
        if router.val is Some(r) {
          for m in session.mounts() {
            for ev in m.events {
              if ev.survives_reload {
                for
                  p in batch_items(
                    r.take_channel(hermes_event_channel(m.ns, ev.channel)),
                  ) {
                  js_stash.push((m.ns, ev.channel, p))
                }
              }
            }
          }
        }
        session.reload()
      },
      on_destroy=fn() {
        js_stash.clear()
        if installed.val {
          if close_on_destroy {
            session.close()
          } else {
            ignore(session.detach_runtime_hooks(hook_epoch.val))
          }
          installed.val = false
        }
      },
    ),
  ]
  for m in session.mounts() {
    let ns = m.ns
    let helper_spec = cap_helper_spec_erased(m)
    out.push(
      @extension.EngineExtension::new(
        ns,
        install=fn(vm, _ctx) {
          if m.eager {
            (m.ensure_live)()
          }
          vm.install_lazy_cap(
            ns,
            fn() {
              (m.ensure_live)()
              let svc = mounted_cap_service(
                m,
                fn(ch) { pull_session(ns, ch) },
                before_dispatch=Some(fn() {
                  if session.is_closed() {
                    Err("closed: capability session is closed")
                  } else {
                    Ok(())
                  }
                }),
              )
              (svc, None)
            },
            setup_fn?=helper_spec.map(fn(spec) {
              fn(rt : @HermesRuntime.Runtime) raise {
                install_cap_helpers(rt, ns, spec)
              }
            }),
          ) catch {
            e => return Err("install \{ns} cap failed: \{e}")
          }
          Ok(())
        },
        install_prelude=merged_preludes.get(ns),
      ),
    )
  }
  for ext in extra {
    out.push(ext)
  }
  out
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
  if fresh.is_empty() {
    return
  }
  if spec is Some({ raw_payload: true, .. }) {
    for item in fresh {
      match item {
        String(s) => r.emit(channel, s)
        other => r.emit(channel, other.stringify())
      }
    }
    return
  }
  if spec is Some({ kind: State, .. }) {
    ignore(r.take_channel(channel))
    if !fresh.is_empty() {
      let last = fresh[fresh.length() - 1]
      r.emit(channel, Json::array([last]).stringify())
    }
    return
  }
  let keep = match spec {
    Some(s) => s.buffer.max(1)
    None => 256
  }
  let backlog = r.take_channel(channel)
  let items : Array[Json] = if backlog.is_empty() {
    fresh
  } else {
    let combined = batch_items(backlog)
    combined.append(fresh)
    combined
  }
  let start = (items.length() - keep).max(0)
  r.emit(channel, Json::array(items[start:].to_owned()).stringify())
}

///|
/// What `__hostCapHelpers.setup` (`js/cap_helpers.js`) installs on
/// `__host.<ns>` when it materializes: JSON-stringify object arguments of
/// structured parameters (`wrap`), auto-`JSON.parse` typed structured return
/// strings (`parse`), and the `on<Channel>Event` helpers (`on`).
/// `None` when the table needs none of them.
fn cap_helper_spec_erased(cap : @cap_mount.AnyMountedCap) -> String? {
  let wraps : Array[Json] = []
  let parses : Array[Json] = []
  let opts : Array[Json] = []
  for op in cap.ops {
    let idx : Array[Json] = []
    for i, a in op.args {
      if a.1.is_structured(types=cap.types) {
        idx.push(Json::number(i.to_double()))
      }
    }
    if !idx.is_empty() {
      wraps.push(Json::array([Json::string(op.name), Json::array(idx)]))
    }
    if op.ret.is_structured(types=cap.types) {
      parses.push(Json::string(op.name))
    } else if op.ret.is_opt(types=cap.types) {
      opts.push(Json::string(op.name))
    }
  }
  let helpers : Array[Json] = cap.events.map(fn(ev) {
    Json::array([
      Json::string(ev.helper_name()),
      Json::string(hermes_event_channel(cap.ns, ev.channel)),
    ])
  })
  if wraps.is_empty() &&
    parses.is_empty() &&
    opts.is_empty() &&
    helpers.is_empty() {
    return None
  }
  Some(
    Json::object({
      "wrap": Json::array(wraps),
      "parse": Json::array(parses),
      "opt": Json::array(opts),
      "on": Json::array(helpers),
    }).stringify(),
  )
}

///|
/// Apply `spec` (`cap_helper_spec`) to `__host.<ns>`: a call into the
/// bytecode helpers, evaluated once per runtime. No JS source is parsed, so
/// this works on lean Hermes slices.
fn install_cap_helpers(
  rt : @HermesRuntime.Runtime,
  ns : String,
  spec : String,
) -> Unit raise @HermesRuntime.HermesError {
  let g = rt.global()
  defer release_val_quiet(g)
  let helpers = if g.has("__hostCapHelpers") {
    g.get("__hostCapHelpers")
  } else {
    rt.eval_bytecode_view(
      cap_helpers_hbc[:],
      source_url="caps-hermes://cap-helpers.js",
      persistent=true,
    )
  }
  defer release_val_quiet(helpers)
  let setup = helpers.get("setup")
  defer release_val_quiet(setup)
  setup.call_void_str_2(ns, spec)
}

///|
fn bytes_to_lower_hex(bytes : Bytes) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for b in bytes {
    let v = b.to_int()
    sb.write_char(digits[(v >> 4) & 0xf].to_int().unsafe_to_char())
    sb.write_char(digits[v & 0xf].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn normalize_non_empty(opt : String?) -> String? {
  match opt {
    Some(s) => {
      let t = s.trim().to_owned()
      if t == "" {
        None
      } else {
        Some(t)
      }
    }
    None => None
  }
}

///|
fn has_parent_traversal(path : String) -> Bool {
  let sb = StringBuilder()
  for ch in path {
    if ch == '/' || ch == '\\' {
      if sb.to_string() == ".." {
        return true
      }
      sb.reset()
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string() == ".."
}

///|
fn is_safe_addon_path(path : String) -> Bool {
  (path.contains("/") || path.contains("\\")) && !has_parent_traversal(path)
}

///|
fn is_absolute_addon_path(path : String) -> Bool {
  if has_parent_traversal(path) {
    return false
  }
  if path.has_prefix("/") || path.has_prefix("\\\\") {
    return true
  }
  if path.length() >= 3 {
    let drive = path[0].to_int()
    let is_ascii_letter = (drive >= 'A'.to_int() && drive <= 'Z'.to_int()) ||
      (drive >= 'a'.to_int() && drive <= 'z'.to_int())
    let sep = path[2].to_int()
    if is_ascii_letter && path[1].to_int() == ':'.to_int() && (sep == '/'.to_int() || sep == '\\'.to_int()) {
      return true
    }
  }
  false
}

///|
fn normalize_sha256_hex(raw : String) -> Result[String, String] {
  let trimmed = raw.trim().to_owned().to_lower()
  let hex = if trimmed.has_prefix("sha256:") {
    trimmed[7:].to_owned()
  } else {
    trimmed
  }
  if hex.length() != 64 {
    return Err("invalid sha256 digest length: expected 64 hex characters")
  }
  for c in hex {
    let ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')
    if !ok {
      return Err("invalid sha256 digest: non-hex character")
    }
  }
  Ok(hex)
}

///|
/// Build a fail-closed SHA-256 pre-`dlopen` verifier over any host byte reader.
pub fn verify_file_sha256(
  expected_hex : String,
  read_file : (String) -> Result[Bytes, String],
) -> (String) -> Result[Unit, String] {
  let norm_res = normalize_sha256_hex(expected_hex)
  fn(path : String) {
    let expected = match norm_res {
      Ok(h) => h
      Err(msg) => return Err("napi addon \{path}: \{msg}")
    }
    match read_file(path) {
      Ok(raw) => {
        let actual = bytes_to_lower_hex(@caps_crypto.sha256_bytes(raw))
        if actual == expected {
          Ok(())
        } else {
          Err("napi addon \{path} sha256 mismatch: expected \{expected}, got \{actual}")
        }
      }
      Err(e) => Err("napi addon \{path} read failed: \{e}")
    }
  }
}

///|
/// Declarative N-API addon descriptor consumed by `napi_addon_extensions`.
pub(all) struct NapiAddonSpec {
  name : String
  path : String?
  static_symbol : String?
  sha256 : String?
}

///|
pub fn NapiAddonSpec::new(
  name~ : String,
  path? : String,
  static_symbol? : String,
  sha256? : String,
) -> NapiAddonSpec {
  { name, path, static_symbol, sha256, }
}

///|
/// Register a dynamic `.node` addon (`path`), linked AOT symbol (`static_symbol`),
/// or pointer (`init_fn_addr`) for `requireNativeModule(name)` on `HostSession`
/// (automatically preserved across `Session::reload`). When both `static_symbol`
/// and `path` are supplied, registered static symbols resolve without `dlopen`
/// while unlinked hosts cleanly fall back to `path` (preserving `verify`).
pub fn napi_addon_extension(
  name : String,
  path? : String,
  init_fn_addr? : UInt64,
  static_symbol? : String,
  verify? : (String) -> Result[Unit, String],
  require_sha256~ : Bool = false,
) -> @extension.EngineExtension {
  let norm_sym = normalize_non_empty(static_symbol)
  let norm_path = normalize_non_empty(path)
  @extension.EngineExtension::new("napi:\{name}", install=fn(session, _ctx) {
    match init_fn_addr {
      Some(addr) => {
        session.register_napi_module(name, addr) catch {
          e => return Err("register napi module \{name} failed: \{e}")
        }
        return Ok(())
      }
      None => ()
    }
    if norm_sym is Some(sym) {
      if @HostSession.lookup_static_napi_symbol(sym) is Some(addr) {
        session.register_napi_module(name, addr) catch {
          e => return Err("register static napi module \{name} (\{sym}) failed: \{e}")
        }
        return Ok(())
      }
    }
    match (norm_path, norm_sym) {
      (Some(p), _) => {
        if !is_safe_addon_path(p) {
          return Err(
            "napi addon \{name}: path '\{p}' must include a directory separator without '..'",
          )
        }
        if require_sha256 {
          if !is_absolute_addon_path(p) {
            return Err(
              "napi addon \{name}: path '\{p}' must be absolute when require_sha256=true",
            )
          }
          if verify is None {
            return Err(
              "napi addon \{name}: requires sha256 digest when static_symbol is not linked",
            )
          }
        }
        session.register_napi_addon(name, p, verify=verify) catch {
          e => return Err("register napi addon \{name} failed: \{e}")
        }
      }
      (None, Some(sym)) =>
        session.register_static_napi_module(name, sym) catch {
          e => return Err("register static napi module \{name} (\{sym}) failed: \{e}")
        }
      (None, None) =>
        return Err("napi addon \{name}: missing path, static_symbol, or init_fn_addr")
    }
    Ok(())
  })
}

///|
/// Convert plugin N-API specs into `EngineExtension`s with fail-fast duplicate
/// name rejection, `static_symbol + path` dual-mode fallback, path traversal /
/// bare-filename guards, and fail-closed SHA-256 verification.
pub fn napi_addon_extensions(
  specs : Array[NapiAddonSpec],
  read_file? : (String) -> Result[Bytes, String],
  require_sha256~ : Bool = false,
) -> Result[Array[@extension.EngineExtension], String] {
  let seen : Map[String, Bool] = Map([])
  let out : Array[@extension.EngineExtension] = []
  for spec in specs {
    if spec.name == "" {
      return Err("napi addon name must not be empty")
    }
    if seen.contains(spec.name) {
      return Err("duplicate napi addon: \{spec.name}")
    }
    seen[spec.name] = true
    let norm_sym = normalize_non_empty(spec.static_symbol)
    let norm_path = normalize_non_empty(spec.path)
    if norm_sym is None && norm_path is None {
      return Err("napi addon \{spec.name}: missing path or static_symbol")
    }
    match (norm_path, norm_sym) {
      (Some(p), None) => {
        if !is_safe_addon_path(p) {
          return Err(
            "napi addon \{spec.name}: path '\{p}' must include a directory separator without '..'",
          )
        }
        if require_sha256 && !is_absolute_addon_path(p) {
          return Err(
            "napi addon \{spec.name}: path '\{p}' must be absolute when require_sha256=true",
          )
        }
      }
      (Some(p), Some(_)) if has_parent_traversal(p) =>
        return Err(
          "napi addon \{spec.name}: path '\{p}' must not contain '..' segments",
        )
      _ => ()
    }
    let norm_digest : String? = match normalize_non_empty(spec.sha256) {
      Some(raw) =>
        match normalize_sha256_hex(raw) {
          Ok(hex) => Some(hex)
          Err(msg) => return Err("napi addon \{spec.name}: \{msg}")
        }
      None => None
    }
    let verify_opt : ((String) -> Result[Unit, String])? = match
      (norm_path, norm_digest, norm_sym) {
      (Some(_), Some(hex), _) =>
        match read_file {
          Some(rf) => Some(verify_file_sha256(hex, rf))
          None =>
            return Err(
              "napi addon \{spec.name} specifies sha256 without a host read_file verifier",
            )
        }
      (Some(_), None, None) if require_sha256 =>
        return Err("napi addon \{spec.name} requires sha256 digest")
      _ => None
    }
    out.push(
      napi_addon_extension(
        spec.name,
        path?=norm_path,
        static_symbol?=norm_sym,
        verify?=verify_opt,
        require_sha256~,
      ),
    )
  }
  Ok(out)
}
