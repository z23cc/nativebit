///|
test "copy button waits for each clipboard receipt and resets when the text changes" {
  let f = fx()
  let source = f.scope.signal("First")
  let writes = []
  let receipts : Array[(@signal.ClipboardResult) -> Unit] = []
  f.driver.set_clipboard_writer(
    Some((text, done) => {
      writes.push(text)
      receipts.push(done)
    }),
  )
  let results = []
  let button = f.ui.copy_button(f.scope, f.root, 10UL, () => source.get(), on_result=r => {
    results.push(r)
  })
  f.frame()
  f.click(button)
  assert_eq(writes, ["First"])
  assert_eq(f.ax_of(button).label, "Copy")
  assert_eq(results, [])
  receipts[0](Done)
  assert_eq(f.ax_of(button).label, "Copied")
  assert_eq(results, [Done])
  source.set("Second")
  assert_eq(f.ax_of(button).label, "Copy")
  f.click(button)
  assert_eq(writes, ["First", "Second"])
  assert_eq(f.ax_of(button).label, "Copy")
  assert_eq(results, [Done])
  receipts[1](Denied)
  assert_eq(f.ax_of(button).label, "Copy failed")
  assert_eq(results, [Done, Denied])
}
