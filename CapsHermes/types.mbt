///|
/// Pluggable `EngineExtension` configuration wrapping a unified `NativeCapBundle`
/// plus Hermes-session-specific filesystem and primary-window hooks.
pub(all) struct CapsExtensionsConfig {
  bundle : @caps_bundle.NativeCapBundle
  /// Guest-side Web API layers over the capability services.
  preludes : CapsPreludes
  width : Double
  height : Double
  scale : Double
  sha256 : ((Bytes) -> Bytes)?
  random_bytes : ((Int32) -> Result[Bytes, String])?
  data_dir : String?
  fs_root : String?
  fs_disk : @caps_fs.FsDiskOps?
  title : String
  window_chrome : String?
  titlebar_style : String
  window_material : String?
  transparent : Bool
  window_set_title : ((String) -> Unit)?
  window_start_drag : (() -> Unit)?
  window_minimize : (() -> Unit)?
  window_toggle_maximize : (() -> Unit)?
  window_close : (() -> Unit)?
  window_resize : ((Double, Double) -> Unit)?
  window_configure : ((String) -> Unit)?
  /// Injectable `(service, op, payload_json) -> result_json` router for the
  /// lazy `__hostEcosystemDispatch` global (e.g. `NativeCapBundle::dispatch_service_op`).
  ecosystem_dispatcher : ((String, String, String) -> String)?
  /// Optional unified per-session capability lifecycle & CapMount coordinator.
  /// When set, `tray`, `hotkeys`, `appLinks`, and custom `CapMount` slots on
  /// `session` share `CapSession` as a single source of truth via
  /// `extensions_of_session(session)` while `bundle` defaults to `session.bundle()`.
  session : @cap_session.CapSession?
  /// Monotonic clock for `sys.monotonicNanos` / uptime.
  monotonic_nanos : () -> Int64
}

///|
/// Precompiled Hermes bytecode that turns capability services into Web APIs,
/// each evaluated lazily on first use: `navigator.clipboard` (clipboard),
/// `crypto.subtle` / `CryptoKey` (webcrypto), `AudioContext` & co. /
/// `navigator.mediaDevices` (webaudio). An absent prelude leaves that Web API
/// uninstalled; the `__host.*` services are installed either way.
pub(all) struct CapsPreludes {
  clipboard : Bytes?
  webcrypto : Bytes?
  webaudio : Bytes?
}

///|
pub fn CapsPreludes::none() -> CapsPreludes {
  { clipboard: None, webcrypto: None, webaudio: None, }
}

///|
pub fn CapsExtensionsConfig::default(
  bundle~ : @caps_bundle.NativeCapBundle = @caps_bundle.NativeCapBundle::default(),
  preludes~ : CapsPreludes = CapsPreludes::none(),
  width~ : Double = 720.0,
  height~ : Double = 480.0,
  scale~ : Double = 1.0,
  sha256~ : ((Bytes) -> Bytes)? = None,
  random_bytes~ : ((Int32) -> Result[Bytes, String])? = None,
  data_dir~ : String? = None,
  fs_root~ : String? = None,
  fs_disk~ : @caps_fs.FsDiskOps? = None,
  title~ : String = "App",
  window_chrome~ : String? = None,
  titlebar_style~ : String = "",
  window_material~ : String? = None,
  transparent~ : Bool = false,
  window_set_title~ : ((String) -> Unit)? = None,
  window_start_drag~ : (() -> Unit)? = None,
  window_minimize~ : (() -> Unit)? = None,
  window_toggle_maximize~ : (() -> Unit)? = None,
  window_close~ : (() -> Unit)? = None,
  window_resize~ : ((Double, Double) -> Unit)? = None,
  window_configure~ : ((String) -> Unit)? = None,
  ecosystem_dispatcher~ : ((String, String, String) -> String)? = None,
  session~ : @cap_session.CapSession? = None,
  monotonic_nanos? : () -> Int64,
) -> CapsExtensionsConfig {
  let eff_monotonic_nanos = match monotonic_nanos {
    Some(f) => f
    None =>
      match session {
        Some(s) => s.scope().monotonic_nanos
        None => fn() { @env.now().reinterpret_as_int64() * 1_000_000L }
      }
  }
  {
    bundle,
    preludes,
    width,
    height,
    scale,
    sha256,
    random_bytes,
    data_dir,
    fs_root,
    fs_disk,
    title,
    window_chrome,
    titlebar_style,
    window_material,
    transparent,
    window_set_title,
    window_start_drag,
    window_minimize,
    window_toggle_maximize,
    window_close,
    window_resize,
    window_configure,
    ecosystem_dispatcher,
    session,
    monotonic_nanos: eff_monotonic_nanos,
  }
}

///|
fn primary_window_from_config(
  cfg : CapsExtensionsConfig,
) -> @cap_session.PrimaryWindowHooks {
  {
    window_id: "main",
    title: cfg.title,
    chrome: @caps_window.WindowChromeState::default(
      titlebar_style=cfg.titlebar_style,
      window_chrome=cfg.window_chrome,
      window_material=cfg.window_material,
      transparent=cfg.transparent,
    ),
    set_title: cfg.window_set_title.unwrap_or(fn(_) { () }),
    resize: cfg.window_resize.unwrap_or(fn(_, _) { () }),
    minimize: cfg.window_minimize.unwrap_or(fn() { () }),
    toggle_maximize: cfg.window_toggle_maximize.unwrap_or(fn() { () }),
    start_drag: cfg.window_start_drag.unwrap_or(fn() { () }),
    close: cfg.window_close.unwrap_or(fn() { () }),
    configure_chrome: cfg.window_configure.unwrap_or(fn(_) { () }),
    dimensions: fn() { (0.0, 0.0, 0.0) },
  }
}

///|
fn has_custom_window_config(cfg : CapsExtensionsConfig) -> Bool {
  cfg.window_set_title is Some(_) ||
  cfg.window_start_drag is Some(_) ||
  cfg.window_minimize is Some(_) ||
  cfg.window_toggle_maximize is Some(_) ||
  cfg.window_close is Some(_) ||
  cfg.window_resize is Some(_) ||
  cfg.window_configure is Some(_) ||
  cfg.title != "App" ||
  cfg.titlebar_style != "" ||
  cfg.window_chrome is Some(_) ||
  cfg.window_material is Some(_) ||
  cfg.transparent
}

///|
/// Bundle holding all standard `opraying/caps/*` `EngineExtension` instances plus
/// direct host accessors for tests and platform event forwarding.
pub struct CapsExtensionsBundle {
  extensions : Array[@extension.EngineExtension]
  priv dnd_box : Ref[@caps_desktop_io.DndHost?]
}

///|
pub fn CapsExtensionsBundle::new(
  config~ : CapsExtensionsConfig = CapsExtensionsConfig::default(),
) -> CapsExtensionsBundle {
  let (
    eff_bundle,
    eff_data_dir,
    eff_fs_root,
    eff_fs_disk,
    eff_win_set_title,
    eff_win_start_drag,
    eff_win_minimize,
    eff_win_toggle_max,
    eff_win_close,
    eff_win_resize,
    eff_win_configure,
  ) = match config.session {
    Some(s) => {
      let scope = s.scope()
      let pw = s.primary_window()
      (
        s.bundle(),
        match config.data_dir {
          Some(_) => config.data_dir
          None => scope.data_dir
        },
        match config.fs_root {
          Some(_) => config.fs_root
          None => scope.fs_root
        },
        match config.fs_disk {
          Some(_) => config.fs_disk
          None => scope.fs_disk
        },
        match config.window_set_title {
          Some(_) => config.window_set_title
          None => pw.map(fn(w) { w.set_title })
        },
        match config.window_start_drag {
          Some(_) => config.window_start_drag
          None => pw.map(fn(w) { w.start_drag })
        },
        match config.window_minimize {
          Some(_) => config.window_minimize
          None => pw.map(fn(w) { w.minimize })
        },
        match config.window_toggle_maximize {
          Some(_) => config.window_toggle_maximize
          None => pw.map(fn(w) { w.toggle_maximize })
        },
        match config.window_close {
          Some(_) => config.window_close
          None => pw.map(fn(w) { w.close })
        },
        match config.window_resize {
          Some(_) => config.window_resize
          None => pw.map(fn(w) { w.resize })
        },
        match config.window_configure {
          Some(_) => config.window_configure
          None => pw.map(fn(w) { w.configure_chrome })
        },
      )
    }
    None =>
      (
        config.bundle,
        config.data_dir,
        config.fs_root,
        config.fs_disk,
        config.window_set_title,
        config.window_start_drag,
        config.window_minimize,
        config.window_toggle_maximize,
        config.window_close,
        config.window_resize,
        config.window_configure,
      )
  }
  let eff_config = {
    ..config,
    bundle: eff_bundle,
    data_dir: eff_data_dir,
    fs_root: eff_fs_root,
    fs_disk: eff_fs_disk,
    window_set_title: eff_win_set_title,
    window_start_drag: eff_win_start_drag,
    window_minimize: eff_win_minimize,
    window_toggle_maximize: eff_win_toggle_max,
    window_close: eff_win_close,
    window_resize: eff_win_resize,
    window_configure: eff_win_configure,
  }
  // Share the NativeCapBundle DndHost so host set_dnd_host / push_file_drop
  // and guest `__host.dnd.drainEvents` see the same queue. Do not create a
  // second box here.
  let dnd_box : Ref[@caps_desktop_io.DndHost?] = {
    val: Some(eff_config.bundle.dnd_host),
  }
  let extensions : Array[@extension.EngineExtension] = [
    storage_extension(eff_config),
    secrets_extension(eff_config),
    net_extension(eff_config),
    io_extension(eff_config),
    file_panel_extension(eff_config),
    ecosystem_caps_extension(eff_config),
  ]
  let cap_session = match config.session {
    Some(s) => {
      if s.primary_window() is None && has_custom_window_config(eff_config) {
        s.set_primary_window(Some(primary_window_from_config(eff_config)))
      }
      s
    }
    None => {
      let scope = @cap_session.SessionScope::new(
        data_dir?=eff_config.data_dir,
        fs_root?=eff_config.fs_root,
        fs_disk?=eff_config.fs_disk,
        primary_window=primary_window_from_config(eff_config),
        monotonic_nanos=eff_config.monotonic_nanos,
      )
      @cap_session.CapSession::new(eff_config.bundle, scope~)
    }
  }
  if config.session is Some(_) &&
    (
      config.data_dir is Some(_) ||
      config.fs_root is Some(_) ||
      config.fs_disk is Some(_)
    ) {
    cap_session.mount(
      @cap_session.fs_slot,
      @caps_fs.fs_cap_mount(
        data_dir=eff_config.data_dir,
        fs_root=eff_config.fs_root,
        fs_disk=eff_config.fs_disk,
      ),
    )
    if config.data_dir is Some(_) || config.fs_disk is Some(_) {
      cap_session.mount(
        @cap_session.db_slot,
        @caps_db.db_cap_mount(
          driver=Some(eff_config.bundle.sqlite),
          data_dir=eff_config.data_dir,
          ensure_dir=eff_config.fs_disk.map(fn(ops) {
            fn(d) { ignore((ops.ensure_dir)(d)) }
          }),
        ),
      )
    }
  }
  if eff_config.sha256 is Some(_) || eff_config.random_bytes is Some(_) {
    cap_session.mount(
      @cap_session.crypto_slot,
      @caps_crypto.crypto_cap_mount(
        driver=Some(eff_config.bundle.crypto),
        sha256=eff_config.sha256,
        random_bytes=eff_config.random_bytes,
      ),
    )
  }
  if eff_config.sha256 is Some(_) {
    cap_session.mount(
      @cap_session.device_slot,
      @cap_session.device_cap_mount(
        sys_info=eff_config.bundle.core.sys_info,
        get_app_id=fn() { cap_session.scope().app_id },
        sha256=eff_config.sha256,
      ),
    )
  }
  let session_preludes : Map[String, (@HostSession.Session) -> Result[Unit, String]] = Map([
    ("intl", intl_prelude_installer()),
  ])
  match clipboard_prelude_installer(eff_config.preludes) {
    Some(install) => session_preludes["clipboard"] = install
    None => ()
  }
  match webcrypto_prelude_installer(eff_config.preludes.webcrypto) {
    Some(install) => session_preludes["crypto"] = install
    None => ()
  }
  match webaudio_prelude_installer(eff_config.preludes.webaudio) {
    Some(install) => session_preludes["audio"] = install
    None => ()
  }
  extensions.append(
    extensions_of_session(cap_session, preludes=session_preludes),
  )
  { extensions, dnd_box, }
}

///|
pub fn CapsExtensionsBundle::extensions(
  self : CapsExtensionsBundle,
) -> Array[@extension.EngineExtension] {
  self.extensions
}

///|
pub fn CapsExtensionsBundle::dnd_host(
  self : CapsExtensionsBundle,
) -> @caps_desktop_io.DndHost {
  ensure_dnd_host(self.dnd_box)
}

///|
pub fn CapsExtensionsBundle::push_file_drop(
  self : CapsExtensionsBundle,
  ev : @caps_desktop_io.FileDropEvent,
) -> Unit {
  ensure_dnd_host(self.dnd_box).push_event(ev)
}

///|
/// Build all standard `opraying/caps/*` `EngineExtension` instances from `config`.
pub fn build_caps_extensions(
  config~ : CapsExtensionsConfig = CapsExtensionsConfig::default(),
  extra~ : Array[@extension.EngineExtension] = [],
) -> Array[@extension.EngineExtension] {
  let out = CapsExtensionsBundle::new(config~).extensions
  for ext in extra {
    out.push(ext)
  }
  out
}

///|
fn release_val_quiet(v : @HermesRuntime.Value) -> Unit {
  if v.is_valid() {
    v.release() catch {
      _ => ()
    }
  }
}

///|
fn arg_int(args : Array[@HostSession.HostArg], idx : Int32) -> Int32 {
  match args.get(idx) {
    Some(Number(n)) => n.to_int()
    Some(Bool(b)) => if b { 1 } else { 0 }
    _ => 0
  }
}

///|
fn arg_str(args : Array[@HostSession.HostArg], idx : Int32) -> String {
  match args.get(idx) {
    Some(Str(s)) => s
    Some(Number(n)) => n.to_string()
    Some(Bool(b)) => if b { "true" } else { "false" }
    _ => ""
  }
}
