// `pub using` re-exports a type but not its constructors under the re-exporting package, so
// `@win.Peer` no longer resolves. Every constructor stays reachable through its type,
// `@win.WindowRole::Peer`, or unqualified where the type is known. The aliases are the core
// types themselves, so values and errors cross between the two packages unchanged.

///|
pub fn type_qualified() -> (
  Array[@win.WindowRole],
  Array[@win.DomainPolicy],
  Array[@win.SurfaceStorageMode],
) {
  (
    [@win.WindowRole::Peer, @win.WindowRole::AuxiliaryNonactivating],
    [@win.DomainPolicy::MainShared, @win.DomainPolicy::NewIsolated],
    [@win.SurfaceStorageMode::Shared, @win.SurfaceStorageMode::Private],
  )
}

///|
pub fn type_directed() -> (
  Array[@win.WindowRole],
  Array[@win.DomainPolicy],
  Array[@win.SurfaceStorageMode],
) {
  ([Peer, AuxiliaryNonactivating], [MainShared, NewIsolated], [Shared, Private])
}

///|
pub fn host_error_type_qualified(e : @win.HostError) -> Int32 {
  match e {
    @win.HostError::AppInitFailed => 0
    @win.HostError::TargetInitFailed => 1
    @win.HostError::WindowInitFailed => 2
    @win.HostError::EventPollFailed => 3
    @win.HostError::CommandPending => 4
    @win.HostError::SavePngFailed => 5
    @win.HostError::DialogBeginFailed => 6
  }
}

///|
pub fn host_error_type_directed(e : @win.HostError) -> Int32 {
  match e {
    AppInitFailed => 0
    TargetInitFailed => 1
    WindowInitFailed => 2
    EventPollFailed => 3
    CommandPending => 4
    SavePngFailed => 5
    DialogBeginFailed => 6
  }
}

///|
/// A `platform/windows` constructor fills the core `WindowSpec`.
pub fn core_spec() -> @core.WindowSpec {
  {
    title_utf8: b"check",
    width_pt: 1,
    height_pt: 1,
    role: @win.WindowRole::Peer,
    domain_policy: @win.DomainPolicy::MainShared,
    owner_window_id: 0U,
  }
}

///|
/// Errors raised by core are caught with the `platform/windows` names.
pub fn catch_core_error() -> Int32 {
  try @core.AppContext::new() catch {
    @win.HostError::AppInitFailed => 0
    _ => 1
  } noraise {
    app => {
      app.destroy()
      2
    }
  }
}

///|
/// And the other way round: a `platform/windows` value is a core value.
pub fn same_types(
  role : @win.WindowRole,
  policy : @win.DomainPolicy,
  storage : @win.SurfaceStorageMode,
  error : @win.HostError,
) -> (
  @core.WindowRole,
  @core.DomainPolicy,
  @core.SurfaceStorageMode,
  @core.HostError,
) {
  (role, policy, storage, error)
}
