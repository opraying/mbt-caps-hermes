///|
fn fs_cstr(s : String) -> Bytes {
  let raw = @utf8.encode(s)
  let out = FixedArray::make(raw.length() + 1, b'\x00')
  for i = 0; i < raw.length(); i = i + 1 {
    out[i] = raw[i]
  }
  Bytes::from_array(out)
}

///|
#borrow(path_b)
extern "C" fn c_session_test_mkdir(path_b : Bytes) -> Int32 = "caps_session_test_mkdir"

///|
#borrow(target_b, link_b)
extern "C" fn c_session_test_symlink(target_b : Bytes, link_b : Bytes) -> Int32 = "caps_session_test_symlink"

///|
#borrow(path_b, data_b)
extern "C" fn c_session_test_write_file(
  path_b : Bytes,
  data_b : Bytes,
  len : Int32,
) -> Int32 = "caps_session_test_write_file"

///|
#borrow(path_b)
extern "C" fn c_session_test_read_file(path_b : Bytes) -> Bytes = "caps_session_test_read_file"

///|
#borrow(path_b)
extern "C" fn c_session_test_rmdir_rf(path_b : Bytes) -> Int32 = "caps_session_test_rmdir_rf"

///|
test "fs_host canonicalization, .. escape rejection, and symlink jail enforcement" {
  // Lexical canonicalization & traversal rejection
  assert_eq(@caps_fs.canonicalize_session_fs_path(""), Ok(""))
  assert_eq(@caps_fs.canonicalize_session_fs_path("/"), Ok(""))
  assert_eq(@caps_fs.canonicalize_session_fs_path("./"), Ok(""))
  assert_eq(
    @caps_fs.canonicalize_session_fs_path("notes/./sub//a.txt"),
    Ok("notes/sub/a.txt"),
  )
  assert_true(@caps_fs.canonicalize_session_fs_path("..") is Err(_))
  assert_true(@caps_fs.canonicalize_session_fs_path("../secret.txt") is Err(_))
  assert_true(
    @caps_fs.canonicalize_session_fs_path("notes/../../secret.txt") is Err(_),
  )
  assert_true(
    @caps_fs.canonicalize_session_fs_path("notes/../other.txt") is Err(_),
  )
  assert_true(@caps_fs.canonicalize_session_fs_path("/etc/passwd") is Err(_))
  assert_true(
    @caps_fs.canonicalize_session_fs_path("C:\\Windows\\win.ini") is Err(_),
  )
  assert_true(@caps_fs.canonicalize_session_fs_path("~/secret") is Err(_))
  assert_true(@caps_fs.canonicalize_session_fs_path("bad\u0000.txt") is Err(_))

  // Real-disk symlink traversal rejection via SessionFsHost & GuestSession
  let root = "/tmp/caps_session_fs_jail_root"
  let outside = "/tmp/caps_session_fs_jail_outside"
  ignore(c_session_test_rmdir_rf(fs_cstr(root)))
  ignore(c_session_test_rmdir_rf(fs_cstr(outside)))
  assert_eq(c_session_test_mkdir(fs_cstr(root)), 0)
  assert_eq(c_session_test_mkdir(fs_cstr(outside)), 0)
  let secret_b = @utf8.encode("TOP_SECRET")
  assert_eq(
    c_session_test_write_file(
      fs_cstr(outside + "/secret.txt"),
      secret_b,
      secret_b.length(),
    ),
    0,
  )
  // Directory symlink escaping sandbox root + file symlink escaping sandbox root + dangling symlink
  assert_eq(
    c_session_test_symlink(fs_cstr(outside), fs_cstr(root + "/esc_dir")),
    0,
  )
  assert_eq(
    c_session_test_symlink(
      fs_cstr(outside + "/secret.txt"),
      fs_cstr(root + "/esc_file.txt"),
    ),
    0,
  )
  assert_eq(
    c_session_test_symlink(
      fs_cstr(outside + "/dangling.txt"),
      fs_cstr(root + "/dangling.txt"),
    ),
    0,
  )
  // Benign intra-sandbox symlink stays inside root
  assert_eq(c_session_test_mkdir(fs_cstr(root + "/safe")), 0)
  let ok_b = @utf8.encode("ok-inside")
  assert_eq(
    c_session_test_write_file(
      fs_cstr(root + "/safe/ok.txt"),
      ok_b,
      ok_b.length(),
    ),
    0,
  )
  assert_eq(
    c_session_test_symlink(
      fs_cstr(root + "/safe"),
      fs_cstr(root + "/safe_link"),
    ),
    0,
  )

  assert_true(
    @caps_fs.verify_session_fs_jail(root, "safe_link/ok.txt") is Ok(_),
  )
  assert_true(
    @caps_fs.verify_session_fs_jail(root, "esc_dir/secret.txt") is Err(_),
  )
  assert_true(@caps_fs.verify_session_fs_jail(root, "esc_file.txt") is Err(_))
  assert_true(@caps_fs.verify_session_fs_jail(root, "dangling.txt") is Err(_))

  let disk_ops : @caps_fs.FsDiskOps = {
    ensure_dir: fn(p) { c_session_test_mkdir(fs_cstr(p)) == 0 },
    read_all: fn(p) {
      let b = c_session_test_read_file(fs_cstr(p))
      if b.length() == 0 {
        Err("empty or missing")
      } else {
        Ok(b)
      }
    },
    read_at: None,
    write_all: fn(p, data) {
      if c_session_test_write_file(fs_cstr(p), data, data.length()) == 0 {
        Ok(())
      } else {
        Err("write failed")
      }
    },
    stat: fn(p) {
      let b = c_session_test_read_file(fs_cstr(p))
      if b.length() > 0 {
        Some((false, b.length().to_int64(), 0L))
      } else {
        None
      }
    },
    list: None,
    remove: fn(_, _) { Ok(()) },
    rename: fn(_, _) { Ok(()) },
  }
  let g = caps_boot([
    extension_of(
      @caps_fs.fs_cap_mount(fs_root=Some(root), fs_disk=Some(disk_ops)),
    ),
  ])
  let js_res = g.vm
    .runtime()
    .eval(
      "function mustThrow(fn, msg) { var ok = false; try { fn(); } catch (e) { ok = true; } if (!ok) throw Error(msg); }" +
      "if (__host.fs.readBytes('safe/ok.txt', 0, 64).byteLength !== 9) throw Error('safe read failed');" +
      "if (__host.fs.readBytes('safe_link/ok.txt', 0, 64).byteLength !== 9) throw Error('intra symlink failed');" +
      "mustThrow(function(){ __host.fs.readBytes('../outside/secret.txt', 0, 64); }, 'dotdot escape allowed');" +
      "mustThrow(function(){ __host.fs.readBytes('esc_dir/secret.txt', 0, 64); }, 'dir symlink escape allowed');" +
      "mustThrow(function(){ __host.fs.readBytes('esc_file.txt', 0, 64); }, 'file symlink escape allowed');" +
      "if (__host.fs.write('dangling.txt', 'pwn', 0) === 0) throw Error('dangling symlink write allowed');" +
      "if (__host.fs.mkdir('esc_dir/sub') === 0) throw Error('symlink mkdir allowed');" +
      "if (__host.fs.rename('safe/ok.txt', 'esc_dir/moved.txt') === 0) throw Error('symlink rename allowed');" +
      "if (__host.fs.remove('esc_file.txt', false) === 0) throw Error('symlink remove allowed');" +
      "'JAIL_OK';",
      source_url="test://fs-jail.js",
    ) catch {
      e => {
        g.close()
        ignore(c_session_test_rmdir_rf(fs_cstr(root)))
        ignore(c_session_test_rmdir_rf(fs_cstr(outside)))
        fail("eval failed: \{e}")
      }
    }
  let s = js_res.to_string_strict() catch { _ => "" }
  js_res.release() catch {
    _ => ()
  }
  g.close()
  ignore(c_session_test_rmdir_rf(fs_cstr(root)))
  ignore(c_session_test_rmdir_rf(fs_cstr(outside)))
  assert_eq(s, "JAIL_OK")
}
