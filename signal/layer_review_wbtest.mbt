///|
/// D1a review rev-1 R09: page-scoped layer declarations go with their page.
test "R09: remounting a page that declares a tooltip keeps the controller bounded" {
  let d = SceneDriver::new(Graph::new())
  let main = d.mount_layered_root(1UL).unwrap()
  let s = d.root_scope()
  let section = s.signal(1UL)
  let registered = Ref(0)
  for_each_in(s, main, () => [section.get()], (sc, k) => {
    let panel = NodeHandle::box(sc, d.scene(), 101UL)
    if k == 2UL {
      if d.tooltip(sc, 201UL, 101UL, (ts, m) => {
          m.append(NodeHandle::text(ts, d.scene(), 202UL, "help")) |> ignore
        }) {
        registered.val += 1
      }
    }
    panel
  })
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut first_scopes = -1
  for i in 1..<=100 {
    for key in [2UL, 1UL] {
      section.set(key)
      d.frame(shaper, viewport_w=400.0, viewport_h=300.0) |> ignore
    }
    let c = d.layer_ctl.unwrap()
    assert_eq(c.rows.length(), 0)
    if i == 1 {
      first_scopes = d.graph().live_scopes()
    }
    assert_eq(d.graph().live_scopes(), first_scopes)
  }
  assert_eq(registered.val, 100)
}
