///|
/// Desktop capability installers: window, tray, hotkeys, and appLinks.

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
  let fallback_dims : Ref[() -> (Double, Double, Double)] = {
    val: fn() { (0.0, 0.0, config.scale) },
  }
  let chrome = @caps_window.WindowChromeState::default(
    titlebar_style=config.titlebar_style,
    window_chrome=config.window_chrome,
    window_material=config.window_material,
    transparent=config.transparent,
  )
  let hooks : @caps_window.WindowPrimaryHooks = {
    title: config.title,
    chrome,
    set_title: config.window_set_title.unwrap_or(fn(_) { () }),
    resize: config.window_resize.unwrap_or(fn(_, _) { () }),
    minimize: config.window_minimize.unwrap_or(fn() { () }),
    toggle_maximize: config.window_toggle_maximize.unwrap_or(fn() { () }),
    start_drag: config.window_start_drag.unwrap_or(fn() { () }),
    close: config.window_close.unwrap_or(fn() { () }),
    configure_chrome: config.window_configure.unwrap_or(fn(_) { () }),
    dimensions: fn() { (0.0, 0.0, 0.0) },
  }
  extension_of(
    @caps_window.window_cap_mount(
      driver=Some(config.bundle.window_manager),
      title=config.title,
      chrome~,
      get_hooks=fn() { Some(hooks) },
      fallback_dimensions=fn() { (fallback_dims.val)() },
    ),
    on_install=fn(ctx) {
      fallback_dims.val = fn() {
        match ctx.device {
          Some(hub) => {
            let d = hub.state().dimensions
            (d.width, d.height, d.scale)
          }
          None => (0.0, 0.0, ctx.scale)
        }
      }
    },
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
