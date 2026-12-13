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
      let wm : &@caps_window.WindowManagerDriver = @caps_window.WindowSession::new(
        config.bundle.window_manager,
      )
      wm_box.val = Some(wm)
      wm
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
      let prefix = match config.session {
        Some(s) => s.scope().prefix()
        None => ""
      }
      let nh = @caps_desktop_io.NotificationHost::new_dyn(
        config.bundle.notification,
        prefix~,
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
                // Live window size from the session's device hub; 0x0 at
                // the boot-time scale when the session has no hub.
                let (vw, vh, scale) = match ext_ctx.device {
                  Some(hub) => {
                    let d = hub.state().dimensions
                    (d.width, d.height, d.scale)
                  }
                  None => (0.0, 0.0, ext_ctx.scale)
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
/// `__host.tray`: the `opraying/caps` tray CapTable mounted with
/// `extension_of` (one `TraySession` per extension: tray ids are namespaced
/// per session; reload destroys the session's trays).
pub fn tray_extension(
  tray_driver~ : &@caps_tray.TrayDriver? = None,
) -> @extension.EngineExtension {
  extension_of(@caps_tray.tray_cap_mount(driver=tray_driver))
}

///|
/// `__host.hotkeys`: the `opraying/caps` hotkeys CapTable mounted with
/// `extension_of` (hotkey ids are namespaced per session; reload unregisters
/// the session's hotkeys).
pub fn hotkeys_extension(
  hotkey_driver~ : &@caps_hotkeys.HotkeyDriver? = None,
) -> @extension.EngineExtension {
  extension_of(@caps_hotkeys.hotkeys_cap_mount(driver=hotkey_driver))
}

///|
/// `__host.appLinks`: the `opraying/caps` appLinks CapTable over `app_links`
/// mounted with `extension_of`. The mount is eager, so URLs opened at launch
/// or before the guest listens reach its first `deep_link` listener
/// (`__host.appLinks.onDeepLinkEvent(cb)` or `__hostEvent`); a reload keeps the
/// URLs opened meanwhile; destroy detaches from `app_links`.
pub fn app_links_extension(
  app_links : @caps_app_links.DeepLinkHost,
) -> @extension.EngineExtension {
  extension_of(@caps_app_links.app_links_cap_mount(app_links))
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

///|
fn dnd_session_extension(
  dnd_session : @caps_desktop_io.DndSession,
) -> @extension.EngineExtension {
  @extension.EngineExtension::new(
    "dnd",
    install=fn(session, _ctx) {
      session.install_lazy_cap("dnd", fn() {
        let svc = @HostSession.CapService::system(
          "dnd",
          ["drainEvents", "pendingLen", "resetForReload"],
          fn(op, _args, _ctx) {
            match op {
              "drainEvents" =>
                Ok(
                  @HostSession.HostRet::Str(
                    @caps_desktop_io.encode_file_drop_events_json(
                      dnd_session.drain_events(),
                    ),
                  ),
                )
              "pendingLen" =>
                Ok(
                  @HostSession.HostRet::Number(
                    dnd_session.pending_len().to_double(),
                  ),
                )
              "resetForReload" => {
                dnd_session.clear_queue()
                Ok(@HostSession.HostRet::Void)
              }
              _ => Err("unknown dnd op: \{op}")
            }
          },
        )
        (svc, Some(fn() { dnd_session.reset_for_reload() }))
      }) catch {
        e => return Err("install dnd cap failed: \{e}")
      }
      Ok(())
    },
    on_reload=fn() { dnd_session.clear_queue() },
    on_destroy=fn() { dnd_session.reset_for_reload() },
  )
}
