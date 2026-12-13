# opraying/caps-hermes — Consumer Guide

## Architecture

`opraying/caps-hermes` adapts `opraying/caps` drivers (`NativeCapBundle`) and declarative `CapMount[H]` contracts into `EngineExtension` instances for `opraying/ui-hermes`. It contains no OS FFI of its own; platform drivers come from `opraying/caps-native` (or `NativeCapBundle::memory()` for headless tests).

## Packages

- `opraying/caps-hermes/CapsHermes` (`native`):
  - Bundle & config: `build_caps_extensions`, `CapsExtensionsConfig`, `CapsExtensionsBundle`, `CapsPreludes`, `EcosystemCapRegistry`.
  - Declarative bridge: `extension_of(@CapMount.CapMount[H]) -> @HermesExtension.EngineExtension`.
  - Per-service extensions: `fs_extension`, `db_extension`, `crypto_extension`, `audio_extension`, `clipboard_extension`, `window_extension`, `tray_extension`, `hotkeys_extension`, `app_links_extension`, `file_panel_extension`, `io_extension`, `net_extension`, `secrets_extension`, `storage_extension`, `intl_extension`, `ecosystem_caps_extension`.

## Common Usage Patterns

```moonbit
// Headless / test extension wiring passed into HermesSession::GuestConfig
let mem = @CapBundle.NativeCapBundle::memory()
let cfg = @CapsHermes.CapsExtensionsConfig::default(bundle=mem)
let exts = @CapsHermes.build_caps_extensions(
  config=cfg,
  extra=[@CapsHermes.extension_of(@Hotkeys.hotkeys_cap_mount())],
)
```

- Use `CapsExtensionsBundle::new(config~)` when you also need to push OS file-drop events (`caps_bundle.push_file_drop(...)`) via `dnd_host()`.
- On the JS side, subscribe to declarative push channels (`tray`, `hotkeys`, `deep_link`) via `__host.<ns>.on<Channel>Event(cb)` or `globalThis.__hostEvent`.
- Use `verify_session_fs_jail` / `canonicalize_session_fs_path` when configuring custom `FsDiskOps` sandboxes.

## Consumer Invariants & Pitfalls

- **`native` target only**: `CapsHermes` depends on `opraying/ui-hermes` and only compiles for `--target native`.
- **Supply real platform drivers**: `CapsExtensionsConfig::default()` defaults to `NativeCapBundle::default()` (memory/noop drivers); pass a platform bundle from `opraying/caps-native` in production hosts.
- **Provide `CapsPreludes` bytecode for Web APIs**: if guest JS calls `navigator.clipboard`, `crypto.subtle`, or `AudioContext`, populate `CapsPreludes` with precompiled `.hbc` bytes.
- **Namespace uniqueness**: `extension_of` mounts under `globalThis.__host.<ns>` (`CapTable.ns`); avoid registering two extensions with the same namespace.
