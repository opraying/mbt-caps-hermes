# opraying/caps-hermes — agent notes

- One package, `CapsHermes`. Depends on opraying/caps, opraying/ui-hermes and
  opraying/hermes only; no platform bindings (those are opraying/caps-native).
- Web API JavaScript is supplied by the host (`CapsPreludes`); keep it out
  of this repo.
- Global names use the `__host` prefix. No app or product names in
  identifiers, keys, env vars or fixtures.
- Run `./scripts/ci.sh` before publishing; publish to the local registry only.
