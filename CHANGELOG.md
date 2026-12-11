# Changelog

## 0.1.3

- `__host.appLinks` (`app_links_extension(DeepLinkHost)`, part of `build_caps_extensions` on `config.bundle.app_links`): deep links for JS guests. Every URL pushed to the `opraying/caps` `DeepLinkHost` (OS URL handler, launch arguments) is emitted on the session's host-event router as `__hostEvent("deep_link", '{"url":"..."}')` (`DEEP_LINK_CHANNEL`); URLs opened before the guest boots (the `DeepLinkHost` startup buffer) or before it installs `__hostEvent` are buffered and delivered once it listens. Ops: `appUrl()` (latest URL or `null`), `pollEvents()` (JSON array of payloads not pushed yet). The `DeepLinkHost` listener is detached on reload (re-attached on the next frame) and on destroy.
- `window.info` without a device hub reports `0x0` at the boot scale (`ExtensionContext.viewport_size` is gone in ui-hermes 0.1.4).
- Requires `opraying/ui-hermes@0.1.4` and `opraying/ui-host@0.1.22`.

## 0.1.2

- Tray, hotkeys and file-panel events go through the session's host-event router (`ExtensionContext.host_events`, ui-hermes 0.1.3), emitted from `on_begin_frame`: they reach `__hostEvent` before the frame's timers and rAF (one frame earlier), and are buffered while the guest has no `__hostEvent` listener instead of being drained and dropped.
- `__host.tray.pollEvents()` / `__host.hotkeys.pollEvents()` return what has not been pushed yet (router backlog, then the native queue), so push and pull no longer split one stream between them. A guest uses one style or the other: once it has a `__hostEvent` listener, events go to the push path.
- Requires `opraying/ui-hermes@0.1.3`.

## 0.1.1

- `window.info` reads the live window size and scale from the session's device hub (`ExtensionContext.device`), so it tracks resizes; it falls back to `viewport_size` / `scale` when the session has no hub. The result gains a `scale` field.
- Requires `opraying/ui-hermes@0.1.2` and `opraying/ui-host@0.1.18`.

## 0.1.0

- First release: the Hermes engine extensions for opraying/caps, extracted
  from an app framework. Web API preludes are host-supplied (`CapsPreludes`).