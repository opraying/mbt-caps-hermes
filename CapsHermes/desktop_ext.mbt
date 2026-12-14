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
