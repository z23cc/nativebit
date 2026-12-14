///|
let background : @nb.Color = @nb.Color::rgb(20, 24, 31)

///|
let foreground : @nb.Color = @nb.Color::rgb(219, 226, 236)

///|
let muted : @nb.Color = @nb.Color::rgb(160, 174, 194)

///|
let font_size : Float = 13.0

///|
let line_height : Float = 19.0

///|
let padding : Float = 14.0

///|
let footer_height : Float = 28.0

///|
let ansi_palette : FixedArray[@nb.Color] = [
  @nb.Color::rgb(31, 37, 48),
  @nb.Color::rgb(228, 104, 105),
  @nb.Color::rgb(127, 192, 140),
  @nb.Color::rgb(226, 188, 114),
  @nb.Color::rgb(127, 170, 239),
  @nb.Color::rgb(191, 148, 226),
  @nb.Color::rgb(113, 194, 199),
  @nb.Color::rgb(219, 226, 236),
  @nb.Color::rgb(107, 121, 143),
  @nb.Color::rgb(255, 150, 150),
  @nb.Color::rgb(159, 226, 167),
  @nb.Color::rgb(255, 218, 152),
  @nb.Color::rgb(156, 190, 255),
  @nb.Color::rgb(223, 167, 255),
  @nb.Color::rgb(153, 224, 226),
  @nb.Color::rgb(255, 255, 255),
]

///|
fn channel(level : Int32) -> Int32 {
  if level == 0 {
    0
  } else {
    55 + 40 * level
  }
}

///|
fn resolve_color(
  color : @terminal.Color,
  fallback : @nb.Color,
  bright~ : Bool = false,
) -> @nb.Color {
  match color {
    Default => fallback
    Rgb(r, g, b) => @nb.Color::rgb(r, g, b)
    Indexed(n) =>
      if n < 16 {
        ansi_palette[if n < 8 && bright { n + 8 } else { n }]
      } else if n < 232 {
        let value = n - 16
        @nb.Color::rgb(
          channel(value / 36),
          channel(value / 6 % 6),
          channel(value % 6),
        )
      } else {
        let gray = 8 + 10 * (n - 232)
        @nb.Color::rgb(gray, gray, gray)
      }
  }
}

///|
fn row_view(
  demo : Demo,
  cells : Array[@terminal.Cell],
  cursor : Int32,
) -> @element.Element[Unit] {
  let row : @element.Element[Unit] = @element.div()
    .row()
    .h_pt(line_height)
    .flex_shrink(0.0)
  for start = 0; start < cells.length(); {
    let style = cells[start].style
    let is_cursor = start == cursor
    let mut end = start + 1
    while !is_cursor &&
          end < cells.length() &&
          end != cursor &&
          cells[end].style == style {
      end += 1
    }
    let text = StringBuilder()
    for col in start..<end {
      text.write_char(cells[col].character)
    }
    let fg = resolve_color(style.foreground, foreground, bright=style.bold)
    let bg = resolve_color(style.background, background)
    let (fg, bg) = if is_cursor {
      (background, @nb.Color::rgb(166, 197, 240))
    } else if style.inverse {
      (bg, fg)
    } else {
      (fg, bg)
    }
    let run = @element.div()
      .col()
      .w_pt(demo.cell_width * Float::from_int(end - start))
      .h_pt(line_height)
      .flex_shrink(0.0)
      .overflow(Clip)
      .bg(bg)
      .child(
        @element.text(
          text.to_string(),
          code=[],
          size_pt=font_size,
          color=fg,
          wrap=false,
        ),
      )
    if style.underline {
      ignore(run.child(@element.div().h_pt(1.0).w(Pct(100.0)).bg(fg)))
    }
    ignore(row.child(run))
    continue end
  }
  row
}

///|
fn Demo::footer_label(self : Demo) -> String {
  match self.status {
    Draining => "Finishing shell output"
    Exited(code) => "Shell exited with status \{code}"
    Closed => "Session closed"
    Running if self.input_full => "Input queue full"
    Running if self.scroll > 0 => "Scrollback · Scroll down to return"
    Running => "Local shell  ·  \{self.columns} × \{self.rows}"
  }
}

///|
fn view(demo : Demo) -> @element.Element[Unit] {
  let root = @element.div().col().w(Pct(100.0)).h(Pct(100.0)).bg(background)
  let screen = @element.div()
    .col()
    .padding(padding)
    .flex_grow(1.0)
    .overflow(Clip)
  if demo.scroll > 0 {
    let lines = demo.terminal.transcript()
    let end = (lines.length() - demo.scroll).clamp(
      min=demo.rows,
      max=lines.length(),
    )
    for row in (end - demo.rows)..<end {
      ignore(
        screen.child(
          @element.text(
            lines[row],
            code=[],
            size_pt=font_size,
            color=foreground,
            wrap=false,
          )
          .h_pt(line_height)
          .flex_shrink(0.0),
        ),
      )
    }
  } else {
    let (cursor_row, cursor_col) = demo.terminal.cursor()
    for row, cells in demo.terminal.screen() {
      let cursor = if row == cursor_row &&
        demo.terminal.cursor_visible() &&
        demo.status == Running {
        cursor_col
      } else {
        -1
      }
      ignore(screen.child(row_view(demo, cells, cursor)))
    }
  }
  root
  .child(screen)
  .child(
    @element.div()
    .row()
    .h_pt(footer_height)
    .flex_shrink(0.0)
    .padding_xy(padding, 0.0)
    .align_items(Center)
    .bg(@nb.Color::rgb(30, 38, 51))
    .child(
      @element.text(demo.footer_label(), size_pt=11.0, color=muted, wrap=false),
    ),
  )
}
