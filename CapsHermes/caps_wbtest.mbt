///|
/// Whitebox tests for the pluggable `EngineExtension` adapters,
/// mounted on the ui-host engine path (`GuestSession`).

///|
/// Boot `code` on a `GuestSession` (mock native host) with `exts` mounted.
fn caps_boot(
  exts : Array[@extension.EngineExtension],
  code~ : String = "",
  app_id~ : String = "caps-test",
) -> @guest_session.GuestSession[Int32] raise Error {
  let mock = @HostTesting.MockNativeHost::new()
  let kernel = @UiHost.UiHostSession::new(mock.host_ops())
  match
    @guest_session.GuestSession::boot(
      kernel,
      Source(code~, source_url="test://\{app_id}.js", typescript=false),
      config=@guest_session.GuestConfig::new(
        app_id~,
        extensions=exts,
        realm_floor=None,
      ),
    ) {
    Ok(s) => s
    Err(e) => fail("boot failed: \{e}")
  }
}

///|
/// Evaluate `code` in the guest VM and return its string result.
fn caps_eval(
  s : @guest_session.GuestSession[Int32],
  code : String,
  source_url~ : String = "test://caps-eval.js",
) -> String raise Error {
  let rt = s.vm.runtime()
  let res = rt.eval(code, source_url~) catch {
    e => {
      s.close()
      fail("eval failed: \{e}")
    }
  }
  let out = res.to_string_strict() catch { _ => "" }
  res.release() catch {
    _ => ()
  }
  out
}

///|
/// HMR: run every extension's `on_reload` hook, then swap the guest VM in place
/// (`HostSession::Session::reload` replays installed caps and re-arms lazy ones).
fn caps_reload(
  s : @guest_session.GuestSession[Int32],
  _exts : Array[@extension.EngineExtension],
  code : String,
) -> Unit raise Error {
  match
    s.reload(
      payload=Source(code~, source_url="test://hmr.js", typescript=false),
    ) {
    Ok(_) => ()
    Err(e) => fail("reload failed: \{e}")
  }
}

///|
/// Advance one guest frame.
fn caps_step(
  s : @guest_session.GuestSession[Int32],
  now_ms : Double,
) -> Unit raise Error {
  match s.step(now_ms) {
    Ok(_) => ()
    Err(e) => fail("step failed: \{e}")
  }
}

///|
test "GuestSession exposes __host.db and __host.fs sync and async HLT1 ops" {
  let exts = extensions_of_session(@cap_session.CapSession::memory())
  let g = caps_boot(exts)
  let s = caps_eval(
    g,
    "var dh = __host.db.open(':memory:');" +
    "if (dh <= 0) throw Error('db open failed');" +
    "if (__host.db.exec(dh, 'CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT);') !== 0) throw Error('exec create');" +
    "if (__host.db.exec(dh, \"INSERT INTO kv VALUES ('k1', 'v1');\") !== 0) throw Error('exec insert');" +
    "var q = JSON.parse(__host.db.query(dh, 'SELECT v FROM kv WHERE k = ?', '[\"k1\"]'));" +
    "if (q.rows[0][0] !== 'v1') throw Error('query mismatch');" +
    "var job = __host.db.submit(4, dh, 0, 'SELECT k, v FROM kv', '[]');" +
    "if (job <= 0) throw Error('submit failed');" +
    "var pkt = __host.db.poll();" +
    "if (!pkt || pkt.byteLength < 12) throw Error('poll failed');" +
    "if (__host.fs.mkdir('notes') !== 0) throw Error('mkdir failed');" +
    "if (__host.fs.write('notes/a.txt', 'hello-fs', 0) !== 0) throw Error('fs write failed');" +
    "var rb = __host.fs.readBytes('notes/a.txt', 0, 64);" +
    "if (!rb || rb.byteLength !== 8) throw Error('fs readBytes failed');" +
    "var wid = __host.fs.statAsync('notes/a.txt');" +
    "if (wid <= 0) throw Error('statAsync failed');" +
    "var fpkt = __host.fs.poll();" +
    "if (!fpkt || fpkt.byteLength < 12) throw Error('fs poll failed');" +
    "__host.origin.set('k', 'v'); if (__host.origin.get('k') !== 'v') throw Error('origin kv broken');" +
    "__host.clipboard.write('clip-ok'); if (__host.clipboard.read() !== 'clip-ok') throw Error('clipboard broken');" +
    "'OK';",
    source_url="test://db-fs.js",
  )
  assert_eq(s, "OK")
  g.close()
}

///|
test "GuestSession exposes __host.window chrome state" {
  let dragged : Ref[Bool] = { val: false, }
  let scope = @cap_session.SessionScope::new(
    primary_window={
      ..@cap_session.PrimaryWindowHooks::noop(),
      title: "Initial",
      chrome: @caps_window.WindowChromeState::default(
        window_chrome=Some("macos"),
        titlebar_style="hidden",
        transparent=true,
      ),
      set_title: fn(_t) { () },
      start_drag: fn() { dragged.val = true },
    },
  )
  let exts = extensions_of_session(
    @cap_session.CapSession::new(@caps_bundle.NativeCapBundle::memory(), scope~),
  )
  let g = caps_boot(exts)
  let js_expr =
    #|(() => {
    #|  if (__host.window.title() !== "Initial") return "bad-title0";
    #|  if (__host.window.setTitle("Next") !== 0) return "bad-set";
    #|  if (__host.window.title() !== "Next") return "bad-title1";
    #|  if (__host.window.startDrag() !== 0) return "bad-drag";
    #|  const st = JSON.parse(__host.window.chromeState());
    #|  if (st.windowChrome !== "macos" || st.titlebarStyle !== "hidden" || st.transparent !== true) return "bad-chrome";
    #|  return "OK";
    #|})()
  let out = caps_eval(g, js_expr)
  assert_eq(out, "OK")
  assert_eq(dragged.val, true)
  g.close()
}

///|
test "GuestSession exposes multi-window, __host.tray, __host.hotkeys, and cleans up on reload" {
  let wm = @caps_window.MemoryWindowManager::single_display(1512.0, 982.0, 2.0)
  let td = @caps_tray.MemoryTrayDriver::new()
  let hd = @caps_hotkeys.MemoryHotkeyDriver::new()
  let exts = extensions_of_session(
    @cap_session.CapSession::new({
      ..@caps_bundle.NativeCapBundle::default(),
      window_manager: wm,
      tray: td,
      hotkeys: hd,
    }),
  )
  let g = caps_boot(exts)
  let js =
    #|(() => {
    #|  const disps = JSON.parse(__host.window.listDisplays());
    #|  if (disps.length !== 1 || disps[0].scaleFactor !== 2) return "bad-disp";
    #|  const wid = __host.window.openWindow(JSON.stringify({ id: "sec1", title: "Inspector", width: 420, height: 320 }));
    #|  if (wid !== "sec1") return "bad-open:" + wid;
    #|  if (!__host.window.setWindowBounds("sec1", 50, 60, 500, 400)) return "bad-bounds";
    #|  if (!__host.window.setWindowTitle("sec1", "Inspector 2")) return "bad-title";
    #|  if (!__host.window.focusWindow("sec1")) return "bad-focus";
    #|  const wlist = JSON.parse(__host.window.listWindows());
    #|  if (wlist.length !== 1 || wlist[0] !== "sec1") return "bad-list";
    #|  if (!__host.tray.isSupported()) return "tray-unsupported";
    #|  if (!__host.tray.create("t1", "App", "Tooltip", "")) return "tray-create";
    #|  if (!__host.tray.setMenu("t1", JSON.stringify([{ id: "cb", label: "Auto", type: "checkbox", checked: false }]))) return "tray-menu";
    #|  const rgba = new Uint8Array([255, 0, 0, 255]);
    #|  if (!__host.tray.setIconRgba8("t1", 1, 1, rgba)) return "tray-rgba";
    #|  if (!__host.hotkeys.isSupported()) return "hk-unsupported";
    #|  const canon = __host.hotkeys.register("hk1", "cmdorctrl+shift+k");
    #|  if (canon !== "CmdOrCtrl+Shift+K") return "bad-hk:" + canon;
    #|  return "OK";
    #|})()
  let s = caps_eval(g, js)
  assert_eq(s, "OK")
  assert_eq(@caps_window.WindowManagerDriver::list_windows(wm).length(), 1)
  assert_eq(td.active_count(), 1)
  assert_eq(hd.registered_count(), 1)

  assert_true(td.simulate_item_click(tray_native_id(td, "t1"), "cb"))
  assert_true(hd.simulate_trigger(hotkey_native_id(hd, "hk1")))
  let js2 =
    #|(() => {
    #|  const te = JSON.parse(__host.tray.pollEvents());
    #|  const he = JSON.parse(__host.hotkeys.pollEvents());
    #|  if (te.length !== 1 || te[0].itemId !== "cb" || te[0].checked !== true) return "bad-te";
    #|  if (he.length !== 1 || he[0].id !== "hk1") return "bad-he";
    #|  return "OK2";
    #|})()
  let s2 = caps_eval(g, js2)
  assert_eq(s2, "OK2")

  caps_reload(g, exts, "1;")
  assert_eq(@caps_window.WindowManagerDriver::list_windows(wm).length(), 0)
  assert_eq(td.active_count(), 0)
  assert_eq(hd.registered_count(), 0)
  g.close()
}

///|
priv struct SessionMockAudioStream {
  sample_rate : Double
  channels : Int32
  mut frames_written : Int32
  mut closed : Bool
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn start(
  _self,
) {
  ()
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn suspend(
  _self,
) {
  ()
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn resume_(
  _self,
) {
  ()
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn close(
  self,
) {
  self.closed = true
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn push_f32_bytes(
  self,
  pcm_le,
) {
  let frames = pcm_le.length() / (self.channels * 4)
  self.frames_written += frames
  frames
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn push_f32_samples(
  self,
  samples,
  frame_count,
) {
  if self.closed || self.channels <= 0 || frame_count <= 0 {
    return 0
  }
  let max_frames = samples.length() / self.channels
  let frames = if frame_count < max_frames { frame_count } else { max_frames }
  self.frames_written += frames
  frames
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn available_write_frames(
  self,
) {
  if self.closed {
    0
  } else {
    512
  }
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn buffered_frames(
  _self,
) {
  0
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn current_time_seconds(
  self,
) {
  self.frames_written.to_double() / self.sample_rate
}

///|
impl @caps_audio.AudioOutputStreamHandle for SessionMockAudioStream with fn output_latency_seconds(
  _self,
) {
  0.005
}

///|
priv struct SessionMockAudioDriver {
  streams : Array[SessionMockAudioStream]
}

///|
impl @caps_audio.AudioOutputDriver for SessionMockAudioDriver with fn is_supported(
  _self,
) {
  true
}

///|
impl @caps_audio.AudioOutputDriver for SessionMockAudioDriver with fn backend_name(
  _self,
) {
  "session-mock-pcm"
}

///|
impl @caps_audio.AudioOutputDriver for SessionMockAudioDriver with fn open_stream(
  self,
  sample_rate,
  channels,
  _frames_per_buffer,
) {
  let s : SessionMockAudioStream = {
    sample_rate,
    channels,
    frames_written: 0,
    closed: false,
  }
  self.streams.push(s)
  s
}

///|
test "GuestSession exposes __host.audio offline DSP, pumps live PCM frames, and cleans up on HMR" {
  let audio_drv : SessionMockAudioDriver = { streams: [], }
  let exts = extensions_of_session(
    @cap_session.CapSession::new({
      ..@caps_bundle.NativeCapBundle::default(),
      audio: audio_drv,
    }),
  )
  let g = caps_boot(exts)
  let js =
    #|(() => {
    #|  if (__host.audio.backendName() !== "session-mock-pcm") return "bad-backend";
    #|  if (__host.audio.isNativeOutputSupported() !== true) return "bad-supported";
    #|  const off = __host.audio.createContext(48000, 1, 1024);
    #|  const dst = __host.audio.destinationNodeId(off);
    #|  const osc = __host.audio.createNode(off, 2, 480, 0, "sine");
    #|  const gain = __host.audio.createNode(off, 1, 0.5, NaN, "");
    #|  __host.audio.connectNode(off, osc, gain, 0, 0);
    #|  __host.audio.connectNode(off, gain, dst, 0, 0);
    #|  __host.audio.startNode(off, osc, 0, 0, -1);
    #|  const raw = __host.audio.renderOfflineF32(off, 1024);
    #|  const u8 = new Uint8Array(raw);
    #|  if (u8.byteLength !== 1024 * 4) return "bad-off-len:" + u8.byteLength;
    #|  const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
    #|  let peak = 0;
    #|  for (let i = 0; i < 1024; i++) peak = Math.max(peak, Math.abs(dv.getFloat32(i * 4, true)));
    #|  if (peak < 0.45 || peak > 0.55) return "bad-peak:" + peak;
    #|  __host.audio.destroyContext(off);
    #|  const live = __host.audio.createContext(48000, 2, 0);
    #|  const ldst = __host.audio.destinationNodeId(live);
    #|  const losc = __host.audio.createNode(live, 2, 440, 0, "sine");
    #|  __host.audio.connectNode(live, losc, ldst, 0, 0);
    #|  __host.audio.startNode(live, losc, 0, 0, -1);
    #|  globalThis.__testLiveAudioCtx = live;
    #|  return "OK";
    #|})()
  let s = caps_eval(g, js)
  assert_eq(s, "OK")
  assert_eq(audio_drv.streams.length(), 1)
  assert_true(g.has_pending_io())

  caps_step(g, 16.0)
  assert_true(audio_drv.streams[0].frames_written >= 128)

  caps_reload(g, exts, "1;")
  assert_true(audio_drv.streams[0].closed)
  assert_false(g.has_pending_io())
  g.close()
}

///|
test "GuestSession exposes __host.crypto, dialog, notifications, dnd and cleans up on reload" {
  let dlg_drv = @caps_desktop_io.MemoryDialogDriver::new()
  dlg_drv.push_response(
    @caps_desktop_io.DialogResult::Paths(["/tmp/chosen.txt"]),
  )
  dlg_drv.push_response(
    @caps_desktop_io.DialogResult::SavedPath(Some("/tmp/out.txt")),
  )
  dlg_drv.push_response(@caps_desktop_io.DialogResult::ButtonIndex(1))
  let notif_drv = @caps_desktop_io.MemoryNotificationDriver::new()
  let native_bundle = {
    ..@caps_bundle.NativeCapBundle::default(),
    crypto: @caps_crypto.MemoryCryptoDriver::new(seed=77UL),
    dialog: dlg_drv,
    notification: notif_drv,
  }
  let exts = extensions_of_session(@cap_session.CapSession::new(native_bundle))
  let g = caps_boot(exts)
  native_bundle.dnd_host.push_event({
    kind: @caps_desktop_io.FileDropEventKind::Drop,
    x: 12.0,
    y: 34.0,
    paths: ["/tmp/dropped.png"],
    mime_types: ["image/png"],
  })
  let js =
    #|(() => {
    #|  const rnd = new Uint8Array(__host.crypto.getRandomValues(16));
    #|  if (rnd.byteLength !== 16) return "bad-rnd";
    #|  const uuid = __host.crypto.randomUUID();
    #|  if (uuid.length !== 36) return "bad-uuid:" + uuid;
    #|  const dig = new Uint8Array(__host.crypto.dispatch(JSON.stringify({op:"digest",hash:"SHA-256"}), new TextEncoder().encode("abc"), new Uint8Array(0)));
    #|  if (dig.byteLength !== 32) return "bad-digest";
    #|  __host.crypto.dispatch(JSON.stringify({op:"generateKey",algorithm:"AES-GCM",length:256,extractable:false,usages:["encrypt","decrypt"]}), new Uint8Array(0), new Uint8Array(0));
    #|  const kMeta = JSON.parse(__host.crypto.lastMetaJson());
    #|  if (!kMeta || kMeta.keyId !== 1) return "bad-key-meta";
    #|  const d1 = JSON.parse(__host.dialog.openFile(JSON.stringify({title:"Open"})));
    #|  if (d1.cancelled || d1.paths[0] !== "/tmp/chosen.txt") return "bad-open:" + JSON.stringify(d1);
    #|  const d2 = JSON.parse(__host.dialog.saveFile(JSON.stringify({title:"Save"})));
    #|  if (d2.cancelled || d2.path !== "/tmp/out.txt") return "bad-save";
    #|  const d3 = JSON.parse(__host.dialog.messageBox(JSON.stringify({message:"Confirm?",buttons:["Cancel","OK"]})));
    #|  if (d3.cancelled || d3.buttonIndex !== 1) return "bad-msgbox";
    #|  __host.notifications.show(JSON.stringify({id:"n1",title:"Hello",body:"World"}));
    #|  const drops = JSON.parse(__host.dnd.drainEvents());
    #|  if (drops.length !== 1 || drops[0].paths[0] !== "/tmp/dropped.png") return "bad-drops";
    #|  return "OK";
    #|})()
  let s = caps_eval(g, js)
  assert_eq(s, "OK")
  assert_eq(notif_drv.active_specs().length(), 1)

  native_bundle.dnd_host.push_event({
    kind: @caps_desktop_io.FileDropEventKind::Enter,
    x: 1.0,
    y: 2.0,
    paths: ["/tmp/pending.txt"],
    mime_types: [],
  })
  caps_reload(g, exts, "1;")
  assert_eq(notif_drv.active_specs().length(), 0)
  assert_eq(caps_eval(g, "String(__host.dnd.pendingLen())"), "0")
  g.close()
}

///|
test "lazy caps stay unmaterialized on UI boot + native CSPRNG, materialize on demand, and re-arm on reload" {
  let audio_drv : SessionMockAudioDriver = { streams: [], }
  let exts = extensions_of_session(
    @cap_session.CapSession::new({
      ..@caps_bundle.NativeCapBundle::default(),
      audio: audio_drv,
      crypto: @caps_crypto.MemoryCryptoDriver::new(seed=91UL),
    }),
  )
  let lazy_caps = [
    "audio", "crypto", "db", "tray", "hotkeys", "dialog", "notifications", "dnd",
    "window", "intl",
  ]
  let boot_js =
    #|const root = __host.ui.create("ui:label");
    #|__host.ui.setProp(root, "text", "SliceAK");
    #|__host.ui.insertBefore(__host.ui.root(), root);
    #|const rnd = new Uint8Array(16);
    #|crypto.getRandomValues(rnd);
    #|const uuid = crypto.randomUUID();
    #|if (uuid.length !== 36) throw Error("bad native uuid:" + uuid);
    #|if (Object.getOwnPropertyDescriptor(crypto, "subtle")) throw Error("crypto.subtle without a webcrypto prelude");
    #|globalThis.__bootUuid = uuid;
  let g = caps_boot(exts, code=boot_js, app_id="slice-ak")
  let sess = g.vm
  for ns in lazy_caps {
    assert_false(sess.is_cap_materialized(ns))
  }

  assert_eq(
    caps_eval(
      g, "crypto.randomUUID().length === 36 && typeof __host.crypto === 'object' ? 'OK' : 'BAD'",
    ),
    "OK",
  )
  assert_true(sess.is_cap_materialized("crypto"))
  assert_false(sess.is_cap_materialized("audio"))
  assert_eq(
    caps_eval(g, "typeof __host.audio === 'object' ? 'OK' : 'BAD'"),
    "OK",
  )
  assert_true(sess.is_cap_materialized("audio"))
  assert_true(sess.is_cap_materialized("crypto"))
  for
    ns in [
      "db", "tray", "hotkeys", "dialog", "notifications", "dnd", "window", "intl",
    ] {
    assert_false(sess.is_cap_materialized(ns))
  }

  assert_eq(
    caps_eval(g, "typeof __host.db.open === 'function' ? 'OK' : 'BAD'"),
    "OK",
  )
  assert_true(sess.is_cap_materialized("db"))
  assert_false(sess.is_cap_materialized("dialog"))
  assert_false(sess.is_cap_materialized("intl"))

  caps_reload(g, exts, "1;")
  for ns in lazy_caps {
    assert_false(sess.is_cap_materialized(ns))
  }
  assert_eq(
    caps_eval(g, "crypto.randomUUID().length === 36 ? 'OK' : 'BAD'"),
    "OK",
  )
  assert_false(sess.is_cap_materialized("crypto"))
  assert_false(sess.is_cap_materialized("audio"))
  assert_eq(
    caps_eval(g, "typeof __host.audio === 'object' ? 'OK' : 'BAD'"),
    "OK",
  )
  assert_true(sess.is_cap_materialized("audio"))
  assert_false(sess.is_cap_materialized("crypto"))
  g.close()
}

///|
test "CapSession automatically shares NativeCapBundle.dnd_host" {
  let cap = @caps_bundle.NativeCapBundle::default()
  let cap_session = @cap_session.CapSession::new(cap)
  let dnd = cap_session.host(@cap_session.dnd_slot).unwrap()
  cap.dnd_host.push_event({
    kind: @caps_desktop_io.FileDropEventKind::Enter,
    x: 4.0,
    y: 5.0,
    paths: ["/tmp/enter.txt"],
    mime_types: ["text/uri-list"],
  })
  cap.dnd_host.push_event({
    kind: @caps_desktop_io.FileDropEventKind::Drop,
    x: 6.0,
    y: 7.0,
    paths: ["/tmp/drop.txt"],
    mime_types: ["text/uri-list"],
  })
  let evs = dnd.drain_events()
  assert_eq(evs.length(), 2)
  assert_eq(evs[0].kind, @caps_desktop_io.FileDropEventKind::Enter)
  assert_eq(evs[0].paths, ["/tmp/enter.txt"])
  assert_eq(evs[1].kind, @caps_desktop_io.FileDropEventKind::Drop)
  assert_eq(evs[1].paths, ["/tmp/drop.txt"])
  assert_eq(dnd.pending_len(), 0)
  cap_session.close()
}

///|
test "ClipboardHost wrappers share NativeCapBundle.clipboard" {
  let cap = @caps_bundle.NativeCapBundle::default()
  let a = @caps_clipboard.ClipboardHost::new_dyn(cap.clipboard)
  let b = @caps_clipboard.ClipboardHost::new_dyn(cap.clipboard)
  a.write_text("from-a")
  assert_eq(b.read_text(), "from-a")
  b.write_text("from-b")
  assert_eq(a.read_text(), "from-b")
}
