# opraying/caps-hermes

Hermes engine extensions that expose `opraying/caps` capabilities to JavaScript guests running on `opraying/ui-hermes` (`__host.*` services, lazy Web API preludes, and declarative `CapMount` adapters).

- **Supported targets**: `native`

## Packages

| Package | Target | Role |
| --- | --- | --- |
| `opraying/caps-hermes/CapsHermes` | `native` | `build_caps_extensions`, `CapsExtensionsConfig`, `CapsExtensionsBundle`, `CapsPreludes`, `extension_of`, individual capability extensions, `EcosystemCapRegistry` |

## Usage

Add to `moon.mod`:

```json
"import": {
  "opraying/caps-hermes": "0.4.4"
}
```

Build extensions from a `NativeCapBundle` (for example from `opraying/caps-native` or `NativeCapBundle::memory()`) and pass them into `GuestConfig`:

```moonbit
let config = @CapsHermes.CapsExtensionsConfig::default(
  bundle=native_bundle,
  preludes=@CapsHermes.CapsPreludes::none(),
)
let caps_bundle = @CapsHermes.CapsExtensionsBundle::new(config~)
let guest_cfg = @HermesSession.GuestConfig::new(
  extensions=caps_bundle.extensions(),
)
```

Mount any declarative `opraying/caps/CapMount` directly onto `__host.<ns>`:

```moonbit
let tray_ext = @CapsHermes.extension_of(@Tray.tray_cap_mount())
```

## Runtime Caveats

- **Lazy services**: most `__host.*` capability services initialize lazily on first access from JS.
- **Push events**: `tray`, `hotkeys`, `filePanel`, and `deep_link` emit through `globalThis.__hostEvent(channel, payloadJson)`. `extension_of` mounts deliver a JSON array of payloads per call and generate `__host.<ns>.on<Channel>Event(cb)` helpers (`CapTable::to_dts()` emits matching TypeScript declarations).
- **Web API preludes**: `navigator.clipboard`, `crypto.subtle`, and Web Audio JS layers are not embedded; pass precompiled Hermes bytecode via `CapsPreludes`. Without a prelude, those Web API globals are absent while `__host.*` remains active.
- **No platform drivers bundled**: supply a platform `NativeCapBundle` from `opraying/caps-native` for real OS access.

## Changelog & License

See [CHANGELOG.md](CHANGELOG.md) and [LICENSE](LICENSE) (Apache-2.0).
