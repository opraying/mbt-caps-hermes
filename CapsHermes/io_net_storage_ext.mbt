///|
/// Pluggable `EngineExtension` adapters for `clipboard`, `origin`/`defaults` (KV),
/// `secrets`, `net`, `io`, and `files` (file panels).

///|
priv struct SessionOriginState {
  kv : Map[String, String]
  subs : Map[Int32, String]
  mut next_sub : Int32
  held_locks : Map[String, Int32]
  inbox : Array[String]
}

///|
pub fn storage_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  let origin_state : SessionOriginState = {
    kv: Map([]),
    subs: Map([]),
    next_sub: 1,
    held_locks: Map([]),
    inbox: [],
  }
  @extension.EngineExtension::new("origin", install=fn(session, ext_ctx) {
    match install_origin_cap(session, config, ext_ctx, origin_state) {
      Ok(_) => install_defaults_cap(session, config, origin_state)
      Err(e) => Err(e)
    }
  })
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
fn install_origin_cap(
  session : @HostSession.Session,
  config : CapsExtensionsConfig,
  ext_ctx : @extension.ExtensionContext,
  origin_state : SessionOriginState,
) -> Result[Unit, String] {
  session.install_cap(
    @HostSession.CapService::system(
      "origin",
      [
        "get", "set", "remove", "clear", "keys", "sub", "unsub", "post", "lock",
        "unlock", "cancel", "query", "poll", "info", "bytes",
      ],
      fn(op, args, _ctx) {
        match op {
          "get" => {
            let k = arg_str(args, 0)
            let res = match config.bundle.transport {
              Some(t) => t.kv_get(k)
              None => (config.bundle.core.kv_get)(k)
            }
            match res {
              Some(v) => Ok(@HostSession.HostRet::Str(v))
              None => Ok(@HostSession.HostRet::Null)
            }
          }
          "set" => {
            let k = arg_str(args, 0)
            let v = arg_str(args, 1)
            let quota = 5 * 1024 * 1024
            let mut used = k.length() + v.length()
            if used > quota {
              return Err("QuotaExceededError: localStorage quota exceeded")
            }
            let all_keys = match config.bundle.transport {
              Some(t) => t.kv_keys()
              None => {
                let out : Array[String] = []
                origin_state.kv.each(fn(ek, _) { out.push(ek) })
                out
              }
            }
            for ek in all_keys {
              if ek == k {
                continue
              }
              let ev = match config.bundle.transport {
                Some(t) => t.kv_get(ek)
                None => (config.bundle.core.kv_get)(ek)
              }
              if ev is Some(s) {
                used += ek.length() + s.length()
                if used > quota {
                  return Err("QuotaExceededError: localStorage quota exceeded")
                }
              }
            }
            origin_state.kv.set(k, v)
            match config.bundle.transport {
              Some(t) => t.kv_set(k, v)
              None => (config.bundle.core.kv_set)(k, v)
            }
            Ok(@HostSession.HostRet::Void)
          }
          "remove" => {
            let k = arg_str(args, 0)
            origin_state.kv.remove(k)
            match config.bundle.transport {
              Some(t) => t.kv_remove(k)
              None => (config.bundle.core.kv_remove)(k)
            }
            Ok(@HostSession.HostRet::Void)
          }
          "clear" => {
            match config.bundle.transport {
              Some(t) => t.kv_clear()
              None =>
                origin_state.kv.each(fn(k, _) {
                  (config.bundle.core.kv_remove)(k)
                })
            }
            origin_state.kv.clear()
            Ok(@HostSession.HostRet::Void)
          }
          "keys" => {
            let all_keys = match config.bundle.transport {
              Some(t) => t.kv_keys()
              None => {
                let out : Array[String] = []
                origin_state.kv.each(fn(k, _) { out.push(k) })
                out
              }
            }
            let arr : Array[Json] = all_keys.map(fn(k) { Json::string(k) })
            Ok(@HostSession.HostRet::Str(Json::array(arr).stringify()))
          }
          "sub" => {
            let id = origin_state.next_sub
            origin_state.next_sub += 1
            origin_state.subs.set(id, arg_str(args, 0))
            Ok(@HostSession.HostRet::Number(id.to_double()))
          }
          "unsub" => {
            origin_state.subs.remove(arg_int(args, 0))
            Ok(@HostSession.HostRet::Void)
          }
          "post" => Ok(@HostSession.HostRet::Void)
          "lock" => {
            let id = arg_int(args, 0)
            let name = arg_str(args, 1)
            origin_state.held_locks.set(name, id)
            Ok(@HostSession.HostRet::Str("granted"))
          }
          "unlock" => {
            let id = arg_int(args, 0)
            let to_remove : Array[String] = []
            origin_state.held_locks.each(fn(k, owner) {
              if owner == id {
                to_remove.push(k)
              }
            })
            for k in to_remove {
              origin_state.held_locks.remove(k)
            }
            Ok(@HostSession.HostRet::Void)
          }
          "cancel" => Ok(@HostSession.HostRet::Bool(false))
          "query" =>
            Ok(@HostSession.HostRet::Str("{\"held\":[],\"pending\":[]}"))
          "poll" =>
            if origin_state.inbox.length() == 0 {
              Ok(@HostSession.HostRet::Undef)
            } else {
              let batch = "[" + origin_state.inbox.join(",") + "]"
              origin_state.inbox.clear()
              Ok(@HostSession.HostRet::Str(batch))
            }
          "info" => {
            let out = Json::object({
              "origin": Json::string(ext_ctx.app_id),
              "cores": Json::number((ext_ctx.cpu_count)().max(1).to_double()),
            })
            Ok(@HostSession.HostRet::Str(out.stringify()))
          }
          "bytes" => Ok(@HostSession.HostRet::Undef)
          _ => Err("unknown origin op: \{op}")
        }
      },
    ),
  ) catch {
    e => return Err("install origin cap failed: \{e}")
  }
  Ok(())
}

///|
fn install_defaults_cap(
  session : @HostSession.Session,
  config : CapsExtensionsConfig,
  origin_state : SessionOriginState,
) -> Result[Unit, String] {
  session.install_cap(
    @HostSession.CapService::system("defaults", ["get", "set", "remove"], fn(
      op,
      args,
      _ctx,
    ) {
      let k = "defaults:" + arg_str(args, 0)
      match op {
        "get" => {
          let v = match config.bundle.transport {
            Some(t) => t.kv_get(k)
            None => (config.bundle.core.kv_get)(k)
          }
          Ok(@HostSession.HostRet::Str(v.unwrap_or("")))
        }
        "set" => {
          let v = arg_str(args, 1)
          origin_state.kv.set(k, v)
          match config.bundle.transport {
            Some(t) => t.kv_set(k, v)
            None => (config.bundle.core.kv_set)(k, v)
          }
          Ok(@HostSession.HostRet::Str(v))
        }
        "remove" => {
          origin_state.kv.remove(k)
          match config.bundle.transport {
            Some(t) => t.kv_remove(k)
            None => (config.bundle.core.kv_remove)(k)
          }
          Ok(@HostSession.HostRet::Str(""))
        }
        _ => Err("unknown defaults op: \{op}")
      }
    }),
  ) catch {
    e => return Err("install defaults cap failed: \{e}")
  }
  Ok(())
}

///|

///|
pub fn secrets_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  @extension.EngineExtension::new("secrets", install=fn(session, _ctx) {
    install_secrets_cap(session, config)
  })
}

///|
fn install_secrets_cap(
  session : @HostSession.Session,
  config : CapsExtensionsConfig,
) -> Result[Unit, String] {
  let secrets_mem : Map[String, String] = Map([])
  session.install_cap(
    @HostSession.CapService::system("secrets", ["get", "set", "delete"], fn(
      op,
      args,
      _ctx,
    ) {
      let k = arg_str(args, 0)
      match op {
        "get" =>
          match config.bundle.transport {
            Some(t) =>
              match t.secret_get(k) {
                Ok(Some(v)) => Ok(@HostSession.HostRet::Str(v))
                Ok(None) => Ok(@HostSession.HostRet::Null)
                Err(e) => Err(e)
              }
            None =>
              match secrets_mem.get(k) {
                Some(v) => Ok(@HostSession.HostRet::Str(v))
                None => Ok(@HostSession.HostRet::Null)
              }
          }
        "set" => {
          let v = arg_str(args, 1)
          match config.bundle.transport {
            Some(t) =>
              match t.secret_set(k, v) {
                Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                Err(e) => Err(e)
              }
            None => {
              secrets_mem.set(k, v)
              Ok(@HostSession.HostRet::Bool(true))
            }
          }
        }
        "delete" =>
          match config.bundle.transport {
            Some(t) =>
              match t.secret_delete(k) {
                Ok(b) => Ok(@HostSession.HostRet::Bool(b))
                Err(e) => Err(e)
              }
            None => {
              let had = secrets_mem.contains(k)
              secrets_mem.remove(k)
              Ok(@HostSession.HostRet::Bool(had))
            }
          }
        _ => Err("unknown secrets op: \{op}")
      }
    }),
  ) catch {
    e => return Err("install secrets cap failed: \{e}")
  }
  Ok(())
}

///|

///|
pub fn net_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  @extension.EngineExtension::new(
    "net",
    install=fn(session, _ctx) { install_net_cap(session, config) },
    has_pending_io=fn() {
      match config.bundle.transport {
        Some(t) => t.has_pending_io()
        None => false
      }
    },
  )
}

///|
fn install_net_cap(
  session : @HostSession.Session,
  config : CapsExtensionsConfig,
) -> Result[Unit, String] {
  session.install_cap(
    @HostSession.CapService::system(
      "net",
      [
        "start", "take", "takeBuffer", "cancel", "poll", "pollPacket", "lastError",
        "completionWake",
      ],
      fn(op, args, _ctx) {
        match op {
          "start" => {
            let meta = arg_str(args, 0)
            let body = match args.get(1) {
              Some(Bytes(b)) => b
              Some(Str(s)) => @utf8.encode(s)
              _ => b""
            }
            let h = match config.bundle.transport {
              Some(t) => t.net_start(meta, body)
              None => -1
            }
            Ok(@HostSession.HostRet::Number(h.to_double()))
          }
          "takeBuffer" => {
            let h = arg_int(args, 0)
            match config.bundle.transport {
              Some(t) =>
                match t.net_take_buffer(h) {
                  Some(b) => Ok(@HostSession.HostRet::ExternalBytes(b))
                  None => Ok(@HostSession.HostRet::Undef)
                }
              None => Ok(@HostSession.HostRet::Undef)
            }
          }
          "take" => Ok(@HostSession.HostRet::Number(-1.0))
          "cancel" => {
            let h = arg_int(args, 0)
            match config.bundle.transport {
              Some(t) => t.net_cancel(h)
              None => ()
            }
            Ok(@HostSession.HostRet::Void)
          }
          "poll" =>
            match config.bundle.transport {
              Some(t) =>
                match t.net_poll() {
                  Some(s) if s != "" && s != "[]" =>
                    Ok(@HostSession.HostRet::Str(s))
                  _ => Ok(@HostSession.HostRet::Undef)
                }
              None => Ok(@HostSession.HostRet::Undef)
            }
          "pollPacket" =>
            match config.bundle.transport {
              Some(t) =>
                match t.net_poll() {
                  Some(s) if s != "" && s != "[]" => {
                    let blobs : Array[Bytes] = []
                    let parsed : Json? = Some(@json.parse(s)) catch {
                      _ => None
                    }
                    match parsed {
                      Some(Array(items)) =>
                        for item in items {
                          match item {
                            Object(m) =>
                              match m.get("id") {
                                Some(Number(n, ..)) =>
                                  match t.net_take_buffer(n.to_int()) {
                                    Some(b) => blobs.push(b)
                                    None => ()
                                  }
                                _ => ()
                              }
                            _ => ()
                          }
                        }
                      _ => ()
                    }
                    Ok(
                      @HostSession.HostRet::ExternalBytes(
                        @packet.capability_result_pack(s, blobs),
                      ),
                    )
                  }
                  _ => Ok(@HostSession.HostRet::Undef)
                }
              None => Ok(@HostSession.HostRet::Undef)
            }
          "lastError" => {
            let msg = match config.bundle.transport {
              Some(t) => t.net_last_error()
              None => "unavailable: net transport is not mounted"
            }
            Ok(@HostSession.HostRet::Str(msg))
          }
          "completionWake" =>
            Ok(@HostSession.HostRet::Bool(config.bundle.transport is Some(_)))
          _ => Err("unknown net op: \{op}")
        }
      },
    ),
  ) catch {
    e => return Err("install net cap failed: \{e}")
  }
  Ok(())
}

///|

///|
pub fn io_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  @extension.EngineExtension::new("io", install=fn(session, _ctx) {
    install_io_cap(session, config)
  })
}

///|
fn install_io_cap(
  session : @HostSession.Session,
  config : CapsExtensionsConfig,
) -> Result[Unit, String] {
  session.install_cap(
    @HostSession.CapService::system(
      "io",
      ["open", "send", "close", "poll", "pollPacket", "consume", "bytes"],
      fn(op, args, _ctx) {
        match op {
          "open" => {
            let kind = arg_str(args, 0)
            let url = arg_str(args, 1)
            let meta = arg_str(args, 2)
            let h = match config.bundle.transport {
              Some(t) => t.io_open(kind, url, meta)
              None => -1
            }
            Ok(@HostSession.HostRet::Number(h.to_double()))
          }
          "send" => {
            let h = arg_int(args, 0)
            match config.bundle.transport {
              Some(t) =>
                match args.get(1) {
                  Some(Bytes(b)) => t.io_send_bytes(h, b)
                  _ => t.io_send_text(h, arg_str(args, 1))
                }
              None => ()
            }
            Ok(@HostSession.HostRet::Void)
          }
          "close" => {
            let h = arg_int(args, 0)
            let code = arg_int(args, 1)
            let reason = arg_str(args, 2)
            match config.bundle.transport {
              Some(t) => t.io_close(h, code, reason)
              None => ()
            }
            Ok(@HostSession.HostRet::Void)
          }
          "poll" =>
            match config.bundle.transport {
              Some(t) =>
                match t.io_poll() {
                  Some(s) if s != "" && s != "[]" =>
                    Ok(@HostSession.HostRet::Str(s))
                  _ => Ok(@HostSession.HostRet::Undef)
                }
              None => Ok(@HostSession.HostRet::Undef)
            }
          "pollPacket" =>
            match config.bundle.transport {
              Some(t) =>
                match t.io_poll() {
                  Some(s) if s != "" && s != "[]" => {
                    let blobs : Array[Bytes] = []
                    let parsed : Json? = Some(@json.parse(s)) catch {
                      _ => None
                    }
                    match parsed {
                      Some(Array(items)) =>
                        for item in items {
                          match item {
                            Object(m) =>
                              match m.get("bytesId") {
                                Some(Number(n, ..)) =>
                                  match t.io_bytes(n.to_int()) {
                                    Some(b) => blobs.push(b)
                                    None => ()
                                  }
                                _ => ()
                              }
                            _ => ()
                          }
                        }
                      _ => ()
                    }
                    Ok(
                      @HostSession.HostRet::ExternalBytes(
                        @packet.capability_result_pack(s, blobs),
                      ),
                    )
                  }
                  _ => Ok(@HostSession.HostRet::Undef)
                }
              None => Ok(@HostSession.HostRet::Undef)
            }
          "consume" => {
            let r = arg_int(args, 0)
            match config.bundle.transport {
              Some(t) => t.io_consume(r)
              None => ()
            }
            Ok(@HostSession.HostRet::Void)
          }
          "bytes" => {
            let x = arg_int(args, 0)
            match config.bundle.transport {
              Some(t) =>
                match t.io_bytes(x) {
                  Some(b) => Ok(@HostSession.HostRet::ExternalBytes(b))
                  None => Ok(@HostSession.HostRet::Undef)
                }
              None => Ok(@HostSession.HostRet::Undef)
            }
          }
          _ => Err("unknown io op: \{op}")
        }
      },
    ),
  ) catch {
    e => return Err("install io cap failed: \{e}")
  }
  Ok(())
}

///|

///|
pub fn file_panel_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  let router : Ref[@extension.HostEventRouter?] = { val: None, }
  @extension.EngineExtension::new(
    "files",
    install=fn(session, ctx) {
      router.val = Some(ctx.host_events)
      install_files_cap(session, config)
    },
    on_begin_frame=fn() {
      match (config.bundle.transport, router.val) {
        (Some(t), Some(r)) =>
          match t.file_panel_poll_done() {
            Some(status) if status != "" => r.emit("filePanel", status)
            _ => ()
          }
        _ => ()
      }
    },
  )
}

///|
fn install_files_cap(
  session : @HostSession.Session,
  config : CapsExtensionsConfig,
) -> Result[Unit, String] {
  session.install_cap(
    @HostSession.CapService::system(
      "files",
      ["open", "save", "info", "readBytes", "write", "release"],
      fn(op, args, _ctx) {
        match op {
          "open" => {
            let res = match config.bundle.transport {
              Some(t) => t.file_panel_open(arg_str(args, 0))
              None => "{\"opened\":false}"
            }
            Ok(@HostSession.HostRet::Str(res))
          }
          "save" => {
            let res = match config.bundle.transport {
              Some(t) => t.file_panel_save(arg_str(args, 0))
              None => "{\"opened\":false}"
            }
            Ok(@HostSession.HostRet::Str(res))
          }
          "info" => {
            let res = match config.bundle.transport {
              Some(t) => t.file_panel_info()
              None => "empty"
            }
            Ok(@HostSession.HostRet::Str(res))
          }
          "readBytes" => {
            let idx = arg_int(args, 0)
            let off = arg_int(args, 1)
            let len = arg_int(args, 2)
            let bytes = match config.bundle.transport {
              Some(t) => t.file_panel_read_bytes(idx, off, len)
              None => b""
            }
            Ok(@HostSession.HostRet::ExternalBytes(bytes))
          }
          "write" => {
            let idx = arg_int(args, 0)
            let off = arg_int(args, 1)
            let bytes = match args.get(2) {
              Some(Bytes(b)) => b
              Some(Str(s)) => @utf8.encode(s)
              _ => b""
            }
            let n = match config.bundle.transport {
              Some(t) => t.file_panel_write(idx, off, bytes)
              None => -1
            }
            Ok(@HostSession.HostRet::Number(n.to_double()))
          }
          "release" => Ok(@HostSession.HostRet::Void)
          _ => Err("unknown files op: \{op}")
        }
      },
    ),
  ) catch {
    e => return Err("install files cap failed: \{e}")
  }
  Ok(())
}
