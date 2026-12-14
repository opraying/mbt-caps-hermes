///|
/// The full capability bundle mounts on the ui-host engine path (GuestSession)
/// exactly as on the legacy HermesSession: caps are VM-only extensions.
test "extensions_of_session boots on GuestSession and serves the guest" {
  let cap_session = @cap_session.CapSession::memory()
  cap_session.mount(
    @cap_session.ecosystem_slot,
    @cap_session.ecosystem_cap_mount(
      fallback=Some(fn(s, o, _p) { "{\"ok\":true,\"via\":\"\{s}/\{o}\"}" }),
    ),
  )
  let exts = extensions_of_session(cap_session)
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
  let exts = extensions_of_session(
    @cap_session.CapSession::new(
      @caps_bundle.NativeCapBundle::memory(platform="test-os"),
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
        extensions=extensions_of_session(@cap_session.CapSession::memory()),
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
  // Without a hub: 0x0 at the boot-time scale.
  let g = caps_boot(extensions_of_session(@cap_session.CapSession::memory()))
  assert_eq(caps_eval(g, info), "0x0@1")
  g.close()
}
