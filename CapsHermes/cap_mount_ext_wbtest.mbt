///|
fn tray_only(
  td : @caps_tray.MemoryTrayDriver,
) -> @guest_session.GuestSession[Int32] raise Error {
  caps_boot([extension_of(@caps_tray.tray_cap_mount(driver=Some(td)))])
}

///|
test "extension_of: typed setMenu objects, onTrayEvent per event, unsubscribe" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let g = tray_only(td)
  let js =
    #|(() => {
    #|  globalThis.__seen = [];
    #|  globalThis.__raw = [];
    #|  globalThis.__hostEvent = (ch, pl) => globalThis.__raw.push(ch);
    #|  const t = __host.tray;
    #|  if (!t.create("t1", "App")) return "create";
    #|  if (!t.setMenu("t1", [{ id: "cb", label: "Auto", type: "checkbox" }, { type: "separator" }, { id: "x", label: "Quit", accelerator: "CmdOrCtrl+Q" }])) return "menu";
    #|  globalThis.__off = t.onTrayEvent((e) => globalThis.__seen.push(e.trayId + "/" + e.type + "/" + e.itemId + "/" + e.checked));
    #|  return typeof globalThis.__off;
    #|})()
  assert_eq(caps_eval(g, js), "function")
  let native = tray_native_id(td, "t1")
  assert_true(td.simulate_item_click(native, "cb"))
  assert_true(td.simulate_item_click(native, "x"))
  caps_step(g, 0.0)
  assert_eq(
    caps_eval(g, "globalThis.__seen.join('|')"),
    "t1/click/cb/true|t1/click/x/undefined",
  )
  // The listener that was there first still sees the channel.
  assert_eq(caps_eval(g, "globalThis.__raw.join(',')"), "tray")
  ignore(caps_eval(g, "globalThis.__off(); ''"))
  assert_true(td.simulate_item_click(native, "cb"))
  caps_step(g, 16.0)
  assert_eq(caps_eval(g, "String(globalThis.__seen.length)"), "2")
  g.close()
}

///|
test "extension_of: bad arguments and op errors throw" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let g = tray_only(td)
  let js =
    #|(() => {
    #|  const out = [];
    #|  const t = __host.tray;
    #|  for (const f of [
    #|    () => t.create(),
    #|    () => t.setTitle("missing", "x"),
    #|    () => t.setMenu("missing", [{ id: 3 }]),
    #|    () => t.setStatus("missing", "loud"),
    #|  ]) {
    #|    try { f(); out.push("no-throw"); } catch (e) { out.push(String(e.message).split(":")[0]); }
    #|  }
    #|  return out.join(",");
    #|})()
  assert_eq(caps_eval(g, js), "bad_args,not_found,bad_args,bad_args")
  g.close()
}

///|
test "extension_of: two sessions share a driver without id collisions" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let a = tray_only(td)
  let b = tray_only(td)
  assert_eq(caps_eval(a, "String(__host.tray.create('main', 'A'))"), "true")
  assert_eq(caps_eval(b, "String(__host.tray.create('main', 'B'))"), "true")
  assert_eq(td.active_count(), 2)
  assert_eq(caps_eval(b, "String(__host.tray.destroyAll())"), "true")
  assert_eq(td.active_count(), 1)
  assert_eq(caps_eval(a, "String(__host.tray.setTitle('main', 'A2'))"), "true")
  a.close()
  b.close()
  assert_eq(td.active_count(), 0)
}

///|
test "hotkeys_extension: two sessions share a driver; unregisterAll and reload stay per session" {
  let hd = @caps_hotkeys.MemoryHotkeyDriver::new()
  let a = caps_boot([
    extension_of(@caps_hotkeys.hotkeys_cap_mount(driver=Some(hd))),
  ])
  let b = caps_boot([
    extension_of(@caps_hotkeys.hotkeys_cap_mount(driver=Some(hd))),
  ])
  assert_eq(caps_eval(a, "__host.hotkeys.register('main', 'Ctrl+1')"), "Ctrl+1")
  assert_eq(caps_eval(b, "__host.hotkeys.register('main', 'Ctrl+2')"), "Ctrl+2")
  assert_eq(caps_eval(b, "__host.hotkeys.register('b2', 'Ctrl+3')"), "Ctrl+3")
  assert_eq(hd.registered_count(), 3)
  assert_eq(caps_eval(b, "String(__host.hotkeys.unregisterAll())"), "true")
  assert_eq(hd.registered_count(), 1)
  assert_true(hd.simulate_trigger(hotkey_native_id(hd, "main")))
  assert_eq(caps_eval(b, "__host.hotkeys.pollEvents()"), "[]")
  assert_eq(
    caps_eval(a, "__host.hotkeys.pollEvents()"),
    "[{\"id\":\"main\",\"accelerator\":\"Ctrl+1\"}]",
  )
  ignore(caps_eval(b, "__host.hotkeys.register('main', 'Ctrl+2'); ''"))
  caps_reload(b, [], "1;")
  assert_eq(hd.registered_count(), 1)
  caps_reload(a, [], "1;")
  assert_eq(hd.registered_count(), 0)
  a.close()
  b.close()
}

///|
test "extension_of: buffer bounds undelivered stream events" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let table = @caps_tray.tray_cap_table()
  let small = {
    ..@caps_tray.tray_cap_mount(driver=Some(td)),
    table: { ..table, events: table.events.map(fn(e) { { ..e, buffer: 2, } }), },
  }
  let g = caps_boot([extension_of(small)])
  ignore(
    caps_eval(
      g, "__host.tray.create('t1', 'T'); __host.tray.setMenu('t1', [{id:'a'},{id:'b'},{id:'c'}]); ''",
    ),
  )
  let native = tray_native_id(td, "t1")
  for item in ["a", "b", "c"] {
    assert_true(td.simulate_item_click(native, item))
    caps_step(g, 0.0)
  }
  let pulled = caps_eval(
    g, "JSON.parse(__host.tray.pollEvents()).map(e => e.itemId).join(',')",
  )
  assert_eq(pulled, "b,c")
  g.close()
}

///|
/// Read the string global `name` of `s`'s current runtime, without parsing JS.
fn global_str(
  s : @guest_session.GuestSession[Int32],
  name : String,
) -> String raise Error {
  let g = s.vm.runtime().global()
  defer release_val_quiet(g)
  let v = g.get(name)
  defer release_val_quiet(v)
  v.to_string_strict()
}

///|
test "lean: tray helpers, object setMenu and onTrayEvent from a bytecode guest" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let mock = @HostTesting.MockNativeHost::new()
  let kernel = @UiHost.UiHostSession::new(mock.host_ops())
  let g = match
    @guest_session.GuestSession::boot(
      kernel,
      BytecodeView(lean_tray_guest_hbc[:], source_url="test://lean_tray.js"),
      config=@guest_session.GuestConfig::new(
        app_id="caps-lean",
        extensions=[extension_of(@caps_tray.tray_cap_mount(driver=Some(td)))],
        realm_floor=None,
      ),
    ) {
    Ok(s) => s
    Err(e) => fail("boot failed: \{e}")
  }
  if @env.get_env_var("HERMES_LEAN") == Some("1") {
    // HERMES_LEAN=1 (ci.sh) links the lean kit: source never parses.
    let parsed = try {
      g.vm.runtime().eval("1").release()
      true
    } catch {
      _ => false
    }
    assert_false(parsed)
  }
  // The helpers object stays off the enumerable globals.
  assert_eq(global_str(g, "__leanSetup"), "true,true,function,-1")
  let native = tray_native_id(td, "t1")
  assert_true(td.simulate_item_click(native, "cb"))
  assert_true(td.simulate_item_click(native, "x"))
  caps_step(g, 0.0)
  assert_eq(global_str(g, "__leanSeen"), "t1/click/cb;t1/click/x;")
  assert_eq(global_str(g, "__leanRaw"), "tray;")
  let globals = g.vm.runtime().global()
  let off = globals.get("__leanOff")
  off.call_void()
  release_val_quiet(off)
  release_val_quiet(globals)
  assert_true(td.simulate_item_click(native, "cb"))
  caps_step(g, 16.0)
  assert_eq(global_str(g, "__leanSeen"), "t1/click/cb;t1/click/x;")
  assert_eq(global_str(g, "__leanRaw"), "tray;tray;")
  g.close()
}

///|
priv struct HermesCounterHost {
  mut count : Int32
  mut closed : Bool
}

///|
test "extensions_of_session shares one live custom CapSession across Hermes JS and MoonBit host and closes cleanly" {
  let session = @cap_session.CapSession::memory(app_id="hermes.cap_session")
  let slot : @cap_mount.CapSlot[HermesCounterHost] = @cap_mount.CapSlot::new(
    "com.acme.counter",
  )
  let table : @cap_table.CapTable[HermesCounterHost] = @cap_table.CapTable::new(
    "com.acme.counter",
    [
      @cap_table.OpSpec::new("inc", ret=Int, fn(h, _args) {
        h.count += 1
        Ok(Int(h.count))
      }),
    ],
  )
  session.mount(
    slot,
    @cap_mount.CapMount::new(
      table,
      make_host=fn() { { count: 0, closed: false, } },
      destroy=fn(h) { h.closed = true },
    ),
  )
  let g = caps_boot(extensions_of_session(session))
  assert_eq(
    caps_eval(g, "String(globalThis.__host['com.acme.counter'].inc())"),
    "1",
  )
  assert_eq(
    caps_eval(g, "String(globalThis.__host['com.acme.counter'].inc())"),
    "2",
  )
  let host = session.host(slot).unwrap()
  assert_eq(host.count, 2)
  assert_false(host.closed)
  g.close()
  assert_true(session.is_closed())
  assert_true(host.closed)
}

///|
test "extensions_of_session: reload preserves survives_reload appLinks without busy-spin" {
  let links = @caps_app_links.DeepLinkHost::new()
  links.push_url("app://launch")
  let session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(),
    app_links: links,
  })
  let exts = extensions_of_session(session)
  let g = caps_boot(exts)
  // Step once with no JS listener yet so event sits in HostEventRouter.
  caps_step(g, 0.0)
  // Push a second URL right before reload without stepping yet (rescued from live take_events).
  links.push_url("app://pre-reload")
  caps_reload(g, exts, deep_link_bus_js)
  // During reload before next frame, AppLinksSession is detached -> pushed URL stays buffered.
  links.push_url("app://during-reload")
  assert_eq(links.unheard_count(), 1)
  caps_step(g, 16.0)
  assert_eq(links.unheard_count(), 0)
  assert_eq(
    caps_eval(g, "globalThis.__links.join('|')"),
    "app://launch|app://pre-reload|app://during-reload",
  )
  assert_false(session.has_pending())
  assert_false(g.has_pending_io())
  g.close()
}

///|
test "extensions_of_session: Mode 2 JS and MoonBit subscribe both receive tray events without stealing" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(),
    tray: td,
  })
  let mbt_seen : Array[String] = []
  let unsub = session.subscribe(@caps_tray.TRAY_CHANNEL, fn(pl) {
    mbt_seen.push(pl.stringify())
  })
  let exts = extensions_of_session(session)
  let g = caps_boot(exts)
  ignore(
    caps_eval(
      g,
      (
        #|(() => {
        #|  globalThis.__jsTray = [];
        #|  const t = __host.tray;
        #|  t.create("m2", "Mode2");
        #|  t.setMenu("m2", [{ id: "go", label: "Go" }]);
        #|  t.onTrayEvent((e) => globalThis.__jsTray.push(e.trayId + ":" + e.itemId));
        #|})()
      ),
    ),
  )
  let native_id = session.host(@cap_session.tray_slot).unwrap().native_id("m2")
  assert_true(td.simulate_item_click(native_id, "go"))
  caps_step(g, 16.0)
  assert_eq(caps_eval(g, "globalThis.__jsTray.join(',')"), "m2:go")
  assert_eq(mbt_seen.length(), 1)
  assert_true(mbt_seen[0].contains("\"itemId\":\"go\""))
  assert_false(session.has_pending())
  unsub()
  g.close()
}

///|
test "extensions_of_session routes built-in and custom CapMount through CapSession without duplicate namespaces" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let links = @caps_app_links.DeepLinkHost::new()
  links.push_url("holt://via-session")
  let bundle = {
    ..@caps_bundle.NativeCapBundle::memory(platform="session-bundle"),
    tray: td,
    app_links: links,
  }
  let cap_session = @cap_session.CapSession::new(bundle)
  let slot : @cap_mount.CapSlot[HermesCounterHost] = @cap_mount.CapSlot::new(
    "com.acme.counter",
  )
  let table : @cap_table.CapTable[HermesCounterHost] = @cap_table.CapTable::new(
    "com.acme.counter",
    [
      @cap_table.OpSpec::new("inc", ret=Int, fn(h, _args) {
        h.count += 1
        Ok(Int(h.count))
      }),
    ],
  )
  cap_session.mount(
    slot,
    @cap_mount.CapMount::new(
      table,
      make_host=fn() { { count: 0, closed: false, } },
      destroy=fn(h) { h.closed = true },
    ),
  )
  let exts = extensions_of_session(cap_session)
  let g = caps_boot(exts)
  // Step once with JS deep-link listener + tray + custom counter + non-CapMount clipboard/sys.
  assert_eq(
    caps_eval(
      g,
      (
        #|(() => {
        #|  globalThis.__sessionLinks = [];
        #|  __host.appLinks.onDeepLinkEvent((e) => globalThis.__sessionLinks.push(e.url));
        #|  __host.tray.create("s", "S");
        #|  __host.tray.setMenu("s", [{ id: "ok", label: "OK" }]);
        #|  const c1 = __host['com.acme.counter'].inc();
        #|  return String(c1) + "|" + typeof __host.clipboard.read;
        #|})()
      ),
    ),
    "1|function",
  )
  caps_step(g, 0.0)
  assert_eq(
    caps_eval(g, "globalThis.__sessionLinks.join(',')"),
    "holt://via-session",
  )
  // Tray created via JS lives inside cap_session's namespaced tray host.
  assert_eq(cap_session.host(@cap_session.tray_slot).unwrap().ids(), ["s"])
  let native_id = cap_session
    .host(@cap_session.tray_slot)
    .unwrap()
    .native_id("s")
  assert_true(td.simulate_item_click(native_id, "ok"))
  let mbt_seen : Array[String] = []
  let unsub = cap_session.subscribe(@caps_tray.TRAY_CHANNEL, fn(pl) {
    mbt_seen.push(pl.stringify())
  })
  caps_step(g, 16.0)
  assert_eq(mbt_seen.length(), 1)
  unsub()
  let counter = cap_session.host(slot).unwrap()
  assert_eq(counter.count, 1)
  g.close()
  assert_true(cap_session.is_closed())
  assert_true(counter.closed)
}

///|
test "two session-scoped Hermes bundles isolate secondary windows, notifications, and dnd on shared NativeCapBundle" {
  let wm_drv = @caps_window.MemoryWindowManager::single_display(
    1280.0, 800.0, 2.0,
  )
  let notif_drv = @caps_desktop_io.MemoryNotificationDriver::new()
  let shared_bundle = {
    ..@caps_bundle.NativeCapBundle::memory(platform="shared-desktop"),
    window_manager: wm_drv,
    notification: notif_drv,
  }
  let s1 = @cap_session.CapSession::new(shared_bundle)
  let s2 = @cap_session.CapSession::new(shared_bundle)
  let g1 = caps_boot(extensions_of_session(s1))
  let g2 = caps_boot(extensions_of_session(s2))
  assert_eq(
    caps_eval(
      g1,
      (
        #|(() => {
        #|  __host.window.openWindow(JSON.stringify({ id: "w1", title: "W1", width: 200, height: 150 }));
        #|  __host.notifications.show(JSON.stringify({ id: "n1", title: "N1", body: "one" }));
        #|  return "1";
        #|})()
      ),
    ),
    "1",
  )
  assert_eq(
    caps_eval(
      g2,
      (
        #|(() => {
        #|  __host.window.openWindow(JSON.stringify({ id: "w2", title: "W2", width: 200, height: 150 }));
        #|  __host.notifications.show(JSON.stringify({ id: "n1", title: "N2", body: "two" }));
        #|  return "2";
        #|})()
      ),
    ),
    "2",
  )
  shared_bundle.dnd_host.push_event({
    kind: @caps_desktop_io.FileDropEventKind::Drop,
    x: 4.0,
    y: 5.0,
    paths: ["/tmp/shared.txt"],
    mime_types: ["text/plain"],
  })
  assert_eq(caps_eval(g1, "String(__host.dnd.pendingLen())"), "1")
  assert_eq(caps_eval(g2, "String(__host.dnd.pendingLen())"), "1")

  // Closing g1 destroys only g1's window/notification/dnd session; g2 remains intact.
  g1.close()
  assert_eq(wm_drv.list_windows(), ["w2"])
  assert_eq(notif_drv.active_specs().length(), 1)
  assert_eq(notif_drv.active_specs()[0].title, "N2")
  assert_eq(caps_eval(g2, "String(__host.dnd.pendingLen())"), "1")
  assert_eq(caps_eval(g2, "String(__host.window.closeWindow('w1'))"), "false")
  g2.close()
  assert_eq(wm_drv.list_windows(), [])
  assert_eq(notif_drv.active_specs().length(), 0)
}

///|
test "Mode 2 survives_reload delivers to late-mounted MoonBit subscriber without duplicating existing subscriber" {
  let links = @caps_app_links.DeepLinkHost::new()
  links.push_url("app://cold")
  let session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(),
    app_links: links,
  })
  let exts = extensions_of_session(session)
  let g = caps_boot(exts)
  // Frame 1: no JS listener yet and no MoonBit listener yet -> sits in HostEventRouter.
  caps_step(g, 0.0)
  caps_reload(g, exts, "1;")
  // Post-reload before next frame, MoonBit subscriber mounts -> must still receive "app://cold" once!
  let late_seen : Array[Json] = []
  let unsub_late = session.subscribe(@caps_app_links.DEEP_LINK_CHANNEL, fn(p) {
    late_seen.push(p)
  })
  caps_step(g, 16.0)
  assert_eq(late_seen.length(), 1)
  assert_true(late_seen[0].stringify().contains("app://cold"))

  // Now MoonBit subscriber WAS already active before reload: second reload must NOT double-deliver.
  links.push_url("app://second")
  caps_step(g, 32.0)
  assert_eq(late_seen.length(), 2)
  caps_reload(g, exts, "1;")
  caps_step(g, 48.0)
  assert_eq(late_seen.length(), 2)
  unsub_late()
  g.close()
}

///|
priv struct HermesCameraAiHost {
  mut model : String
  events : Array[@cap_mount.CapEvent]
}

///|
test "third-party dotted CapTable com.acme.camera_ai supports Record/Bytes ops and survives reload in Hermes" {
  let slot : @cap_mount.CapSlot[HermesCameraAiHost] = @cap_mount.CapSlot::new(
    "com.acme.camera_ai",
  )
  let table : @cap_table.CapTable[HermesCameraAiHost] = @cap_table.CapTable::new(
    "com.acme.camera_ai",
    [
      @cap_table.OpSpec::new(
        "configure",
        args=[("cfg", Record([@cap_table.Field::new("model", Str)]))],
        ret=Bool,
        fn(h, args) {
          match @cap_table.arg_json(args, 0) {
            Object(obj) =>
              match obj.get("model") {
                Some(String(m)) => h.model = m
                _ => ()
              }
            _ => ()
          }
          Ok(Bool(true))
        },
      ),
      @cap_table.OpSpec::new("detectFrame", args=[("frame", Bytes)], ret=Str, fn(
        h,
        args,
      ) {
        let len = match args.get(0) {
          Some(Bytes(b)) => b.length()
          _ => 0
        }
        Ok(
          Str(
            Json::object({
              "model": Json::string(h.model),
              "bytes": Json::number(len.to_double()),
            }).stringify(),
          ),
        )
      }),
    ],
    events=[
      @cap_table.EventSpec::new(
        "detection",
        Record([@cap_table.Field::new("label", Str)]),
        survives_reload=true,
      ),
    ],
  )
  let mount = @cap_mount.CapMount::new(
    table,
    make_host=fn() { { model: "default", events: [], } },
    take_events=fn(h) {
      let out = h.events.copy()
      h.events.clear()
      out
    },
    has_pending=fn(h) { !h.events.is_empty() },
    on_reload=Keep,
  )
  let session = @cap_session.CapSession::memory()
  assert_true(session.try_mount(slot, mount) is Ok(_))
  let exts = extensions_of_session(session)
  let g = caps_boot(exts)

  let js_res = caps_eval(
    g,
    (
      #|(() => {
      #|  const c = globalThis.__host["com.acme.camera_ai"];
      #|  const ok = c.configure({ model: "yolo-v8" });
      #|  const det = c.detectFrame(new Uint8Array([1, 2, 3]));
      #|  return JSON.stringify({ ok, det: JSON.parse(det) });
      #|})()
    ),
  )
  assert_eq(js_res, "{\"ok\":true,\"det\":{\"model\":\"yolo-v8\",\"bytes\":3}}")

  // Emit an event before any listener attaches -> survives guest reload and reaches late listener.
  session.host(slot).unwrap().events.push({
    channel: "detection",
    payload: Json::object({ "label": Json::string("person") }),
  })
  caps_step(g, 0.0)
  caps_reload(g, exts, "1;")
  let sub_res = caps_eval(
    g,
    (
      #|(() => {
      #|  globalThis.__detSeen = [];
      #|  globalThis.__offDet = globalThis.__host["com.acme.camera_ai"].onDetectionEvent((e) => globalThis.__detSeen.push(e.label));
      #|  return typeof globalThis.__offDet;
      #|})()
    ),
  )
  assert_eq(sub_res, "function")
  caps_step(g, 16.0)
  assert_eq(caps_eval(g, "globalThis.__detSeen.join(',')"), "person")
  ignore(caps_eval(g, "globalThis.__offDet(); ''"))
  g.close()
}

///|
test "two dotted third-party CapTables with identical channel name stay isolated across frames and reload" {
  let slot_cam : @cap_mount.CapSlot[HermesCameraAiHost] = @cap_mount.CapSlot::new(
    "com.acme.cam",
  )
  let slot_ml : @cap_mount.CapSlot[HermesCameraAiHost] = @cap_mount.CapSlot::new(
    "com.foo.ml",
  )
  let mk_mount = fn(ns : String) {
    let table : @cap_table.CapTable[HermesCameraAiHost] = @cap_table.CapTable::new(
      ns,
      [],
      events=[
        @cap_table.EventSpec::new(
          "detection",
          Record([@cap_table.Field::new("label", Str)]),
          survives_reload=true,
        ),
      ],
    )
    @cap_mount.CapMount::new(
      table,
      make_host=fn() { { model: ns, events: [], } },
      take_events=fn(h) {
        let out = h.events.copy()
        h.events.clear()
        out
      },
      has_pending=fn(h) { !h.events.is_empty() },
      on_reload=Keep,
    )
  }
  let session = @cap_session.CapSession::memory()
  assert_true(session.try_mount(slot_cam, mk_mount("com.acme.cam")) is Ok(_))
  assert_true(session.try_mount(slot_ml, mk_mount("com.foo.ml")) is Ok(_))
  let exts = extensions_of_session(session)
  let g = caps_boot(exts)
  let wire_js =
    #|(() => {
    #|  globalThis.__rawCh = [];
    #|  globalThis.__cam = [];
    #|  globalThis.__ml = [];
    #|  globalThis.__hostEvent = (ch, _pl) => globalThis.__rawCh.push(ch);
    #|  globalThis.__offCam = globalThis.__host["com.acme.cam"].onDetectionEvent((e) => globalThis.__cam.push(e.label));
    #|  globalThis.__offMl = globalThis.__host["com.foo.ml"].onDetectionEvent((e) => globalThis.__ml.push(e.label));
    #|})()
  ignore(caps_eval(g, wire_js))
  session.host(slot_cam).unwrap().events.push({
    channel: "detection",
    payload: Json::object({ "label": Json::string("cam-cat") }),
  })
  session.host(slot_ml).unwrap().events.push({
    channel: "detection",
    payload: Json::object({ "label": Json::string("ml-dog") }),
  })
  caps_step(g, 0.0)
  assert_eq(caps_eval(g, "globalThis.__cam.join(',')"), "cam-cat")
  assert_eq(caps_eval(g, "globalThis.__ml.join(',')"), "ml-dog")
  assert_eq(
    caps_eval(g, "globalThis.__rawCh.join(',')"),
    "com.acme.cam::detection,com.foo.ml::detection",
  )

  // Emit queued events before reload without a listener so HostEventRouter stashes them cleanly.
  ignore(
    caps_eval(
      g, "globalThis.__offCam(); globalThis.__offMl(); delete globalThis.__hostEvent; ''",
    ),
  )
  session.host(slot_cam).unwrap().events.push({
    channel: "detection",
    payload: Json::object({ "label": Json::string("cam-stashed") }),
  })
  session.host(slot_ml).unwrap().events.push({
    channel: "detection",
    payload: Json::object({ "label": Json::string("ml-stashed") }),
  })
  caps_step(g, 16.0)
  caps_reload(
    g, exts, "globalThis.__cam2 = []; globalThis.__ml2 = []; globalThis.__host['com.acme.cam'].onDetectionEvent((e) => globalThis.__cam2.push(e.label)); globalThis.__host['com.foo.ml'].onDetectionEvent((e) => globalThis.__ml2.push(e.label));",
  )
  caps_step(g, 32.0)
  assert_eq(caps_eval(g, "globalThis.__cam2.join(',')"), "cam-stashed")
  assert_eq(caps_eval(g, "globalThis.__ml2.join(',')"), "ml-stashed")
  g.close()
}

///|
test "extensions_of_session preserves cold-start MoonBit backlog without reload and across reload without duplication" {
  let links = @caps_app_links.DeepLinkHost::new()
  links.push_url("app://cold-no-reload")
  let session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(),
    app_links: links,
  })
  let exts = extensions_of_session(session)
  let g = caps_boot(exts)
  // Step with neither JS nor MoonBit listener yet: JS router holds JS copy; CapSession holds MoonBit backlog.
  caps_step(g, 0.0)
  assert_false(session.has_pending())
  assert_false(g.has_pending_io())

  // Late MoonBit subscriber mounts WITHOUT reload: must receive cold-start event immediately.
  let mbt_seen : Array[Json] = []
  let unsub_mbt = session.subscribe_ns(
    "appLinks",
    @caps_app_links.DEEP_LINK_CHANNEL,
    fn(p) { mbt_seen.push(p) },
  )
  assert_eq(mbt_seen.length(), 1)
  assert_true(mbt_seen[0].stringify().contains("app://cold-no-reload"))

  // Second event while MoonBit subscriber IS active: delivered immediately to MoonBit, held on JS router,
  // stashed for JS across reload without re-delivering to MoonBit.
  links.push_url("app://second")
  caps_step(g, 16.0)
  assert_eq(mbt_seen.length(), 2)
  caps_reload(g, exts, deep_link_bus_js)
  caps_step(g, 32.0)
  assert_eq(mbt_seen.length(), 2)
  assert_eq(
    caps_eval(g, "globalThis.__links.join('|')"),
    "app://cold-no-reload|app://second",
  )
  unsub_mbt()
  g.close()
}

///|
test "extensions_of_session inherits data_dir, fs_root, and fs_disk defaults from CapSession scope" {
  let mk_recording_disk = fn(writes : Array[String]) -> @caps_fs.FsDiskOps {
    {
      ensure_dir: fn(_p) { true },
      read_all: fn(_p) { Err("not found") },
      read_at: None,
      write_all: fn(p, _data) {
        writes.push(p)
        Ok(())
      },
      stat: fn(_p) { None },
      list: None,
      remove: fn(_p, _rec) { Ok(()) },
      rename: fn(_a, _b) { Ok(()) },
    }
  }

  // Case 1: scope provides data_dir, fs_root, fs_disk -> fs writes into fs_root.
  let writes1 : Array[String] = []
  let s1 = @cap_session.CapSession::new(
    @caps_bundle.NativeCapBundle::memory(),
    scope=@cap_session.SessionScope::new(
      data_dir="/virtual/app-data",
      fs_root="/virtual/fs-root",
      fs_disk=mk_recording_disk(writes1),
    ),
  )
  let g1 = caps_boot(extensions_of_session(s1))
  assert_eq(
    caps_eval(g1, "String(__host.fs.write('hello.txt', 'abc', 0))"),
    "0",
  )
  assert_eq(writes1, ["/virtual/fs-root/hello.txt"])
  g1.close()

  // Case 2: scope provides data_dir + fs_disk (no fs_root) -> fs writes into <data_dir>/fs/...
  let writes2 : Array[String] = []
  let s2 = @cap_session.CapSession::new(
    @caps_bundle.NativeCapBundle::memory(),
    scope=@cap_session.SessionScope::new(
      data_dir="/virtual/app-data",
      fs_disk=mk_recording_disk(writes2),
    ),
  )
  let g2 = caps_boot(extensions_of_session(s2))
  assert_eq(
    caps_eval(g2, "String(__host.fs.write('hello.txt', 'abc', 0))"),
    "0",
  )
  assert_eq(writes2, ["/virtual/app-data/fs/hello.txt"])
  g2.close()
}

///|
test "cap_helpers auto-JSON.parse composes with wrap for structured Record/List/Opt returns while preserving raw Json strings" {
  let slot : @cap_mount.CapSlot[HermesCameraAiHost] = @cap_mount.CapSlot::new(
    "com.acme.vision_parsed",
  )
  let det_type = @cap_table.NamedType::new(
    "Det",
    Record([@cap_table.Field::new("label", Str)]),
  )
  let table : @cap_table.CapTable[HermesCameraAiHost] = @cap_table.CapTable::new(
    "com.acme.vision_parsed",
    types=[det_type],
    [
      @cap_table.OpSpec::new(
        "analyze",
        args=[("cfg", Record([@cap_table.Field::new("model", Str)]))],
        ret=Record([
          @cap_table.Field::new("model", Str),
          @cap_table.Field::new("ok", Bool),
        ]),
        fn(_h, args) {
          let m = match @cap_table.arg_json(args, 0) {
            Object(obj) =>
              match obj.get("model") {
                Some(String(s)) => s
                _ => "unknown"
              }
            _ => "bad"
          }
          Ok(
            Str(
              Json::object({
                "model": Json::string(m),
                "ok": Json::boolean(true),
              }).stringify(),
            ),
          )
        },
      ),
      @cap_table.OpSpec::new("listDet", ret=List(Ref("Det")), fn(_h, _args) {
        Ok(Str("[{\"label\":\"cat\"},{\"label\":\"dog\"}]"))
      }),
      @cap_table.OpSpec::new(
        "maybeDet",
        args=[("hit", Bool)],
        ret=Opt(Ref("Det")),
        fn(_h, args) {
          match args.get(0) {
            Some(Bool(true)) => Ok(Str("{\"label\":\"fox\"}"))
            _ => Ok(Undef)
          }
        },
      ),
      @cap_table.OpSpec::new("rawJson", ret=Json, fn(_h, _args) {
        Ok(Str("{\"raw\":1}"))
      }),
      @cap_table.OpSpec::new("optNote", args=[("hit", Bool)], ret=Opt(Str), fn(
        _h,
        args,
      ) {
        match args.get(0) {
          Some(Bool(true)) => Ok(Str("note"))
          _ => Ok(Undef)
        }
      }),
      @cap_table.OpSpec::new(
        "bigTrack",
        args=[("cfg", Record([@cap_table.Field::new("model", Str)]))],
        ret=Record([@cap_table.Field::new("id", Int)]),
        fn(_h, _args) { Ok(Str("{\"id\":9007199254740993}")) },
      ),
      @cap_table.OpSpec::new(
        "emptyStruct",
        ret=Record([@cap_table.Field::new("ok", Bool)]),
        fn(_h, _args) { Ok(Str("")) },
      ),
    ],
  )
  let session = @cap_session.CapSession::memory()
  session.mount(
    slot,
    @cap_mount.CapMount::new(table, make_host=fn() {
      { model: "v1", events: [], }
    }),
  )
  let g = caps_boot(extensions_of_session(session))
  let out = caps_eval(
    g,
    (
      #|(() => {
      #|  const c = globalThis.__host["com.acme.vision_parsed"];
      #|  const a = c.analyze({ model: "yolo" });
      #|  const l = c.listDet();
      #|  const h1 = c.maybeDet(true);
      #|  const h0 = c.maybeDet(false);
      #|  const n1 = c.optNote(true);
      #|  const n0 = c.optNote(false);
      #|  const r = c.rawJson();
      #|  const rawBig = c.bigTrack.__raw({ model: "yolo" });
      #|  if (typeof a !== "object" || a.model !== "yolo" || a.ok !== true) return "bad-analyze";
      #|  if (!Array.isArray(l) || l.length !== 2 || l[1].label !== "dog") return "bad-list";
      #|  if (typeof h1 !== "object" || h1.label !== "fox") return "bad-opt-some";
      #|  if (h0 !== null) return "bad-opt-none:" + String(h0);
      #|  if (n1 !== "note" || n0 !== null) return "bad-opt-scalar:" + String(n0);
      #|  if (typeof r !== "string" || r !== '{"raw":1}') return "bad-raw:" + typeof r;
      #|  if (rawBig !== '{"id":9007199254740993}') return "bad-raw-big:" + String(rawBig);
      #|  try {
      #|    c.emptyStruct();
      #|    return "bad-empty-no-throw";
      #|  } catch (e) {
      #|    if (!String(e.message).includes("invalid empty JSON return")) return "bad-empty-msg:" + e.message;
      #|  }
      #|  return "PARSE_OK";
      #|})()
    ),
  )
  assert_eq(out, "PARSE_OK")
  g.close()
}

///|
test "extensions_of_session __rawBatch forwards raw JSON batches without JS parse/stringify churn" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(),
    tray: td,
  })
  let g = caps_boot(extensions_of_session(session))
  ignore(
    caps_eval(
      g,
      (
        #|(() => {
        #|  globalThis.__rawBatches = [];
        #|  const t = __host.tray;
        #|  t.create("rb", "RawBatch");
        #|  t.setMenu("rb", [{ id: "hit", label: "Hit" }]);
        #|  t.onTrayEvent.__rawBatch((raw) => globalThis.__rawBatches.push(raw));
        #|})()
      ),
    ),
  )
  let nid = session.host(@cap_session.tray_slot).unwrap().native_id("rb")
  assert_true(td.simulate_item_click(nid, "hit"))
  caps_step(g, 16.0)
  let raw = caps_eval(g, "globalThis.__rawBatches[0]")
  assert_true(raw.has_prefix("["))
  assert_true(raw.contains("\"itemId\":\"hit\""))
  g.close()
}

///|
test "extensions_of_session inherits PrimaryWindowHooks and monotonic_nanos from SessionScope and napi_addon_extension validates args" {
  let titles : Array[String] = []
  let now_calls = Ref(0L)
  let scope = @cap_session.SessionScope::new(
    primary_window={
      ..@cap_session.PrimaryWindowHooks::noop(),
      set_title: fn(t) { titles.push(t) },
    },
    monotonic_nanos=fn() {
      now_calls.val += 1L
      5_000_000L * now_calls.val
    },
  )
  let cap_session = @cap_session.CapSession::new(
    @caps_bundle.NativeCapBundle::memory(),
    scope~,
  )
  let g = caps_boot(extensions_of_session(cap_session))
  ignore(
    caps_eval(
      g,
      (
        #|(() => {
        #|  __host.window.setTitle("InheritedTitle");
        #|  return String(__host.sys.monotonicNanos());
        #|})()
      ),
    ),
  )
  assert_eq(titles, ["InheritedTitle"])
  assert_true(now_calls.val >= 2L)
  g.close()

  let bad_ext = napi_addon_extension("broken_addon")
  let vm = @HostSession.Session::new() catch { e => abort("\{e}") }
  let host_events = @extension.HostEventRouter::new()
  let res = (bad_ext.install)(vm, {
    scale: 1.0,
    app_id: "test",
    cpu_count: fn() { 1 },
    device: None,
    host_events,
  })
  assert_true(res is Err(_))
  vm.close()

  let signed_ext = napi_addon_extension(
    "signed_mod",
    path="/nonexistent/signed.node",
    verify=fn(_) { Err("sha256 mismatch") },
  )
  let signed_g = caps_boot([signed_ext])
  let blocked_msg = caps_eval(
    signed_g, "try { requireNativeModule('signed_mod'); 'OK'; } catch (e) { String(e.message || e); }",
  )
  assert_true(blocked_msg.contains("sha256 mismatch"))
  signed_g.close()
}

///|
test "extensions_of_session mounts clipboard and intl lazily with CapSession slot parity and __hostIntl prelude" {
  let cap_session = @cap_session.CapSession::memory()
  let exts = extensions_of_session(cap_session)
  let g = caps_boot(exts)
  assert_false(g.vm.is_cap_materialized("clipboard"))
  assert_false(g.vm.is_cap_materialized("intl"))
  assert_eq(
    caps_eval(
      g,
      (
        #|(() => {
        #|  __host.clipboard.write("from-hermes");
        #|  const loc = globalThis.__hostIntl.canonicalLocale("en_us");
        #|  return __host.clipboard.read() + "|" + loc;
        #|})()
      ),
    ),
    "from-hermes|en-US",
  )
  assert_true(g.vm.is_cap_materialized("clipboard"))
  assert_true(g.vm.is_cap_materialized("intl"))
  let clip = cap_session.host(@cap_session.clipboard_slot).unwrap()
  assert_eq(clip.read_text(), "from-hermes")
  clip.write_text("from-mbt-slot")
  assert_eq(caps_eval(g, "__host.clipboard.read()"), "from-mbt-slot")
  g.close()
}

///|
test "extensions_of_session mounts crypto, window, and db lazily with CapSession slot parity and live dimensions" {
  let cap_session = @cap_session.CapSession::memory()
  let mock = @HostTesting.MockNativeHost::new(
    viewport_w=500.0,
    viewport_h=300.0,
  )
  let exts = extensions_of_session(cap_session)
  let s = match
    @guest_session.GuestSession::mount(
      mock.host_ops(),
      Source(code="", source_url="test://sess-tier1.js", typescript=false),
      config=@guest_session.GuestConfig::new(
        app_id="sess-tier1",
        extensions=exts,
        realm_floor=None,
      ),
    ) {
    Ok(s) => s
    Err(e) => fail(e.to_string())
  }
  assert_false(s.vm.is_cap_materialized("crypto"))
  assert_false(s.vm.is_cap_materialized("window"))
  assert_false(s.vm.is_cap_materialized("db"))

  let res = caps_eval(
    s,
    (
      #|(() => {
      #|  const hex = __host.crypto.sha256Hex("abc");
      #|  const info0 = JSON.parse(__host.window.info());
      #|  const dh = __host.db.open(":memory:");
      #|  __host.db.exec(dh, "CREATE TABLE kv (k TEXT, v BLOB);");
      #|  __host.db.query(dh, "INSERT INTO kv VALUES (?, ?);", JSON.stringify(["k1", {"$i": 0}]), new Uint8Array([1, 2, 3, 4]));
      #|  const rows = JSON.parse(__host.db.query(dh, "SELECT k, v FROM kv WHERE k = ?", JSON.stringify(["k1"])));
      #|  const raw = new Uint8Array(__host.db.takeBlobBytes(0, 4));
      #|  return hex.slice(0, 8) + "|" + info0.width + "x" + info0.height + "|" + rows.rows[0][0] + ":" + raw.length;
      #|})()
    ),
  )
  assert_eq(res, "ba7816bf|500x300|k1:4")
  assert_true(s.vm.is_cap_materialized("crypto"))
  assert_true(s.vm.is_cap_materialized("window"))
  assert_true(s.vm.is_cap_materialized("db"))

  s
  .device_hub()
  .unwrap()
  .apply(Dimensions({ width: 900.0, height: 700.0, scale: 2.0, }))
  let info1 = caps_eval(
    s, "(() => { const w = JSON.parse(__host.window.info()); return w.width + 'x' + w.height + '@' + w.scale; })()",
  )
  assert_eq(info1, "900x700@2")

  let _ = cap_session.host(@cap_session.crypto_slot).unwrap()
  let _ = cap_session.host(@cap_session.window_slot).unwrap()
  let db_host = cap_session.host(@cap_session.db_slot).unwrap()
  assert_true(db_host.last_error(1) == "")
  s.close()
}

///|
test "extensions_of_session mounts fs, sys, locale, device, and audio lazily with CapSession slot parity" {
  let cap_session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(platform="mock-os"),
  })
  let exts = extensions_of_session(cap_session)
  let g = caps_boot(exts, app_id="fs-sys-audio-app")
  assert_false(g.vm.is_cap_materialized("fs"))
  assert_false(g.vm.is_cap_materialized("sys"))
  assert_false(g.vm.is_cap_materialized("locale"))
  assert_false(g.vm.is_cap_materialized("device"))
  assert_false(g.vm.is_cap_materialized("audio"))

  let res = caps_eval(
    g,
    (
      #|(() => {
      #|  __host.fs.mkdir("sandbox");
      #|  __host.fs.write("sandbox/hi.txt", "hello", 0);
      #|  const txt = new TextDecoder().decode(__host.fs.readBytes("sandbox/hi.txt", 0, 16));
      #|  const plat = __host.sys.platform();
      #|  const loc = JSON.parse(__host.locale.get()).language;
      #|  const dev = JSON.parse(__host.device.identity()).modelIdentifier;
      #|  const ctx = __host.audio.createContext(48000, 1, 256);
      #|  const dst = __host.audio.destinationNodeId(ctx);
      #|  const osc = __host.audio.createNode(ctx, 2, 440, NaN, "sine");
      #|  const buf = new Float64Array([1, ctx, osc, dst, 0, 0, 5, ctx, osc, 0, 0, -1]);
      #|  const applied = __host.audio.commitBatch(new Uint8Array(buf.buffer));
      #|  const pcm = new Uint8Array(__host.audio.renderOfflineF32(ctx, 128));
      #|  return txt + "|" + plat + "|" + dev + "|" + (loc.length > 0) + "|" + applied + ":" + pcm.byteLength;
      #|})()
    ),
  )
  assert_eq(res, "hello|mock-os|mock-os|true|2:512")
  assert_true(g.vm.is_cap_materialized("fs"))
  assert_true(g.vm.is_cap_materialized("sys"))
  assert_true(g.vm.is_cap_materialized("locale"))
  assert_true(g.vm.is_cap_materialized("device"))
  assert_true(g.vm.is_cap_materialized("audio"))

  let fs_host = cap_session.host(@cap_session.fs_slot).unwrap()
  assert_eq(fs_host.last_error, "")
  let _ = cap_session.host(@cap_session.sys_slot).unwrap()
  let _ = cap_session.host(@cap_session.locale_slot).unwrap()
  let _ = cap_session.host(@cap_session.device_slot).unwrap()
  let a_host = cap_session.host(@cap_session.audio_slot).unwrap()
  assert_eq(a_host.host().last_error(), "")
  g.close()
}

///|
priv struct MockCoreCapDrivers {
  kv : Map[String, String]
  secrets : Map[String, String]
  panel_done : Ref[String?]
}

///|
impl @caps_bundle.KvStorageDriver for MockCoreCapDrivers with fn kv_get(self, k) {
  self.kv.get(k)
}

///|
impl @caps_bundle.KvStorageDriver for MockCoreCapDrivers with fn kv_set(
  self,
  k,
  v,
) {
  self.kv.set(k, v)
}

///|
impl @caps_bundle.KvStorageDriver for MockCoreCapDrivers with fn kv_remove(
  self,
  k,
) {
  self.kv.remove(k)
}

///|
impl @caps_bundle.KvStorageDriver for MockCoreCapDrivers with fn kv_clear(self) {
  self.kv.clear()
}

///|
impl @caps_bundle.KvStorageDriver for MockCoreCapDrivers with fn kv_keys(self) {
  let out : Array[String] = []
  self.kv.each(fn(k, _) { out.push(k) })
  out
}

///|
impl @caps_bundle.SecretStoreDriver for MockCoreCapDrivers with fn secret_get(
  self,
  k,
) {
  Ok(self.secrets.get(k))
}

///|
impl @caps_bundle.SecretStoreDriver for MockCoreCapDrivers with fn secret_set(
  self,
  k,
  v,
) {
  self.secrets.set(k, v)
  Ok(())
}

///|
impl @caps_bundle.SecretStoreDriver for MockCoreCapDrivers with fn secret_delete(
  self,
  k,
) {
  let had = self.secrets.contains(k)
  self.secrets.remove(k)
  Ok(had)
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn net_start(
  _self,
  _m,
  _b,
) {
  -1
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn net_poll(_self) {
  None
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn net_take_buffer(
  _self,
  _h,
) {
  None
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn net_cancel(
  _self,
  _h,
) {
  ()
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn net_last_error(
  _self,
) {
  ""
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn has_pending_io(
  _self,
) {
  false
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn io_open(
  _self,
  _k,
  _u,
  _m,
) {
  -1
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn io_send_text(
  _self,
  _h,
  _t,
) {
  ()
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn io_send_bytes(
  _self,
  _h,
  _b,
) {
  ()
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn io_close(
  _self,
  _h,
  _c,
  _r,
) {
  ()
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn io_poll(_self) {
  None
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn io_consume(
  _self,
  _r,
) {
  ()
}

///|
impl @caps_bundle.NetIoDriver for MockCoreCapDrivers with fn io_bytes(_self, _x) {
  None
}

///|
impl @caps_bundle.FilePanelDriver for MockCoreCapDrivers with fn file_panel_open(
  _self,
  _m,
) {
  "{\"opened\":true}"
}

///|
impl @caps_bundle.FilePanelDriver for MockCoreCapDrivers with fn file_panel_save(
  _self,
  _m,
) {
  "{\"opened\":true}"
}

///|
impl @caps_bundle.FilePanelDriver for MockCoreCapDrivers with fn file_panel_info(
  _self,
) {
  "ready"
}

///|
impl @caps_bundle.FilePanelDriver for MockCoreCapDrivers with fn file_panel_read_bytes(
  _self,
  _i,
  _o : Int64,
  _l,
) {
  b""
}

///|
impl @caps_bundle.FilePanelDriver for MockCoreCapDrivers with fn file_panel_write(
  _self,
  _i,
  _o : Int64,
  _s,
) {
  -1
}

///|
impl @caps_bundle.FilePanelDriver for MockCoreCapDrivers with fn file_panel_poll_done(
  self,
) {
  let out = self.panel_done.val
  self.panel_done.val = None
  out
}

///|
test "extensions_of_session mounts origin, defaults, secrets, net, io, files (raw filePanel), and ecosystem lazily" {
  let transport : MockCoreCapDrivers = {
    kv: Map([]),
    secrets: Map([]),
    panel_done: { val: Some("ready"), },
  }
  let core = @caps_bundle.CoreCapHooks::from_drivers(
    kv=transport,
    secrets=transport,
    net_io=transport,
    file_panel=transport,
    clipboard=@caps_clipboard.MemoryClipboardDriver::new(),
    sys_info=fn() {
      {
        platform: "mock-os",
        arch: "arm64",
        hostname: "localhost",
        locale: "en-US",
        os_version: "",
        cpu_count: 1,
      }
    },
  )
  let cap_session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(),
    core,
    kv_storage: Some(transport),
    secret_store: Some(transport),
    net_io: Some(transport),
    file_panel: Some(transport),
  })
  let exts = extensions_of_session(cap_session)
  let g = caps_boot(exts, app_id="transport-app")
  assert_false(g.vm.is_cap_materialized("origin"))
  assert_false(g.vm.is_cap_materialized("defaults"))
  assert_false(g.vm.is_cap_materialized("secrets"))
  assert_false(g.vm.is_cap_materialized("net"))
  assert_false(g.vm.is_cap_materialized("io"))
  assert_false(g.vm.is_cap_materialized("files"))
  assert_true((cap_session.mount_by_ns("files").unwrap().is_live)())
  assert_false(g.vm.is_cap_materialized("ecosystem"))

  ignore(
    caps_eval(
      g, "globalThis.__panelLog = []; globalThis.__hostEvent = (ch, pl) => globalThis.__panelLog.push(ch + ':' + pl); ''",
    ),
  )
  caps_step(g, 16.0)
  let panel_res = caps_eval(g, "globalThis.__panelLog.join(',')")
  assert_eq(panel_res, "filePanel:ready")

  let res = caps_eval(
    g,
    (
      #|(() => {
      #|  __host.origin.set("a", "1");
      #|  __host.defaults.set("k", "v");
      #|  const info = JSON.parse(__host.origin.info());
      #|  __host.secrets.set("tok", "s");
      #|  const eco = JSON.parse(__hostEcosystemDispatch("unknown", "op", "{}"));
      #|  return __host.origin.get("a") + "|" + __host.defaults.get("k") + "|" + info.origin + "|" + __host.secrets.get("tok") + "|" + eco.error;
      #|})()
    ),
  )
  assert_eq(res, "1|v|transport-app|s|unknown_service")
  let _ = cap_session.host(@cap_session.origin_slot).unwrap()
  let _ = cap_session.host(@cap_session.defaults_slot).unwrap()
  let _ = cap_session.host(@cap_session.secrets_slot).unwrap()
  let _ = cap_session.host(@cap_session.net_slot).unwrap()
  let _ = cap_session.host(@cap_session.io_slot).unwrap()
  let _ = cap_session.host(@cap_session.files_slot).unwrap()
  let _ = cap_session.host(@cap_session.ecosystem_slot).unwrap()
  g.close()
}

///|
priv struct MockLargeOffsetFilePanel {
  last_read_offset : Ref[Int64]
  last_write_offset : Ref[Int64]
  payload : Bytes
}

///|
impl @caps_bundle.FilePanelDriver for MockLargeOffsetFilePanel with fn file_panel_open(
  _self,
  _mode,
) {
  "{\"opened\":true}"
}

///|
impl @caps_bundle.FilePanelDriver for MockLargeOffsetFilePanel with fn file_panel_save(
  _self,
  _mode,
) {
  "{\"opened\":true}"
}

///|
impl @caps_bundle.FilePanelDriver for MockLargeOffsetFilePanel with fn file_panel_info(
  _self,
) {
  "[{\"name\":\"big.bin\",\"size\":5000000017}]"
}

///|
impl @caps_bundle.FilePanelDriver for MockLargeOffsetFilePanel with fn file_panel_read_bytes(
  self,
  _index,
  offset,
  length,
) {
  self.last_read_offset.val = offset
  let start = if offset >= 5_000_000_000L {
    (offset - 5_000_000_000L).to_int()
  } else {
    offset.to_int()
  }
  if start < 0 || start >= self.payload.length() || length <= 0 {
    return b""
  }
  let end = (start + length).min(self.payload.length())
  self.payload[start:end].to_owned()
}

///|
impl @caps_bundle.FilePanelDriver for MockLargeOffsetFilePanel with fn file_panel_write(
  self,
  _index,
  offset,
  data,
) {
  self.last_write_offset.val = offset
  data.length()
}

///|
impl @caps_bundle.FilePanelDriver for MockLargeOffsetFilePanel with fn file_panel_poll_done(
  _self,
) {
  None
}

///|
fn boot_large_offset_files_guest(
  app_id : String,
) -> (@guest_session.GuestSession[Int32], MockLargeOffsetFilePanel) raise Error {
  let panel : MockLargeOffsetFilePanel = {
    last_read_offset: { val: 0L, },
    last_write_offset: { val: 0L, },
    payload: b"LARGE-OFFSET-DATA",
  }
  let transport : MockCoreCapDrivers = {
    kv: Map([]),
    secrets: Map([]),
    panel_done: { val: None, },
  }
  let core = @caps_bundle.CoreCapHooks::from_drivers(
    kv=transport,
    secrets=transport,
    net_io=transport,
    file_panel=panel,
    clipboard=@caps_clipboard.MemoryClipboardDriver::new(),
    sys_info=fn() {
      {
        platform: "mock-os",
        arch: "arm64",
        hostname: "localhost",
        locale: "en-US",
        os_version: "",
        cpu_count: 1,
      }
    },
  )
  let cap_session = @cap_session.CapSession::new({
    ..@caps_bundle.NativeCapBundle::memory(platform="mock-os"),
    core,
    file_panel: Some(panel),
  })
  let exts = extensions_of_session(cap_session)
  (caps_boot(exts, app_id~), panel)
}

///|
test "files.readBytes and files.readBytesInto support Int53 offsets and zero-copy Uint8Array mutation in Hermes" {
  let (g, panel) = boot_large_offset_files_guest("files-readbytesinto-app")
  let res = caps_eval(
    g,
    (
      #|(() => {
      #|  const dec = new TextDecoder();
      #|  const off = 5000000000;
      #|  const headNormal = dec.decode(new Uint8Array(__host.files.readBytes(0, 0, 5)));
      #|  const headLarge = dec.decode(new Uint8Array(__host.files.readBytes(0, off, 5)));
      #|  const dest = new Uint8Array(6);
      #|  const alias = dest;
      #|  const n0 = __host.files.readBytesInto(0, 6, dest);
      #|  const part0 = dec.decode(alias.subarray(0, n0));
      #|  dest.fill(0);
      #|  const n1 = __host.files.readBytesInto(0, off + 6, dest);
      #|  const part1 = dec.decode(alias.subarray(0, n1));
      #|  const n2 = __host.files.readBytesInto(0, off + 13, dest);
      #|  const part2 = dec.decode(alias.subarray(0, n2));
      #|  const written = __host.files.write(0, off + 2, "ok");
      #|  let badThrown = false;
      #|  try { __host.files.readBytesInto(0, off, 123); } catch (_) { badThrown = true; }
      #|  return [headNormal, headLarge, n0, part0, n1, part1, n2, part2, written, badThrown].join("|");
      #|})()
    ),
  )
  assert_eq(res, "LARGE|LARGE|6|OFFSET|6|OFFSET|4|DATA|2|true")
  assert_eq(panel.last_read_offset.val, 5_000_000_013L)
  assert_eq(panel.last_write_offset.val, 5_000_000_002L)
  g.close()
}

///|
test "files.readBytesInto and files.readBytes reject detached buffers, invalid Int53 offsets, negative args, and honor byteOffset slices" {
  let (g, panel) = boot_large_offset_files_guest("files-adversarial-app")
  let res = caps_eval(
    g,
    (
      #|(() => {
      #|  const dec = new TextDecoder();
      #|  const off = 5000000000;
      #|  const mustThrow = (fn, prefix) => {
      #|    try {
      #|      fn();
      #|      return "no-throw";
      #|    } catch (e) {
      #|      const msg = String(e && e.message ? e.message : e);
      #|      if (prefix && !msg.includes(prefix)) return "unexpected:" + msg;
      #|      return "err";
      #|    }
      #|  };
      #|
      #|  // 1. Non-zero byteOffset slice preserves surrounding sentinel bytes.
      #|  const full = new Uint8Array(16);
      #|  for (let i = 0; i < 4; i++) full[i] = 0xA0 + i;
      #|  for (let i = 4; i < 10; i++) full[i] = 0x55;
      #|  for (let i = 10; i < 16; i++) full[i] = 0xB0 + i;
      #|  const sub = full.subarray(4, 10);
      #|  const nSub = __host.files.readBytesInto(0, off + 6, sub);
      #|  const headSentinelsOk =
      #|    full[0] === 0xA0 && full[1] === 0xA1 && full[2] === 0xA2 && full[3] === 0xA3;
      #|  const tailSentinelsOk =
      #|    full[10] === 0xBA && full[11] === 0xBB && full[12] === 0xBC &&
      #|    full[13] === 0xBD && full[14] === 0xBE && full[15] === 0xBF;
      #|  const subText = dec.decode(full.subarray(4, 10));
      #|
      #|  // Partial EOF read into non-zero byteOffset slice leaves trailing slice bytes & sentinels intact.
      #|  for (let i = 4; i < 10; i++) full[i] = 0x77;
      #|  const nSubEof = __host.files.readBytesInto(0, off + 13, sub);
      #|  const subEofText = dec.decode(full.subarray(4, 4 + nSubEof));
      #|  const subUnwrittenOk = full[8] === 0x77 && full[9] === 0x77;
      #|
      #|  // 2. Zero-length Uint8Array returns 0 cleanly.
      #|  const nZero0 = __host.files.readBytesInto(0, 0, new Uint8Array(0));
      #|  const nZeroLarge = __host.files.readBytesInto(0, off, new Uint8Array(0));
      #|
      #|  // 3. Detached ArrayBuffer / TypedArray / DataView (via structuredClone transfer) rejected cleanly.
      #|  const ab = new ArrayBuffer(8);
      #|  const detachedView = new Uint8Array(ab);
      #|  const detachedDataView = new DataView(ab);
      #|  detachedView.fill(0x5A);
      #|  const clonedAb = structuredClone(ab, { transfer: [ab] });
      #|  const detachedViewErr = mustThrow(
      #|    () => __host.files.readBytesInto(0, 0, detachedView),
      #|    "bad_args:",
      #|  );
      #|  const detachedDataViewErr = mustThrow(
      #|    () => __host.files.readBytesInto(0, 0, detachedDataView),
      #|    "bad_args:",
      #|  );
      #|  const detachedAbErr = mustThrow(
      #|    () => __host.files.readBytesInto(0, 0, ab),
      #|    "bad_args:",
      #|  );
      #|  const clonedIntact = new Uint8Array(clonedAb).every((b) => b === 0x5A);
      #|
      #|  // 4. Negative index or negative offset on files.readBytesInto rejected cleanly.
      #|  const guardBuf = new Uint8Array([9, 8, 7, 6]);
      #|  const negIdxErr = mustThrow(
      #|    () => __host.files.readBytesInto(-1, 0, guardBuf),
      #|    "bad_args:",
      #|  );
      #|  const negOffErr = mustThrow(
      #|    () => __host.files.readBytesInto(0, -1, guardBuf),
      #|    "bad_args:",
      #|  );
      #|  const negZeroIdxErr = mustThrow(
      #|    () => __host.files.readBytesInto(-1, 0, new Uint8Array(0)),
      #|    "bad_args:",
      #|  );
      #|  const negZeroOffErr = mustThrow(
      #|    () => __host.files.readBytesInto(0, -1, new Uint8Array(0)),
      #|    "bad_args:",
      #|  );
      #|  const guardIntact =
      #|    guardBuf[0] === 9 && guardBuf[1] === 8 && guardBuf[2] === 7 && guardBuf[3] === 6;
      #|
      #|  // 5. Invalid Int53 offsets on files.readBytes and files.readBytesInto rejected cleanly.
      #|  const badOffsets = [9007199254740992, 1.5, NaN, Infinity, -Infinity];
      #|  const badReadBytes = badOffsets.map((x) =>
      #|    mustThrow(() => __host.files.readBytes(0, x, 4), "bad_args:")
      #|  );
      #|  const badReadBytesInto = badOffsets.map((x) =>
      #|    mustThrow(() => __host.files.readBytesInto(0, x, guardBuf), "bad_args:")
      #|  );
      #|
      #|  // 6. Poisoned own "buffer" getter on Uint8Array must not be invoked by files.readBytesInto.
      #|  let getterCalls = 0;
      #|  const poisonBacking = new ArrayBuffer(4);
      #|  const viewWithPoisonedGetter = new Uint8Array(poisonBacking);
      #|  Object.defineProperty(viewWithPoisonedGetter, "buffer", {
      #|    get() {
      #|      getterCalls += 1;
      #|      throw new Error("buffer getter must not run");
      #|    },
      #|  });
      #|  const nPoison = __host.files.readBytesInto(0, off + 13, viewWithPoisonedGetter);
      #|  const poisonText = dec.decode(new Uint8Array(poisonBacking, 0, nPoison));
      #|
      #|  return [
      #|    nSub, headSentinelsOk, tailSentinelsOk, subText,
      #|    nSubEof, subEofText, subUnwrittenOk,
      #|    nZero0, nZeroLarge,
      #|    ab.byteLength === 0, detachedViewErr, detachedDataViewErr, detachedAbErr, clonedIntact,
      #|    negIdxErr, negOffErr, negZeroIdxErr, negZeroOffErr, guardIntact,
      #|    badReadBytes.join(","), badReadBytesInto.join(","),
      #|    nPoison, poisonText, getterCalls === 0,
      #|  ].join("|");
      #|})()
    ),
  )
  assert_eq(
    res, "6|true|true|OFFSET|4|DATA|true|0|0|true|err|err|err|true|err|err|err|err|true|err,err,err,err,err|err,err,err,err,err|4|DATA|true",
  )
  assert_eq(panel.last_read_offset.val, 5_000_000_013L)
  g.close()
}

///|
test "fs.readInto writes chunks directly into caller Uint8Array via OutputBuffer in Hermes" {
  let cap_session = @cap_session.CapSession::new(
    @caps_bundle.NativeCapBundle::memory(platform="mock-os"),
  )
  let exts = extensions_of_session(cap_session)
  let g = caps_boot(exts, app_id="fs-readinto-app")
  let res = caps_eval(
    g,
    (
      #|(() => {
      #|  __host.fs.mkdir("io");
      #|  __host.fs.write("io/data.bin", "abcdefgh", 0);
      #|  const dest = new Uint8Array(5);
      #|  const r1 = JSON.parse(__host.fs.readInto("io/data.bin", 0, dest));
      #|  const p1 = new TextDecoder().decode(dest.subarray(0, r1.n));
      #|  const r2 = JSON.parse(__host.fs.readInto("io/data.bin", r1.n, dest));
      #|  const p2 = new TextDecoder().decode(dest.subarray(0, r2.n));
      #|  const rErr = JSON.parse(__host.fs.readInto("io/missing.bin", 0, dest));
      #|  let badThrown = false;
      #|  try { __host.fs.readInto("io/data.bin", 0, 123); } catch (_) { badThrown = true; }
      #|  return [r1.n, r1.eof, p1, r2.n, r2.eof, p2, Boolean(rErr.error), badThrown].join("|");
      #|})()
    ),
  )
  assert_eq(res, "5|false|abcde|3|true|fgh|true|true")
  g.close()
}

///|
test "emit_channel with empty fresh preserves queued State payload" {
  let r = @extension.HostEventRouter::new()
  let state_spec = @cap_table.EventSpec::new("status", Str, kind=State)
  emit_channel(r, Some(state_spec), "status", [Json::string("ready")])
  emit_channel(r, Some(state_spec), "status", [])
  assert_eq(r.take_channel("status"), ["[\"ready\"]"])
}

///|
test "extensions_of_session with close_on_destroy=false clears runtime hooks when GuestSession closes" {
  let cap_session = @cap_session.CapSession::memory(app_id="base.app.id")
  let exts = extensions_of_session(cap_session, close_on_destroy=false)
  let g = caps_boot(exts, app_id="ephemeral.guest.id")
  // Trigger runtime_app_id and fallback_dimensions through mounted caps while live.
  assert_eq(
    caps_eval(g, "JSON.parse(__host.origin.info()).origin"),
    "ephemeral.guest.id",
  )
  g.close()
  assert_false(cap_session.is_closed())
  match cap_session.dispatch("origin", "info", []) {
    Ok(Str(info)) => {
      assert_true(info.contains("base.app.id"))
      assert_false(info.contains("ephemeral.guest.id"))
    }
    _ => fail("expected origin info json after close")
  }
  match cap_session.dispatch("window", "info", []) {
    Ok(Str(info)) => assert_true(info.contains("\"width\":0"))
    _ => fail("expected window info json after close")
  }
  cap_session.close()
}

///|
test "extensions_of_session overlapping non-owning GuestSessions preserve newer runtime hooks via epoch" {
  let cap_session = @cap_session.CapSession::memory(app_id="base.shared.id")
  let g_old = caps_boot(
    extensions_of_session(cap_session, close_on_destroy=false),
    app_id="guest.old",
  )
  let g_new = caps_boot(
    extensions_of_session(cap_session, close_on_destroy=false),
    app_id="guest.new",
  )
  assert_eq(
    caps_eval(g_new, "JSON.parse(__host.origin.info()).origin"),
    "guest.new",
  )
  g_old.close()
  assert_false(cap_session.is_closed())
  assert_eq(
    caps_eval(g_new, "JSON.parse(__host.origin.info()).origin"),
    "guest.new",
  )
  g_new.close()
  assert_false(cap_session.is_closed())
  match cap_session.dispatch("origin", "info", []) {
    Ok(Str(info)) => assert_true(info.contains("base.shared.id"))
    _ => fail("expected base origin info after both guests closed")
  }
  cap_session.close()
}

///|
test "napi_addon_extensions rejects duplicates and missing sha256 reader, and verify_file_sha256 checks digests" {
  assert_true(
    napi_addon_extensions([
      NapiAddonSpec::new(name="dup", path="/a.node"),
      NapiAddonSpec::new(name="dup", path="/b.node"),
    ])
    is Err(_),
  )
  assert_true(
    napi_addon_extensions([
      NapiAddonSpec::new(name="signed", path="/a.node", sha256="deadbeef"),
    ])
    is Err(_),
  )
  let bytes_map : Map[String, Bytes] = Map([])
  bytes_map["/hello.node"] = b"abc"
  let read_fn = fn(p : String) -> Result[Bytes, String] {
    match bytes_map.get(p) {
      Some(b) => Ok(b)
      None => Err("enoent")
    }
  }
  let abc_sha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  assert_true(
    verify_file_sha256("sha256:" + abc_sha256.to_upper(), read_fn)(
      "/hello.node",
    )
    is Ok(_),
  )
  assert_true(verify_file_sha256("0000", read_fn)("/hello.node") is Err(_))
  assert_true(
    verify_file_sha256(abc_sha256, read_fn)("/missing.node") is Err(_),
  )
  // Reject empty paths, bare filenames without path separators, malformed sha256, and unsigned addons under require_sha256=true.
  assert_true(
    napi_addon_extensions([NapiAddonSpec::new(name="empty_path", path="")])
    is Err(_),
  )
  assert_true(
    napi_addon_extensions([NapiAddonSpec::new(name="bare", path="foo.node")])
    is Err(_),
  )
  assert_true(
    napi_addon_extensions(
      [
        NapiAddonSpec::new(
          name="bad_hex",
          path="/hello.node",
          sha256="not-64-hex",
        ),
      ],
      read_file=read_fn,
    )
    is Err(_),
  )
  assert_true(
    napi_addon_extensions(
      [NapiAddonSpec::new(name="unsigned", path="/hello.node")],
      read_file=read_fn,
      require_sha256=true,
    )
    is Err(_),
  )
  assert_true(
    napi_addon_extensions(
      [
        NapiAddonSpec::new(
          name="signed_ok",
          path="/hello.node",
          sha256="sha256:" + abc_sha256,
        ),
        NapiAddonSpec::new(
          name="static_ok",
          static_symbol="napi_register_missing_sym",
        ),
      ],
      read_file=read_fn,
      require_sha256=true,
    )
    is Ok(_),
  )
  // Dual-mode: static_symbol + path falls back to dynamic path (with sha256 verifier) when symbol is not statically linked.
  let verified_paths : Array[String] = []
  let dual_exts = napi_addon_extensions(
    [
      NapiAddonSpec::new(
        name="dual_addon",
        path="/hello.node",
        static_symbol="napi_unlinked_symbol",
        sha256=abc_sha256,
      ),
    ],
    read_file=fn(p) {
      verified_paths.push(p)
      Err("enoent-from-verifier")
    },
    require_sha256=true,
  )
  match dual_exts {
    Ok(exts) => {
      let g = caps_boot(exts)
      let eval_res = try {
        ignore(caps_eval(g, "requireNativeModule('dual_addon')"))
        true
      } catch {
        _ => false
      }
      assert_false(eval_res)
      assert_eq(verified_paths, ["/hello.node"])
      g.close()
    }
    Err(e) => fail("unexpected dual_exts err: \{e}")
  }
  assert_true(
    napi_addon_extensions(
      [NapiAddonSpec::new(name="rel", path="./hello.node")],
      read_file=read_fn,
      require_sha256=true,
    )
    is Err(_),
  )
  // Reject .. path traversal segments.
  assert_true(
    napi_addon_extensions([
      NapiAddonSpec::new(name="trav", path="/app/plugins/../../tmp/evil.node"),
    ])
    is Err(_),
  )
  // Singular napi_addon_extension also enforces path safety at install time.
  let bare_ext = napi_addon_extension("bare_single", path="foo.node")
  let bare_boot = try {
    let g = caps_boot([bare_ext])
    g.close()
    true
  } catch {
    _ => false
  }
  assert_false(bare_boot)
  // Dual-mode without sha256 or with relative path under require_sha256=true constructs cleanly (AOT/iOS compat),
  // and fails fast at caps_boot (install) if static_symbol is unlinked.
  let dual_unsigned = napi_addon_extensions(
    [
      NapiAddonSpec::new(
        name="dual_unsigned",
        path="addons/dual_unsigned.node",
        static_symbol="napi_unlinked_unsigned",
      ),
    ],
    read_file=read_fn,
    require_sha256=true,
  )
  match dual_unsigned {
    Ok(exts) => {
      let boot_ok = try {
        let g = caps_boot(exts)
        g.close()
        true
      } catch {
        _ => false
      }
      assert_false(boot_ok)
    }
    Err(e) => fail("unexpected dual_unsigned err: \{e}")
  }
  // Static unknown symbol fails closed at guest mount/install time when no path is supplied.
  let static_bad_ext = napi_addon_extension(
    "bad_static",
    static_symbol="napi_no_such_symbol",
  )
  let boot_res = try {
    let g = caps_boot([static_bad_ext])
    g.close()
    true
  } catch {
    _ => false
  }
  assert_false(boot_res)
}
