///|
/// Fills `buffer` with a module grid: `dark(x, y)` over `cols` by `rows`
/// modules, with `quiet` modules of background on every side. Modules
/// are whole device pixels, so the code stays sharp at any size.
fn paint_modules(
  buffer : @engine.PixelBuffer,
  cols : Int32,
  rows : Int32,
  quiet : Int32,
  dark : (Int32, Int32) -> Bool,
  fore : @nb.Color,
  back : @nb.Color,
) -> @engine.PixelBuffer {
  let w = buffer.width_px
  let h = buffer.height_px
  guard w > 0 && h > 0 else { return buffer }
  let cell_w = w / (cols + quiet * 2)
  let cell_h = h / (rows + quiet * 2)
  let cell = cell_w.min(cell_h)
  if cell < 1 {
    // Not one device pixel per module: the ground, never a cut code.
    for y in 0..<h {
      for x in 0..<w {
        buffer.set(x, y, back)
      }
    }
    return buffer
  }
  let ox = (w - cell * (cols + quiet * 2)) / 2
  let oy = (h - cell * (rows + quiet * 2)) / 2
  for y in 0..<h {
    for x in 0..<w {
      buffer.set(x, y, back)
    }
  }
  for my in 0..<rows {
    for mx in 0..<cols {
      if dark(mx, my) {
        for dy in 0..<cell {
          for dx in 0..<cell {
            buffer.set(
              ox + (mx + quiet) * cell + dx,
              oy + (my + quiet) * cell + dy,
              fore,
            )
          }
        }
      }
    }
  }
  buffer
}

///|
/// Bars over the whole height of the box, with ten modules of quiet
/// zone at each side. A box too narrow for one device pixel per module
/// shows the ground only.
fn paint_bars(
  buffer : @engine.PixelBuffer,
  bars : @codes.Bars,
  fore : @nb.Color,
  back : @nb.Color,
) -> @engine.PixelBuffer {
  let w = buffer.width_px
  let h = buffer.height_px
  guard w > 0 && h > 0 else { return buffer }
  for y in 0..<h {
    for x in 0..<w {
      buffer.set(x, y, back)
    }
  }
  let cell = w / (bars.length() + 20)
  guard cell >= 1 else { return buffer }
  let ox = (w - cell * (bars.length() + 20)) / 2
  for mx in 0..<bars.length() {
    if bars.at(mx) {
      for dx in 0..<cell {
        for y in 0..<h {
          buffer.set(ox + (mx + 10) * cell + dx, y, fore)
        }
      }
    }
  }
  buffer
}

///|
/// A QR code of `text`, drawn from its module grid at the drawn size.
/// `label` is what the screen reader says; the content is not read out.
/// Text that fits no version draws the background only. Modules are
/// dark on a light ground in every theme, because many readers do not
/// take an inverted code; `fore` and `back` replace the two colours,
/// and should keep that contrast.
pub fn Ui::qr_code(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
  label~ : String,
  fore? : @nb.Color,
  back? : @nb.Color,
  level~ : @codes.EcLevel = @codes.M,
  size_pt~ : Float = 152.0,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(size_pt)).with_h(Pt(size_pt)),
    flex_shrink: 0.0,
  })
  let code = sc.memo(() => {
    Some(@codes.qr_encode(text(), level)) catch {
      _ => None
    }
  })
  let fore = sc.memo(() => fore.unwrap_or(@nb.Color::rgb(0, 0, 0)))
  let back = sc.memo(() => back.unwrap_or(@nb.Color::rgb(255, 255, 255)))
  self.driver.bind_canvas(node, size => {
    let buffer = @engine.PixelBuffer::new(size.width_px(), size.height_px()).unwrap_or(
      @engine.PixelBuffer::new(1, 1).unwrap(),
    )
    match code.get() {
      Some(qr) =>
        paint_modules(
          buffer,
          qr.size(),
          qr.size(),
          4,
          (x, y) => qr.dark(x, y),
          fore.get(),
          back.get(),
        )
      None =>
        paint_modules(buffer, 1, 1, 0, (_, _) => false, fore.get(), back.get())
    }
  })
  if label != "" {
    self.driver.set_ax_role(node, Some(Image)) |> ignore
    self.driver.set_ax_label(node, label) |> ignore
  }
  node
}

///|
/// A bar code (`@codes.Bars` from `code128`, `ean13` or `upca`), drawn
/// as bars over the whole height of its box with a quiet zone of ten
/// modules at each side, as wide as its box. `label` is what the screen
/// reader says; the digits are not read out. Colours as in `qr_code`.
pub fn Ui::bar_code(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  bars : () -> @codes.Bars,
  label~ : String,
  fore? : @nb.Color,
  back? : @nb.Color,
  height_pt~ : Float = 64.0,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(height_pt)),
    flex_grow: 1.0,
    flex_shrink: 1.0,
  })
  let fore = sc.memo(() => fore.unwrap_or(@nb.Color::rgb(0, 0, 0)))
  let back = sc.memo(() => back.unwrap_or(@nb.Color::rgb(255, 255, 255)))
  self.driver.bind_canvas(node, size => {
    let shown = bars()
    let buffer = @engine.PixelBuffer::new(size.width_px(), size.height_px()).unwrap_or(
      @engine.PixelBuffer::new(1, 1).unwrap(),
    )
    paint_bars(buffer, shown, fore.get(), back.get())
  })
  if label != "" {
    self.driver.set_ax_role(node, Some(Image)) |> ignore
    self.driver.set_ax_label(node, label) |> ignore
  }
  node
}
