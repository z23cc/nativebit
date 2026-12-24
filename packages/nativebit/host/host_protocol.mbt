///|
let event_ring_version : UInt32 = 1U

///|
let dispatch_ledger_version : UInt32 = 1U

///|
let wire_abi_version : UInt32 = 1U

///|
/// Protocol name, expected version and version reported by the linked host.
#derive(Eq, Debug)
pub suberror HostProtocolError {
  ProtocolMismatch(String, UInt32, UInt32)
}

///|
/// Validate the six fields in the order returned by host_protocol_versions().
pub fn check_host_protocol(
  versions : (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32),
) -> Unit raise HostProtocolError {
  fn check(
    name : String,
    expected : UInt32,
    actual : UInt32,
  ) -> Unit raise HostProtocolError {
    if expected != actual {
      raise ProtocolMismatch(name, expected, actual)
    }
  }

  let (frame, sidecar, events, ledger, ax, wire) = versions
  check("NBFP", @engine.frame_version, frame)
  check("NBEX", @engine.sidecar_version, sidecar)
  check("event ring", event_ring_version, events)
  check("dispatch ledger", dispatch_ledger_version, ledger)
  check("NBAX", nbax_version.to_uint(), ax)
  check("wire ABI", wire_abi_version, wire)
}

///|
pub fn check_nbax_v7(shell_caps : UInt32) -> Unit raise HostProtocolError {
  if (shell_caps & shell_cap_nbax_v7) == 0U {
    raise ProtocolMismatch("NBAX", nbax_version_v7.to_uint(), 0U)
  }
}
