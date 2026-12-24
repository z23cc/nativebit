///|
/// A three-page provider with identical geometry for the raster and the text.
fn pdf_example(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  d.section(sc, page, "PDF", "Find a year or open the chart index.", body => {
    let year = (n : Int32) => (2023 + n).to_string()
    let doc = @widgets.PdfBook::new(
      [(360, 260), (360, 260), (360, 260)],
      (_, n, w, h, done) => {
        let pixels = @engine.PixelBuffer::new(w, h).unwrap()
        let ink = @nb.Color::rgb(24, 44, 76)
        let accent = [
            @nb.Color::rgb(0, 143, 131),
            @nb.Color::rgb(61, 89, 195),
            @nb.Color::rgb(212, 85, 26),
          ][n - 1]
        let box = (x : Int32, y : Int32, a : Int32, b : Int32, c : @nb.Color) => {
          for j in (y * h / 260)..<((y + b) * h / 260) {
            for i in (x * w / 360)..<((x + a) * w / 360) {
              pixels.set(i, j, c)
            }
          }
        }
        box(0, 0, 360, 260, @nb.Color::rgb(255, 255, 255))
        box(0, 0, 360, 6, accent)
        for i, mask in [91, 63, 91, [102, 109, 125][n - 1]] {
          for
            j, r in [
              (0, 0, 15, 3),
              (12, 0, 3, 14),
              (12, 12, 3, 14),
              (0, 23, 15, 3),
              (0, 12, 3, 14),
              (0, 0, 3, 14),
              (0, 11, 15, 3),
            ] {
            let (x, y, a, b) = r
            if (mask & (1 << j)) != 0 {
              box(24 + 20 * i + x, 24 + y, a, b, ink)
            }
          }
        }
        for i in 0..<5 {
          box(24, 77 + i * 36, 312, 1, @nb.Color::rgb(216, 225, 237))
        }
        for i in 0..<12 {
          let value = 22 + i * 29 * n % 55 + i * 6
          box(
            28 + 26 * i,
            221 - value,
            18,
            value,
            if i == 11 {
              accent
            } else {
              ink
            },
          )
          box(28 + 26 * i, 231, 18, 3, accent)
        }
        done(Ok(pixels))
      },
      text=true,
      outline=[("2024", 1, 0), ("2025", 2, 0), ("2026", 3, 0)],
      layer=(_, n, done) => {
        done({
          boxes: [
            @widgets.PositionedBox::new(year(n), @nb.Rect::new(24, 24, 80, 26)),
          ],
          links: [],
        })
      },
    ).unwrap()
    let position = sc.signal(@widgets.PdfPosition::{
      page: 1,
      x: 0,
      y: 0,
      zoom: 0,
    })
    d.ui.pdf_viewer(sc, body, 304999UL, () => doc, position, height=320)
    |> ignore
  })
}
