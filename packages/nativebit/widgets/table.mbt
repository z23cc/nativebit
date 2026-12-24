///|
pub(all) enum TableWidth {
  Fixed(Float)
  Share(Float)
  Content
}

///|
pub(all) struct TableColumn {
  title : String
  width : TableWidth
  align : @engine.JustifyContent
}

///|
/// Static, equal-height rows. Each column measures all its cells together,
/// so Content uses the widest shaped value. AX owners group cells by row independently of the column layout.
pub fn Ui::table(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  columns : Array[TableColumn],
  rows : Int32,
  value : (Int32, Int32) -> String,
  footer? : (Int32) -> String,
  action? : (Int32) -> Unit,
  action_label? : String,
  striped~ : Bool = true,
  enabled~ : () -> Bool = always,
  label? : String,
) -> @signal.NodeHandle {
  let root = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    overflow: Clip,
    flex_shrink: 0.0,
  })
  let ncols = columns.length() + (if action is Some(_) { 1 } else { 0 })
  let end = rows.max(0) + (if footer is Some(_) { 1 } else { 0 })
  self.driver.set_ax_role(root, Some(Table(end + 1, ncols))) |> ignore
  let anchors : Array[@signal.NodeHandle] = []
  self.bind_ax_label(sc, root, () => {
    label.unwrap_or_else(() => self.word(Table, "Table"))
  })
  let count = rows.max(0)
  let column = (width : TableWidth) => {
    let col = self.surface(
      sc,
      root,
      layout={
        let base = {
          ..@engine.LayoutStyle::default(),
          direction: Column,
          flex_shrink: 0.0,
        }
        match width {
          Content => base
          Fixed(n) => base.with_w(Pt(n.max(0.0)))
          Share(n) => { ..base.with_w(Pt(0.0)), flex_grow: n.max(0.0), }
        }
      },
    )
    col
  }
  let cell = (
    col : @signal.NodeHandle,
    row : Int32,
    align : @engine.JustifyContent,
  ) => {
    if row == count {
      self.hairline(sc, col) |> ignore
    }
    let box = self.add_box(sc, col, 0UL)
    box.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(
        Pt(
          if row < 0 || row == count {
            Float::from_double(self.metrics.get().row_h_pt)
          } else {
            36.0
          },
        ),
      ),
      direction: Row,
      align_items: Center,
      justify_content: align,
      pad_l: 8.0,
      pad_r: 8.0,
      flex_shrink: 0.0,
      overflow: Clip,
    })
    box.bind_paint(() => {
      let p = self.palette.get()
      Some({
        ..@engine.PaintStyle::default(),
        bg: if row < 0 || row == count {
          p.bg_elevated
        } else if striped && row % 2 == 1 {
          p.bg_elevated
        } else {
          p.bg_surface
        },
      })
    })
    if row < 0 {
      self.hairline(sc, col) |> ignore
    }
    box
  }

  for j, c in columns {
    let col = column(c.width)
    for i = -1; i < end; i = i + 1 {
      let row = i
      let content = () => {
        if row < 0 {
          c.title
        } else if row == count && footer is Some(f) {
          f(j)
        } else {
          value(row, j)
        }
      }
      let box = cell(col, row, c.align)
      if j == 0 {
        anchors.push(box)
        self.driver.set_ax_role(box, Some(TableRow(row + 2, false))) |> ignore
      }
      let text = self.add_text(
        sc,
        box,
        0UL,
        content,
        size=m => if row < 0 { m.label_size_pt } else { 13.0 },
        color=p => p.text_primary,
        layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
      )
      let loc = @signal.AxCell::new(row + 2, j + 1).unwrap()
      self.driver.set_ax_role(
        text,
        Some(
          if row < 0 {
            ColumnHeader(loc, Unsorted)
          } else if j == 0 {
            RowHeader(loc)
          } else {
            Cell(loc, false)
          },
        ),
      )
      |> ignore
      self.driver.set_ax_owner(text, Some(anchors[row + 1])) |> ignore
    }
  }
  if action is Some(run) {
    let col = column(Content)
    for i = -1; i < end; i = i + 1 {
      let row = i
      let box = cell(col, row, Center)
      if columns.is_empty() {
        self.driver.set_ax_role(box, Some(TableRow(row + 2, false))) |> ignore
      } else {
        let loc = @signal.AxCell::new(row + 2, ncols).unwrap()
        self.driver.set_ax_role(
          box,
          Some(
            if row < 0 {
              ColumnHeader(loc, Unsorted)
            } else {
              Cell(loc, false)
            },
          ),
        )
        |> ignore
        self.driver.set_ax_owner(box, Some(anchors[row + 1])) |> ignore
        if row < 0 {
          self.bind_ax_label(sc, box, () => {
            action_label.unwrap_or_else(() => self.word(Open, "Open"))
          })
        }
      }
      if row >= 0 && row < count {
        self.button(
          sc,
          box,
          self.next_key(),
          () => action_label.unwrap_or_else(() => self.word(Open, "Open")),
          () => run(row),
          enabled~,
          variant=Ghost,
        )
        |> ignore
      }
    }
  }
  root
}
