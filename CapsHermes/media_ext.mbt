///|
/// Audio capability extension backed by `opraying/caps/Audio` `CapMount`.

///|
fn webaudio_prelude_installer(
  prelude : Bytes?,
) -> ((@HostSession.Session) -> Result[Unit, String])? {
  prelude.map(fn(hbc) {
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
  })
}

///|
pub fn audio_extension(
  audio_driver~ : &@caps_audio.AudioOutputDriver? = None,
  audio_codec~ : &@caps_audio.AudioCodecDriver? = None,
  audio_input~ : &@caps_audio.AudioInputDriver? = None,
  permission_driver~ : &@caps_permissions.PermissionDriver? = None,
  prelude~ : Bytes? = None,
) -> @extension.EngineExtension {
  extension_of(
    @caps_audio.audio_cap_mount(
      audio_driver~,
      audio_codec~,
      audio_input~,
      permission_driver~,
    ),
    install_prelude?=webaudio_prelude_installer(prelude),
  )
}
