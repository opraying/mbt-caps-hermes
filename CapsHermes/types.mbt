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
  monotonic_nanos~ : () -> Int64 = fn() {
    @env.now().reinterpret_as_int64() * 1_000_000L
  },
) -> CapsExtensionsConfig {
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
    monotonic_nanos,
  }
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
  // Share the NativeCapBundle DndHost so host set_dnd_host / push_file_drop
  // and guest `__host.dnd.drainEvents` see the same queue. Do not create a
  // second box here.
  let dnd_box : Ref[@caps_desktop_io.DndHost?] = {
    val: Some(config.bundle.dnd_host),
  }
  let extensions : Array[@extension.EngineExtension] = [
    clipboard_extension(config),
    storage_extension(config),
    secrets_extension(config),
    net_extension(config),
    io_extension(config),
    file_panel_extension(config),
    fs_extension(
      data_dir=config.data_dir,
      fs_root=config.fs_root,
      fs_disk=config.fs_disk,
    ),
    intl_extension(),
    crypto_extension(
      sha256=config.sha256,
      random_bytes=config.random_bytes,
      crypto_driver=Some(config.bundle.crypto),
      prelude=config.preludes.webcrypto,
    ),
    db_extension(
      db_driver=Some(config.bundle.sqlite),
      data_dir=config.data_dir,
      fs_disk=config.fs_disk,
    ),
    window_extension(config),
    tray_extension(tray_driver=Some(config.bundle.tray)),
    hotkeys_extension(hotkey_driver=Some(config.bundle.hotkeys)),
    dialog_extension_for(config),
    notifications_extension_for(config),
    dnd_extension_with_box(dnd_box),
    audio_extension(
      audio_driver=Some(config.bundle.audio),
      audio_codec=Some(config.bundle.audio_codec),
      audio_input=Some(config.bundle.audio_input),
      permission_driver=Some(config.bundle.permissions),
      prelude=config.preludes.webaudio,
    ),
    ecosystem_caps_extension(config),
    sys_extension(config),
    app_links_extension(config.bundle.app_links),
  ]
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
priv struct SessionIntlHandle {
  locale : @caps_intl.LocaleId
  type_ : Int32
  style : @caps_intl.DisplayNameStyle
  numeric_always : Bool
}

///|
priv struct ConfigRandomCryptoDriver {
  rb : (Int32) -> Result[Bytes, String]
}

///|
impl @caps_crypto.CryptoDriver for ConfigRandomCryptoDriver with fn fill_random(
  self,
  len,
) {
  match (self.rb)(len) {
    Ok(b) => b
    Err(e) => raise @caps_crypto.CryptoError::OperationError(e)
  }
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
fn arg_num(args : Array[@HostSession.HostArg], idx : Int32) -> Double {
  match args.get(idx) {
    Some(Number(n)) => n
    Some(Bool(b)) => if b { 1.0 } else { 0.0 }
    _ => 0.0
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

///|
fn bytes_to_hex_lower(b : Bytes) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    let v = b[i].to_int()
    sb.write_char(digits[(v >> 4) & 0x0F].to_int().unsafe_to_char())
    sb.write_char(digits[v & 0x0F].to_int().unsafe_to_char())
  }
  sb.to_string()
}
