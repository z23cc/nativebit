///|
/// Where a folding row can stand in a page `outer` points wide.
priv enum FoldHost {
  /// A column of that width.
  Fixed(@engine.AlignItems)
  /// A column as wide as its content, held to that width in points or in percent.
  CapPt(@engine.AlignItems)
  CapPct(@engine.AlignItems)
  /// In a row, next to a box of 40 points.
  Beside
}

///|
fn fold_hosts() -> Array[FoldHost] {
  let out : Array[FoldHost] = [Beside]
  for align in ([Start, Center, End, Stretch] : Array[@engine.AlignItems]) {
    out.push(Fixed(align))
    out.push(CapPt(align))
    out.push(CapPct(align))
  }
  out
}

///|
fn Fx::fold_host(
  self : Fx,
  kind : FoldHost,
  width : () -> Float,
) -> @signal.NodeHandle {
  let outer = self.ui.surface(self.scope, self.root)
  let align = match kind {
    Fixed(a) | CapPt(a) | CapPct(a) => a
    Beside => Stretch
  }
  outer.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width())),
    direction: Column,
    align_items: align,
    flex_shrink: 0.0,
  })
  let host = self.ui.surface(self.scope, outer)
  let base = @engine.LayoutStyle::default()
  host.bind_layout(() => {
    ..(match kind {
      Fixed(_) => base.with_w(Pct(100.0))
      CapPt(_) => base.with_max_w(Pt(width()))
      CapPct(_) => base.with_max_w(Pct(100.0))
      Beside => base
    }),
    direction: if kind is Beside {
      Row
    } else {
      Column
    },
    align_items: align,
    flex_shrink: 0.0,
  })
  if kind is Beside {
    self.ui.surface(self.scope, host, layout={
      ..base.with_w(Pt(40.0)).with_h(Pt(10.0)),
      flex_shrink: 0.0,
    })
    |> ignore
  }
  host
}

///|
/// One folding widget keyed 100: how many of its items show whole, and its "more" button.
priv struct FoldCase {
  name : String
  total : Int32
  shown : () -> Int32
  more : UInt64
}

///|
fn Fx::rect_or_zero(self : Fx, key : UInt64) -> @nb.Rect {
  self
  .scene()
  .abs_rect(self.scene().find_unique_by_key(key))
  .unwrap_or(@nb.Rect::zero())
}

///|
/// How many of `keys` lie whole inside the node keyed `view`.
fn Fx::count_inside(self : Fx, view : UInt64, keys : Array[UInt64]) -> Int32 {
  let v = self.rect_or_zero(view)
  keys
  .filter(key => {
    let r = self.rect_or_zero(key)
    r.w > 0.0 && r.x >= v.x - 0.6 && r.x + r.w <= v.x + v.w + 0.6
  })
  .length()
}

///|
fn Fx::fold_case(
  self : Fx,
  index : Int32,
  host : @signal.NodeHandle,
) -> FoldCase {
  let part = @widgets.part_key
  match index {
    0 => {
      self.ui.toolbar(self.scope, host, 100UL, "Edit", [fold_items(6)])
      |> ignore
      {
        name: "toolbar",
        total: 6,
        shown: () => {
          self.count_inside(
            100UL,
            Array::makei(6, i => part(101UL + i.to_uint64(), 0x54424C53UL)),
          )
        },
        more: part(100UL, 0x54424D42UL),
      }
    }
    1 => {
      self.ui.breadcrumb(self.scope, host, 100UL, () => fold_path(6), _ => ())
      |> ignore
      let slots = part(100UL, 0x42435349UL)
      {
        name: "breadcrumb",
        // The first and the last part stay even where they do not fit.
        total: 6,
        shown: () => {
          Array::makei(6, i => part(slots, i.to_uint64() + 1UL))
          .filter(key => self.rect_or_zero(key).w > 0.0)
          .length()
        },
        more: part(100UL, 0x42434D42UL),
      }
    }
    _ => {
      self.ui.tab_strip(
        self.scope,
        host,
        100UL,
        "Files",
        () => {
          Array::makei(6, i => {
            @widgets.StripTab::new(i.to_uint64() + 1UL, "file\{i}.mbt")
          })
        },
        () => 1UL,
        _ => (),
        on_close=_ => (),
      )
      |> ignore
      let cells = part(100UL, 0x54534345UL)
      {
        name: "tab strip",
        total: 6,
        shown: () => {
          self.count_inside(
            part(100UL, 0x54535657UL),
            Array::makei(6, i => part(cells, i.to_uint64() + 1UL)),
          )
        },
        more: part(100UL, 0x54534D42UL),
      }
    }
  }
}

///|
fn sweep_widths(from : Int32, to : Int32, step : Int32) -> Array[Float] {
  let up = Array::makei((to - from) / step + 1, i => {
    Float::from_int(from + i * step)
  })
  let down = up.copy()
  down.rev_in_place()
  [..down, ..up]
}

///|
test "every folding row settles at every width of every host" {
  for index in 0..<3 {
    for kind in fold_hosts() {
      let f = layered_fx(w=900.0)
      let width = f.scope.signal((800.0 : Float))
      f.fold_case(index, f.fold_host(kind, () => width.get())) |> ignore
      f.settle_layout()
      for w in sweep_widths(40, 640, 5) {
        width.set(w)
        f.settle_layout()
      }
    }
  }
}

///|
test "at every width of every host each item shows or is in the More menu" {
  for index in 0..<3 {
    for kind in fold_hosts() {
      let f = layered_fx(w=900.0)
      let width = f.scope.signal((800.0 : Float))
      let c = f.fold_case(index, f.fold_host(kind, () => width.get()))
      let room = (w : Float) => if kind is Beside { w - 40.0 } else { w }
      f.settle_layout()
      assert_eq((c.shown)(), c.total)
      let mut folded = false
      for w in sweep_widths(150, 700, 11) {
        width.set(w)
        f.settle_layout()
        assert_true(f.key_rect(100UL).w <= room(w) + 0.6)
        let shown = (c.shown)()
        if shown < c.total {
          folded = true
          f.click_key(c.more)
          f.settle_layout()
          let listed = f.menu_rows().length()
          if shown + listed != c.total {
            fail(
              "\{c.name} at \{w}: \{shown} shown and \{listed} in More of \{c.total}",
            )
          }
          f.step_key(@engine.vk_escape)
          f.settle_layout()
        }
      }
      if !folded {
        fail("\{c.name} never folded")
      }
      width.set(800.0)
      f.settle_layout()
      assert_eq((c.shown)(), c.total)
    }
  }
}

///|
test "pagination fits every host and settles at every width" {
  for kind in fold_hosts() {
    let f = layered_fx(w=900.0)
    let width = f.scope.signal((800.0 : Float))
    let host = f.fold_host(kind, () => width.get())
    f.ui.pagination(f.scope, host, 100UL, "Pages", () => 6, () => 20, _ => ())
    |> ignore
    let compact = () => {
      f
      .scene()
      .find_unique_by_key(@widgets.part_key(100UL, 0x50475348UL))
      .is_present()
    }
    for w in sweep_widths(40, 640, 5) {
      width.set(w)
      f.settle_layout()
      assert_true(f.key_rect(100UL).w <= w + 0.6)
    }
    assert_false(compact())
    width.set(200.0)
    f.settle_layout()
    assert_true(compact())
  }
}

///|
test "a row without any width takes no press, focus or AX action" {
  for index in 0..<4 {
    let f = layered_fx(w=900.0)
    let hits = Ref(0)
    let hit = () => hits.val += 1
    let _ = f.ui.button(f.scope, f.root, 10UL, () => "Before", () => ())
    let width = f.scope.signal((800.0 : Float))
    let host = f.fold_host(Fixed(Stretch), () => width.get())
    match index {
      0 =>
        f.ui.toolbar(f.scope, host, 100UL, "Edit", [
          Array::makei(4, i => {
            @widgets.ToolbarItem::new(101UL + i.to_uint64(), "Button \{i}", hit)
          }),
        ])
        |> ignore
      1 =>
        f.ui.breadcrumb(f.scope, host, 100UL, () => fold_path(4), _ => hit())
        |> ignore
      2 =>
        f.ui.pagination(f.scope, host, 100UL, "Pages", () => 2, () => 5, _ => {
          hit()
        })
        |> ignore
      _ =>
        f.ui.tab_strip(
          f.scope,
          host,
          100UL,
          "Files",
          () => {
            Array::makei(4, i => {
              @widgets.StripTab::new(i.to_uint64() + 1UL, "file\{i}")
            })
          },
          () => 1UL,
          _ => hit(),
          on_close=_ => hit(),
        )
        |> ignore
    }
    let _ = f.ui.button(f.scope, f.root, 20UL, () => "After", () => ())
    f.settle_layout()
    let pressable = f
      .ax()
      .filter(r => {
        r.label != "Before" && r.label != "After" && r.flags.has_bit(ax_press)
      })
    assert_false(pressable.is_empty())
    width.set(0.0)
    f.settle_layout()
    for rec in f.ax() {
      assert_true(
        rec.label == "Before" ||
        rec.label == "After" ||
        !rec.flags.has_bit(ax_press),
      )
    }
    for rec in pressable {
      f.driver.push_ax_action_packed(1, rec.packed) |> ignore
    }
    assert_eq(hits.val, 0)
    f.focus_key(10UL)
    f.step_key(@engine.vk_tab)
    assert_true(f.on(20UL))
    width.set(800.0)
    f.settle_layout()
    f.ax() |> ignore
    f.driver.push_ax_action_packed(1, pressable.last().unwrap().packed)
    |> ignore
    if hits.val != 1 {
      fail("widget \{index}: \{pressable.last().unwrap().label} did not answer")
    }
  }
}

///|
fn Fx::focus_key(self : Fx, key : UInt64) -> Unit raise {
  assert_true(self.driver.focus_id(self.scene().find_unique_by_key(key)))
  self.frame()
}

///|
test "a bar as wide as its content shows what is in its middle" {
  for status in [false, true] {
    let f = layered_fx(w=900.0)
    let host = f.ui.surface(f.scope, f.root, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(700.0)),
      direction: Column,
      align_items: Start,
      flex_shrink: 0.0,
    })
    let build = (slots : @widgets.BarSlots) => {
      f.ui.button(f.scope, slots.start, 11UL, () => "A", () => ()) |> ignore
      f.ui.button(f.scope, slots.center, 12UL, () => "Document", () => ())
      |> ignore
      f.ui.button(f.scope, slots.end, 13UL, () => "Longer", () => ()) |> ignore
    }
    if status {
      f.ui.status_bar(f.scope, host, 100UL, build) |> ignore
    } else {
      f.ui.title_bar(f.scope, host, 100UL, build) |> ignore
    }
    f.settle_layout()
    let bar = f.key_rect(100UL)
    for key in [11UL, 12UL, 13UL] {
      let r = f.key_rect(key)
      assert_true(r.x >= bar.x && r.x + r.w <= bar.x + bar.w)
    }
  }
}
