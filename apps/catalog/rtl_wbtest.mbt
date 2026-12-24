///|
fn direction_tree(page : Page) -> (@signal.SceneDriver, @signal.NodeHandle) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=960,
    viewport_h=6000,
  )
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(960)).with_h(Pt(6000)),
    )
    .unwrap()
  let sc = root.scope()
  driver.bind_direction(sc, () => Rtl)
  let demo : Demo = {
    web: None,
    spelling: sample_spelling,
    ui: @widgets.Ui::new(driver, sc),
    uuid: () => None,
    video: { base: Desktop("/"), open: (_, _, _) => None, },
    open: if page.slug == "labels" {
      "rtl"
    } else {
      ""
    },
    window_keys: Ref(() => []),
  }
  (page.build)(demo, sc, root)
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  (driver, root)
}

///|
test "every page keeps interactive children inside their parents and mirrors reading order" {
  let problems : Array[String] = []
  let mut controls = 0
  let mut pairs = 0
  for page in pages() {
    let (driver, root) = direction_tree(page)
    let scene = driver.scene()
    let name = page.slug
    let ax = @host.decode_nbax_v7(driver.encode_ax_packet_v7(1U).unwrap()).unwrap()
    assert_false(ax.tree_truncated)
    let buttons = Map([])
    let columns = Map([])
    let packed = (id : @engine.StableId) => {
      (id.gen.to_uint64() << 32) | id.idx.to_uint64()
    }
    for n in ax.nodes {
      if n.extension is Span(cell, _) {
        columns[n.packed_id] = cell.column
      }
      if (n.flags & (@host.ax_node_flag_press | @host.ax_node_flag_focusable)) !=
        0U {
        buttons[n.packed_id] = true
      }
    }
    // Walk in logical order. Nested wrappers participate if any descendant
    // is interactive. Layout coordinates exclude any ancestor's scroll offset.
    fn visit(id : @engine.StableId) -> Bool {
      if driver.is_hidden(id) {
        return false
      }
      let p = scene.layout_rect(id).unwrap()
      let (sx, sy) = scene.scroll_limits(id)
      let mut prev : @engine.LayoutRect? = None
      let mut any = false
      let children = scene.children_ids(id)
      // Frozen cells paint last. AX column indices carry their logical order.
      if children.length() > 1 &&
        children.iter().all(child => columns.contains(packed(child))) {
        children.sort_by((x, y) => {
          columns[packed(x)].compare(columns[packed(y)])
        })
      }
      for child in children {
        let nested = visit(child)
        let live = (
            scene.control_flags_of(child) &
            (@engine.ctrl_focusable | @engine.ctrl_disabled)
          ) !=
          0U ||
          buttons.contains(packed(child))
        if !nested && (!live || driver.is_hidden(child)) {
          continue
        }
        any = true
        let here = scene.layout_rect(child).unwrap()
        if live {
          controls += 1
          if here.x < -0.5 ||
            here.y < -0.5 ||
            here.x + here.w > p.w + Float::from_double(sx) + 0.5 ||
            here.y + here.h > p.h + Float::from_double(sy) + 0.5 {
            problems.push(
              "\{name} outside \{id.idx}->\{child.idx} in \{p.w}×\{p.h} at \{here.x},\{here.y},\{here.w},\{here.h}",
            )
          }
        }
        if prev is Some(old) &&
          old.w > 0 &&
          here.w > 0 &&
          old.y + old.h > here.y &&
          here.y + here.h > old.y &&
          (old.x + old.w <= here.x + 0.1 || here.x + here.w <= old.x + 0.1) {
          let rtl = driver.direction_at(id) is Rtl
          if rtl {
            pairs += 1
          }
          if (old.x > here.x) != rtl {
            problems.push(
              "\{name} reading order \{id.idx}->\{child.idx} from \{old.x} to \{here.x}",
            )
          }
        }
        prev = Some(here)
      }
      any
    }
    visit(root.id()) |> ignore
    root.scope().dispose()
  }
  assert_true(controls > 100 && pairs > 30)
  assert_true(problems.is_empty(), msg=problems.join("\n"))
}
