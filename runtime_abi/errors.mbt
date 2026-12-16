///|
/// Error codes of the frozen ABI (contract §3). Every `nb_rt_*` returns either
/// a positive handle, `ok`, or one of these.
pub const OK : Int32 = 0

///|
/// The handle is stale, of the wrong kind, or crosses scopes.
pub const ERR_STALE_HANDLE : Int32 = -1

///|
/// A frame is in flight, or the write was refused (for example a submit
/// during `mount`).
pub const ERR_WRITE_GATE_CLOSED : Int32 = -2

///|
pub const ERR_INVALID_ARG : Int32 = -3

///|
/// A readable bind on a `writeOnly` pointer, or a secret bind on a readable
/// one.
pub const ERR_SECRET_BOUNDARY : Int32 = -4

///|
pub const ERR_CONTRACT_MISMATCH : Int32 = -5

///|
/// Forbidden re-entry into a lifecycle primitive or into the frame.
pub const ERR_REENTRANCY : Int32 = -6

///|
/// The ABI version this package implements.
pub const ABI_VERSION : Int32 = 1
