///|
test "popover rejects anonymous, foreign and disposed anchors without reserving its key" {
  let f = layered_fx()
  let other = layered_fx()
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => ())
  let foreign = other.ui.button(other.scope, other.root, 10UL, () => "Open", () => {
    ()
  })
  let anonymous = @signal.NodeHandle::box(f.scope, f.scene(), 0UL)
  assert_eq(anonymous.key(), 0UL)
  let owner = f.scope.child()
  let disposed = f.ui.button(owner, f.root, 11UL, () => "Gone", () => ())
  owner.dispose()
  fn declare_popover(anchor : @signal.NodeHandle) -> Bool {
    f.ui.popover(f.scope, 20UL, anchor, () => false, (_, _) => (), _ => ())
  }
  assert_false(declare_popover(anonymous))
  assert_false(declare_popover(foreign))
  assert_false(declare_popover(disposed))
  assert_true(declare_popover(opener))
}
