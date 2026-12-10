///|
/// Unified lazy Hermes ecosystem dispatcher.
///
/// Installs `globalThis.__hostEcosystemDispatch(service, op, payloadJson) -> string`
/// (backed by the lazy `__host.ecosystem.dispatch` cap) so the guest
/// `invokeCapability(...)` SDK can reach every ecosystem service (`iap`, `push`,
/// `location`, `auth`, ...) through one entry point. This package has no
/// dependency on the per-service `opraying/caps/*` drivers: platform shells plug
/// `NativeCapBundle::dispatch_service_op` (or any other router) in through
/// `CapsExtensionsConfig::ecosystem_dispatcher`, so there are zero dependency cycles.

///|
/// Service name -> `(op, payload_json) -> result_json` handler map. Handlers
/// registered here take priority over the injected `ecosystem_dispatcher`.
pub struct EcosystemCapRegistry {
  priv services : Map[String, (String, String) -> String]
}

///|
pub fn EcosystemCapRegistry::new() -> EcosystemCapRegistry {
  { services: Map([]), }
}

///|
/// Register (or replace) the handler for `service`.
pub fn EcosystemCapRegistry::register(
  self : EcosystemCapRegistry,
  service : String,
  handler : (String, String) -> String,
) -> Unit {
  self.services.set(service, handler)
}

///|
/// Remove the handler for `service`; returns whether one was registered.
pub fn EcosystemCapRegistry::unregister(
  self : EcosystemCapRegistry,
  service : String,
) -> Bool {
  match self.services.get(service) {
    Some(_) => {
      self.services.remove(service)
      true
    }
    None => false
  }
}

///|
pub fn EcosystemCapRegistry::has_service(
  self : EcosystemCapRegistry,
  service : String,
) -> Bool {
  self.services.contains(service)
}

///|
/// Sorted names of all registered services.
pub fn EcosystemCapRegistry::service_names(
  self : EcosystemCapRegistry,
) -> Array[String] {
  let out : Array[String] = []
  for name, _ in self.services {
    out.push(name)
  }
  out.sort()
  out
}

///|
/// Structured error envelope `{"ok":false,"error":"<code>"}`.
pub fn ecosystem_error_json(code : String) -> String {
  Json::object({ "ok": Json::boolean(false), "error": Json::string(code) }).stringify()
}

///|
/// Route `(service, op, payload_json)` to the registered handler. Unknown
/// services answer `{"ok":false,"error":"unknown_service"}`.
pub fn EcosystemCapRegistry::dispatch(
  self : EcosystemCapRegistry,
  service : String,
  op : String,
  payload_json : String,
) -> String {
  match self.services.get(service) {
    Some(handler) => handler(op, payload_json)
    None => ecosystem_error_json("unknown_service")
  }
}

///|
/// Dispatch through `registry` first, then the injected `fallback` router,
/// then the `unknown_service` envelope.
fn ecosystem_route(
  registry : EcosystemCapRegistry,
  fallback : ((String, String, String) -> String)?,
  service : String,
  op : String,
  payload_json : String,
) -> String {
  if service == "" {
    return ecosystem_error_json("unknown_service")
  }
  if registry.has_service(service) {
    return registry.dispatch(service, op, payload_json)
  }
  match fallback {
    Some(f) => f(service, op, payload_json)
    None => ecosystem_error_json("unknown_service")
  }
}

///|
/// Lazy `EngineExtension` exposing `__hostEcosystemDispatch(service, op, payloadJson)`.
/// Nothing is materialized until the global is first read; `on_materialize` fires
/// exactly once per (re)materialization (used by tests and host diagnostics).
pub fn ecosystem_caps_extension(
  config : CapsExtensionsConfig,
  registry~ : EcosystemCapRegistry = EcosystemCapRegistry::new(),
  on_materialize~ : () -> Unit = fn() { () },
) -> @extension.EngineExtension {
  let fallback = config.ecosystem_dispatcher
  @extension.EngineExtension::new(
    "ecosystem",
    install=fn(session, _ctx) {
      session.install_lazy_cap("ecosystem", fn() {
        on_materialize()
        let svc = @HostSession.CapService::system(
          "ecosystem",
          ["dispatch", "services"],
          fn(op, args, _ctx) {
            match op {
              "dispatch" =>
                Ok(
                  @HostSession.HostRet::Str(
                    ecosystem_route(
                      registry,
                      fallback,
                      arg_str(args, 0),
                      arg_str(args, 1),
                      arg_str(args, 2),
                    ),
                  ),
                )
              "services" =>
                Ok(
                  @HostSession.HostRet::Str(
                    Json::array(
                      registry.service_names().map(fn(s) { Json::string(s) }),
                    ).stringify(),
                  ),
                )
              _ => Err("unknown ecosystem op: \{op}")
            }
          },
        )
        (svc, None)
      }) catch {
        e => return Err("install ecosystem cap failed: \{e}")
      }
      Ok(())
    },
    install_prelude=Some(fn(session) {
      session.install_lazy_global("__hostEcosystemDispatch", enumerable=false, call_rt => {
        let g = call_rt.global()
        defer release_val_quiet(g)
        let h = g.get("__host")
        defer release_val_quiet(h)
        let eco = h.get("ecosystem")
        defer release_val_quiet(eco)
        eco.get("dispatch")
      }) catch {
        e =>
          return Err("install __hostEcosystemDispatch lazy global failed: \{e}")
      }
      Ok(())
    }),
  )
}
