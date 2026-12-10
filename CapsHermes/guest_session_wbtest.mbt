///|
/// The full capability bundle mounts on the ui-host engine path (GuestSession)
/// exactly as on the legacy HermesSession: caps are VM-only extensions.
test "build_caps_extensions boots on GuestSession and serves the guest" {
  let exts = build_caps_extensions(
    config=CapsExtensionsConfig::default(
      ecosystem_dispatcher=Some(fn(s, o, _p) {
        "{\"ok\":true,\"via\":\"\{s}/\{o}\"}"
      }),
    ),
  )
  let mock = @HostTesting.MockNativeHost::new()
  let kernel = @UiHost.UiHostSession::new(mock.host_ops())
  let app =
    #|const r = JSON.parse(__hostEcosystemDispatch("location", "current", "{}"));
    #|const l = __host.ui.create("ui:label");
    #|__host.ui.setProp(l, "testid", "out");
    #|__host.ui.setProp(l, "text", r.via);
    #|__host.ui.insertBefore(__host.ui.root(), l);
  let s = match
    @guest_session.GuestSession::boot(
      kernel,
      Source(code=app, source_url="test://caps.js", typescript=false),
      config=@guest_session.GuestConfig::new(
        app_id="caps",
        extensions=exts,
        realm_floor=None,
      ),
    ) {
    Ok(s) => s
    Err(e) => fail(e.to_string())
  }
  let _ = s.run_frames(frames=2).unwrap()
  let out = mock.node_by_testid("out").unwrap()
  assert_true(mock.prop_of(out, "text") is Some(Text("location/current")))
  s.close()
}

///|
test "sys / locale / device caps read the platform bundle's sys_info" {
  let exts = build_caps_extensions(
    config=CapsExtensionsConfig::default(
      bundle=@caps_bundle.NativeCapBundle::memory(platform="test-os"),
    ),
  )
  let mock = @HostTesting.MockNativeHost::new()
  let kernel = @UiHost.UiHostSession::new(mock.host_ops())
  let app =
    #|const id = JSON.parse(__host.device.identity());
    #|const l = __host.ui.create("ui:label");
    #|__host.ui.setProp(l, "testid", "out");
    #|__host.ui.setProp(l, "text", __host.sys.platform() + ":" + id.fingerprint.length);
    #|__host.ui.insertBefore(__host.ui.root(), l);
  let s = match
    @guest_session.GuestSession::boot(
      kernel,
      Source(code=app, source_url="test://sys.js", typescript=false),
      config=@guest_session.GuestConfig::new(
        app_id="sys",
        extensions=exts,
        realm_floor=None,
      ),
    ) {
    Ok(s) => s
    Err(e) => fail(e.to_string())
  }
  let _ = s.run_frames(frames=1).unwrap()
  let out = mock.node_by_testid("out").unwrap()
  assert_true(mock.prop_of(out, "text") is Some(Text("test-os:64")))
  s.close()
}
