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

///|
test "window.info reads live dimensions from the session's device hub" {
  let mock = @HostTesting.MockNativeHost::new(
    viewport_w=320.0,
    viewport_h=200.0,
  )
  let s = match
    @guest_session.GuestSession::mount(
      mock.host_ops(),
      Source(code="", source_url="test://win.js", typescript=false),
      config=@guest_session.GuestConfig::new(
        app_id="win",
        // Stale boot-time size: must not win over the hub.
        viewport_size=fn() { (1.0, 1.0) },
        extensions=[window_extension(CapsExtensionsConfig::default())],
        realm_floor=None,
      ),
    ) {
    Ok(s) => s
    Err(e) => fail(e.to_string())
  }
  let info = "(function(){ const w = JSON.parse(__host.window.info()); return w.width + 'x' + w.height + '@' + w.scale; })()"
  assert_eq(caps_eval(s, info), "320x200@1")
  s
  .device_hub()
  .unwrap()
  .apply(Dimensions({ width: 800.0, height: 600.0, scale: 2.0, }))
  assert_eq(caps_eval(s, info), "800x600@2")
  s.close()
  // Without a hub, the boot-time viewport_size / scale are the fallback.
  let g = caps_boot([window_extension(CapsExtensionsConfig::default())])
  assert_eq(caps_eval(g, info), "0x0@1")
  g.close()
}
