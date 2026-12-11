# opraying/caps-hermes — agent notes

- One package, `CapsHermes`. Depends on opraying/caps, opraying/ui-hermes and
  opraying/hermes only; no platform bindings (those are opraying/caps-native).
- Web API JavaScript is supplied by the host (`CapsPreludes`); keep it out
  of this repo. The only JS here is the generic `extension_of` glue
  (`js/cap_helpers.js`) and test fixtures (`js/test/`), shipped as bytecode
  (`CapsHermes/*_hbc*.mbt`): edit the JS, then run
  `./scripts/gen-prelude-hbc.sh`. Never evaluate JS source on the host side;
  lean Hermes slices have no parser (`ci.sh` runs the `lean:` tests on one).
- Global names use the `__host` prefix. No app or product names in
  identifiers, keys, env vars or fixtures.
- Run `./scripts/ci.sh` before publishing; publish to the local registry only.
