# Changelog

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