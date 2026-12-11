# opraying/caps-hermes

Engine extensions that expose [`opraying/caps`](https://github.com/opraying/mbt-caps)
capabilities to JavaScript guests running on
[`opraying/ui-hermes`](https://github.com/opraying/mbt-ui-hermes).

`build_caps_extensions(config~)` returns one `EngineExtension` per service
(`__host.fs`, `__host.db`, `__host.crypto`, `__host.audio`, `__host.window`,
...). Pass them to `GuestConfig::new(extensions=...)`. Most services are
lazy: a guest pays for one only when it first touches it.

Push events reach the guest as `globalThis.__hostEvent(channel, payloadJson)`
(`tray`, `hotkeys`, `filePanel`, and `deep_link` with `{"url": ...}` for every
URL opened through the bundle's `DeepLinkHost`); they are buffered until the
guest installs `__hostEvent`. Channels of `extension_of` mounts (`tray`,
`hotkeys`, `deep_link`) carry a JSON array of payloads per call; their
`__host.<ns>.on<Channel>Event(cb)` helpers call `cb` once per payload
(`__host.appLinks.onDeepLinkEvent`). `__host.appLinks.appUrl()` returns the
latest URL.

`extension_of(mount)` mounts any `opraying/caps` `CapMount` (a declarative
`CapTable` plus host lifecycle) as `__host.<ns>`: checked arguments, lazy host,
per-frame events on the host-event router, `__host.<ns>.on<Channel>Event(cb)`
helpers and the mount's reload policy. `__host.tray`, `__host.hotkeys` and
`__host.appLinks` are built this way; `CapTable::to_dts()` gives their TypeScript declarations.

`CapsExtensionsConfig` carries the `CapBundle` (the platform drivers, e.g.
from `opraying/caps-native`) and host callbacks such as window control.

## Web API preludes

`navigator.clipboard`, `crypto.subtle` and Web Audio are JavaScript layers
over the `__host.*` services. This package does not ship that JavaScript:
the host passes precompiled Hermes bytecode in `CapsPreludes`, and each
global is installed lazily. Without a prelude that Web API is absent; the
`__host.*` service is still there.

## Development

```sh
source scripts/setup-env.sh
./scripts/ci.sh
```
