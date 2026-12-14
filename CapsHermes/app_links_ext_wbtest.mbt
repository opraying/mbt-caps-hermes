///|
let deep_link_bus_js : String =
  #|globalThis.__links = [];
  #|globalThis.__hostEvent = (ch, pl) => {
  #|  if (ch === "deep_link") for (const e of [].concat(JSON.parse(pl))) globalThis.__links.push(e.url);
  #|};
  #|""

///|
test "appLinks: URLs opened before the guest subscribes are delivered after it subscribes" {
  let links = @caps_app_links.DeepLinkHost::new()
  // Before boot: held by DeepLinkHost's startup buffer.
  links.push_url("app://early")
  let g = caps_boot([extension_of(@caps_app_links.app_links_cap_mount(links))])
  assert_eq(links.unheard_count(), 0)
  // After boot, still no __hostEvent: the router buffers it.
  links.push_url("app://before-subscribe")
  caps_step(g, 0.0)
  ignore(caps_eval(g, deep_link_bus_js))
  assert_eq(caps_eval(g, "globalThis.__links.join('|')"), "")
  caps_step(g, 16.0)
  assert_eq(
    caps_eval(g, "globalThis.__links.join('|')"),
    "app://early|app://before-subscribe",
  )
  links.push_url("app://live?x=1")
  caps_step(g, 32.0)
  assert_eq(
    caps_eval(g, "globalThis.__links.join('|')"),
    "app://early|app://before-subscribe|app://live?x=1",
  )
  g.close()
  // Destroy removed the listener: new URLs go back to the startup buffer.
  links.push_url("app://after-close")
  assert_eq(links.unheard_count(), 1)
}

///|
test "appLinks: onDeepLinkEvent gets the launch URL, then live ones, one call per URL" {
  let links = @caps_app_links.DeepLinkHost::new(
    initial_url=Some("app://launch"),
  )
  let g = caps_boot([extension_of(@caps_app_links.app_links_cap_mount(links))])
  links.push_url("app://a")
  links.push_url("app://b")
  ignore(
    caps_eval(
      g, "globalThis.__got = []; globalThis.__off = __host.appLinks.onDeepLinkEvent((e) => __got.push(e.url)); ''",
    ),
  )
  caps_step(g, 0.0)
  assert_eq(caps_eval(g, "__got.join('|')"), "app://launch|app://a|app://b")
  ignore(caps_eval(g, "__off(); ''"))
  links.push_url("app://c")
  caps_step(g, 16.0)
  assert_eq(caps_eval(g, "__got.join('|')"), "app://launch|app://a|app://b")
  g.close()
}

///|
test "appLinks: appUrl is the launch URL, then the latest one; null without one" {
  let none = caps_boot([
    extension_of(
      @caps_app_links.app_links_cap_mount(@caps_app_links.DeepLinkHost::new()),
    ),
  ])
  assert_eq(caps_eval(none, "String(__host.appLinks.appUrl())"), "null")
  none.close()
  let links = @caps_app_links.DeepLinkHost::new(
    initial_url=Some("app://launch"),
  )
  let g = caps_boot([extension_of(@caps_app_links.app_links_cap_mount(links))])
  assert_eq(caps_eval(g, "__host.appLinks.appUrl()"), "app://launch")
  links.push_url("app://next")
  assert_eq(caps_eval(g, "__host.appLinks.appUrl()"), "app://next")
  g.close()
}

///|
test "appLinks: pollEvents pulls the backlog; reload re-attaches for the new guest" {
  let links = @caps_app_links.DeepLinkHost::new()
  let exts = [extension_of(@caps_app_links.app_links_cap_mount(links))]
  let g = caps_boot(exts)
  links.push_url("app://a")
  links.push_url("app://b")
  assert_eq(
    caps_eval(g, "__host.appLinks.pollEvents()"),
    "[{\"url\":\"app://a\"},{\"url\":\"app://b\"}]",
  )
  assert_eq(caps_eval(g, "__host.appLinks.pollEvents()"), "[]")
  caps_reload(g, exts, deep_link_bus_js)
  // Between reload and the next frame the listener is detached.
  links.push_url("app://during-reload")
  assert_eq(links.unheard_count(), 1)
  caps_step(g, 0.0)
  assert_eq(links.unheard_count(), 0)
  assert_eq(caps_eval(g, "globalThis.__links.join('|')"), "app://during-reload")
  g.close()
}
