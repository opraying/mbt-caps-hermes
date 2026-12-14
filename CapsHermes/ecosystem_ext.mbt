///|
/// Unified lazy Hermes ecosystem dispatcher backed by `@cap_session.ecosystem_cap_mount`.

///|
pub using @cap_session {type EcosystemCapRegistry, ecosystem_error_json}

///|
fn ecosystem_prelude_installer() -> (@HostSession.Session) -> Result[
  Unit,
  String,
] {
  fn(session : @HostSession.Session) -> Result[Unit, String] {
    session.install_lazy_global("__hostEcosystemDispatch", enumerable=false, call_rt => {
      let g = call_rt.global()
      defer release_val_quiet(g)
      let h = g.get("__host")
      defer release_val_quiet(h)
      let eco = h.get("ecosystem")
      defer release_val_quiet(eco)
      eco.get("dispatch")
    }) catch {
      e => return Err("install __hostEcosystemDispatch lazy global failed: \{e}")
    }
    Ok(())
  }
}

///|
/// Lazy `EngineExtension` exposing `__hostEcosystemDispatch(service, op, payloadJson)`.
pub fn ecosystem_caps_extension(
  config : CapsExtensionsConfig,
  registry~ : EcosystemCapRegistry = EcosystemCapRegistry::new(),
  on_materialize~ : () -> Unit = fn() { () },
) -> @extension.EngineExtension {
  extension_of(
    @cap_session.ecosystem_cap_mount(
      registry~,
      fallback=config.ecosystem_dispatcher,
      on_materialize~,
    ),
    install_prelude=ecosystem_prelude_installer(),
  )
}
