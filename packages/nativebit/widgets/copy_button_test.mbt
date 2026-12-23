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

///|
test "copy ignores stale labels but delivers receipts in arrival order until unmount" {
  let f = fx()
  let source = f.scope.signal("A")
  let receipts : Array[(@signal.ClipboardResult) -> Unit] = []
  f.driver.set_clipboard_writer(Some((_, done) => receipts.push(done)))
  let results = []
  let child = f.scope.child()
  let button = f.ui.copy_button(child, f.root, 10UL, () => source.get(), on_result=r => {
    results.push(r)
  })
  let after = f.ui.button(f.scope, f.root, 11UL, () => "Next", () => ())
  f.frame()
  f.click(button)
  source.set("B")
  f.frame()
  receipts[0](Done)
  assert_eq(f.ax_of(button).label, "Copy")
  assert_eq(results, [Done])

  f.click(button)
  f.click(button)
  receipts[2](Denied)
  assert_eq(f.ax_of(button).label, "Copy failed")
  receipts[1](Done)
  assert_eq(f.ax_of(button).label, "Copy failed")
  assert_eq(results, [Done, Denied, Done])

  f.click(button)
  assert_eq(f.ax_of(button).label, "Copy")
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(after))
  receipts[3](Done)
  assert_eq(f.ax_of(button).label, "Copy")
  assert_eq(results, [Done, Denied, Done, Done])

  f.click(button)
  child.dispose()
  receipts[4](Denied)
  assert_eq(results, [Done, Denied, Done, Done])
}

///|
test "disabling copy clears a completed result and invalidates an outstanding one" {
  let f = fx()
  let enabled = f.scope.signal(true)
  let receipts : Array[(@signal.ClipboardResult) -> Unit] = []
  f.driver.set_clipboard_writer(Some((_, done) => receipts.push(done)))
  let results = []
  let button = f.ui.copy_button(
    f.scope,
    f.root,
    10UL,
    () => "Text",
    enabled=() => enabled.get(),
    on_result=r => results.push(r),
  )
  f.frame()
  f.click(button)
  receipts[0](Done)
  assert_eq(f.ax_of(button).label, "Copied")
  enabled.set(false)
  assert_eq(f.ax_of(button).label, "Copy")
  enabled.set(true)
  assert_eq(f.ax_of(button).label, "Copy")

  f.click(button)
  enabled.set(false)
  f.frame()
  receipts[1](Denied)
  assert_eq(f.ax_of(button).label, "Copy")
  enabled.set(true)
  assert_eq(f.ax_of(button).label, "Copy")
  assert_eq(results, [Done, Denied])
}
