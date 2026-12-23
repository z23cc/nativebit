///|
test "progress clamps its ratio and exposes one passive progress bar with a whole percent" {
  let f = fx()
  let v = f.scope.signal((0.426 : Float))
  let bar = f.ui.progress(f.scope, f.root, 2UL, "Upload", () => v.get())
  let fill = f.scene().find_unique_by_key(@widgets.part_key(2UL, 0x46494C4CUL))
  f.frame()
  let rec = f.ax_of(bar)
  assert_eq((rec.role, rec.row_index), (29U, 4260))
  assert_eq((rec.label, rec.value), ("Upload", "43%"))
  assert_eq(rec.flags, ax_enabled | 16U)
  assert_eq(f.ax().length(), 2)
  let full = f.scene().abs_rect(bar.id()).unwrap().w
  let w = f.scene().abs_rect(fill).unwrap().w
  assert_true((w - full * 0.426).abs() < 0.5)
  v.set(2.0)
  f.frame()
  assert_eq(f.ax_of(bar).value, "100%")
  v.set(-1.0)
  f.frame()
  assert_eq(f.ax_of(bar).value, "0%")
  v.set((0.0 : Float) / (0.0 : Float))
  f.frame()
  assert_eq(f.ax_of(bar).value, "0%")
}
