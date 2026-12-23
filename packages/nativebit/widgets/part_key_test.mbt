///|
test "no two parts of any two owners share a key" {
  // Neighbouring owners and neighbouring tags hold every XOR relation between small keys, among
  // them that of two letters in four, which is how the tags of this package differ.
  let seen : Map[UInt64, (UInt64, UInt64)] = Map([])
  for owner in 0UL..<256UL {
    for block in [0UL, 0x54424D00UL, 0x42434D53_00000000UL] {
      for tag in 0UL..<128UL {
        let key = @widgets.part_key(owner, block + tag)
        assert_true(key != 0UL)
        if seen.get(key) is Some((o, t)) {
          fail(
            "owner \{owner} tag \{block + tag} shares a key with owner \{o} tag \{t}",
          )
        }
        seen[key] = (owner, block + tag)
      }
    }
  }
}

///|
test "two folded toolbars with keys next to each other each keep their own More menu" {
  let f = layered_fx(w=900.0)
  let picked : Array[UInt64] = []
  let bar = (key : UInt64, from : UInt64) => {
    let host = f.ui.surface(f.scope, f.root, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(190.0)),
      direction: Column,
      flex_shrink: 0.0,
    })
    f.ui.toolbar(f.scope, host, key, "Edit", [
      Array::makei(6, i => {
        let id = from + i.to_uint64()
        @widgets.ToolbarItem::new(id, "Button \{id}", () => picked.push(id))
      }),
    ])
    |> ignore
  }
  bar(15UL, 101UL)
  bar(30UL, 201UL)
  f.settle_layout()
  assert_eq(f.scene().duplicate_key_count(), 0)
  for key, last in { 15UL: 106UL, 30UL: 206UL } {
    f.click_key(@widgets.part_key(key, 0x54424D42UL))
    f.settle_layout()
    assert_false(f.menu_rows().is_empty())
    f.step_key(@engine.vk_end)
    f.step_key(@engine.vk_return)
    assert_eq(picked.last(), Some(last))
  }
}
