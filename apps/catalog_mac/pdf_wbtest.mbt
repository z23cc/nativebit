///|
extern "C" fn pause_for_pdf(us : UInt32) -> Int32 = "usleep"

///|
test "open a native exported document through the PDF worker and cancel a pending open" {
  let ctx = @mac.AppContext::new()
  defer ctx.destroy()
  let source = @pdf.PdfDocument::new(ctx.outlines())
  source
  .page(240, 120)
  .box(@nb.Rect::new(10, 10, 40, 30), @nb.Color::rgb(255, 0, 0))
  source.page(120, 320) |> ignore
  let bytes = source.finish().bytes
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400,
    viewport_h=300,
  )
  let scope = driver.root_scope()
  defer scope.dispose()
  driver.mount_root(10UL) |> ignore
  let port = @reader.desktop(driver)
  let shaper = @mac.MacosTextShaper::new(ctx)
  let cancelled = scope.child()
  let mut late = false
  port.load(cancelled, bytes, _ => late = true)
  cancelled.dispose()
  let mut count = 0
  port.load(scope, bytes, result => {
    let book = result.unwrap()
    count = book.count()
  })
  for i in 1..<=2000 {
    driver.set_frame_time(i.to_uint64() * 16UL)
    driver.frame(shaper) |> ignore
    if count > 0 {
      break
    }
    pause_for_pdf(1000U) |> ignore
  }
  assert_eq(count, 2)
  assert_false(late)
}
