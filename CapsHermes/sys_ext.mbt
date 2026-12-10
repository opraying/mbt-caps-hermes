///|
/// `sys` / `locale` / `device` caps, sourced from the platform's
/// `NativeCapBundle.core.sys_info` (the same facts native apps read).
fn sys_extension(config : CapsExtensionsConfig) -> @extension.EngineExtension {
  @extension.EngineExtension::new("sys", install=fn(session, ctx) {
    let info = fn() { (config.bundle.core.sys_info)() }
    let started_ns = (config.monotonic_nanos)()
    let sha = match config.sha256 {
      Some(f) => f
      None => @caps_crypto.sha256_bytes
    }
    try {
      session.install_cap(
        @HostSession.CapService::system(
          "sys",
          [
            "facts", "lookup", "os", "platform", "monotonicNanos", "locale", "hostname",
            "osVersion", "arch", "env",
          ],
          fn(op, args, _ctx) {
            let i = info()
            match op {
              "os" | "platform" => Ok(Str(i.platform))
              "arch" => Ok(Str(i.arch))
              "locale" => Ok(Str(i.locale))
              "hostname" => Ok(Str(i.hostname))
              "osVersion" => Ok(Str(i.os_version))
              "monotonicNanos" =>
                Ok(Number((config.monotonic_nanos)().to_double()))
              "env" =>
                match args {
                  [Str(k), ..] if k != "" =>
                    match (config.bundle.core.env_var)(k) {
                      Some(v) => Ok(Str(v))
                      None => Ok(Undef)
                    }
                  _ => Ok(Undef)
                }
              "facts" => {
                let uptime = (((config.monotonic_nanos)() - started_ns).to_double() /
                1_000_000_000.0).max(0.0)
                let env_obj : Map[String, Json] = Map([])
                for
                  k in [
                    "CAPS_CAPS_PROBE", "CAPS_CAPS_PROBE_URL", "CAPS_MOCK_FILE_PANEL_PATH",
                    "NODE_ENV",
                  ] {
                  match (config.bundle.core.env_var)(k) {
                    Some(v) => env_obj[k] = Json::string(v)
                    None => ()
                  }
                }
                let cpu : Json = {
                  "model": "",
                  "speed": 0,
                  "times": {
                    "user": 0,
                    "nice": 0,
                    "sys": 0,
                    "idle": 0,
                    "irq": 0,
                  },
                }
                let facts : Json = {
                  "cwd": "/",
                  "env": Json::object(env_obj),
                  "platform": if i.platform == "macos" || i.platform == "ios" {
                    "darwin"
                  } else {
                    Json::string(i.platform)
                  },
                  "arch": Json::string(i.arch),
                  "homedir": "/",
                  "tmpdir": "/tmp",
                  "hostname": Json::string(i.hostname),
                  "locale": Json::string(i.locale),
                  "osVersion": Json::string(i.os_version),
                  "cpus": Json::array(Array::make(i.cpu_count.max(1), cpu)),
                  "pid": 1,
                  "uptime": Json::number(uptime),
                  "argv": [],
                }
                Ok(Str(facts.stringify()))
              }
              "lookup" => Ok(Str("{\"addresses\":[]}"))
              _ => Err("unknown sys op: \{op}")
            }
          },
        ),
      )
      session.install_cap(
        @HostSession.CapService::system("locale", ["get"], fn(op, _args, _ctx) {
          if op != "get" {
            return Err("unknown locale op: \{op}")
          }
          let loc = info().locale
          let out : Json = {
            "language": Json::string(loc),
            "languages": [Json::string(loc)],
          }
          Ok(Str(out.stringify()))
        }),
      )
      let fingerprint = hex_lower(
        sha(@utf8.encode("\{ctx.app_id}\n\n\{info().platform}")),
      )
      session.install_cap(
        @HostSession.CapService::system("device", ["identity"], fn(
          op,
          _args,
          _ctx,
        ) {
          if op != "identity" {
            return Err("unknown device op: \{op}")
          }
          let i = info()
          let out : Json = {
            "deviceId": Json::string(fingerprint[:16].to_owned()),
            "fingerprint": Json::string(fingerprint),
            "hostname": Json::string(i.hostname),
            "modelIdentifier": Json::string(i.platform),
          }
          Ok(Str(out.stringify()))
        }),
      )
      Ok(())
    } catch {
      e => Err("install sys caps failed: \{e}")
    }
  })
}

///|
fn hex_lower(b : Bytes) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for byte in b {
    let v = byte.to_int()
    sb.write_char(digits[(v >> 4) & 0x0F].unsafe_to_char())
    sb.write_char(digits[v & 0x0F].unsafe_to_char())
  }
  sb.to_string()
}
