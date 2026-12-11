///|
/// Desktop capability installers: window, tray, hotkeys, dialog, notifications, and dnd.

///|
fn ensure_window_manager(
  wm_box : Ref[&@caps_window.WindowManagerDriver?],
  config : CapsExtensionsConfig,
) -> &@caps_window.WindowManagerDriver {
  match wm_box.val {
    Some(wm) => wm
    None => {
      let wm = config.bundle.window_manager
      wm_box.val = Some(wm)
      wm
    }
  }
}

///|
fn ensure_tray_host(
  tray_box : Ref[@caps_tray.TrayHost?],
  tray_driver : &@caps_tray.TrayDriver?,
) -> @caps_tray.TrayHost {
  match tray_box.val {
    Some(th) => th
    None => {
      let th = @caps_tray.TrayHost::new(
        match tray_driver {
          Some(td) => td
          None => @caps_tray.NoopTrayDriver::new()
        },
      )
      tray_box.val = Some(th)
      th
    }
  }
}

///|
fn ensure_hotkey_host(
  hotkey_box : Ref[@caps_hotkeys.HotkeyHost?],
  hotkey_driver : &@caps_hotkeys.HotkeyDriver?,
) -> @caps_hotkeys.HotkeyHost {
  match hotkey_box.val {
    Some(hk) => hk
    None => {
      let hk = @caps_hotkeys.HotkeyHost::new(
        match hotkey_driver {
          Some(hd) => hd
          None => @caps_hotkeys.NoopHotkeyDriver::new()
        },
      )
      hotkey_box.val = Some(hk)
      hk
    }
  }
}

///|
fn ensure_dialog_host(
  dialog_box : Ref[@caps_desktop_io.DialogHost?],
  config : CapsExtensionsConfig,
) -> @caps_desktop_io.DialogHost {
  match dialog_box.val {
    Some(dh) => dh
    None => {
      let dh = @caps_desktop_io.DialogHost::new_dyn(config.bundle.dialog)
      dialog_box.val = Some(dh)
      dh
    }
  }
}

///|
fn ensure_notification_host(
  notif_box : Ref[@caps_desktop_io.NotificationHost?],
  config : CapsExtensionsConfig,
) -> @caps_desktop_io.NotificationHost {
  match notif_box.val {
    Some(nh) => nh
    None => {
      let nh = @caps_desktop_io.NotificationHost::new_dyn(
        config.bundle.notification,
      )
      notif_box.val = Some(nh)
      nh
    }
  }
}

///|
fn ensure_dnd_host(
  dnd_box : Ref[@caps_desktop_io.DndHost?],
) -> @caps_desktop_io.DndHost {
  match dnd_box.val {
    Some(dnd) => dnd
    None => {
      let dnd = @caps_desktop_io.DndHost::new()
      dnd_box.val = Some(dnd)
      dnd
    }
  }
}

///|
pub fn window_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  let wm_box : Ref[&@caps_window.WindowManagerDriver?] = { val: None, }
  let title_box : Ref[String] = { val: config.title, }
  let close_secondary = fn() {
    if wm_box.val is Some(wm) {
      wm.close_all_secondary()
    }
  }
  @extension.EngineExtension::new(
    "window",
    install=fn(session, ext_ctx) {
      session.install_lazy_cap("window", fn() {
        let window_manager = ensure_window_manager(wm_box, config)
        let svc = @HostSession.CapService::system(
          "window",
          [
            "setTitle", "title", "info", "configure", "resize", "setFrame", "setMinSize",
            "setResizable", "toggleFullScreen", "toggleMaximize", "minimize", "startDrag",
            "close", "chromeState", "listDisplays", "openWindow", "closeWindow",
            "setWindowBounds", "setWindowTitle", "showWindow", "hideWindow", "focusWindow",
            "listWindows",
          ],
          fn(op, args, _ctx) {
            match op {
              "setTitle" => {
                let t = arg_str(args, 0)
                title_box.val = t
                match config.window_set_title {
                  Some(f) => f(t)
                  None => ()
                }
                Ok(@HostSession.HostRet::Number(0.0))
              }
              "title" => Ok(@HostSession.HostRet::Str(title_box.val))
              "info" => {
                // Live window size from the session's device hub; the
                // boot-time viewport_size only when there is no hub.
                let (vw, vh, scale) = match ext_ctx.device {
                  Some(hub) => {
                    let d = hub.state().dimensions
                    (d.width, d.height, d.scale)
                  }
                  None => {
                    let (w, h) = (ext_ctx.viewport_size)()
                    (w, h, ext_ctx.scale)
                  }
                }
                let out = Json::object({
                  "width": Json::number(vw),
                  "height": Json::number(vh),
                  "scale": Json::number(scale),
                  "minWidth": Json::number(0.0),
                  "minHeight": Json::number(0.0),
                  "fullScreen": Json::boolean(false),
                  "resizable": Json::boolean(true),
                })
                Ok(@HostSession.HostRet::Str(out.stringify()))
              }
              "configure" => {
                let json = arg_str(args, 0)
                match config.window_configure {
                  Some(f) => f(json)
                  None => ()
                }
                Ok(@HostSession.HostRet::Number(0.0))
              }
              "resize" => {
                let w = arg_num(args, 0)
                let h = arg_num(args, 1)
                if w > 0.0 && h > 0.0 {
                  match config.window_resize {
                    Some(f) => f(w, h)
                    None => ()
                  }
                }
                Ok(@HostSession.HostRet::Number(0.0))
              }
              "setFrame" | "setMinSize" | "setResizable" | "toggleFullScreen" =>
                Ok(@HostSession.HostRet::Number(0.0))
              "toggleMaximize" => {
                match config.window_toggle_maximize {
                  Some(f) => f()
                  None => ()
                }
                Ok(@HostSession.HostRet::Number(0.0))
              }
              "minimize" => {
                match config.window_minimize {
                  Some(f) => f()
                  None => ()
                }
                Ok(@HostSession.HostRet::Number(0.0))
              }
              "startDrag" => {
                match config.window_start_drag {
                  Some(f) => f()
                  None => ()
                }
                Ok(@HostSession.HostRet::Number(0.0))
              }
              "close" => {
                match config.window_close {
                  Some(f) => f()
                  None => ()
                }
                Ok(@HostSession.HostRet::Number(0.0))
              }
              "chromeState" => {
                let out = Json::object({
                  "titlebarStyle": Json::string(config.titlebar_style),
                  "windowChrome": match config.window_chrome {
                    Some(s) => Json::string(s)
                    None => Json::null()
                  },
                  "windowMaterial": match config.window_material {
                    Some(s) => Json::string(s)
                    None => Json::null()
                  },
                  "transparent": Json::boolean(config.transparent),
                })
                Ok(@HostSession.HostRet::Str(out.stringify()))
              }
              "listDisplays" =>
                Ok(
                  @HostSession.HostRet::Str(
                    @caps_window.serialize_displays_json(
                      window_manager.list_displays(),
                    ),
                  ),
                )
              "openWindow" => {
                let spec_json = arg_str(args, 0)
                match @caps_window.parse_secondary_window_spec_json(spec_json) {
                  Ok(spec) =>
                    match window_manager.open_window(spec) {
                      Ok(win_id) => Ok(@HostSession.HostRet::Str(win_id))
                      Err(e) => Err(e)
                    }
                  Err(e) => Err(e)
                }
              }
              "closeWindow" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    window_manager.close_window(arg_str(args, 0)),
                  ),
                )
              "setWindowBounds" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    window_manager.set_window_bounds(
                      arg_str(args, 0),
                      arg_num(args, 1),
                      arg_num(args, 2),
                      arg_num(args, 3),
                      arg_num(args, 4),
                    ),
                  ),
                )
              "setWindowTitle" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    window_manager.set_window_title(
                      arg_str(args, 0),
                      arg_str(args, 1),
                    ),
                  ),
                )
              "showWindow" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    window_manager.show_window(arg_str(args, 0)),
                  ),
                )
              "hideWindow" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    window_manager.hide_window(arg_str(args, 0)),
                  ),
                )
              "focusWindow" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    window_manager.focus_window(arg_str(args, 0)),
                  ),
                )
              "listWindows" => {
                let arr : Array[Json] = window_manager
                  .list_windows()
                  .map(fn(w) { Json::string(w) })
                Ok(@HostSession.HostRet::Str(Json::array(arr).stringify()))
              }
              _ => Err("unknown window op: \{op}")
            }
          },
        )
        (svc, Some(fn() { window_manager.close_all_secondary() }))
      }) catch {
        e => return Err("install window cap failed: \{e}")
      }
      Ok(())
    },
    on_reload=close_secondary,
    on_destroy=close_secondary,
  )
}

///|
/// Concatenate JSON array payloads (`"[...]"`) into one JSON array.
fn concat_json_arrays(parts : Array[String]) -> String {
  let items : Array[Json] = []
  for p in parts {
    let parsed : Json? = Some(@json.parse(p)) catch { _ => None }
    if parsed is Some(Array(a)) {
      items.append(a)
    }
  }
  Json::array(items).stringify()
}

///|
/// One event stream served both ways: `on_begin_frame` pushes the source's
/// pending events (a JSON array) on the session's host-event router, which
/// delivers them to `__hostEvent(channel, ...)` before timers and rAF or
/// buffers them while the guest has no listener; the `pollEvents` op returns
/// whatever has not been pushed yet (router backlog, then the source). A guest
/// uses one style or the other; together they never split or duplicate.
fn pull_events(
  router : Ref[@extension.HostEventRouter?],
  channel : String,
  source_json : String,
) -> String {
  match router.val {
    Some(r) => {
      let backlog = r.take_channel(channel)
      if backlog.is_empty() {
        source_json
      } else {
        backlog.push(source_json)
        concat_json_arrays(backlog)
      }
    }
    None => source_json
  }
}

///|
pub fn tray_extension(
  tray_driver~ : &@caps_tray.TrayDriver? = None,
) -> @extension.EngineExtension {
  let tray_box : Ref[@caps_tray.TrayHost?] = { val: None, }
  let router : Ref[@extension.HostEventRouter?] = { val: None, }
  let destroy_all = fn() { if tray_box.val is Some(th) { th.destroy_all() } }
  @extension.EngineExtension::new(
    "tray",
    install=fn(session, ctx) {
      router.val = Some(ctx.host_events)
      session.install_lazy_cap("tray", fn() {
        let tray_host = ensure_tray_host(tray_box, tray_driver)
        let svc = @HostSession.CapService::system(
          "tray",
          [
            "isSupported", "create", "setTitle", "setTooltip", "setIconName", "setIconRgba8",
            "setStatus", "setMenu", "setVisible", "destroy", "destroyAll", "pollEvents",
          ],
          fn(op, args, _ctx) {
            match op {
              "isSupported" =>
                Ok(@HostSession.HostRet::Bool(tray_host.is_supported()))
              "create" => {
                let id = arg_str(args, 0)
                let title = arg_str(args, 1)
                let tooltip = arg_str(args, 2)
                let raw_icon = arg_str(args, 3)
                let icon_name = if raw_icon == "" {
                  None
                } else {
                  Some(raw_icon)
                }
                match tray_host.create(id, title~, tooltip~, icon_name~) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              }
              "setTitle" =>
                match tray_host.set_title(arg_str(args, 0), arg_str(args, 1)) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              "setTooltip" =>
                match
                  tray_host.set_tooltip(arg_str(args, 0), arg_str(args, 1)) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              "setIconName" => {
                let raw = arg_str(args, 1)
                let icon_name = if raw == "" { None } else { Some(raw) }
                match tray_host.set_icon_name(arg_str(args, 0), icon_name) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              }
              "setIconRgba8" => {
                let id = arg_str(args, 0)
                let w = arg_int(args, 1)
                let h = arg_int(args, 2)
                let rgba = match args.get(3) {
                  Some(@HostSession.HostArg::Bytes(b)) => b
                  _ => b""
                }
                match tray_host.set_icon_rgba8(id, w, h, rgba) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              }
              "setStatus" => {
                let status = @caps_tray.TrayStatus::from_wire_string(
                  arg_str(args, 1),
                ) catch {
                  err => return Err("\{err}")
                }
                match tray_host.set_status(arg_str(args, 0), status) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              }
              "setMenu" =>
                match
                  tray_host.set_menu_json(arg_str(args, 0), arg_str(args, 1)) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              "setVisible" => {
                let vis = match args.get(1) {
                  Some(@HostSession.HostArg::Bool(b)) => b
                  Some(@HostSession.HostArg::Number(n)) => n != 0.0
                  _ => true
                }
                match tray_host.set_visible(arg_str(args, 0), vis) {
                  Ok(_) => Ok(@HostSession.HostRet::Bool(true))
                  Err(e) => Err(e)
                }
              }
              "destroy" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    tray_host.destroy(arg_str(args, 0)),
                  ),
                )
              "destroyAll" => {
                tray_host.destroy_all()
                Ok(@HostSession.HostRet::Bool(true))
              }
              "pollEvents" =>
                Ok(
                  @HostSession.HostRet::Str(
                    pull_events(router, "tray", tray_host.poll_events_json()),
                  ),
                )
              _ => Err("unknown tray op: \{op}")
            }
          },
        )
        (svc, Some(fn() { tray_host.destroy_all() }))
      }) catch {
        e => return Err("install tray cap failed: \{e}")
      }
      Ok(())
    },
    on_begin_frame=fn() {
      match (tray_box.val, router.val) {
        (Some(th), Some(r)) if th.has_pending_events() =>
          r.emit("tray", th.poll_events_json())
        _ => ()
      }
    },
    has_pending_io=fn() {
      match tray_box.val {
        Some(th) => th.has_pending_events()
        None => false
      }
    },
    on_reload=destroy_all,
    on_destroy=destroy_all,
  )
}

///|
pub fn hotkeys_extension(
  hotkey_driver~ : &@caps_hotkeys.HotkeyDriver? = None,
) -> @extension.EngineExtension {
  let hotkey_box : Ref[@caps_hotkeys.HotkeyHost?] = { val: None, }
  let router : Ref[@extension.HostEventRouter?] = { val: None, }
  let unregister_all = fn() {
    if hotkey_box.val is Some(hk) {
      hk.unregister_all()
    }
  }
  @extension.EngineExtension::new(
    "hotkeys",
    install=fn(session, ctx) {
      router.val = Some(ctx.host_events)
      session.install_lazy_cap("hotkeys", fn() {
        let hotkey_host = ensure_hotkey_host(hotkey_box, hotkey_driver)
        let svc = @HostSession.CapService::system(
          "hotkeys",
          [
            "isSupported", "parse", "register", "unregister", "unregisterAll", "list",
            "pollEvents",
          ],
          fn(op, args, _ctx) {
            match op {
              "isSupported" =>
                Ok(@HostSession.HostRet::Bool(hotkey_host.is_supported()))
              "parse" => {
                let accel = @caps_hotkeys.parse_accelerator(arg_str(args, 0)) catch {
                  err => return Err("invalid accelerator: \{err}")
                }
                let obj : Map[String, Json] = Map([])
                obj.set("canonical", Json::string(accel.to_canonical_string()))
                obj.set("xdg", Json::string(accel.to_xdg_portal_trigger()))
                let mac_res : (UInt32, UInt32)? = Some(
                  accel.to_macos_carbon(is_macos=true),
                ) catch {
                  _ => None
                }
                match mac_res {
                  Some((kc, mods)) => {
                    let m : Map[String, Json] = Map([])
                    m.set("keycode", Json::number(kc.to_double()))
                    m.set("modifiers", Json::number(mods.to_double()))
                    obj.set("macos", Json::object(m))
                  }
                  None => ()
                }
                let win_res : (UInt32, UInt32)? = Some(
                  accel.to_win32_hotkey(is_win=true, no_repeat=true),
                ) catch {
                  _ => None
                }
                match win_res {
                  Some((vk, mods)) => {
                    let w : Map[String, Json] = Map([])
                    w.set("vk", Json::number(vk.to_double()))
                    w.set("modifiers", Json::number(mods.to_double()))
                    obj.set("win32", Json::object(w))
                  }
                  None => ()
                }
                Ok(@HostSession.HostRet::Str(Json::object(obj).stringify()))
              }
              "register" =>
                match hotkey_host.register(arg_str(args, 0), arg_str(args, 1)) {
                  Ok(canonical) => Ok(@HostSession.HostRet::Str(canonical))
                  Err(e) => Err(e)
                }
              "unregister" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    hotkey_host.unregister(arg_str(args, 0)),
                  ),
                )
              "unregisterAll" => {
                hotkey_host.unregister_all()
                Ok(@HostSession.HostRet::Bool(true))
              }
              "list" => Ok(@HostSession.HostRet::Str(hotkey_host.list_json()))
              "pollEvents" =>
                Ok(
                  @HostSession.HostRet::Str(
                    pull_events(
                      router,
                      "hotkeys",
                      hotkey_host.poll_events_json(),
                    ),
                  ),
                )
              _ => Err("unknown hotkeys op: \{op}")
            }
          },
        )
        (svc, Some(fn() { hotkey_host.unregister_all() }))
      }) catch {
        e => return Err("install hotkeys cap failed: \{e}")
      }
      Ok(())
    },
    on_begin_frame=fn() {
      match (hotkey_box.val, router.val) {
        (Some(hk), Some(r)) if hk.has_pending_events() =>
          r.emit("hotkeys", hk.poll_events_json())
        _ => ()
      }
    },
    has_pending_io=fn() {
      match hotkey_box.val {
        Some(hk) => hk.has_pending_events()
        None => false
      }
    },
    on_reload=unregister_all,
    on_destroy=unregister_all,
  )
}

///|
fn dialog_extension_for(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  let dialog_box : Ref[@caps_desktop_io.DialogHost?] = { val: None, }
  @extension.EngineExtension::new("dialog", install=fn(session, _ctx) {
    session.install_lazy_cap("dialog", fn() {
      let dialog_host = ensure_dialog_host(dialog_box, config)
      let svc = @HostSession.CapService::system(
        "dialog",
        ["openFile", "saveFile", "messageBox"],
        fn(op, args, _ctx) {
          let req_json = arg_str(args, 0)
          try {
            let res = match op {
              "openFile" =>
                dialog_host.show(
                  @caps_desktop_io.DialogSpec::OpenFile(
                    @caps_desktop_io.parse_open_file_dialog_json(req_json),
                  ),
                )
              "saveFile" =>
                dialog_host.show(
                  @caps_desktop_io.DialogSpec::SaveFile(
                    @caps_desktop_io.parse_save_file_dialog_json(req_json),
                  ),
                )
              "messageBox" =>
                dialog_host.show(
                  @caps_desktop_io.DialogSpec::MessageBox(
                    @caps_desktop_io.parse_message_box_json(req_json),
                  ),
                )
              _ => return Err("unknown dialog op: \{op}")
            }
            Ok(
              @HostSession.HostRet::Str(
                @caps_desktop_io.dialog_result_json(res).stringify(),
              ),
            )
          } catch {
            err => Err("\{err}")
          }
        },
      )
      (svc, None)
    }) catch {
      e => return Err("install dialog cap failed: \{e}")
    }
    Ok(())
  })
}

///|
fn notifications_extension_for(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  let notif_box : Ref[@caps_desktop_io.NotificationHost?] = { val: None, }
  let close_all = fn() { if notif_box.val is Some(nh) { nh.close_all() } }
  @extension.EngineExtension::new(
    "notifications",
    install=fn(session, _ctx) {
      session.install_lazy_cap("notifications", fn() {
        let notification_host = ensure_notification_host(notif_box, config)
        let svc = @HostSession.CapService::system(
          "notifications",
          ["show", "close", "closeAll", "drainEvents", "activeIds"],
          fn(op, args, _ctx) {
            match op {
              "show" =>
                try {
                  let spec = @caps_desktop_io.parse_notification_json(
                    arg_str(args, 0),
                  )
                  notification_host.show(spec)
                  Ok(@HostSession.HostRet::Bool(true))
                } catch {
                  err => Err("\{err}")
                }
              "close" => {
                notification_host.close(arg_str(args, 0))
                Ok(@HostSession.HostRet::Void)
              }
              "closeAll" => {
                notification_host.close_all()
                Ok(@HostSession.HostRet::Void)
              }
              "drainEvents" =>
                Ok(
                  @HostSession.HostRet::Str(
                    @caps_desktop_io.encode_notification_events_json(
                      notification_host.drain_events(),
                    ),
                  ),
                )
              "activeIds" => {
                let arr : Array[Json] = []
                for id in notification_host.active_ids() {
                  arr.push(Json::string(id))
                }
                Ok(@HostSession.HostRet::Str(Json::array(arr).stringify()))
              }
              _ => Err("unknown notifications op: \{op}")
            }
          },
        )
        (svc, Some(fn() { notification_host.close_all() }))
      }) catch {
        e => return Err("install notifications cap failed: \{e}")
      }
      Ok(())
    },
    on_reload=close_all,
    on_destroy=close_all,
  )
}

///|
fn dnd_extension_with_box(
  dnd_box : Ref[@caps_desktop_io.DndHost?],
) -> @extension.EngineExtension {
  let reset = fn() { if dnd_box.val is Some(dnd) { dnd.reset_for_reload() } }
  @extension.EngineExtension::new(
    "dnd",
    install=fn(session, _ctx) {
      session.install_lazy_cap("dnd", fn() {
        let dnd_host = ensure_dnd_host(dnd_box)
        let svc = @HostSession.CapService::system(
          "dnd",
          ["drainEvents", "pendingLen", "resetForReload"],
          fn(op, _args, _ctx) {
            match op {
              "drainEvents" =>
                Ok(
                  @HostSession.HostRet::Str(
                    @caps_desktop_io.encode_file_drop_events_json(
                      dnd_host.drain_events(),
                    ),
                  ),
                )
              "pendingLen" =>
                Ok(
                  @HostSession.HostRet::Number(
                    dnd_host.pending_len().to_double(),
                  ),
                )
              "resetForReload" => {
                dnd_host.reset_for_reload()
                Ok(@HostSession.HostRet::Void)
              }
              _ => Err("unknown dnd op: \{op}")
            }
          },
        )
        (svc, Some(fn() { dnd_host.reset_for_reload() }))
      }) catch {
        e => return Err("install dnd cap failed: \{e}")
      }
      Ok(())
    },
    on_reload=reset,
    on_destroy=reset,
  )
}
