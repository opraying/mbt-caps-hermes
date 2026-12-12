# Changelog

## [0.4.4] - 2026-12-12

_Changes since `bccd54a74edbf51cfd463b568d62a757bd63ddad`_

### Bug Fixes

- fix(package): ship only packages and standard docs (#2) (`5763a88`)

## [0.4.3] - 2026-12-12

_Milestone m0: pin-update._

## [0.4.2] - 2026-12-12

_Milestone m0: pin-update._

## [0.4.1] - 2026-12-12

_Milestone m0: pin-update, unpublished._

## 0.4.1

- `extension_of` no longer generates and evaluates JS source per table when
  `__host.<ns>` materializes (lean Hermes slices, `HERMES_LEAN=1`, have no
  JS parser and failed there). The generic glue is one static prelude,
  `js/cap_helpers.js`, shipped as Hermes bytecode (`cap_helpers_hbc`) and
  evaluated once per runtime; `extension_of` calls
  `__hostCapHelpers.setup(ns, specJson)` with the table's structured-argument
  indexes and `on<Channel>Event` helpers. Guest-visible behavior is unchanged
  (object arguments stringified, helpers chain onto `__hostEvent`, return the
  unsubscribe function).
- `scripts/gen-prelude-hbc.sh` regenerates the bytecode; `--check` and a
  `lean:` test on the lean kit run in `ci.sh`.
- Requires `opraying/ui-hermes@0.1.5` (engine prelude as bytecode).

## 0.4.0

- `CapTable` moved from `opraying/host-value` to `opraying/caps` (caps 0.4.0):
  the `@cap_table` imports now resolve to `opraying/caps/CapTable`, and the
  direct `opraying/host-value` dependency is dropped (HostValue types arrive
  via `opraying/hermes` `HostSession` and `opraying/caps`).
- Requires `opraying/caps@0.4.0`.

## 0.3.0

- `app_links_extension(DeepLinkHost)` is `extension_of` over the caps
  `app_links_cap_mount` (hand-written glue and the `DEEP_LINK_CHANNEL` const
  removed; the channel const lives in `opraying/caps/AppLinks`). New
  `__host.appLinks.onDeepLinkEvent(cb)` helper (one call per URL, returns the
  unsubscribe function). The `deep_link` `__hostEvent` payload is now a JSON
  array of `{"url": ...}` like every `extension_of` channel (it was one
  object per call). Unchanged: `appUrl()` / hidden `pollEvents()`, the launch
  URL and URLs opened before the guest listens reach its first listener, a
  reload keeps the URLs opened meanwhile, destroy detaches from the
  `DeepLinkHost`.
- `extension_of` creates the host at install for an `eager` `CapMount`.
- `__host.hotkeys`: hotkey ids are namespaced per session at the driver
  (`s<n>:<id>`, caps 0.3.0), so `unregisterAll` and a reload remove only the
  session's own hotkeys; guests and events keep their ids.
- Requires `opraying/caps@0.3.0`.

## 0.2.0

- `extension_of(CapMount[H]) -> EngineExtension`: generic Hermes mounting of an
  `opraying/caps` `CapMount`. Lazy host on the first read of `__host.<ns>`;
  ops checked against the table's descriptors (`Err` -> JS exception
  `"<code>: <message>"`); a setup script JSON-stringifies object arguments of
  structured parameters and adds `__host.<ns>.on<Channel>Event(cb)` (per-payload
  callback over `__hostEvent`, returns the unsubscribe function, chains onto a
  listener already installed); per-frame pump with events emitted on the
  session's host-event router, bounded by `EventSpec::buffer` (`State`
  channels keep the latest); a channel's `poll_op` returns the router backlog
  then the host's events; reload applies the mount's `ReloadPolicy` and keeps
  undelivered events only for `survives_reload` channels; destroy closes the
  host.
- `tray_extension` and `hotkeys_extension` are `extension_of` over the caps
  `tray_cap_mount` / `hotkeys_cap_mount` (hand-written glue removed). Tray:
  tray ids are namespaced per session at the driver (`s<n>:<id>`), so two
  sessions no longer collide and `destroyAll` / reload remove only the
  session's own trays; `setMenu` also accepts the menu array itself;
  arguments are type-checked (`bad_args` exceptions). Errors now carry the
  `HostErrorCode` prefix (`not_found: tray not found: t1`).
- Requires `opraying/caps@0.2.0` and `opraying/host-value@0.2.0`.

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



