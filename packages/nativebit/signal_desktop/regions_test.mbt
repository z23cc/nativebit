///|
test "material regions follow the frame, have eight slots and drop on disposal" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let seen = Map([])
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    window_port=(_, op, v, _) => {
      if op == 25 {
        if v[0] == 0 {
          seen.remove(v[13].to_int())
        } else {
          seen[v[13].to_int()] = (v[4], v[6], v[10], v[12])
        }
        true
      } else {
        false
      }
    },
  )
  defer group.finish()
  let host = one_text()
  assert_true(@signal.WorkbenchExt::new(host.driver()).install())
  group.turn(m => {
    let id = m.open(() => host, extended_packets=true)
    let d = host.driver()
    let root = d.root().unwrap()
    let sc = root.scope().child()
    let node = @signal.NodeHandle::box(
      sc,
      d.scene(),
      999,
      layout=@engine.LayoutStyle::default().with_w(Pt(120)).with_h(Pt(60)),
    )
    assert_true(
      node.append(@signal.NodeHandle::text(sc, d.scene(), 1000, "pill")),
    )
    assert_true(root.append(node))
    let read = () => {
      Some(@signal_desktop.WindowMaterial::{
        mac: Sidebar,
        windows: Mica,
        dark: false,
        surface: @nb.Color::rgb(1, 2, 3),
        region: None,
      })
    }
    assert_true(
      m.bind_material_region(id, node, read, radius=0.0 / 0.0)() is Unavailable,
    )
    let status = m.bind_material_region(id, node, read, radius=8)
    for _ in 0..<7 {
      ignore(m.bind_material_region(id, node, read))
    }
    assert_true(m.bind_material_region(id, node, read)() is Limit)
    group.step_all()
    assert_true(status() is Active)
    assert_eq(seen.length(), 8)
    assert_eq(seen[0].3, 8.0)
    assert_true(d.scene().set_node_zoom(node.id(), 1, -40, 0))
    group.step_all()
    assert_true(seen[0].2 < seen[0].1)
    let win = backend.window(id).unwrap()
    win.set_answer(Retry)
    assert_true(d.scene().set_node_zoom(node.id(), 1, -80, 0))
    group.step_all()
    assert_eq(seen[0].0, -40.0)
    sc.dispose()
    assert_eq(seen.length(), 0)
  })
}
