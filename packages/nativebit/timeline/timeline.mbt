///|
fn Editor::headers(
  self : Editor,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  header : ((@signal.Scope, @signal.NodeHandle, () -> Track) -> Unit)?,
) -> Unit {
  let rows : Array[(@signal.Signal[Track], @signal.NodeHandle)] = []
  let ui = self.ui
  sc.effect(() => {
    let d = (self.source)()
    let m = self.view.get()
    let start = m.row(0)
    let count = (m.row(m.height) + 1).min(d.lanes.length()) - start
    while rows.length() < count {
      let j = rows.length()
      let track = sc.signal(d.lanes[start + j].track)
      let node = ui.surface(sc, parent, paint=p => {
        ..@engine.PaintStyle::default(),
        bg: p.bg_input,
      })
      rows.push((track, node))
      node.bind_layout(() => {
        let v = self.view.get()
        place(0, v.y(v.row(0) + j), Header - 1, track.get().height - 1)
      })
      ui.driver.set_ax_role(node, Some(Row)) |> ignore
      sc.effect(() => {
        ui.driver.set_ax_label(node, track_label(track.get())) |> ignore
      })
      match header {
        Some(build) => build(sc, node, () => track.get())
        None => {
          ui
          .surface(sc, node, paint=p => {
            ..@engine.PaintStyle::default(),
            bg: track.get().color.resolve(p),
            radius: @nb.Corners::all(2),
          })
          .bind_layout(() => place(6, (track.get().height - 16) / 2, 4, 16))
          ui
          .text(
            sc,
            node,
            () => {
              let t = track.get()
              (if t.locked { "🔒 " } else if t.muted { "M  " } else { "" }) +
              t.name
            },
            size=12,
            color=p => p.text_primary,
            wrap=false,
          )
          .bind_layout(() => {
            place(16, (track.get().height - 18) / 2, Header - 20, 18)
          })
        }
      }
    }
    for j, (s, node) in rows {
      ui.driver.set_hidden(node, j >= count) |> ignore
      if j < count {
        s.set_if_changed(d.lanes[start + j].track) |> ignore
      }
    }
  })
}

///|
pub fn timeline(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  source : () -> Document,
  playhead~ : () -> Int64,
  on_seek~ : (Int64) -> Unit,
  on_edit~ : (Edit) -> String?,
  selection? : () -> Array[UInt64],
  on_selection~ : (Array[UInt64]) -> Unit = _ => (),
  snapping~ : () -> Bool = () => true,
  ripple~ : () -> Bool = () => false,
  follow~ : () -> Bool = () => false,
  format? : (Int64) -> String,
  rate~ : Int32 = 30,
  scale~ : Double = 2,
  label~ : String = "Timeline",
  header? : (@signal.Scope, @signal.NodeHandle, () -> Track) -> Unit,
  height~ : Float = 280,
) -> @signal.NodeHandle {
  let driver = ui.driver
  let root = ui.surface(
    sc,
    parent,
    key~,
    layout={
      ..@engine.LayoutStyle::default().with_h(Pt(height)),
      flex_shrink: 0,
      overflow: Clip,
      direction: Column,
      align_items: Start,
    },
    paint=p => { ..@engine.PaintStyle::default(), bg: p.bg_surface, },
  )
  let view = sc.signal(Mapping::new(1, 1, scale~))
  let owned = sc.signal([])
  let pointer = driver.watch_pointer(root)
  let hover = sc.memo(() => {
    let m = view.get()
    guard pointer() is Some((px, py)) else { return None }
    let x = px.to_double() - Header
    guard source().hit(m, x, py.to_double() - Ruler) is Some(c) else {
      return None
    }
    Some((c.key, m.zone(c, x)))
  })
  let ed : Editor = {
    ui,
    hover: () => hover.get(),
    root,
    source,
    view,
    head: playhead,
    seek: on_seek,
    submit: on_edit,
    selection: selection.unwrap_or(() => owned.get()),
    select: keys => {
      if selection is None {
        owned.set(keys)
      }
      on_selection(keys)
    },
    snapping,
    ripple,
    format: format.unwrap_or(f => timecode(f, rate)),
    rate: rate.max(1).to_int64(),
    focus: sc.signal(None),
    edge: sc.signal(None),
    drag: sc.signal(None),
    message: sc.signal(""),
  }
  let read = driver.watch_layout(root)
  sc.effect(() => {
    let r = read()
    let d = source()
    let old = view.peek()
    let m = Mapping::new(
      r.w.to_double() - Header,
      r.h.to_double() - Ruler - 24,
      origin=old.origin,
      scale=old.scale,
      scroll=old.scroll,
    )
    view.set_if_changed(m.zoom(d, 0, 1)) |> ignore
  })
  sc.effect(() => {
    let f = playhead()
    if follow() && ed.drag.peek() is None {
      view.set_if_changed(view.peek().reveal(source(), f, None)) |> ignore
    }
  })
  let surface = (x : Double, y : Double, width : Double, h : Double) => {
    let node = ui.surface(sc, root)
    node.bind_layout(() => {
      let m = view.get()
      place(
        x,
        y,
        if width == 0 {
          m.width
        } else {
          width
        },
        if h == 0 {
          m.height
        } else {
          h
        },
      )
    })
    node
  }
  let headers = surface(0, Ruler, Header, 0)
  ed.headers(sc, headers, header)
  let ruler = surface(Header, 0, 0, Ruler)
  let body = surface(Header, Ruler, 0, 0)
  let overlay = surface(Header, Ruler, 0, 0)
  ed.layer(sc, ruler, (d, m, p) => ed.ruler(d, m, p))
  driver.set_ax_role(body, Some(ListBox)) |> ignore
  driver.set_ax_label(body, label + " clips") |> ignore
  ed.layer(sc, body, (d, m, p) => ed.lanes(d, m, p))
  ed.layer(sc, overlay, (d, m, p) => ed.overlay(d, m, p))
  let cursor = ui.surface(sc, root, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.text_error,
  })
  cursor.bind_layout(() => {
    let m = view.get()
    let x = m.x(playhead())
    place(
      Header + x.min(m.width - 2),
      Ruler - 4,
      if x >= 0 && x <= m.width {
        2
      } else {
        0
      },
      m.height + 4,
    )
  })
  let cap = ui.surface(sc, root, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.text_error,
    radius: @nb.Corners::all(3),
  })
  cap.bind_layout(() => {
    let m = view.get()
    let x = m.x(playhead())
    place(
      Header + x - 5,
      Ruler - 13,
      if x >= 0 && x <= m.width {
        12
      } else {
        0
      },
      13,
    )
  })
  let slider = surface(0, 0, Header, Ruler)
  ui.text(
    sc,
    slider,
    () => (ed.format)(playhead()),
    size=12,
    color=p => p.text_primary,
    layout=place(9, 15, Header - 12, 18),
  )
  |> ignore
  for node in [root, slider] {
    node.bind_control_flags(() => @engine.ctrl_focusable)
    ui.bind_focus_ring(node)
  }
  driver.set_ax_role(root, Some(Group)) |> ignore
  driver.set_ax_label(root, label) |> ignore
  driver.set_ax_label(slider, "Playhead") |> ignore
  sc.effect(() => {
    let f = playhead()
    driver.set_ax_role(
      slider,
      Some(
        Slider(
          Float::from_double(
            f.to_double() / source().length.max(1L).to_double(),
          ),
        ),
      ),
    )
    |> ignore
    driver.set_ax_value(slider, (ed.format)(f)) |> ignore
  })
  let status = ui.text(sc, root, () => ed.message.get(), size=12, color=p => {
    p.text_error
  })
  status.bind_layout(() => {
    place(
      4,
      Ruler + view.get().height + 2,
      if ed.message.get() == "" {
        0
      } else {
        view.get().width - 8
      },
      20,
    )
  })
  driver.set_ax_role(status, Some(Status)) |> ignore
  sc.effect(() => {
    let edge = match ed.edge.get() {
      Some(Left) => ", trim start"
      Some(Right) => ", trim end"
      _ => ""
    }
    let desc = match ed.active() {
      Some(c) =>
        ed.describe(source(), c) +
        (if (ed.selection)().contains(c.key) { ", selected" } else { "" })
      None => ""
    }
    driver.set_ax_value(root, desc + edge + " " + ed.message.get()) |> ignore
    driver.set_ax_label(status, ed.message.get()) |> ignore
  })
  ed.pointer(sc)
  ed.keys(slider)
  root
}
