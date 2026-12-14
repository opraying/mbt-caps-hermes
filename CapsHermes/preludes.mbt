///|
/// Precompiled Hermes bytecode that turns capability services into Web APIs,
/// each evaluated lazily on first use: `navigator.clipboard` (clipboard),
/// `crypto.subtle` / `CryptoKey` (webcrypto), `AudioContext` & co. /
/// `navigator.mediaDevices` (webaudio). An absent prelude leaves that Web API
/// uninstalled; the `__host.*` services are installed either way.
pub(all) struct CapsPreludes {
  clipboard : Bytes?
  webcrypto : Bytes?
  webaudio : Bytes?
}

///|
pub fn CapsPreludes::none() -> CapsPreludes {
  { clipboard: None, webcrypto: None, webaudio: None, }
}

///|
fn release_val_quiet(v : @HermesRuntime.Value) -> Unit {
  if v.is_valid() {
    v.release() catch {
      _ => ()
    }
  }
}

///|
fn clipboard_prelude_installer(
  preludes : CapsPreludes,
) -> ((@HostSession.Session) -> Result[Unit, String])? {
  preludes.clipboard.map(fn(hbc) {
    fn(session : @HostSession.Session) -> Result[Unit, String] {
      session.install_lazy_global(
        "clipboard",
        target_path="navigator",
        enumerable=true,
        call_rt => {
          @extension.ensure_lazy_hbc(
            call_rt, "__hostLazy_clipboard", hbc, "host://cap-clipboard.hbc",
          )
          let g = call_rt.global()
          defer release_val_quiet(g)
          let nav = g.get("navigator")
          defer release_val_quiet(nav)
          nav.get("clipboard")
        },
      ) catch {
        e => return Err("install navigator.clipboard lazy global failed: \{e}")
      }
      Ok(())
    }
  })
}

///|
fn intl_prelude_installer() -> (@HostSession.Session) -> Result[Unit, String] {
  fn(session : @HostSession.Session) -> Result[Unit, String] {
    session.install_lazy_global("__hostIntl", enumerable=false, call_rt => {
      let g = call_rt.global()
      defer release_val_quiet(g)
      let h = g.get("__host")
      defer release_val_quiet(h)
      h.get("intl")
    }) catch {
      e => return Err("install __hostIntl lazy global failed: \{e}")
    }
    Ok(())
  }
}

///|
fn webcrypto_prelude_installer(
  prelude : Bytes?,
) -> ((@HostSession.Session) -> Result[Unit, String])? {
  prelude.map(fn(hbc) {
    fn(session : @HostSession.Session) -> Result[Unit, String] {
      try {
        session.install_lazy_global(
          "subtle",
          target_path="crypto",
          enumerable=true,
          call_rt => {
            @extension.ensure_lazy_hbc(
              call_rt, "__hostLazy_webcrypto", hbc, "host://cap-webcrypto.hbc",
            )
            let g = call_rt.global()
            defer release_val_quiet(g)
            let c = g.get("crypto")
            defer release_val_quiet(c)
            c.get("subtle")
          },
        )
        for name in ["SubtleCrypto", "CryptoKey", "Crypto"] {
          session.install_lazy_global(name, enumerable=false, call_rt => {
            @extension.ensure_lazy_hbc(
              call_rt, "__hostLazy_webcrypto", hbc, "host://cap-webcrypto.hbc",
            )
            let g = call_rt.global()
            defer release_val_quiet(g)
            g.get(name)
          })
        }
      } catch {
        e => return Err("install webcrypto lazy globals failed: \{e}")
      }
      Ok(())
    }
  })
}

///|
fn ecosystem_prelude_installer() -> (@HostSession.Session) -> Result[
  Unit,
  String,
] {
  fn(session : @HostSession.Session) -> Result[Unit, String] {
    session.install_lazy_global("__hostEcosystemDispatch", enumerable=false, call_rt => {
      let g = call_rt.global()
      defer release_val_quiet(g)
      let h = g.get("__host")
      defer release_val_quiet(h)
      let eco = h.get("ecosystem")
      defer release_val_quiet(eco)
      eco.get("dispatch")
    }) catch {
      e => return Err("install __hostEcosystemDispatch lazy global failed: \{e}")
    }
    Ok(())
  }
}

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
fn default_session_preludes(
  preludes : CapsPreludes,
) -> Map[String, (@HostSession.Session) -> Result[Unit, String]] {
  let out : Map[String, (@HostSession.Session) -> Result[Unit, String]] = Map([
    ("intl", intl_prelude_installer()),
    ("ecosystem", ecosystem_prelude_installer()),
  ])
  match clipboard_prelude_installer(preludes) {
    Some(install) => out["clipboard"] = install
    None => ()
  }
  match webcrypto_prelude_installer(preludes.webcrypto) {
    Some(install) => out["crypto"] = install
    None => ()
  }
  match webaudio_prelude_installer(preludes.webaudio) {
    Some(install) => out["audio"] = install
    None => ()
  }
  out
}
