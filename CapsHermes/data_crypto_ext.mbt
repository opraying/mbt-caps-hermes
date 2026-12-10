///|
/// Data, crypto (reusing `@caps_crypto.sha256_bytes`), intl, and clipboard cap installers.

///|
fn parse_intl_style(code : Int32) -> @caps_intl.DisplayNameStyle {
  if code == 1 {
    Short
  } else if code == 2 {
    Narrow
  } else {
    Long
  }
}

///|
fn parse_relative_unit_name(unit : String) -> @caps_intl.RelativeTimeUnit? {
  let u = unit.to_lower()
  if u == "year" || u == "years" {
    Some(Year)
  } else if u == "quarter" || u == "quarters" {
    Some(Quarter)
  } else if u == "month" || u == "months" {
    Some(Month)
  } else if u == "week" || u == "weeks" {
    Some(Week)
  } else if u == "day" || u == "days" {
    Some(Day)
  } else if u == "hour" || u == "hours" {
    Some(Hour)
  } else if u == "minute" || u == "minutes" {
    Some(Minute)
  } else if u == "second" || u == "seconds" {
    Some(Second)
  } else {
    None
  }
}

///|
fn split_unit_sep(s : String) -> Array[String] {
  if s == "" {
    return []
  }
  let out : Array[String] = []
  let cur = StringBuilder()
  for ch in s {
    if ch == '\u{001f}' {
      out.push(cur.to_string())
      cur.reset()
    } else {
      cur.write_char(ch)
    }
  }
  out.push(cur.to_string())
  out
}

///|
fn pack_db_input_blobs(
  args : Array[@HostSession.HostArg],
  start : Int32,
) -> Result[Bytes, String] {
  let blobs : Array[Bytes] = []
  let mut i = start
  while i < args.length() {
    match args[i] {
      Bytes(b) => {
        if b.length() > 1048576 {
          return Err("db blob exceeds 1MiB")
        }
        blobs.push(b)
      }
      _ => return Err("db blob parameter must be bytes")
    }
    i = i + 1
  }
  if blobs.length() == 0 {
    return Ok(b"")
  }
  let mut total = 0
  for b in blobs {
    total = total + 4 + b.length()
  }
  let arr : Array[Byte] = Array::make(total, b'\x00')
  let mut o = 0
  for b in blobs {
    let n = b.length()
    arr[o] = n.land(0xff).to_byte()
    arr[o + 1] = (n >> 8).land(0xff).to_byte()
    arr[o + 2] = (n >> 16).land(0xff).to_byte()
    arr[o + 3] = (n >> 24).land(0xff).to_byte()
    o = o + 4
    for j in 0..<n {
      arr[o + j] = b[j]
    }
    o = o + n
  }
  Ok(Bytes::from_array(arr[:]))
}

///|
fn get_intl_handle(
  handles : Map[Int32, SessionIntlHandle],
  args : Array[@HostSession.HostArg],
) -> Result[SessionIntlHandle, String] {
  match handles.get(arg_int(args, 0)) {
    Some(h) => Ok(h)
    None => Err("intl handle closed")
  }
}

///|
fn intl_plural_type(h : SessionIntlHandle) -> @caps_intl.PluralType {
  if h.type_ == 1 {
    Ordinal
  } else {
    Cardinal
  }
}

///|
pub fn intl_extension() -> @extension.EngineExtension {
  @extension.EngineExtension::new(
    "intl",
    install=fn(session, _ctx) { install_intl_cap(session) },
    install_prelude=Some(fn(session) {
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
    }),
  )
}

///|
fn install_intl_cap(session : @HostSession.Session) -> Result[Unit, String] {
  session.install_lazy_cap("intl", fn() {
    let intl_driver = @caps_intl.FallbackIntlDriver::new()
    let segmenter = @caps_intl.UnicodeSegmenterFallback::new()
    let intl_handles : Map[Int32, SessionIntlHandle] = Map([])
    let next_intl_id : Ref[Int32] = Ref(1)
    let svc = @HostSession.CapService::system(
      "intl",
      [
        "open", "close", "pluralSelect", "pluralSelectRange", "pluralCategories",
        "relativeFormat", "listFormat", "displayOf", "canonicalLocale", "pluralCategory",
        "segmentWords",
      ],
      fn(op, args, _ctx) {
        match op {
          "open" => {
            let _kind = arg_int(args, 0)
            let loc_raw = arg_str(args, 1)
            let locale = @caps_intl.parse_bcp47(
              if loc_raw == "" {
                "en"
              } else {
                loc_raw
              },
            ) catch {
              e => return Err("\{e}")
            }
            let type_ = arg_int(args, 2)
            let style = parse_intl_style(arg_int(args, 3))
            let numeric_always = arg_int(args, 4) != 0
            let id = next_intl_id.val
            next_intl_id.val += 1
            intl_handles.set(id, { locale, type_, style, numeric_always, })
            Ok(@HostSession.HostRet::Number(id.to_double()))
          }
          "close" => {
            intl_handles.remove(arg_int(args, 0))
            Ok(@HostSession.HostRet::Void)
          }
          "pluralSelect" => {
            let h = match get_intl_handle(intl_handles, args) {
              Ok(h) => h
              Err(e) => return Err(e)
            }
            let cat = intl_driver.select_plural(
              h.locale,
              intl_plural_type(h),
              arg_num(args, 1),
            ) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Str(cat.as_str()))
          }
          "pluralSelectRange" => {
            let h = match get_intl_handle(intl_handles, args) {
              Ok(h) => h
              Err(e) => return Err(e)
            }
            let cat = intl_driver.select_plural_range(
              h.locale,
              intl_plural_type(h),
              arg_num(args, 1),
              arg_num(args, 2),
            ) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Str(cat.as_str()))
          }
          "pluralCategories" => {
            let h = match get_intl_handle(intl_handles, args) {
              Ok(h) => h
              Err(e) => return Err(e)
            }
            let cats = intl_driver.plural_categories(
              h.locale,
              intl_plural_type(h),
            ) catch {
              e => return Err("\{e}")
            }
            Ok(
              @HostSession.HostRet::Str(
                cats.map(fn(c) { c.as_str() }).join(","),
              ),
            )
          }
          "relativeFormat" => {
            let h = match get_intl_handle(intl_handles, args) {
              Ok(h) => h
              Err(e) => return Err(e)
            }
            let unit = match parse_relative_unit_name(arg_str(args, 2)) {
              Some(u) => u
              None => return Err("unsupported relative unit")
            }
            let txt = intl_driver.format_relative_time(
              h.locale,
              { style: h.style, numeric_always: h.numeric_always, },
              arg_num(args, 1),
              unit,
            ) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Str(txt))
          }
          "listFormat" => {
            let h = match get_intl_handle(intl_handles, args) {
              Ok(h) => h
              Err(e) => return Err(e)
            }
            let lt : @caps_intl.ListFormatType = if h.type_ == 1 {
              Disjunction
            } else if h.type_ == 2 {
              Unit
            } else {
              Conjunction
            }
            let txt = intl_driver.format_list(
              h.locale,
              { list_type: lt, style: h.style, },
              split_unit_sep(arg_str(args, 1)),
            ) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Str(txt))
          }
          "displayOf" => {
            let h = match get_intl_handle(intl_handles, args) {
              Ok(h) => h
              Err(e) => return Err(e)
            }
            let dk : @caps_intl.DisplayNameKind = match arg_int(args, 1) {
              1 => Region
              2 => Script
              3 => Currency
              4 => Calendar
              5 => DateTimeField
              _ => Language
            }
            let res = intl_driver.display_name(
              h.locale,
              { kind: dk, style: h.style, fallback_none: false, },
              arg_str(args, 2),
            ) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Str(res.unwrap_or("")))
          }
          "canonicalLocale" => {
            let loc = @caps_intl.parse_bcp47(arg_str(args, 0)) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Str(loc.raw))
          }
          "pluralCategory" => {
            let loc = @caps_intl.parse_bcp47(arg_str(args, 0)) catch {
              e => return Err("\{e}")
            }
            let cat = intl_driver.select_plural(loc, Cardinal, arg_num(args, 1)) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Str(cat.as_str()))
          }
          "segmentWords" => {
            let loc = @caps_intl.parse_bcp47(arg_str(args, 0)) catch {
              e => return Err("\{e}")
            }
            let bounds = segmenter.boundaries(Word, loc, arg_str(args, 1)) catch {
              e => return Err("\{e}")
            }
            Ok(@HostSession.HostRet::Int(bounds.length()))
          }
          _ => Err("unknown intl op: \{op}")
        }
      },
    )
    (svc, None)
  }) catch {
    e => return Err("install intl cap failed: \{e}")
  }
  Ok(())
}

///|
pub fn crypto_extension(
  sha256~ : ((Bytes) -> Bytes)? = None,
  random_bytes~ : ((Int32) -> Result[Bytes, String])? = None,
  crypto_driver~ : &@caps_crypto.CryptoDriver? = None,
  prelude~ : Bytes? = None,
) -> @extension.EngineExtension {
  let crypto_box : Ref[@caps_crypto.CryptoSession?] = { val: None, }
  let reset_keys = fn() { if crypto_box.val is Some(cs) { cs.clear_keys() } }
  @extension.EngineExtension::new(
    "crypto",
    install=fn(session, _ctx) {
      install_crypto_cap(
        session, sha256, random_bytes, crypto_driver, crypto_box,
      )
    },
    install_prelude=prelude.map(fn(hbc) {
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
    }),
    on_reload=reset_keys,
    on_destroy=reset_keys,
  )
}

///|
fn create_crypto_session(
  crypto_driver : &@caps_crypto.CryptoDriver?,
  random_bytes : ((Int32) -> Result[Bytes, String])?,
) -> @caps_crypto.CryptoSession {
  match crypto_driver {
    Some(cd) => @caps_crypto.CryptoSession::new_dyn(cd)
    None =>
      match random_bytes {
        Some(rb) =>
          @caps_crypto.CryptoSession::new_dyn(ConfigRandomCryptoDriver::{ rb, })
        None => @caps_crypto.CryptoSession::new_memory()
      }
  }
}

///|
fn ensure_crypto_session(
  crypto_box : Ref[@caps_crypto.CryptoSession?],
  crypto_driver : &@caps_crypto.CryptoDriver?,
  random_bytes : ((Int32) -> Result[Bytes, String])?,
) -> @caps_crypto.CryptoSession {
  match crypto_box.val {
    Some(cs) => cs
    None => {
      let cs = create_crypto_session(crypto_driver, random_bytes)
      crypto_box.val = Some(cs)
      cs
    }
  }
}

///|
fn install_crypto_cap(
  session : @HostSession.Session,
  sha256 : ((Bytes) -> Bytes)?,
  random_bytes : ((Int32) -> Result[Bytes, String])?,
  crypto_driver : &@caps_crypto.CryptoDriver?,
  crypto_box : Ref[@caps_crypto.CryptoSession?],
) -> Result[Unit, String] {
  let sha256_impl = match sha256 {
    Some(f) => f
    None => @caps_crypto.sha256_bytes
  }
  let rng_ctr : Ref[UInt64] = Ref(1UL)
  let crypto_last_err : Ref[String] = { val: "", }
  let crypto_last_meta : Ref[String] = { val: "", }
  session.install_lazy_cap("crypto", fn() {
    let crypto_session = ensure_crypto_session(
      crypto_box, crypto_driver, random_bytes,
    )
    let svc = @HostSession.CapService::system(
      "crypto",
      [
        "sha256Hex", "randomBytes", "getRandomValues", "randomUUID", "dispatch",
        "lastError", "lastMetaJson", "resetSession",
      ],
      fn(op, args, _ctx) {
        let arg_bytes = fn(idx : Int32) -> Bytes {
          match args.get(idx) {
            Some(@HostSession.HostArg::Bytes(b)) => b
            _ => b""
          }
        }
        match op {
          "sha256Hex" => {
            let input = match args.get(0) {
              Some(Bytes(b)) => b
              Some(Str(s)) => @utf8.encode(s)
              _ => b""
            }
            Ok(
              @HostSession.HostRet::Str(bytes_to_hex_lower(sha256_impl(input))),
            )
          }
          "randomBytes" => {
            let n = arg_int(args, 0)
            let len = if n < 0 { 0 } else if n > 65536 { 65536 } else { n }
            match crypto_driver {
              Some(_) =>
                Ok(
                  @HostSession.HostRet::Bytes(
                    crypto_session.get_random_values(len),
                  ),
                ) catch {
                  err => Err("\{err}")
                }
              None =>
                match random_bytes {
                  Some(f) =>
                    match f(len) {
                      Ok(b) => Ok(@HostSession.HostRet::Bytes(b))
                      Err(e) => Err(e)
                    }
                  None => {
                    let seed = sha256_impl(@utf8.encode("\{rng_ctr.val}"))
                    rng_ctr.val += 1UL
                    let out = Bytes::makei(len, fn(i) {
                      seed[i % seed.length()]
                    })
                    Ok(@HostSession.HostRet::Bytes(out))
                  }
                }
            }
          }
          "lastError" => Ok(@HostSession.HostRet::Str(crypto_last_err.val))
          "lastMetaJson" => Ok(@HostSession.HostRet::Str(crypto_last_meta.val))
          "resetSession" => {
            crypto_session.clear_keys()
            crypto_last_err.val = ""
            crypto_last_meta.val = ""
            Ok(@HostSession.HostRet::Void)
          }
          "getRandomValues" => {
            let len = arg_int(args, 0)
            try {
              let out = crypto_session.get_random_values(len)
              crypto_last_err.val = ""
              crypto_last_meta.val = ""
              Ok(@HostSession.HostRet::Bytes(out))
            } catch {
              err => {
                crypto_last_err.val = "\{err}"
                crypto_last_meta.val = ""
                Err("\{err}")
              }
            }
          }
          "randomUUID" =>
            try {
              let u = crypto_session.random_uuid()
              crypto_last_err.val = ""
              crypto_last_meta.val = ""
              Ok(@HostSession.HostRet::Str(u))
            } catch {
              err => {
                crypto_last_err.val = "\{err}"
                crypto_last_meta.val = ""
                Err("\{err}")
              }
            }
          "dispatch" => {
            let req_json = arg_str(args, 0)
            let data = arg_bytes(1)
            let extra = arg_bytes(2)
            try {
              let (meta, out) = crypto_session.dispatch(req_json, data, extra)
              crypto_last_err.val = ""
              crypto_last_meta.val = meta
              Ok(@HostSession.HostRet::Bytes(out))
            } catch {
              err => {
                crypto_last_err.val = "\{err}"
                crypto_last_meta.val = ""
                Err("\{err}")
              }
            }
          }
          _ => Err("unknown crypto op: \{op}")
        }
      },
    )
    (svc, Some(fn() { crypto_session.clear_keys() }))
  }) catch {
    e => return Err("install crypto cap failed: \{e}")
  }
  Ok(())
}

///|
pub fn db_extension(
  db_driver~ : &@caps_db.SqliteDriver? = None,
  data_dir~ : String? = None,
  fs_disk~ : @caps_fs.FsDiskOps? = None,
) -> @extension.EngineExtension {
  let db_box : Ref[@caps_db.DbSessionHost?] = { val: None, }
  @extension.EngineExtension::new(
    "db",
    install=fn(session, _ctx) {
      install_db_cap(session, db_driver, data_dir, fs_disk, db_box)
    },
    has_pending_io=fn() {
      match db_box.val {
        Some(db) => db.ready()
        None => false
      }
    },
    on_destroy=fn() { if db_box.val is Some(db) { db.close_all() } },
  )
}

///|
fn create_db_host(
  db_driver : &@caps_db.SqliteDriver?,
  data_dir : String?,
  fs_disk : @caps_fs.FsDiskOps?,
) -> @caps_db.DbSessionHost {
  let effective_driver : &@caps_db.SqliteDriver = match db_driver {
    Some(d) => d
    None => @caps_db.MemorySqliteDriver::new()
  }
  let ensure_dir_hook : ((String) -> Unit)? = match fs_disk {
    Some(ops) => Some(fn(d) { ignore((ops.ensure_dir)(d)) })
    None => None
  }
  let db_host = @caps_db.DbSessionHost::new(
    effective_driver,
    dir=data_dir,
    ensure_dir=ensure_dir_hook,
  )
  db_host
}

///|
fn ensure_db_host(
  db_box : Ref[@caps_db.DbSessionHost?],
  db_driver : &@caps_db.SqliteDriver?,
  data_dir : String?,
  fs_disk : @caps_fs.FsDiskOps?,
) -> @caps_db.DbSessionHost {
  match db_box.val {
    Some(db) => db
    None => {
      let db = create_db_host(db_driver, data_dir, fs_disk)
      db_box.val = Some(db)
      db
    }
  }
}

///|
fn install_db_cap(
  session : @HostSession.Session,
  db_driver : &@caps_db.SqliteDriver?,
  data_dir : String?,
  fs_disk : @caps_fs.FsDiskOps?,
  db_box : Ref[@caps_db.DbSessionHost?],
) -> Result[Unit, String] {
  session.install_lazy_cap("db", fn() {
    let db_host = ensure_db_host(db_box, db_driver, data_dir, fs_disk)
    let svc = @HostSession.CapService::system(
      "db",
      [
        "setKey", "open", "close", "exec", "query", "lastError", "cursorOpen", "cursorNext",
        "cursorClose", "takeBlobBytes", "submit", "poll", "cancel", "completionWake",
      ],
      fn(op, args, _ctx) {
        let h = arg_num(args, 0).to_int()
        match op {
          "setKey" => {
            db_host.set_key(arg_str(args, 0))
            Ok(@HostSession.HostRet::Void)
          }
          "open" =>
            Ok(
              @HostSession.HostRet::Number(
                db_host.open(arg_str(args, 0)).to_double(),
              ),
            )
          "close" => {
            db_host.close(h)
            Ok(@HostSession.HostRet::Void)
          }
          "exec" =>
            Ok(
              @HostSession.HostRet::Number(
                db_host.exec(h, arg_str(args, 1)).to_double(),
              ),
            )
          "query" =>
            match pack_db_input_blobs(args, 3) {
              Err(e) => Err(e)
              Ok(blobs) =>
                Ok(
                  @HostSession.HostRet::Str(
                    db_host.query_with_blobs(
                      h,
                      arg_str(args, 1),
                      arg_str(args, 2),
                      blobs,
                    ),
                  ),
                )
            }
          "lastError" => Ok(@HostSession.HostRet::Str(db_host.last_error(h)))
          "cursorOpen" =>
            match pack_db_input_blobs(args, 3) {
              Err(e) => Err(e)
              Ok(blobs) =>
                Ok(
                  @HostSession.HostRet::Number(
                    db_host
                    .cursor_open_with_blobs(
                      h,
                      arg_str(args, 1),
                      arg_str(args, 2),
                      blobs,
                    )
                    .to_double(),
                  ),
                )
            }
          "cursorNext" => Ok(@HostSession.HostRet::Str(db_host.cursor_next(h)))
          "cursorClose" => {
            db_host.cursor_close(h)
            Ok(@HostSession.HostRet::Void)
          }
          "takeBlobBytes" =>
            match db_host.take_blob_bytes(h, arg_num(args, 1).to_int()) {
              Some(b) => Ok(@HostSession.HostRet::ExternalBytes(b))
              None => Err("db result blob transfer failed")
            }
          "submit" =>
            match pack_db_input_blobs(args, 5) {
              Err(e) => Err(e)
              Ok(blobs) =>
                Ok(
                  @HostSession.HostRet::Number(
                    db_host
                    .submit(
                      h,
                      arg_num(args, 1).to_int(),
                      arg_num(args, 2).to_int(),
                      arg_str(args, 3),
                      arg_str(args, 4),
                      blobs~,
                    )
                    .to_double(),
                  ),
                )
            }
          "poll" =>
            match db_host.poll() {
              Some(pkt) => Ok(@HostSession.HostRet::ExternalBytes(pkt))
              None => Ok(@HostSession.HostRet::Undef)
            }
          "cancel" => Ok(@HostSession.HostRet::Bool(db_host.cancel(h)))
          "completionWake" =>
            Ok(@HostSession.HostRet::Bool(db_host.completion_driven()))
          _ => Err("unknown db op: \{op}")
        }
      },
    )
    (svc, None)
  }) catch {
    e => return Err("install db cap failed: \{e}")
  }
  Ok(())
}
