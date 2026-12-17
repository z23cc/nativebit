///|
test "run masks the host NBAX v5 bit so the Elm runtime negotiates at most v4" {
  let host_caps = 0xFFFF_FFFFU
  assert_eq(run_shell_caps & @element.shell_cap_nbax_v5, 0U)
  assert_eq(@element.shell_cap_multi_window & @element.shell_cap_nbax_v5, 0U)
  for v2 in [false, true] {
    for v3 in [false, true] {
      for v4 in [false, true] {
        let seen = host_caps & (run_shell_caps | run_nbax_cap(v2, v3, v4))
        assert_eq(seen & @element.shell_cap_nbax_v5, 0U)
        assert_eq((seen & @element.shell_cap_nbax_v4) != 0U, v4)
        assert_eq((seen & @element.shell_cap_nbax_v3) != 0U, v3 || v4)
        assert_eq((seen & @element.shell_cap_nbax_v2) != 0U, v2 || v3 || v4)
      }
    }
  }
}
