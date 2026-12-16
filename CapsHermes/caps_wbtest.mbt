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
  let scope = @cap_session.SessionScope::new(primary_window={
    ..@cap_session.PrimaryWindowHooks::noop(),
    title: "Initial",
    chrome: @caps_window.WindowChromeState::default(
      window_chrome=Some("macos"),
      titlebar_style="hidden",
      transparent=true,
    ),
    set_title: fn(_t) { () },
    start_drag: fn() { dragged.val = true },
  })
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
priv struct SessionMockAudioGraphDriver {
  inner : @caps_audio.MemoryAudioGraphDriver
  mut live_opened : Bool
  mut frames_written : Int32
  mut closed : Bool
}

///|
fn SessionMockAudioGraphDriver::new() -> SessionMockAudioGraphDriver {
  {
    inner: @caps_audio.MemoryAudioGraphDriver::new(),
    live_opened: false,
    frames_written: 0,
    closed: false,
  }
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn last_error(
  self,
) {
  @caps_audio.AudioGraphDriver::last_error(self.inner)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn backend_name(
  _self,
) {
  "session-mock-pcm"
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn is_native_output_supported(
  _self,
) {
  true
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn codec_backend_name(
  self,
) {
  @caps_audio.AudioGraphDriver::codec_backend_name(self.inner)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn is_input_supported(
  self,
) {
  @caps_audio.AudioGraphDriver::is_input_supported(self.inner)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn input_backend_name(
  self,
) {
  @caps_audio.AudioGraphDriver::input_backend_name(self.inner)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn create_context(
  self,
  sample_rate,
  channels,
  offline_frames,
) {
  if offline_frames <= 0 {
    self.live_opened = true
  }
  @caps_audio.AudioGraphDriver::create_context(
    self.inner,
    sample_rate,
    channels,
    offline_frames,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn destroy_context(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::destroy_context(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_target_latency_seconds(
  self,
  ctx_id,
  seconds,
) {
  @caps_audio.AudioGraphDriver::set_target_latency_seconds(
    self.inner,
    ctx_id,
    seconds,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_state(
  self,
  ctx_id,
  state,
) {
  @caps_audio.AudioGraphDriver::set_state(self.inner, ctx_id, state)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_state(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::get_state(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_current_time(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::get_current_time(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_base_latency(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::get_base_latency(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_output_latency(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::get_output_latency(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_sample_rate(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::get_sample_rate(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_channels(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::get_channels(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn destination_node_id(
  self,
  ctx_id,
) {
  @caps_audio.AudioGraphDriver::destination_node_id(self.inner, ctx_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn create_node(
  self,
  ctx_id,
  kind,
  param1,
  param2,
  str1,
) {
  @caps_audio.AudioGraphDriver::create_node(
    self.inner,
    ctx_id,
    kind,
    param1,
    param2,
    str1,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn create_buffer(
  self,
  ctx_id,
  channels,
  length,
  sample_rate,
) {
  @caps_audio.AudioGraphDriver::create_buffer(
    self.inner,
    ctx_id,
    channels,
    length,
    sample_rate,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_buffer_channel_f32_le(
  self,
  ctx_id,
  buf_id,
  channel,
  data,
) {
  @caps_audio.AudioGraphDriver::set_buffer_channel_f32_le(
    self.inner,
    ctx_id,
    buf_id,
    channel,
    data,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_buffer_channel_f32_le(
  self,
  ctx_id,
  buf_id,
  channel,
) {
  @caps_audio.AudioGraphDriver::get_buffer_channel_f32_le(
    self.inner,
    ctx_id,
    buf_id,
    channel,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_buffer_channels(
  self,
  ctx_id,
  buf_id,
) {
  @caps_audio.AudioGraphDriver::get_buffer_channels(self.inner, ctx_id, buf_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_buffer_length(
  self,
  ctx_id,
  buf_id,
) {
  @caps_audio.AudioGraphDriver::get_buffer_length(self.inner, ctx_id, buf_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_buffer_sample_rate(
  self,
  ctx_id,
  buf_id,
) {
  @caps_audio.AudioGraphDriver::get_buffer_sample_rate(
    self.inner,
    ctx_id,
    buf_id,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn bind_source_buffer(
  self,
  ctx_id,
  src_id,
  buf_id,
) {
  @caps_audio.AudioGraphDriver::bind_source_buffer(
    self.inner,
    ctx_id,
    src_id,
    buf_id,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn decode_wav_to_buffer(
  self,
  ctx_id,
  wav,
) {
  @caps_audio.AudioGraphDriver::decode_wav_to_buffer(self.inner, ctx_id, wav)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn decode_audio_to_buffer(
  self,
  ctx_id,
  bytes,
) {
  @caps_audio.AudioGraphDriver::decode_audio_to_buffer(
    self.inner,
    ctx_id,
    bytes,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn open_input_stream(
  self,
  sample_rate,
  channels,
) {
  @caps_audio.AudioGraphDriver::open_input_stream(
    self.inner,
    sample_rate,
    channels,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn close_input_stream(
  self,
  input_id,
) {
  @caps_audio.AudioGraphDriver::close_input_stream(self.inner, input_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_input_stream_muted(
  self,
  input_id,
  muted,
) {
  @caps_audio.AudioGraphDriver::set_input_stream_muted(
    self.inner,
    input_id,
    muted,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn is_input_stream_muted(
  self,
  input_id,
) {
  @caps_audio.AudioGraphDriver::is_input_stream_muted(self.inner, input_id)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn create_media_stream_source_node(
  self,
  ctx_id,
  input_id,
) {
  @caps_audio.AudioGraphDriver::create_media_stream_source_node(
    self.inner,
    ctx_id,
    input_id,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_wave_shaper_curve(
  self,
  ctx_id,
  node_id,
  curve,
) {
  @caps_audio.AudioGraphDriver::set_wave_shaper_curve(
    self.inner,
    ctx_id,
    node_id,
    curve,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn connect_node(
  self,
  ctx_id,
  src_id,
  dst_id,
  output_idx,
  input_idx,
) {
  @caps_audio.AudioGraphDriver::connect_node(
    self.inner,
    ctx_id,
    src_id,
    dst_id,
    output_idx,
    input_idx,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn connect_param(
  self,
  ctx_id,
  src_id,
  dst_id,
  param_name,
  output_idx,
) {
  @caps_audio.AudioGraphDriver::connect_param(
    self.inner,
    ctx_id,
    src_id,
    dst_id,
    param_name,
    output_idx,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn disconnect_node(
  self,
  ctx_id,
  src_id,
  dst_id,
  output_idx,
  input_idx,
) {
  @caps_audio.AudioGraphDriver::disconnect_node(
    self.inner,
    ctx_id,
    src_id,
    dst_id,
    output_idx,
    input_idx,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn disconnect_param(
  self,
  ctx_id,
  src_id,
  dst_id,
  param_name,
  output_idx,
) {
  @caps_audio.AudioGraphDriver::disconnect_param(
    self.inner,
    ctx_id,
    src_id,
    dst_id,
    param_name,
    output_idx,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_node_prop_num(
  self,
  ctx_id,
  node_id,
  prop,
  value,
) {
  @caps_audio.AudioGraphDriver::set_node_prop_num(
    self.inner,
    ctx_id,
    node_id,
    prop,
    value,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_node_prop_num(
  self,
  ctx_id,
  node_id,
  prop,
) {
  @caps_audio.AudioGraphDriver::get_node_prop_num(
    self.inner,
    ctx_id,
    node_id,
    prop,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_node_prop_str(
  self,
  ctx_id,
  node_id,
  prop,
  value,
) {
  @caps_audio.AudioGraphDriver::set_node_prop_str(
    self.inner,
    ctx_id,
    node_id,
    prop,
    value,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn get_node_prop_str(
  self,
  ctx_id,
  node_id,
  prop,
) {
  @caps_audio.AudioGraphDriver::get_node_prop_str(
    self.inner,
    ctx_id,
    node_id,
    prop,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn set_periodic_wave_coeffs(
  self,
  ctx_id,
  node_id,
  real,
  imag,
  disable_normalization,
) {
  @caps_audio.AudioGraphDriver::set_periodic_wave_coeffs(
    self.inner,
    ctx_id,
    node_id,
    real,
    imag,
    disable_normalization,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn param_schedule(
  self,
  ctx_id,
  node_id,
  param_name,
  op,
  value,
  time_sec,
  tc_or_dur,
  curve,
) {
  @caps_audio.AudioGraphDriver::param_schedule(
    self.inner,
    ctx_id,
    node_id,
    param_name,
    op,
    value,
    time_sec,
    tc_or_dur,
    curve,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn param_get_value(
  self,
  ctx_id,
  node_id,
  param_name,
) {
  @caps_audio.AudioGraphDriver::param_get_value(
    self.inner,
    ctx_id,
    node_id,
    param_name,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn start_node(
  self,
  ctx_id,
  node_id,
  when_sec,
  offset_sec,
  duration_sec,
) {
  @caps_audio.AudioGraphDriver::start_node(
    self.inner,
    ctx_id,
    node_id,
    when_sec,
    offset_sec,
    duration_sec,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn stop_node(
  self,
  ctx_id,
  node_id,
  when_sec,
) {
  @caps_audio.AudioGraphDriver::stop_node(self.inner, ctx_id, node_id, when_sec)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn analyser_get_float_time(
  self,
  ctx_id,
  node_id,
  len,
) {
  @caps_audio.AudioGraphDriver::analyser_get_float_time(
    self.inner,
    ctx_id,
    node_id,
    len,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn analyser_get_byte_time(
  self,
  ctx_id,
  node_id,
  len,
) {
  @caps_audio.AudioGraphDriver::analyser_get_byte_time(
    self.inner,
    ctx_id,
    node_id,
    len,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn analyser_get_float_freq(
  self,
  ctx_id,
  node_id,
  len,
) {
  @caps_audio.AudioGraphDriver::analyser_get_float_freq(
    self.inner,
    ctx_id,
    node_id,
    len,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn analyser_get_byte_freq(
  self,
  ctx_id,
  node_id,
  len,
) {
  @caps_audio.AudioGraphDriver::analyser_get_byte_freq(
    self.inner,
    ctx_id,
    node_id,
    len,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn biquad_frequency_response(
  self,
  ctx_id,
  node_id,
  freq_hz,
) {
  @caps_audio.AudioGraphDriver::biquad_frequency_response(
    self.inner,
    ctx_id,
    node_id,
    freq_hz,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn render_offline_f32_le(
  self,
  ctx_id,
  frames,
) {
  let raw = @caps_audio.AudioGraphDriver::render_offline_f32_le(
    self.inner,
    ctx_id,
    frames,
  )
  let total_bytes = raw.length()
  if total_bytes <= 0 {
    return raw
  }
  let arr : Array[Byte] = Array::make(total_bytes, b'\x00')
  let mut off = 3
  while off < total_bytes {
    arr[off] = b'\x3f'
    off += 4
  }
  Bytes::from_array(arr[:])
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn pump_interleaved_f32_le(
  self,
  ctx_id,
  frames,
) {
  @caps_audio.AudioGraphDriver::pump_interleaved_f32_le(
    self.inner,
    ctx_id,
    frames,
  )
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn pump_running_streams(
  self,
  max_quanta_per_stream,
) {
  ignore(max_quanta_per_stream)
  if !self.closed &&
    @caps_audio.AudioGraphDriver::has_running_live_contexts(self.inner) {
    self.frames_written += 128
    128
  } else {
    0
  }
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn has_running_live_contexts(
  self,
) {
  @caps_audio.AudioGraphDriver::has_running_live_contexts(self.inner)
}

///|
impl @caps_audio.AudioGraphDriver for SessionMockAudioGraphDriver with fn close_all(
  self,
) {
  self.closed = true
  @caps_audio.AudioGraphDriver::close_all(self.inner)
}

///|
test "GuestSession exposes __host.audio offline DSP, pumps live PCM frames, and cleans up on HMR" {
  let audio_drv = SessionMockAudioGraphDriver::new()
  let exts = extensions_of_session(
    @cap_session.CapSession::new({
      ..@caps_bundle.NativeCapBundle::default(),
      audio: audio_drv,
      audio_factory: Some(fn() { audio_drv }),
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
  assert_true(audio_drv.live_opened)
  assert_true(g.has_pending_io())

  caps_step(g, 16.0)
  assert_true(audio_drv.frames_written >= 128)

  caps_reload(g, exts, "1;")
  assert_true(audio_drv.closed)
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
  let audio_drv = SessionMockAudioGraphDriver::new()
  let exts = extensions_of_session(
    @cap_session.CapSession::new({
      ..@caps_bundle.NativeCapBundle::default(),
      audio: audio_drv,
      audio_factory: Some(fn() { audio_drv }),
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
