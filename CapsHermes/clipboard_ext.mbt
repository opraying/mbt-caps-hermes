///|
fn clipboard_prelude_installer(
  preludes : CapsPreludes,
) -> ((@HostSession.Session) -> Result[Unit, String])? {
  preludes.clipboard.map(fn(hbc) {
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
        e => return Err("install navigator.clipboard lazy global failed: \{e}")
      }
      Ok(())
    }
  })
}

///|
pub fn clipboard_extension(
  config : CapsExtensionsConfig,
) -> @extension.EngineExtension {
  extension_of(
    @caps_clipboard.clipboard_cap_mount(driver=Some(config.bundle.clipboard)),
    install_prelude?=clipboard_prelude_installer(config.preludes),
  )
}
