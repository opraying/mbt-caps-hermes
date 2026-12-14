///|
/// Whitebox tests for the unified lazy `__hostEcosystemDispatch` extension.

///|
test "ecosystem registry routes services and reports unknown_service" {
  let reg = @cap_session.EcosystemCapRegistry::new()
  assert_eq(
    reg.dispatch("iap", "products", "{}"),
    "{\"ok\":false,\"error\":\"unknown_service\"}",
  )
  reg.register("iap", fn(op, payload) {
    "{\"ok\":true,\"op\":\"\{op}\",\"echo\":\{payload}}"
  })
  reg.register("push", fn(_op, _payload) { "{\"ok\":true}" })
  assert_eq(
    reg.dispatch("iap", "products", "{\"ids\":[1]}"),
    "{\"ok\":true,\"op\":\"products\",\"echo\":{\"ids\":[1]}}",
  )
  assert_eq(reg.service_names(), ["iap", "push"])
  assert_true(reg.has_service("push"))
  assert_true(reg.unregister("push"))
  assert_false(reg.unregister("push"))
  assert_eq(
    reg.dispatch("push", "register", "{}"),
    @cap_session.ecosystem_error_json("unknown_service"),
  )
}

///|
test "ecosystem route prefers registry, then injected dispatcher, then error" {
  let reg = @cap_session.EcosystemCapRegistry::new()
  reg.register("iap", fn(_op, _p) { "\"registry\"" })
  let fallback : ((String, String, String) -> String)? = Some(fn(s, o, p) {
    "\"fallback:\{s}:\{o}:\{p}\""
  })
  assert_eq(
    @cap_session.ecosystem_route(reg, fallback, "iap", "x", "{}"),
    "\"registry\"",
  )
  assert_eq(
    @cap_session.ecosystem_route(reg, fallback, "nfc", "scan", "{}"),
    "\"fallback:nfc:scan:{}\"",
  )
  assert_eq(
    @cap_session.ecosystem_route(reg, None, "nfc", "scan", "{}"),
    @cap_session.ecosystem_error_json("unknown_service"),
  )
  assert_eq(
    @cap_session.ecosystem_route(reg, fallback, "", "scan", "{}"),
    @cap_session.ecosystem_error_json("unknown_service"),
  )
}

///|
test "ecosystem extension installs __hostEcosystemDispatch lazily" {
  let reg = @cap_session.EcosystemCapRegistry::new()
  reg.register("power", fn(op, payload) {
    "{\"ok\":true,\"service\":\"power\",\"op\":\"\{op}\",\"payload\":\{payload}}"
  })
  let materialized : Ref[Int32] = Ref(0)
  let ext = extension_of(
    @cap_session.ecosystem_cap_mount(
      registry=reg,
      on_materialize=fn() { materialized.val += 1 },
    ),
    install_prelude=ecosystem_prelude_installer(),
  )
  assert_eq(ext.cap_name, "ecosystem")
  let g = caps_boot([ext])
  assert_eq(materialized.val, 0)
  let out = caps_eval(
    g,
    "var r = JSON.parse(__hostEcosystemDispatch('power', 'status', '{\"a\":1}'));" +
    "if (!r.ok || r.service !== 'power' || r.op !== 'status' || r.payload.a !== 1) throw Error('dispatch mismatch');" +
    "var u = JSON.parse(__hostEcosystemDispatch('nope', 'x', '{}'));" +
    "if (u.ok !== false || u.error !== 'unknown_service') throw Error('unknown_service mismatch');" +
    "var s = JSON.parse(__host.ecosystem.services());" +
    "if (s.length !== 1 || s[0] !== 'power') throw Error('services mismatch');" +
    "'OK';",
  )
  assert_eq(out, "OK")
  assert_eq(materialized.val, 1)
  g.close()
}

///|
test "ecosystem extension routes to injected config dispatcher" {
  let calls : Array[String] = []
  let ext = extension_of(
    @cap_session.ecosystem_cap_mount(
      fallback=Some(fn(service, op, payload) {
        calls.push("\{service}/\{op}")
        "{\"ok\":true,\"echo\":\{payload}}"
      }),
    ),
    install_prelude=ecosystem_prelude_installer(),
  )
  let g = caps_boot([ext])
  let out = caps_eval(
    g,
    "var r = JSON.parse(__hostEcosystemDispatch('location', 'current', '{\"hi\":true}'));" +
    "if (!r.ok || r.echo.hi !== true) throw Error('injected dispatcher mismatch');" +
    "'OK';",
  )
  assert_eq(out, "OK")
  assert_eq(calls, ["location/current"])
  g.close()
}

///|
test "extensions_of_session includes ecosystem extension with fallback dispatcher" {
  let cap_session = @cap_session.CapSession::memory()
  cap_session.mount(
    @cap_session.ecosystem_slot,
    @cap_session.ecosystem_cap_mount(
      fallback=Some(fn(_s, _o, _p) { "{\"ok\":true,\"via\":\"bundle\"}" }),
    ),
  )
  let exts = extensions_of_session(cap_session)
  let mut found = false
  for e in exts {
    if e.cap_name == "ecosystem" {
      found = true
    }
  }
  assert_true(found)
  let g = caps_boot(exts)
  let out = caps_eval(
    g,
    "var r = JSON.parse(__hostEcosystemDispatch('auth', 'status', '{}'));" +
    "if (r.via !== 'bundle') throw Error('bundle wiring mismatch'); 'OK';",
  )
  assert_eq(out, "OK")
  g.close()
}
