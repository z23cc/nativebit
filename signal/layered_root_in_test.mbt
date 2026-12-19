///|
test "a layered root that replaced another survives the old owner's late disposal" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let s = d.root_scope()
  let old_owner = s.child()
  let old_main = d.mount_layered_root_in(old_owner, 1UL).unwrap()
  let old_built = Ref(0)
  assert_true(
    d.show_layer(old_owner.child(), () => true, @signal.LayerSpec::new(20UL), (
      _,
      _,
    ) => old_built.val += 1),
  )
  d.frame(shaper) |> ignore
  assert_eq(old_built.val, 1)
  let owner = s.child()
  let main = d.mount_layered_root_in(owner, 2UL).unwrap()
  assert_false(old_main.is_alive())
  // The old owner goes after the new root is mounted: its cleanup must leave the new one alone.
  old_owner.dispose()
  assert_true(d.root() is Some(r) && physical_equal(r, main))
  assert_true(main.is_alive())
  let built = Ref(0)
  assert_true(
    d.show_layer(owner.child(), () => true, @signal.LayerSpec::new(20UL), (_, _) => {
      built.val += 1
    }),
  )
  d.frame(shaper) |> ignore
  assert_eq(built.val, 1)
  // A scope inside the live stack or a disposed one cannot take the root.
  assert_true(d.mount_layered_root_in(main.scope().child(), 3UL) is None)
  assert_true(d.mount_layered_root_in(old_owner, 3UL) is None)
  assert_true(d.root() is Some(r) && physical_equal(r, main))
  owner.dispose()
  assert_true(d.root() is None)
  assert_false(
    d.show_layer(s.child(), () => true, @signal.LayerSpec::new(30UL), (_, _) => {
      ()
    }),
  )
}
