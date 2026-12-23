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
/// Opt-in `NBAX` v2 handshake: the host must advertise `shell_cap_nbax_v2`.
pub fn check_nbax_v2(shell_caps : UInt32) -> Unit raise HostProtocolError {
  if (shell_caps & shell_cap_nbax_v2) == 0U {
    raise ProtocolMismatch(
      "NBAX",
      nbax_version_v2.to_uint(),
      nbax_version.to_uint(),
    )
  }
}

///|
pub fn check_nbax_v3(shell_caps : UInt32) -> Unit raise HostProtocolError {
  if (shell_caps & shell_cap_nbax_v3) == 0U {
    let available = if (shell_caps & shell_cap_nbax_v2) != 0U {
      nbax_version_v2
    } else {
      nbax_version
    }
    raise ProtocolMismatch(
      "NBAX",
      nbax_version_v3.to_uint(),
      available.to_uint(),
    )
  }
}

///|
pub fn check_nbax_v4(shell_caps : UInt32) -> Unit raise HostProtocolError {
  let required = shell_cap_nbax_v4 | shell_cap_nbax_v3 | shell_cap_nbax_v2
  if (shell_caps & required) != required {
    raise ProtocolMismatch(
      "NBAX",
      nbax_version_v4.to_uint(),
      nbax_available_version(shell_caps).to_uint(),
    )
  }
}

///|
pub fn check_nbax_v5(shell_caps : UInt32) -> Unit raise HostProtocolError {
  let required = shell_cap_nbax_v5 |
    shell_cap_nbax_v4 |
    shell_cap_nbax_v3 |
    shell_cap_nbax_v2
  if (shell_caps & required) != required {
    raise ProtocolMismatch(
      "NBAX",
      nbax_version_v5.to_uint(),
      nbax_available_version(shell_caps).to_uint(),
    )
  }
}

///|
pub fn check_nbax_v6(shell_caps : UInt32) -> Unit raise HostProtocolError {
  let required = shell_cap_nbax_v6 |
    shell_cap_nbax_v5 |
    shell_cap_nbax_v4 |
    shell_cap_nbax_v3 |
    shell_cap_nbax_v2
  if (shell_caps & required) != required {
    raise ProtocolMismatch(
      "NBAX",
      nbax_version_v6.to_uint(),
      nbax_available_version(shell_caps).to_uint(),
    )
  }
}

///|
/// Highest `NBAX` version the host advertises as a contiguous capability chain.
fn nbax_available_version(shell_caps : UInt32) -> UInt16 {
  if (shell_caps & shell_cap_nbax_v2) == 0U {
    nbax_version
  } else if (shell_caps & shell_cap_nbax_v3) == 0U {
    nbax_version_v2
  } else if (shell_caps & shell_cap_nbax_v4) == 0U {
    nbax_version_v3
  } else if (shell_caps & shell_cap_nbax_v5) == 0U {
    nbax_version_v4
  } else {
    nbax_version_v5
  }
}
