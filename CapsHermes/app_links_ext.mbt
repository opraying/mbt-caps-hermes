///|
/// Host-event channel of `__host.appLinks`: one event per opened URL, payload
/// `{"url": "..."}`.
pub const DEEP_LINK_CHANNEL : String = "deep_link"

///|
fn deep_link_payload(url : String) -> String {
  Json::object({ "url": Json::string(url) }).stringify()
}

///|
/// `__host.appLinks`: deep links opened in the app (OS URL handler, launch
/// arguments), served from `opraying/caps` `DeepLinkHost`.
///
/// Every URL the host pushes (`DeepLinkHost::push_url`) is emitted on the
/// session's host-event router as `__hostEvent("deep_link", '{"url":...}')`,
/// including the URLs `DeepLinkHost` buffered before the guest booted. The
/// router keeps them until the guest has a `__hostEvent` listener, so a guest
/// that subscribes late still receives them.
///
/// Ops: `appUrl()` (latest URL, or `null`) and `pollEvents()` (JSON array of
/// payloads not pushed yet, for guests that pull instead of listening).
///
/// The `DeepLinkHost` listener is removed on reload (re-attached on the next
/// frame, so URLs opened in between are kept by `DeepLinkHost`) and on destroy.
pub fn app_links_extension(
  app_links : @caps_app_links.DeepLinkHost,
) -> @extension.EngineExtension {
  let router : Ref[@extension.HostEventRouter?] = { val: None, }
  let listener : Ref[Int32?] = { val: None, }
  let destroyed : Ref[Bool] = { val: false, }
  let attach = fn() {
    match (listener.val, router.val) {
      (None, Some(r)) if !destroyed.val =>
        listener.val = Some(
          app_links.on_open(fn(url) {
            r.emit(DEEP_LINK_CHANNEL, deep_link_payload(url))
          }),
        )
      _ => ()
    }
  }
  let detach = fn() {
    if listener.val is Some(id) {
      ignore(app_links.off_open(id))
      listener.val = None
    }
  }
  @extension.EngineExtension::new(
    "appLinks",
    install=fn(session, ctx) {
      router.val = Some(ctx.host_events)
      destroyed.val = false
      attach()
      session.install_lazy_cap("appLinks", fn() {
        let svc = @HostSession.CapService::system(
          "appLinks",
          ["appUrl", "pollEvents"],
          fn(op, _args, _ctx) {
            match op {
              "appUrl" =>
                match app_links.app_url() {
                  Some(u) => Ok(@HostSession.HostRet::Str(u))
                  None => Ok(@HostSession.HostRet::Null)
                }
              "pollEvents" => {
                let backlog = match router.val {
                  Some(r) => r.take_channel(DEEP_LINK_CHANNEL)
                  None => []
                }
                Ok(@HostSession.HostRet::Str("[" + backlog.join(",") + "]"))
              }
              _ => Err("unknown appLinks op: \{op}")
            }
          },
        )
        (svc, None)
      }) catch {
        e => return Err("install appLinks cap failed: \{e}")
      }
      Ok(())
    },
    on_begin_frame=attach,
    on_reload=detach,
    on_destroy=fn() {
      destroyed.val = true
      detach()
    },
  )
}
