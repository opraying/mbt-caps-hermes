///|
/// Intl and Crypto/Db capability extensions backed by `opraying/caps` `CapMount`.

///|
fn intl_prelude_installer() -> (@HostSession.Session) -> Result[Unit, String] {
  fn(session : @HostSession.Session) -> Result[Unit, String] {
    session.install_lazy_global("__hostIntl", enumerable=false, call_rt => {
      let g = call_rt.global()
      defer release_val_quiet(g)
      let h = g.get("__host")
      defer release_val_quiet(h)
      h.get("intl")
    }) catch {
      e => return Err("install __hostIntl lazy global failed: \{e}")
    }
    Ok(())
  }
}

///|
pub fn intl_extension() -> @extension.EngineExtension {
  extension_of(
    @caps_intl.intl_cap_mount(),
    install_prelude=intl_prelude_installer(),
  )
}

///|
fn webcrypto_prelude_installer(
  prelude : Bytes?,
) -> ((@HostSession.Session) -> Result[Unit, String])? {
  prelude.map(fn(hbc) {
    fn(session : @HostSession.Session) -> Result[Unit, String] {
      try {
        session.install_lazy_global(
          "subtle",
          target_path="crypto",
          enumerable=true,
          call_rt => {
            @extension.ensure_lazy_hbc(
              call_rt, "__hostLazy_webcrypto", hbc, "host://cap-webcrypto.hbc",
            )
            let g = call_rt.global()
            defer release_val_quiet(g)
            let c = g.get("crypto")
            defer release_val_quiet(c)
            c.get("subtle")
          },
        )
        for name in ["SubtleCrypto", "CryptoKey", "Crypto"] {
          session.install_lazy_global(name, enumerable=false, call_rt => {
            @extension.ensure_lazy_hbc(
              call_rt, "__hostLazy_webcrypto", hbc, "host://cap-webcrypto.hbc",
            )
            let g = call_rt.global()
            defer release_val_quiet(g)
            g.get(name)
          })
        }
      } catch {
        e => return Err("install webcrypto lazy globals failed: \{e}")
      }
      Ok(())
    }
  })
}

///|
pub fn crypto_extension(
  sha256~ : ((Bytes) -> Bytes)? = None,
  random_bytes~ : ((Int32) -> Result[Bytes, String])? = None,
  crypto_driver~ : &@caps_crypto.CryptoDriver? = None,
  prelude~ : Bytes? = None,
) -> @extension.EngineExtension {
  extension_of(
    @caps_crypto.crypto_cap_mount(
      driver=crypto_driver,
      sha256~,
      random_bytes~,
    ),
    install_prelude?=webcrypto_prelude_installer(prelude),
  )
}

///|
pub fn db_extension(
  db_driver~ : &@caps_db.SqliteDriver? = None,
  data_dir~ : String? = None,
  fs_disk~ : @caps_fs.FsDiskOps? = None,
) -> @extension.EngineExtension {
  extension_of(
    @caps_db.db_cap_mount(
      driver=db_driver,
      data_dir~,
      ensure_dir=fs_disk.map(fn(ops) { fn(d) { ignore((ops.ensure_dir)(d)) } }),
    ),
  )
}
