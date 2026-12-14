///|
/// Thin Hermes `__host.fs` extension backed by `opraying/caps/Fs` `CapMount`.
/// All VFS, path canonicalization, and OS symlink jail logic live in `opraying/caps/Fs`.

///|
pub using @caps_fs {
  type FsDiskOps,
  type SessionFsHost,
  canonicalize_session_fs_path,
  verify_session_fs_jail,
  fs_json_quote,
  fs_b64_encode,
}

///|
pub fn fs_extension(
  data_dir~ : String? = None,
  fs_root~ : String? = None,
  fs_disk~ : FsDiskOps? = None,
) -> @extension.EngineExtension {
  extension_of(@caps_fs.fs_cap_mount(data_dir~, fs_root~, fs_disk~))
}
