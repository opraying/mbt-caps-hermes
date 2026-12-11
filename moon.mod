// Hermes engine extensions that serve opraying/caps capabilities to JS guests
// running on opraying/ui-hermes (`__host.*` services, lazy Web API globals).

name = "opraying/caps-hermes"

version = "0.3.0"

repository = "https://github.com/opraying/mbt-caps-hermes"

readme = "README.md"

license = "Apache-2.0"

keywords = [ "capabilities", "hermes", "javascript", "ui-hermes", "moonbit" ]

preferred_target = "native"

supported_targets = "native"

description = "Hermes engine extensions for opraying/caps: fs, db, crypto, intl, audio, clipboard, window, tray, hotkeys, app links, dialogs, notifications, drag and drop, storage, net and system info as __host.* services, with optional host-supplied Web API preludes."

import {
  "opraying/caps@0.3.0",
  "opraying/hermes@0.2.1",
  "opraying/host-value@0.2.0",
  "opraying/ui-hermes@0.1.4",
  "opraying/ui-host@0.1.22",
}
