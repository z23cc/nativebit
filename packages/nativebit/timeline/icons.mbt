///|
#derive(Eq)
priv enum Symbol {
  Lock
  Mute
}

///|
fn symbol(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  read : () -> Symbol?,
  color : () -> @nb.Color,
  y : () -> Double,
) -> Unit {
  @signal.show_in(sc, node, () => read() is Some(_), s => {
    let holder = ui.new_box(s, 0UL)
    holder.bind_layout(() => place(8, y(), 14, 14))
    let icon = @graphics.drawing(
      ui,
      s,
      holder,
      (canvas, _, _) => {
        let path = @vector.Path::new()
        match read() {
          Some(Lock) => {
            path.round_rect({ x: 2, y: 6, w: 10, h: 7, }, 1, 1, 1, 1)
            path.move_to(4, 6)
            path.line_to(4, 4)
            path.cubic_to(4, 0, 10, 0, 10, 4)
            path.line_to(10, 6)
            path.move_to(7, 9)
            path.line_to(7, 10)
          }
          Some(Mute) => {
            path.move_to(1, 5)
            path.line_to(4, 5)
            path.line_to(7, 2)
            path.line_to(7, 12)
            path.line_to(4, 9)
            path.line_to(1, 9)
            path.close()
            path.move_to(10, 5)
            path.line_to(13, 9)
            path.move_to(10, 9)
            path.line_to(13, 5)
          }
          None => return
        }
        canvas.stroke(
          path,
          Solid(color()),
          @vector.StrokeStyle::new(1.4, cap=Round, join=Round),
        )
      },
      alt="",
      layout=place(0, 0, 14, 14),
    )
    ui.driver.set_ax_hidden(icon, true) |> ignore
    holder
  })
}
