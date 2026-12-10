///|
/// Audio capability extension: webAudio (`audio`).

///|
fn ensure_audio_host(
  audio_box : Ref[@caps_audio.AudioHost?],
  audio_driver : &@caps_audio.AudioOutputDriver?,
  audio_codec : &@caps_audio.AudioCodecDriver?,
  audio_input : &@caps_audio.AudioInputDriver?,
) -> @caps_audio.AudioHost {
  match audio_box.val {
    Some(ah) => ah
    None => {
      let ah = @caps_audio.AudioHost::new(
        match audio_driver {
          Some(ad) => ad
          None => @caps_audio.NullAudioOutputDriver::new()
        },
        codec?=audio_codec,
        input_driver?=audio_input,
      )
      audio_box.val = Some(ah)
      ah
    }
  }
}

///|
pub fn audio_extension(
  audio_driver~ : &@caps_audio.AudioOutputDriver? = None,
  audio_codec~ : &@caps_audio.AudioCodecDriver? = None,
  audio_input~ : &@caps_audio.AudioInputDriver? = None,
  permission_driver~ : &@caps_permissions.PermissionDriver? = None,
  prelude~ : Bytes? = None,
) -> @extension.EngineExtension {
  let audio_box : Ref[@caps_audio.AudioHost?] = { val: None, }
  let pcm_streams : Map[Int32, &@caps_audio.AudioOutputStreamHandle] = Map([])
  let pcm_channels : Map[Int32, Int32] = Map([])
  let pcm_volumes : Map[Int32, Double] = Map([])
  let pcm_events : Array[String] = []
  let next_pcm_id : Ref[Int32] = Ref(1)
  let now_playing : Ref[(String, String)] = Ref(("", ""))
  let teardown = fn() {
    pcm_streams.each(fn(_k, s) { s.close() })
    pcm_streams.clear()
    pcm_channels.clear()
    pcm_volumes.clear()
    pcm_events.clear()
    now_playing.val = ("", "")
    if audio_box.val is Some(ah) {
      ah.close_all()
    }
  }
  @extension.EngineExtension::new(
    "audio",
    install=fn(session, _ctx) {
      session.install_lazy_cap("audio", fn() {
        let audio_host = ensure_audio_host(
          audio_box, audio_driver, audio_codec, audio_input,
        )
        let svc = @HostSession.CapService::system(
          "audio",
          [
            "lastError", "backendName", "isNativeOutputSupported", "codecBackendName",
            "isInputSupported", "inputBackendName", "createContext", "destroyContext",
            "setTargetLatencySeconds", "setState", "getState", "getCurrentTime",
            "getBaseLatency", "getOutputLatency", "getSampleRate", "getChannels",
            "destinationNodeId", "createNode", "createBuffer", "setBufferChannelF32",
            "getBufferChannelF32", "getBufferChannels", "getBufferLength", "getBufferSampleRate",
            "bindSourceBuffer", "decodeWavToBuffer", "decodeAudioToBuffer", "openInputStream",
            "closeInputStream", "setInputStreamMuted", "isInputStreamMuted", "createMediaStreamSourceNode",
            "setWaveShaperCurve", "connectNode", "connectParam", "disconnectNode",
            "disconnectParam", "setNodePropNum", "getNodePropNum", "setNodePropStr",
            "getNodePropStr", "setPeriodicWaveCoeffs", "paramSchedule", "paramGetValue",
            "startNode", "stopNode", "analyserGetFloatTime", "analyserGetByteTime",
            "analyserGetFloatFreq", "analyserGetByteFreq", "biquadFrequencyResponse",
            "renderOfflineF32", "pumpInterleavedF32", "createStream", "destroyStream",
            "writePcm", "play", "pause", "stop", "setVolume", "endStream", "poll",
            "setNowPlaying", "commitBatch",
          ],
          fn(op, args, _ctx) {
            let arg_bytes = fn(idx : Int32) -> Bytes {
              match args.get(idx) {
                Some(@HostSession.HostArg::Bytes(b)) => b
                _ => b""
              }
            }
            let arg_bool = fn(idx : Int32) -> Bool {
              match args.get(idx) {
                Some(@HostSession.HostArg::Bool(b)) => b
                Some(@HostSession.HostArg::Number(n)) => n != 0.0
                _ => false
              }
            }
            match op {
              "commitBatch" =>
                Ok(
                  @HostSession.HostRet::Number(
                    execute_audio_command_batch(
                      audio_host,
                      arg_bytes(0),
                      arg_str(args, 1),
                    ).to_double(),
                  ),
                )
              "lastError" =>
                Ok(@HostSession.HostRet::Str(audio_host.last_error()))
              "backendName" =>
                Ok(@HostSession.HostRet::Str(audio_host.backend_name()))
              "isNativeOutputSupported" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    audio_host.is_native_output_supported(),
                  ),
                )
              "codecBackendName" =>
                Ok(@HostSession.HostRet::Str(audio_host.codec_backend_name()))
              "isInputSupported" =>
                Ok(@HostSession.HostRet::Bool(audio_host.is_input_supported()))
              "inputBackendName" =>
                Ok(@HostSession.HostRet::Str(audio_host.input_backend_name()))
              "setTargetLatencySeconds" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_target_latency_seconds(
                      arg_int(args, 0),
                      arg_num(args, 1),
                    )
                    .to_double(),
                  ),
                )
              "createContext" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .create_context(
                      arg_num(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                    )
                    .to_double(),
                  ),
                )
              "destroyContext" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.destroy_context(arg_int(args, 0)).to_double(),
                  ),
                )
              "setState" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_state(arg_int(args, 0), arg_int(args, 1))
                    .to_double(),
                  ),
                )
              "getState" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_state(arg_int(args, 0)).to_double(),
                  ),
                )
              "getCurrentTime" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_current_time(arg_int(args, 0)),
                  ),
                )
              "getBaseLatency" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_base_latency(arg_int(args, 0)),
                  ),
                )
              "getOutputLatency" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_output_latency(arg_int(args, 0)),
                  ),
                )
              "getSampleRate" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_sample_rate(arg_int(args, 0)),
                  ),
                )
              "getChannels" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_channels(arg_int(args, 0)).to_double(),
                  ),
                )
              "destinationNodeId" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.destination_node_id(arg_int(args, 0)).to_double(),
                  ),
                )
              "createNode" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .create_node(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_num(args, 2),
                      arg_num(args, 3),
                      arg_str(args, 4),
                    )
                    .to_double(),
                  ),
                )
              "createBuffer" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .create_buffer(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                      arg_num(args, 3),
                    )
                    .to_double(),
                  ),
                )
              "setBufferChannelF32" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_buffer_channel_f32_le(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                      arg_bytes(3)[:],
                    )
                    .to_double(),
                  ),
                )
              "getBufferChannelF32" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.get_buffer_channel_f32_le(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                    ),
                  ),
                )
              "getBufferChannels" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .get_buffer_channels(arg_int(args, 0), arg_int(args, 1))
                    .to_double(),
                  ),
                )
              "getBufferLength" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .get_buffer_length(arg_int(args, 0), arg_int(args, 1))
                    .to_double(),
                  ),
                )
              "getBufferSampleRate" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_buffer_sample_rate(
                      arg_int(args, 0),
                      arg_int(args, 1),
                    ),
                  ),
                )
              "bindSourceBuffer" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .bind_source_buffer(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                    )
                    .to_double(),
                  ),
                )
              "decodeWavToBuffer" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .decode_wav_to_buffer(arg_int(args, 0), arg_bytes(1)[:])
                    .to_double(),
                  ),
                )
              "decodeAudioToBuffer" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .decode_audio_to_buffer(arg_int(args, 0), arg_bytes(1)[:])
                    .to_double(),
                  ),
                )
              "openInputStream" => {
                if permission_driver is Some(pd) {
                  let mut st = pd.check_status(@caps_permissions.Microphone)
                  if st == @caps_permissions.NotDetermined {
                    st = pd.request_permission(@caps_permissions.Microphone)
                  }
                  if st != @caps_permissions.Granted {
                    return Err("NotAllowedError: Microphone permission denied")
                  }
                }
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .open_input_stream(arg_num(args, 0), arg_int(args, 1))
                    .to_double(),
                  ),
                )
              }
              "closeInputStream" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.close_input_stream(arg_int(args, 0)).to_double(),
                  ),
                )
              "setInputStreamMuted" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_input_stream_muted(arg_int(args, 0), arg_bool(1))
                    .to_double(),
                  ),
                )
              "isInputStreamMuted" =>
                Ok(
                  @HostSession.HostRet::Bool(
                    audio_host.is_input_stream_muted(arg_int(args, 0)),
                  ),
                )
              "createMediaStreamSourceNode" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .create_media_stream_source_node(
                      arg_int(args, 0),
                      arg_int(args, 1),
                    )
                    .to_double(),
                  ),
                )
              "setWaveShaperCurve" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_wave_shaper_curve(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_bytes(2)[:],
                    )
                    .to_double(),
                  ),
                )
              "connectNode" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .connect_node(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                      arg_int(args, 3),
                      arg_int(args, 4),
                    )
                    .to_double(),
                  ),
                )
              "connectParam" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .connect_param(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                      arg_str(args, 3),
                      arg_int(args, 4),
                    )
                    .to_double(),
                  ),
                )
              "disconnectNode" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .disconnect_node(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                      arg_int(args, 3),
                      arg_int(args, 4),
                    )
                    .to_double(),
                  ),
                )
              "disconnectParam" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .disconnect_param(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                      arg_str(args, 3),
                      arg_int(args, 4),
                    )
                    .to_double(),
                  ),
                )
              "setNodePropNum" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_node_prop_num(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_str(args, 2),
                      arg_num(args, 3),
                    )
                    .to_double(),
                  ),
                )
              "getNodePropNum" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.get_node_prop_num(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_str(args, 2),
                    ),
                  ),
                )
              "setNodePropStr" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_node_prop_str(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_str(args, 2),
                      arg_str(args, 3),
                    )
                    .to_double(),
                  ),
                )
              "getNodePropStr" =>
                Ok(
                  @HostSession.HostRet::Str(
                    audio_host.get_node_prop_str(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_str(args, 2),
                    ),
                  ),
                )
              "setPeriodicWaveCoeffs" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .set_periodic_wave_coeffs(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_bytes(2)[:],
                      arg_bytes(3)[:],
                      arg_bool(4),
                    )
                    .to_double(),
                  ),
                )
              "paramSchedule" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .param_schedule(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_str(args, 2),
                      arg_int(args, 3),
                      arg_num(args, 4),
                      arg_num(args, 5),
                      arg_num(args, 6),
                      arg_bytes(7)[:],
                    )
                    .to_double(),
                  ),
                )
              "paramGetValue" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host.param_get_value(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_str(args, 2),
                    ),
                  ),
                )
              "startNode" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .start_node(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_num(args, 2),
                      arg_num(args, 3),
                      arg_num(args, 4),
                    )
                    .to_double(),
                  ),
                )
              "stopNode" =>
                Ok(
                  @HostSession.HostRet::Number(
                    audio_host
                    .stop_node(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_num(args, 2),
                    )
                    .to_double(),
                  ),
                )
              "analyserGetFloatTime" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.analyser_get_float_time(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                    ),
                  ),
                )
              "analyserGetByteTime" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.analyser_get_byte_time(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                    ),
                  ),
                )
              "analyserGetFloatFreq" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.analyser_get_float_freq(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                    ),
                  ),
                )
              "analyserGetByteFreq" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.analyser_get_byte_freq(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_int(args, 2),
                    ),
                  ),
                )
              "biquadFrequencyResponse" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.biquad_frequency_response(
                      arg_int(args, 0),
                      arg_int(args, 1),
                      arg_bytes(2)[:],
                    ),
                  ),
                )
              "renderOfflineF32" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.render_offline_f32_le(
                      arg_int(args, 0),
                      arg_int(args, 1),
                    ),
                  ),
                )
              "pumpInterleavedF32" =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    audio_host.pump_interleaved_f32_le(
                      arg_int(args, 0),
                      arg_int(args, 1),
                    ),
                  ),
                )
              "createStream" => {
                let rate = arg_int(args, 0)
                let ch = arg_int(args, 1)
                if rate <= 0 || ch < 1 || ch > 2 || pcm_streams.length() >= 4 {
                  Ok(@HostSession.HostRet::Number(-1.0))
                } else {
                  let handle : &@caps_audio.AudioOutputStreamHandle = match
                    audio_driver {
                    Some(drv) =>
                      drv.open_stream(rate.to_double(), ch, 512) catch {
                        _ =>
                          @caps_audio.NullAudioOutputStream::new(
                            sample_rate=rate.to_double(),
                            channels=ch,
                          )
                      }
                    None =>
                      @caps_audio.NullAudioOutputStream::new(
                        sample_rate=rate.to_double(),
                        channels=ch,
                      )
                  }
                  let id = next_pcm_id.val
                  next_pcm_id.val = id + 1
                  pcm_streams.set(id, handle)
                  pcm_channels.set(id, ch)
                  pcm_volumes.set(id, 1.0)
                  Ok(@HostSession.HostRet::Number(id.to_double()))
                }
              }
              "destroyStream" => {
                let h = arg_int(args, 0)
                if pcm_streams.get(h) is Some(s) {
                  s.close()
                  pcm_streams.remove(h)
                  pcm_channels.remove(h)
                  pcm_volumes.remove(h)
                }
                Ok(@HostSession.HostRet::Void)
              }
              "writePcm" => {
                let h = arg_int(args, 0)
                let raw = arg_bytes(1)
                match (pcm_streams.get(h), pcm_channels.get(h)) {
                  (Some(s), Some(ch)) if ch > 0 => {
                    let sample_count = raw.length() / 2
                    let frames = sample_count / ch
                    let vol = pcm_volumes.get(h).unwrap_or(1.0)
                    let total = frames * ch
                    let f32_buf = FixedArray::make(
                      total,
                      Float::from_double(0.0),
                    )
                    for i in 0..<total {
                      let lo = raw[i * 2].to_int()
                      let hi = raw[i * 2 + 1].to_int()
                      let mut s16 = lo | (hi << 8)
                      if s16 >= 32768 {
                        s16 -= 65536
                      }
                      f32_buf[i] = Float::from_double(
                        s16.to_double() / 32768.0 * vol,
                      )
                    }
                    let accepted = s.push_f32_samples(f32_buf, frames)
                    Ok(@HostSession.HostRet::Number(accepted.to_double()))
                  }
                  _ => Ok(@HostSession.HostRet::Number(0.0))
                }
              }
              "play" => {
                let h = arg_int(args, 0)
                if pcm_streams.get(h) is Some(s) {
                  s.start() catch {
                    _ => ()
                  }
                }
                Ok(@HostSession.HostRet::Void)
              }
              "pause" | "stop" => {
                let h = arg_int(args, 0)
                if pcm_streams.get(h) is Some(s) {
                  s.suspend() catch {
                    _ => ()
                  }
                }
                Ok(@HostSession.HostRet::Void)
              }
              "setVolume" => {
                let h = arg_int(args, 0)
                let v = arg_num(args, 1)
                let clamped = if v < 0.0 {
                  0.0
                } else if v > 1.0 {
                  1.0
                } else {
                  v
                }
                if pcm_streams.contains(h) {
                  pcm_volumes.set(h, clamped)
                }
                Ok(@HostSession.HostRet::Void)
              }
              "endStream" => {
                let h = arg_int(args, 0)
                if pcm_streams.contains(h) {
                  pcm_events.push("{\"t\":\"ended\",\"h\":\{h}}")
                }
                Ok(@HostSession.HostRet::Void)
              }
              "poll" =>
                if pcm_events.length() > 0 {
                  Ok(@HostSession.HostRet::Str(pcm_events.remove(0)))
                } else {
                  Ok(@HostSession.HostRet::Null)
                }
              "setNowPlaying" => {
                now_playing.val = (arg_str(args, 0), arg_str(args, 1))
                Ok(@HostSession.HostRet::Void)
              }
              _ => Err("unknown audio op: \{op}")
            }
          },
        )
        (svc, Some(teardown))
      }) catch {
        e => return Err("install audio cap failed: \{e}")
      }
      Ok(())
    },
    install_prelude=prelude.map(fn(hbc) {
      fn(session : @HostSession.Session) -> Result[Unit, String] {
        try {
          for
            name in [
              "AudioContext", "OfflineAudioContext", "webkitAudioContext",
            ] {
            session.install_lazy_global(name, enumerable=true, call_rt => {
              @extension.ensure_lazy_hbc(
                call_rt, "__hostLazy_webaudio", hbc, "host://cap-webaudio.hbc",
              )
              let g = call_rt.global()
              defer release_val_quiet(g)
              g.get(name)
            })
          }
          for
            name in [
              "BaseAudioContext", "AudioBuffer", "PeriodicWave", "AudioNode", "AudioParam",
              "AudioListener", "AudioDestinationNode", "GainNode", "ConstantSourceNode",
              "OscillatorNode", "BiquadFilterNode", "DelayNode", "StereoPannerNode",
              "PannerNode", "DynamicsCompressorNode", "AnalyserNode", "ChannelSplitterNode",
              "ChannelMergerNode", "WaveShaperNode", "ConvolverNode", "AudioBufferSourceNode",
              "MediaStreamAudioSourceNode", "MediaStream", "MediaStreamTrack",
            ] {
            session.install_lazy_global(name, enumerable=false, call_rt => {
              @extension.ensure_lazy_hbc(
                call_rt, "__hostLazy_webaudio", hbc, "host://cap-webaudio.hbc",
              )
              let g = call_rt.global()
              defer release_val_quiet(g)
              g.get(name)
            })
          }
          session.install_lazy_global(
            "mediaDevices",
            target_path="navigator",
            enumerable=true,
            call_rt => {
              @extension.ensure_lazy_hbc(
                call_rt, "__hostLazy_webaudio", hbc, "host://cap-webaudio.hbc",
              )
              let g = call_rt.global()
              defer release_val_quiet(g)
              let nav = g.get("navigator")
              defer release_val_quiet(nav)
              nav.get("mediaDevices")
            },
          )
        } catch {
          e => return Err("install webaudio lazy globals failed: \{e}")
        }
        Ok(())
      }
    }),
    on_step_frame=fn(_rt) {
      match audio_box.val {
        Some(ah) => {
          ignore(ah.pump_running_streams(max_quanta_per_stream=32))
          ah.has_running_live_contexts()
        }
        None => false
      }
    },
    has_pending_io=fn() {
      match audio_box.val {
        Some(ah) => ah.has_running_live_contexts()
        None => false
      }
    },
    on_reload=teardown,
    on_destroy=teardown,
  )
}
