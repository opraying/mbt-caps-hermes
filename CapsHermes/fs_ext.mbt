///|
/// Thin Hermes `__host.fs` CapService bridge over `opraying/caps/Fs`.
/// All VFS, path canonicalization, and OS symlink jail logic live in `opraying/caps/Fs`.

///|
pub using @caps_fs {
  type FsDiskOps,
  type SessionFsHost,
  canonicalize_session_fs_path,
  verify_session_fs_jail,
  fs_json_quote,
  fs_b64_encode,
}

///|
fn decode_fs_write_payload(
  args : Array[@HostSession.HostArg],
  idx : Int32,
) -> Result[Bytes, String] {
  match args.get(idx) {
    Some(Bytes(b)) => Ok(b)
    Some(Str(s)) => {
      let parsed = Some(@json.parse(s)) catch { _ => None }
      match parsed {
        Some(String(decoded)) => Ok(@utf8.encode(decoded))
        _ => Ok(@utf8.encode(s))
      }
    }
    _ => Err("malformed payload")
  }
}

///|
pub fn fs_extension(
  data_dir~ : String? = None,
  fs_root~ : String? = None,
  fs_disk~ : FsDiskOps? = None,
) -> @extension.EngineExtension {
  let fs_host = SessionFsHost::new(data_dir, fs_root, fs_disk)
  @extension.EngineExtension::new(
    "fs",
    install=fn(session, _ctx) { install_fs_cap_on_session(session, fs_host) },
    has_pending_io=fn() { fs_host.ready() },
  )
}

///|
fn install_fs_cap_on_session(
  session : @HostSession.Session,
  fs_host : @caps_fs.SessionFsHost,
) -> Result[Unit, String] {
  try {
    session.install_cap(
      @HostSession.CapService::system(
        "fs",
        [
          "read", "readBytes", "write", "stat", "list", "mkdir", "remove", "rename",
          "usage", "lastError", "open", "close", "asyncBackend", "completionWake",
          "cancelAsync", "readAllAsync", "readAsync", "writeAsync", "statAsync",
          "listAsync", "mkdirAsync", "removeAsync", "renameAsync", "usageAsync",
          "poll",
        ],
        fn(op, args, _ctx) {
          match op {
            "readBytes" => {
              let p = arg_str(args, 0)
              let off = arg_num(args, 1).to_int()
              let max = arg_num(args, 2).to_int()
              match fs_host.read_chunk(p, off, max) {
                Ok((slice, _, _)) =>
                  Ok(@HostSession.HostRet::ExternalBytes(slice))
                Err(e) => Err(e)
              }
            }
            "read" => {
              let p = arg_str(args, 0)
              let off = arg_num(args, 1).to_int()
              let max = arg_num(args, 2).to_int()
              match fs_host.read_chunk(p, off, max) {
                Ok((slice, total, eof)) =>
                  Ok(
                    @HostSession.HostRet::Str(
                      "{\"data\":{\"$b64\":" +
                      fs_json_quote(fs_b64_encode(slice)) +
                      "},\"size\":\{total},\"eof\":\{eof}}",
                    ),
                  )
                Err(e) =>
                  Ok(
                    @HostSession.HostRet::Str(
                      "{\"error\":" + fs_json_quote(e) + "}",
                    ),
                  )
              }
            }
            "write" =>
              match decode_fs_write_payload(args, 1) {
                Err(e) => {
                  fs_host.last_error = e
                  Ok(@HostSession.HostRet::Number(1.0))
                }
                Ok(b) =>
                  Ok(
                    @HostSession.HostRet::Number(
                      fs_host
                      .write(arg_str(args, 0), b, arg_int(args, 2))
                      .to_double(),
                    ),
                  )
              }
            "stat" =>
              Ok(@HostSession.HostRet::Str(fs_host.stat_json(arg_str(args, 0))))
            "list" =>
              Ok(
                @HostSession.HostRet::Str(
                  fs_host.list_json(arg_str(args, 0), arg_int(args, 1)),
                ),
              )
            "mkdir" =>
              Ok(
                @HostSession.HostRet::Number(
                  fs_host.mkdir(arg_str(args, 0)).to_double(),
                ),
              )
            "remove" =>
              Ok(
                @HostSession.HostRet::Number(
                  fs_host
                  .remove(arg_str(args, 0), arg_int(args, 1) != 0)
                  .to_double(),
                ),
              )
            "rename" =>
              Ok(
                @HostSession.HostRet::Number(
                  fs_host.rename(arg_str(args, 0), arg_str(args, 1)).to_double(),
                ),
              )
            "usage" => Ok(@HostSession.HostRet::Str(fs_host.usage_json()))
            "lastError" => Ok(@HostSession.HostRet::Str(fs_host.last_error))
            "asyncBackend" => Ok(@HostSession.HostRet::Str("native-disk"))
            "completionWake" => Ok(@HostSession.HostRet::Bool(true))
            "cancelAsync" => Ok(@HostSession.HostRet::Bool(false))
            "readAllAsync" => {
              fs_host.last_error = "readAll async unsupported"
              Ok(@HostSession.HostRet::Number(0.0))
            }
            "readAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              let p = arg_str(args, 0)
              let off = arg_num(args, 1).to_int()
              let max = arg_num(args, 2).to_int()
              match fs_host.read_chunk(p, off, max) {
                Ok((slice, _tot, eof)) => {
                  let meta = "{\"id\":\{id},\"op\":\"read\",\"ok\":true,\"data\":{\"$raw\":0,\"$n\":\{slice.length()}},\"eof\":\{eof}}"
                  fs_host.push_packet(meta, [slice])
                }
                Err(e) =>
                  fs_host.push_packet(
                    "{\"id\":\{id},\"op\":\"read\",\"ok\":false,\"error\":" +
                    fs_json_quote(e) +
                    "}",
                    [],
                  )
              }
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "writeAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              match decode_fs_write_payload(args, 1) {
                Err(e) => {
                  fs_host.last_error = e
                  fs_host.push_packet(
                    "{\"id\":\{id},\"op\":\"write\",\"ok\":false,\"error\":" +
                    fs_json_quote(e) +
                    "}",
                    [],
                  )
                }
                Ok(b) => {
                  let rc = fs_host.write(arg_str(args, 0), b, arg_int(args, 2))
                  if rc == 0 {
                    fs_host.push_packet(
                      "{\"id\":\{id},\"op\":\"write\",\"ok\":true,\"value\":null}",
                      [],
                    )
                  } else {
                    fs_host.push_packet(
                      "{\"id\":\{id},\"op\":\"write\",\"ok\":false,\"error\":" +
                      fs_json_quote(fs_host.last_error) +
                      "}",
                      [],
                    )
                  }
                }
              }
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "statAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              let st = fs_host.stat_json(arg_str(args, 0))
              if st.contains("\"error\"") {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"stat\",\"ok\":false,\"error\":\"not found\"}",
                  [],
                )
              } else {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"stat\",\"ok\":true,\"value\":\{st}}",
                  [],
                )
              }
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "listAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              let ls = fs_host.list_json(arg_str(args, 0), arg_int(args, 1))
              if ls.contains("\"error\"") {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"list\",\"ok\":false,\"error\":\"not found\"}",
                  [],
                )
              } else {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"list\",\"ok\":true,\"value\":\{ls}}",
                  [],
                )
              }
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "mkdirAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              if fs_host.mkdir(arg_str(args, 0)) == 0 {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"mkdir\",\"ok\":true,\"value\":null}",
                  [],
                )
              } else {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"mkdir\",\"ok\":false,\"error\":" +
                  fs_json_quote(fs_host.last_error) +
                  "}",
                  [],
                )
              }
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "removeAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              if fs_host.remove(arg_str(args, 0), arg_int(args, 1) != 0) == 0 {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"remove\",\"ok\":true,\"value\":null}",
                  [],
                )
              } else {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"remove\",\"ok\":false,\"error\":" +
                  fs_json_quote(fs_host.last_error) +
                  "}",
                  [],
                )
              }
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "renameAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              if fs_host.rename(arg_str(args, 0), arg_str(args, 1)) == 0 {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"rename\",\"ok\":true,\"value\":null}",
                  [],
                )
              } else {
                fs_host.push_packet(
                  "{\"id\":\{id},\"op\":\"rename\",\"ok\":false,\"error\":" +
                  fs_json_quote(fs_host.last_error) +
                  "}",
                  [],
                )
              }
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "usageAsync" => {
              let id = fs_host.next_id
              fs_host.next_id = id + 1
              let u = fs_host.usage_json()
              fs_host.push_packet(
                "{\"id\":\{id},\"op\":\"stat\",\"ok\":true,\"value\":\{u}}",
                [],
              )
              Ok(@HostSession.HostRet::Number(id.to_double()))
            }
            "open" =>
              Ok(
                @HostSession.HostRet::Number(
                  fs_host
                  .open_fd(arg_str(args, 0), arg_str(args, 1))
                  .to_double(),
                ),
              )
            "close" =>
              Ok(
                @HostSession.HostRet::Number(
                  fs_host.close_fd(arg_int(args, 0)).to_double(),
                ),
              )
            "poll" =>
              match fs_host.poll_packet() {
                Some(pkt) => Ok(@HostSession.HostRet::ExternalBytes(pkt))
                None => Ok(@HostSession.HostRet::Undef)
              }
            _ => Err("unknown fs op: \{op}")
          }
        },
      ),
    )
    Ok(())
  } catch {
    e => Err("install fs cap failed: \{e}")
  }
}
