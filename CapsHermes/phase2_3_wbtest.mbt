///|
/// Whitebox tests for Phase 2 & Phase 3 cross-boundary upgrades:
/// - `net.pollPacket()` / `io.pollPacket()` unified `HLT1` completion framing
/// - Unified `globalThis.__hostEvent` bus fed by tray / hotkeys extensions each frame
/// - `audio.commitBatch` single-crossing Float64Array command stream

///|
priv struct MockPollTransport {
  net_polled : Ref[Bool]
  io_polled : Ref[Bool]
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn kv_get(_s, _k) {
  None
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn kv_set(
  _s,
  _k,
  _v,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn kv_remove(
  _s,
  _k,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn kv_clear(_s) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn kv_keys(_s) {
  []
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn secret_get(
  _s,
  _k,
) {
  Ok(None)
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn secret_set(
  _s,
  _k,
  _v,
) {
  Ok(())
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn secret_delete(
  _s,
  _k,
) {
  Ok(false)
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn net_start(
  _s,
  _m,
  _b,
) {
  -1
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn net_poll(self) {
  if self.net_polled.val {
    None
  } else {
    self.net_polled.val = true
    Some("[{\"id\":7,\"status\":200}]")
  }
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn net_take_buffer(
  _s,
  id,
) {
  if id == 7 {
    Some(b"NET-BODY")
  } else {
    None
  }
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn net_cancel(
  _s,
  _h,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn net_last_error(
  _s,
) {
  ""
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn has_pending_io(
  _s,
) {
  false
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn io_open(
  _s,
  _k,
  _u,
  _m,
) {
  -1
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn io_send_text(
  _s,
  _h,
  _t,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn io_send_bytes(
  _s,
  _h,
  _b,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn io_close(
  _s,
  _h,
  _c,
  _r,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn io_poll(self) {
  if self.io_polled.val {
    None
  } else {
    self.io_polled.val = true
    Some("[{\"h\":3,\"bytesId\":9}]")
  }
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn io_consume(
  _s,
  _r,
) {
  ()
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn io_bytes(
  _s,
  id,
) {
  if id == 9 {
    Some(b"WS-FRAME")
  } else {
    None
  }
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn file_panel_open(
  _s,
  _m,
) {
  ""
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn file_panel_save(
  _s,
  _m,
) {
  ""
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn file_panel_info(
  _s,
) {
  ""
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn file_panel_read_bytes(
  _s,
  _i,
  _o,
  _l,
) {
  b""
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn file_panel_write(
  _s,
  _i,
  _o,
  _b,
) {
  -1
}

///|
impl @caps_bundle.CoreCapTransport for MockPollTransport with fn file_panel_poll_done(
  _s,
) {
  None
}

///|
test "Phase 2a: net.pollPacket and io.pollPacket emit valid HLT1 packets with inline blobs" {
  let transport : MockPollTransport = {
    net_polled: { val: false, },
    io_polled: { val: false, },
  }
  let g = caps_boot(
    build_caps_extensions(
      config=CapsExtensionsConfig::default(bundle={
        ..@caps_bundle.NativeCapBundle::default(),
        transport: Some(transport),
      }),
    ),
  )
  let rt = g.vm.runtime()
  let net_v = rt.eval("__host.net.pollPacket()") catch { e => fail("\{e}") }
  let net_pkt = net_v.to_bytes() catch { e => fail("\{e}") }
  net_v.release() catch {
    _ => ()
  }
  assert_eq(
    @packet.capability_result_metadata(net_pkt),
    Ok("[{\"id\":7,\"status\":200}]"),
  )
  assert_eq(@packet.capability_result_blob(net_pkt, 0), Ok(b"NET-BODY"))

  let io_v = rt.eval("__host.io.pollPacket()") catch { e => fail("\{e}") }
  let io_pkt = io_v.to_bytes() catch { e => fail("\{e}") }
  io_v.release() catch {
    _ => ()
  }
  assert_eq(
    @packet.capability_result_metadata(io_pkt),
    Ok("[{\"h\":3,\"bytesId\":9}]"),
  )
  assert_eq(@packet.capability_result_blob(io_pkt, 0), Ok(b"WS-FRAME"))
  g.close()
}

///|
test "Phase 2b: tray and hotkeys events reach the unified __hostEvent bus on GuestSession frames" {
  let td = @caps_tray.MemoryTrayDriver::new()
  let hd = @caps_hotkeys.MemoryHotkeyDriver::new()
  let g = caps_boot(
    build_caps_extensions(
      config=CapsExtensionsConfig::default(bundle={
        ..@caps_bundle.NativeCapBundle::default(),
        tray: td,
        hotkeys: hd,
      }),
    ),
  )
  ignore(
    caps_eval(
      g,
      "globalThis.__busLog = [];" +
      "globalThis.__hostEvent = (ch, pl) => globalThis.__busLog.push(ch + ':' + pl);" +
      "__host.tray.create('t1', 'T', '', '');" +
      "__host.tray.setMenu('t1', JSON.stringify([{id:'m1',label:'M',type:'checkbox',checked:false}]));" +
      "__host.hotkeys.register('hk1', 'cmdorctrl+k');",
    ),
  )
  assert_true(td.simulate_item_click(tray_native_id(td, "t1"), "m1"))
  assert_true(hd.simulate_trigger(hotkey_native_id(hd, "hk1")))
  caps_step(g, 16.0)
  let log_s = caps_eval(g, "globalThis.__busLog.join('|')")
  assert_true(log_s.contains("tray:"))
  assert_true(log_s.contains("hotkeys:"))
  g.close()
}

///|
test "Phase 3: audio.commitBatch executes batched graph/param commands in one JSI crossing" {
  let g = caps_boot(build_caps_extensions())
  let js =
    #|(() => {
    #|  const off = __host.audio.createContext(48000, 1, 512);
    #|  const dst = __host.audio.destinationNodeId(off);
    #|  const osc = __host.audio.createNode(off, 2, 480, 0, "sine");
    #|  const gain = __host.audio.createNode(off, 1, 0.1, NaN, "");
    #|  // Pack 4 ops into ONE Float64Array JSI crossing:
    #|  // [1: connect osc->gain], [1: connect gain->dst], [4: paramSchedule gain=0.5], [5: start osc]
    #|  const cmds = new Float64Array([
    #|    1, off, osc, gain, 0, 0,
    #|    1, off, gain, dst, 0, 0,
    #|    4, off, gain, 0, 0, 0.5, 0, 0,
    #|    5, off, osc, 0, 0, -1,
    #|  ]);
    #|  const applied = __host.audio.commitBatch(cmds, JSON.stringify(["gain"]));
    #|  if (applied !== 4) return "bad-applied:" + applied;
    #|  const raw = __host.audio.renderOfflineF32(off, 512);
    #|  const dv = new DataView(raw);
    #|  let peak = 0;
    #|  for (let i = 0; i < 512; i++) peak = Math.max(peak, Math.abs(dv.getFloat32(i * 4, true)));
    #|  __host.audio.destroyContext(off);
    #|  if (peak < 0.45 || peak > 0.55) return "bad-peak:" + peak;
    #|  return "OK";
    #|})()
  let s = caps_eval(g, js)
  assert_eq(s, "OK")
  g.close()
}

///|
test "CapsExtensionsConfig::default(bundle~) mounts NativeCapBundle drivers into GuestSession" {
  let bundle = @caps_bundle.NativeCapBundle::memory(platform="test")
  bundle.clipboard.write_text("from-bundle-init")
  let g = caps_boot(
    build_caps_extensions(
      config=CapsExtensionsConfig::default(
        bundle~,
        width=900.0,
        height=600.0,
        scale=2.0,
        title="BundleTest",
      ),
    ),
  )
  let out = caps_eval(
    g,
    "(function(){" +
    "  const c0 = __host.clipboard.read();" +
    "  __host.clipboard.write('js-wrote-clip');" +
    "  __host.origin.set('k1', 'v1');" +
    "  const kv = __host.origin.get('k1');" +
    "  const w = __host.window.info();" +
    "  const rnd = __host.crypto.randomBytes(4);" +
    "  const ctxId = __host.audio.createContext(48000, 1, 64);" +
    "  __host.audio.destroyContext(ctxId);" +
    "  return c0 + '|' + kv + '|' + (typeof w === 'string') + '|' + (rnd && rnd.byteLength === 4) + '|' + (ctxId > 0);" +
    "})()",
  )
  assert_eq(out, "from-bundle-init|v1|true|true|true")
  assert_eq(bundle.clipboard.read_text(), "js-wrote-clip")
  assert_eq((bundle.core.kv_get)("k1"), Some("v1"))
  g.close()
}

///|
/// Driver-level id of the guest's tray `id`: `__host.tray` namespaces tray
/// ids per session (`s<n>:<id>`).
fn tray_native_id(td : @caps_tray.MemoryTrayDriver, id : String) -> String {
  for native in td.tray_ids() {
    if native.has_suffix(":" + id) {
      return native
    }
  }
  id
}

///|
/// Driver-level id of the guest's hotkey `id`: `__host.hotkeys` namespaces
/// hotkey ids per session (`s<n>:<id>`).
fn hotkey_native_id(
  hd : @caps_hotkeys.MemoryHotkeyDriver,
  id : String,
) -> String {
  for native in hd.ids() {
    if native.has_suffix(":" + id) {
      return native
    }
  }
  id
}

///|
fn tray_caps() -> (
  @caps_tray.MemoryTrayDriver,
  @guest_session.GuestSession[Int32],
) raise Error {
  let td = @caps_tray.MemoryTrayDriver::new()
  let g = caps_boot(
    build_caps_extensions(
      config=CapsExtensionsConfig::default(bundle={
        ..@caps_bundle.NativeCapBundle::default(),
        tray: td,
      }),
    ),
  )
  ignore(
    caps_eval(
      g,
      "__host.tray.create('t1', 'T', '', '');" +
      "__host.tray.setMenu('t1', JSON.stringify([{id:'m1',label:'M'},{id:'m2',label:'N'}])); ''",
    ),
  )
  (td, g)
}

///|
test "tray: a pull-only guest still gets events the push path saw without a listener" {
  let (td, g) = tray_caps()
  assert_true(td.simulate_item_click(tray_native_id(td, "t1"), "m1"))
  caps_step(g, 0.0)
  caps_step(g, 16.0)
  assert_true(td.simulate_item_click(tray_native_id(td, "t1"), "m2"))
  let n = caps_eval(
    g, "globalThis.__p = __host.tray.pollEvents(); String(JSON.parse(__p).length)",
  )
  assert_eq(n, "2")
  let pulled = caps_eval(g, "__p")
  assert_true(pulled.contains("m1") && pulled.contains("m2"))
  assert_true(pulled.find("m1").unwrap() < pulled.find("m2").unwrap())
  assert_eq(caps_eval(g, "__host.tray.pollEvents()"), "[]")
  g.close()
}

///|
test "tray: events pushed before the guest subscribes are delivered once, never also pulled" {
  let (td, g) = tray_caps()
  assert_true(td.simulate_item_click(tray_native_id(td, "t1"), "m1"))
  caps_step(g, 0.0)
  ignore(
    caps_eval(
      g,
      "globalThis.__busLog = [];" +
      "globalThis.__hostEvent = (ch, pl) => globalThis.__busLog.push(ch + ':' + pl); ''",
    ),
  )
  caps_step(g, 16.0)
  assert_true(td.simulate_item_click(tray_native_id(td, "t1"), "m2"))
  caps_step(g, 32.0)
  let log_s = caps_eval(g, "globalThis.__busLog.join('|')")
  assert_true(log_s.contains("m1") && log_s.contains("m2"))
  assert_eq(caps_eval(g, "String(globalThis.__busLog.length)"), "2")
  assert_eq(caps_eval(g, "__host.tray.pollEvents()"), "[]")
  g.close()
}

///|
test "hotkeys: pull after unseen pushes returns the backlog in order" {
  let hd = @caps_hotkeys.MemoryHotkeyDriver::new()
  let g = caps_boot(
    build_caps_extensions(
      config=CapsExtensionsConfig::default(bundle={
        ..@caps_bundle.NativeCapBundle::default(),
        hotkeys: hd,
      }),
    ),
  )
  ignore(caps_eval(g, "__host.hotkeys.register('hk1', 'cmdorctrl+k'); ''"))
  assert_true(hd.simulate_trigger(hotkey_native_id(hd, "hk1")))
  caps_step(g, 0.0)
  assert_true(hd.simulate_trigger(hotkey_native_id(hd, "hk1")))
  let pulled = caps_eval(
    g, "String(JSON.parse(__host.hotkeys.pollEvents()).length)",
  )
  assert_eq(pulled, "2")
  g.close()
}
