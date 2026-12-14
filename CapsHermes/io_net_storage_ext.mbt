///|
/// Pluggable `EngineExtension` adapters for `origin`/`defaults` (KV),
/// `secrets`, `net`, `io`, and `files` (file panels), backed by `@cap_session` CapMounts.

///|
pub fn storage_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  let app_id_ref : Ref[String] = { val: "app", }
  let cpu_count_ref : Ref[() -> Int32] = {
    val: fn() { (config.bundle.core.sys_info)().cpu_count.max(1) },
  }
  let origin_host = @cap_session.OriginCapHost::new(
    transport=config.bundle.transport,
    core=config.bundle.core,
    get_app_id=fn() { app_id_ref.val },
    get_cpu_count=fn() { (cpu_count_ref.val)() },
  )
  let origin_ext = extension_of(
    @cap_session.origin_cap_mount(host=origin_host),
    on_install=fn(ctx) {
      app_id_ref.val = ctx.app_id
      cpu_count_ref.val = ctx.cpu_count
    },
  )
  let defaults_ext = extension_of(
    @cap_session.defaults_cap_mount(host=origin_host),
  )
  @extension.EngineExtension::new(
    "origin",
    install=fn(session, ctx) {
      match (origin_ext.install)(session, ctx) {
        Ok(_) => (defaults_ext.install)(session, ctx)
        Err(e) => Err(e)
      }
    },
  )
}

///|
priv struct DiskKvTransport {
  kv_map : Map[String, String]
  flush : () -> Unit
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn kv_get(self, k) {
  self.kv_map.get(k)
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn kv_set(
  self,
  k,
  v,
) {
  self.kv_map.set(k, v)
  (self.flush)()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn kv_remove(
  self,
  k,
) {
  self.kv_map.remove(k)
  (self.flush)()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn kv_clear(self) {
  self.kv_map.clear()
  (self.flush)()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn kv_keys(self) {
  let out : Array[String] = []
  self.kv_map.each(fn(k, _) { out.push(k) })
  out
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn secret_get(
  _self,
  _k,
) {
  Ok(None)
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn secret_set(
  _self,
  _k,
  _v,
) {
  Ok(())
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn secret_delete(
  _self,
  _k,
) {
  Ok(false)
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn net_start(
  _self,
  _m,
  _b,
) {
  -1
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn net_poll(_self) {
  None
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn net_take_buffer(
  _self,
  _h,
) {
  None
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn net_cancel(
  _self,
  _h,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn net_last_error(
  _self,
) {
  "unavailable: net transport is not mounted"
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn has_pending_io(
  _self,
) {
  false
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn io_open(
  _self,
  _k,
  _u,
  _m,
) {
  -1
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn io_send_text(
  _self,
  _h,
  _t,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn io_send_bytes(
  _self,
  _h,
  _b,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn io_close(
  _self,
  _h,
  _c,
  _r,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn io_poll(_self) {
  None
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn io_consume(
  _self,
  _r,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn io_bytes(
  _self,
  _x,
) {
  None
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn file_panel_open(
  _self,
  _m,
) {
  "{\"opened\":false}"
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn file_panel_save(
  _self,
  _m,
) {
  "{\"opened\":false}"
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn file_panel_info(
  _self,
) {
  "empty"
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn file_panel_read_bytes(
  _self,
  _i,
  _o,
  _l,
) {
  b""
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn file_panel_write(
  _self,
  _i,
  _o,
  _s,
) {
  -1
}

///|
impl @caps_bundle.CoreCapTransport for DiskKvTransport with fn file_panel_poll_done(
  _self,
) {
  None
}

///|
/// Build file-backed KV callbacks (`origin_kv.json`) for headless guest runners.
pub fn disk_kv_storage_extension(
  kv_file : String,
  read_file : (String) -> Result[Bytes, String],
  write_file : (String, Bytes) -> Result[Unit, String],
) -> @extension.EngineExtension {
  let kv_map : Map[String, String] = Map([])
  match read_file(kv_file) {
    Ok(bytes) => {
      let text = @utf8.decode(bytes[:]) catch { _ => "" }
      if text != "" {
        let parsed : Json? = Some(@json.parse(text)) catch { _ => None }
        match parsed {
          Some(Object(obj)) =>
            obj.each(fn(k, v) {
              match v {
                String(s) => kv_map.set(k, s)
                _ => ()
              }
            })
          _ => ()
        }
      }
    }
    Err(_) => ()
  }
  let flush_kv = fn() {
    let m : Map[String, Json] = Map([])
    kv_map.each(fn(k, v) { m.set(k, Json::string(v)) })
    ignore(write_file(kv_file, @utf8.encode(Json::object(m).stringify())))
  }
  let transport : DiskKvTransport = { kv_map, flush: flush_kv, }
  storage_extension(
    CapsExtensionsConfig::default(bundle={
      ..@caps_bundle.NativeCapBundle::default(),
      transport: Some(transport),
    }),
  )
}

///|
pub fn secrets_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  extension_of(
    @cap_session.secrets_cap_mount(transport=config.bundle.transport),
  )
}

///|
pub fn net_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  extension_of(@cap_session.net_cap_mount(transport=config.bundle.transport))
}

///|
pub fn io_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  extension_of(@cap_session.io_cap_mount(transport=config.bundle.transport))
}

///|
pub fn file_panel_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  extension_of(@cap_session.files_cap_mount(transport=config.bundle.transport))
}
