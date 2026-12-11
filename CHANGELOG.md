# Changelog

## 0.1.1

- `window.info` reads the live window size and scale from the session's device hub (`ExtensionContext.device`), so it tracks resizes; it falls back to `viewport_size` / `scale` when the session has no hub. The result gains a `scale` field.
- Requires `opraying/ui-hermes@0.1.2` and `opraying/ui-host@0.1.18`.

## 0.1.0

- First release: the Hermes engine extensions for opraying/caps, extracted
  from an app framework. Web API preludes are host-supplied (`CapsPreludes`).