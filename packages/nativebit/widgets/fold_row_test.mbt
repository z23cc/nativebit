///|
fn fold_items(count : Int32) -> Array[@widgets.ToolbarItem] {
  Array::makei(count, i => {
    @widgets.ToolbarItem::new(101UL + i.to_uint64(), "Button \{i}", () => ())
  })
}

///|
fn fold_path(count : Int32) -> Array[@widgets.Choice] {
  Array::makei(count, i => {
    @widgets.Choice::new(i.to_uint64() + 1UL, "Folder \{i}")
  })
}

///|
/// Focus is on a control AX can see; what is folded away is not in the packet.
fn Fx::focus_is_visible(self : Fx) -> Bool raise {
  let id = self.focused()
  let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  id.is_present() && self.ax().iter().any(rec => rec.packed == pk)
}

///|
test "folding rows never outgrow a column of fixed width, however it aligns" {
  for align in ([Start, Center, End, Stretch] : Array[@engine.AlignItems]) {
    let f = layered_fx(w=900.0)
    let width = f.scope.signal((260.0 : Float))
    let host = f.ui.surface(f.scope, f.root)
    host.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_w(Pt(width.get())),
      direction: Column,
      align_items: align,
      flex_shrink: 0.0,
    })
    let _ = f.ui.toolbar(f.scope, host, 100UL, "Edit", [fold_items(6)])
    let _ = f.ui.breadcrumb(f.scope, host, 200UL, () => fold_path(6), _ => ())
    let _ = f.ui.pagination(f.scope, host, 300UL, "Pages", () => 6, () => 20, _ => {
      ()
    })
    let _ = f.ui.tab_strip(
      f.scope,
      host,
      400UL,
      "Files",
      () => {
        Array::makei(6, i => {
          @widgets.StripTab::new(i.to_uint64() + 1UL, "file\{i}.mbt")
        })
      },
      () => 1UL,
      _ => (),
    )
    let last_shows = () => {
      f.key_rect(@widgets.part_key(106UL, 0x54424C53UL)).w > 0.0
    }
    let compact = () => {
      f
      .scene()
      .find_unique_by_key(@widgets.part_key(300UL, 0x50475348UL))
      .is_present()
    }
    for w in ([260.0, 800.0, 260.0] : Array[Float]) {
      width.set(w)
      f.settle_layout()
      for key in [100UL, 200UL, 300UL, 400UL] {
        assert_true(f.key_rect(key).w <= w + 0.5)
      }
      assert_eq(last_shows(), w == 800.0)
      assert_eq(compact(), w == 260.0)
    }
  }
}

///|
test "a toolbar keeps one reachable Tab stop when the item last used is folded" {
  let f = layered_fx(w=900.0)
  let _ = f.ui.button(f.scope, f.root, 10UL, () => "Before", () => ())
  let (host, width) = f.resize_host(false)
  let _ = f.ui.toolbar(f.scope, host, 100UL, "Edit", [fold_items(6)])
  let _ = f.ui.button(f.scope, f.root, 20UL, () => "After", () => ())
  f.settle_layout()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_end)
  assert_true(f.on(106UL))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(20UL))
  width.set(260.0)
  f.settle_layout()
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_true(f.focus_is_visible())
  assert_false(f.on(10UL))
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_true(f.on(10UL))
  f.step_key(@engine.vk_tab)
  assert_true(f.focus_is_visible())
  assert_false(f.on(20UL))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(20UL))
}

///|
test "making room while the overflow menu is open leaves focus on a visible control" {
  for kind in 0..<3 {
    let f = layered_fx(w=900.0)
    let (host, width) = f.resize_host(false)
    let more = match kind {
      0 => {
        f.ui.toolbar(f.scope, host, 100UL, "Edit", [fold_items(6)]) |> ignore
        @widgets.part_key(100UL, 0x54424D42UL)
      }
      1 => {
        f.ui.breadcrumb(f.scope, host, 200UL, () => fold_path(6), _ => ())
        |> ignore
        @widgets.part_key(200UL, 0x42434D42UL)
      }
      _ => {
        f.ui.tab_strip(
          f.scope,
          host,
          400UL,
          "Files",
          () => {
            Array::makei(6, i => {
              @widgets.StripTab::new(i.to_uint64() + 1UL, "file\{i}.mbt")
            })
          },
          () => 1UL,
          _ => (),
        )
        |> ignore
        @widgets.part_key(400UL, 0x54534D42UL)
      }
    }
    width.set(260.0)
    f.settle_layout()
    f.click_key(more)
    f.settle_layout()
    assert_false(f.menu_rows().is_empty())
    width.set(800.0)
    f.settle_layout()
    assert_true(f.menu_rows().is_empty())
    assert_true(f.focus_is_visible())
  }
}
