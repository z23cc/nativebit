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
/// so Content uses the widest shaped value. NBAX v5 exposes named groups.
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
  action_label~ : String = "Open",
  striped~ : Bool = true,
  enabled~ : () -> Bool = always,
  label~ : String = "Table",
) -> @signal.NodeHandle {
  let root = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    overflow: Clip,
    flex_shrink: 0.0,
  })
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  let count = rows.max(0)
  let column = (width : TableWidth, title : String) => {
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
    self.driver.set_ax_role(col, Some(Group)) |> ignore
    self.driver.set_ax_label(col, title) |> ignore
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
  let end = count + (if footer is Some(_) { 1 } else { 0 })
  for j, c in columns {
    let col = column(c.width, c.title)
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
      self.add_text(
        sc,
        cell(col, row, c.align),
        0UL,
        content,
        size=m => if row < 0 { m.label_size_pt } else { 13.0 },
        color=p => p.text_primary,
        layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
      )
      |> ignore
    }
  }
  if action is Some(run) {
    let col = column(Content, action_label)
    for i = -1; i < end; i = i + 1 {
      let row = i
      let box = cell(col, row, Center)
      if row >= 0 && row < count {
        self.button(
          sc,
          box,
          self.next_key(),
          () => action_label,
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
