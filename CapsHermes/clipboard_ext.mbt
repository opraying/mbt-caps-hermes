///|
pub fn clipboard_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  @extension.EngineExtension::new(
    "clipboard",
    install=fn(session, _ctx) { install_clipboard_cap(session, config) },
    install_prelude=config.preludes.clipboard.map(fn(hbc) {
      fn(session : @HostSession.Session) -> Result[Unit, String] {
        session.install_lazy_global(
          "clipboard",
          target_path="navigator",
          enumerable=true,
          call_rt => {
            @extension.ensure_lazy_hbc(
              call_rt, "__hostLazy_clipboard", hbc, "host://cap-clipboard.hbc",
            )
            let g = call_rt.global()
            defer release_val_quiet(g)
            let nav = g.get("navigator")
            defer release_val_quiet(nav)
            nav.get("clipboard")
          },
        ) catch {
          e =>
            return Err("install navigator.clipboard lazy global failed: \{e}")
        }
        Ok(())
      }
    }),
  )
}

///|
fn install_clipboard_cap(
  session : @HostSession.Session,
  config : CapsExtensionsConfig,
) -> Result[Unit, String] {
  let host = @caps_clipboard.ClipboardHost::new_dyn(config.bundle.clipboard)
  let clip_changes : Ref[Int32] = Ref(0)
  let clip_typed : Map[String, Bytes] = Map([])
  let clip_blobs : Map[Int32, Bytes] = Map([])
  let next_clip_blob : Ref[Int32] = Ref(1)
  session.install_cap(
    @HostSession.CapService::system(
      "clipboard",
      [
        "read", "write", "readType", "writeType", "bytes", "hasImage", "getImage",
        "writeRgba", "getFiles", "changeCount", "hasText", "hasHtml", "hasFiles",
        "writeFiles", "clear",
      ],
      fn(op, args, _ctx) {
        match op {
          "read" => Ok(@HostSession.HostRet::Str(host.read_text()))
          "write" => {
            let s = arg_str(args, 0)
            host.write_text(s)
            clip_changes.val += 1
            Ok(@HostSession.HostRet::Void)
          }
          "readType" => {
            let mime = arg_str(args, 0)
            let bytes_opt : Bytes? = if mime == "text/html" {
              match host.read_html() {
                Some(h) => Some(@utf8.encode(h))
                None => clip_typed.get(mime)
              }
            } else if mime == "text/plain" {
              let t = host.read_text()
              if t != "" {
                Some(@utf8.encode(t))
              } else {
                clip_typed.get(mime)
              }
            } else {
              clip_typed.get(mime)
            }
            match bytes_opt {
              Some(b) => {
                let id = next_clip_blob.val
                next_clip_blob.val += 1
                clip_blobs.set(id, b)
                Ok(@HostSession.HostRet::Number(id.to_double()))
              }
              None => Ok(@HostSession.HostRet::Undef)
            }
          }
          "writeType" => {
            let mime = arg_str(args, 0)
            let bytes = match args.get(1) {
              Some(Bytes(b)) => b
              Some(Str(s)) => @utf8.encode(s)
              _ => b""
            }
            if mime == "text/html" {
              let h = @utf8.decode_lossy(bytes[:])
              host.write_item(host.read_text(), html=Some(h))
            } else if mime == "text/plain" {
              host.write_text(@utf8.decode_lossy(bytes[:]))
            }
            clip_typed.set(mime, bytes)
            clip_changes.val += 1
            Ok(@HostSession.HostRet::Void)
          }
          "bytes" => {
            let id = arg_int(args, 0)
            match clip_blobs.get(id) {
              Some(b) => {
                clip_blobs.remove(id)
                Ok(@HostSession.HostRet::ExternalBytes(b))
              }
              None => Ok(@HostSession.HostRet::Undef)
            }
          }
          "hasImage" => Ok(@HostSession.HostRet::Bool(host.has_image()))
          "getImage" =>
            match host.read_image_rgba() {
              Some(img) => {
                let id = next_clip_blob.val
                next_clip_blob.val += 1
                clip_blobs.set(id, img.rgba)
                let meta = Json::object({
                  "width": Json::number(img.width.to_double()),
                  "height": Json::number(img.height.to_double()),
                  "id": Json::number(id.to_double()),
                })
                Ok(@HostSession.HostRet::Str(meta.stringify()))
              }
              None => Ok(@HostSession.HostRet::Undef)
            }
          "writeRgba" => {
            let w = arg_int(args, 0)
            let h = arg_int(args, 1)
            let bytes = match args.get(2) {
              Some(Bytes(b)) => b
              _ => b""
            }
            let ok = match
              @caps_clipboard.ClipboardImageRgba::new(w, h, bytes) {
              Ok(img) => host.write_image_rgba(img) is Ok(_)
              Err(_) => false
            }
            if ok {
              clip_changes.val += 1
            }
            Ok(@HostSession.HostRet::Bool(ok))
          }
          "getFiles" => {
            let arr : Array[Json] = host
              .read_files()
              .map(fn(p) { Json::string(p) })
            Ok(@HostSession.HostRet::Str(Json::array(arr).stringify()))
          }
          "changeCount" =>
            Ok(@HostSession.HostRet::Number(clip_changes.val.to_double()))
          "hasText" => Ok(@HostSession.HostRet::Bool(host.has_text()))
          "hasHtml" =>
            Ok(
              @HostSession.HostRet::Bool(
                host.has_html() || clip_typed.contains("text/html"),
              ),
            )
          "hasFiles" => Ok(@HostSession.HostRet::Bool(host.has_files()))
          "writeFiles" => {
            let raw = arg_str(args, 0)
            let paths : Array[String] = []
            let parsed : Json? = Some(@json.parse(raw)) catch { _ => None }
            match parsed {
              Some(Array(items)) =>
                for item in items {
                  match item {
                    String(p) if p != "" => paths.push(p)
                    _ => ()
                  }
                }
              _ => ()
            }
            host.write_files(paths)
            clip_changes.val += 1
            Ok(@HostSession.HostRet::Number(paths.length().to_double()))
          }
          "clear" => {
            host.write_text("")
            host.write_files([])
            clip_typed.clear()
            clip_blobs.clear()
            clip_changes.val += 1
            Ok(@HostSession.HostRet::Void)
          }
          _ => Err("unknown clipboard op: \{op}")
        }
      },
    ),
  ) catch {
    e => return Err("install clipboard cap failed: \{e}")
  }
  Ok(())
}
