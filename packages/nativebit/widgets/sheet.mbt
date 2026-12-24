///|
/// The window edge a sheet slides in from.
#derive(Eq, Debug)
pub(all) enum SheetSide {
  Left
  Right
  Top
  Bottom
}

///|
/// How far a sheet reaches into the window: points, or a part of the window from 0 to 1. Either
/// way it stays inside the window.
#derive(Eq, Debug)
pub(all) enum SheetSize {
  Fixed(Float)
  Fraction(Float)
}

///|
fn SheetSize::resolve(self : SheetSize, room : Float) -> Float {
  let want = match self {
    Fixed(pt) => pt
    Fraction(part) => part * room
  }
  want.min(room).max(0.0)
}

///|
/// The rounded corners of a sheet: the two away from its edge.
fn sheet_corners(side : SheetSide, r : Float) -> @nb.Corners {
  match side {
    Left => { tl: 0.0, tr: r, br: r, bl: 0.0, }
    Right => { tl: r, tr: 0.0, br: 0.0, bl: r, }
    Top => { tl: 0.0, tr: 0.0, br: r, bl: r, }
    Bottom => { tl: r, tr: r, br: 0.0, bl: 0.0, }
  }
}

///|
/// Bottom sheets with `heights` snap to the nearest named point size, starting near `size`.
/// A modal sheet keyed `key` along one edge of the window, open while `when()` holds, with the
/// window behind it dimmed. `build` fills the body below the title, which scrolls when it is
/// taller than the sheet. Focus moves to the first control inside, Tab stays inside, and focus
/// returns to the opener when it closes.
///
/// Escape (`Cancel`), a click on the dimmed window when `dismiss_on_outside` (`OutsideClick`) and
/// the drag handle (`Cancel`) call `on_dismiss`; the caller closes the sheet by making `when()`
/// false. With `drag_handle` a grip on the inner edge drags the sheet out: let go past a third of
/// its size and it asks to close, otherwise it goes back. The grip is hidden from AX, since Escape
/// does the same.
///
/// Pass the installed extension as `motion` to slide the sheet and fade the dimming, and to have
/// the sheet follow the grip; reduced motion makes both jump. `on_exit_done` fires after the sheet
/// has left. A sheet on its way out no longer blocks the window: as with every closing layer, a
/// press goes through it to what is behind. AX reads a `ModalDialog` named `title`. Returns `false` where
/// `SceneDriver::show_layer` would, or when `motion` belongs to another driver.
pub fn Ui::sheet(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  when : () -> Bool,
  title : String,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  on_dismiss : (@signal.DismissReason) -> Unit,
  side~ : SheetSide = Right,
  size~ : () -> SheetSize = () => Fixed(320.0),
  dismiss_on_outside~ : Bool = true,
  heights~ : Array[Float] = [],
  drag_handle~ : Bool = false,
  motion? : @signal.WorkbenchExt,
  on_exit_done? : () -> Unit,
) -> Bool {
  if motion is Some(ext) && !physical_equal(ext.driver(), self.driver) {
    return false
  }
  let stops = heights.filter(v => side is Bottom && v.is_finite() && v > 0)
  stops.sort()
  let snap = !stops.is_empty()
  let drag_handle = drag_handle || snap
  let driver = self.driver
  let spec = @signal.LayerSpec::new(
    key,
    modal=true,
    // The dimmed area is part of the layer and reports its own clicks.
    dismiss_on_outside=false,
    autofocus=true,
    restore_focus=true,
    placement=ViewportOffset(0.0, 0.0),
    margin_pt=0.0,
    exit_phase=motion is Some(_) || on_exit_done is Some(_),
  )
  let horizontal = side is (Left | Right)
  let mut exit_id = @engine.StableId::invalid()
  driver.show_layer(
    sc,
    when,
    spec,
    (s, mount) => {
      let nearest = (v : Float) => {
        let mut best = 0
        for i, h in stops {
          if (h - v).abs() < (stops[best] - v).abs() {
            best = i
          }
        }
        best
      }
      let initial = () => nearest(size().resolve(driver.viewport().1))
      let index = s.signal(if snap { initial() } else { 0 })
      let sliding : @signal.Signal[Float?] = s.signal(None)
      let extent = s.memo(() => {
        let (w, h) = driver.watch_viewport()
        if snap {
          sliding.get().unwrap_or(stops[index.get()]).clamp(min=0, max=h)
        } else {
          size().resolve(if horizontal { w } else { h })
        }
      })
      let root = self.add_box(s, mount, part_key(key, 0x53485254UL))
      root.bind_layout(() => {
        let (w, h) = driver.watch_viewport()
        {
          ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
          direction: flow_axis(!horizontal),
          overflow: Clip,
        }
      })
      root.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgba(0, 0, 0, if when() { 96 } else { 0 }),
        })
      })
      let scrim = self.new_box(s, part_key(key, 0x53485343UL), layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
      })
      driver.set_ax_hidden(scrim, true) |> ignore
      if dismiss_on_outside {
        driver.on_action(scrim, () => on_dismiss(OutsideClick)) |> ignore
      }
      let panel = self.new_box(s, part_key(key, 0x5348504CUL))
      if side is (Left | Top) {
        root.append(panel) |> ignore
        root.append(scrim) |> ignore
      } else {
        root.append(scrim) |> ignore
        root.append(panel) |> ignore
      }
      let along = side is (Left | Top)
      panel.bind_layout(() => {
        let base = @engine.LayoutStyle::default()
        {
          ..along_axis(base, !horizontal, Pt(extent.get())),
          direction: flow_axis(!horizontal),
          flex_shrink: 0.0,
        }
      })
      panel.bind_paint(() => {
        Some({
          ..self.overlay_paint(72, 16.0, 0.0),
          radius: sheet_corners(
            if horizontal && self.driver.direction(s) is Rtl {
              if along {
                Right
              } else {
                Left
              }
            } else {
              side
            },
            self.metrics.get().radius(Lg),
          ),
        })
      })
      driver.set_ax_role(panel, Some(ModalDialog)) |> ignore
      driver.set_ax_label(panel, title) |> ignore
      let content = self.new_box(s, part_key(key, 0x5348434EUL), layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_grow: 1.0,
        flex_shrink: 1.0,
      })
      let pulled = s.signal(Float::from_int(0))
      let slide_on = (config : @engine.SpringConfig) => {
        if motion is Some(ext) {
          let sign = if along { -1.0 } else { 1.0 }
          let away = @engine.SpringInitial::Scalar(
            sign * extent.peek().to_double(),
          )
          self.transition(panel, ext, [
            @engine.SpringSpec::new(
              if horizontal {
                TranslateX
              } else {
                TranslateY
              },
              config,
              initial=away,
            ),
          ])
          |> ignore
        }
      }
      let grip = () => {
        let grip = self.add_box(s, panel, part_key(key, 0x53484752UL))
        grip.bind_layout(() => {
          let thick = self.metrics.get().space(Lg)
          let base = @engine.LayoutStyle::default()
          {
            ..along_axis(base, !horizontal, Pt(thick)),
            direction: flow_axis(!horizontal),
            align_items: Center,
            justify_content: Center,
            flex_shrink: 0.0,
          }
        })
        let bar = self.add_box(s, grip, part_key(key, 0x53484742UL), layout={
          ..(if horizontal {
            @engine.LayoutStyle::default().with_w(Pt(4.0)).with_h(Pt(40.0))
          } else {
            @engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(4.0))
          }),
          flex_shrink: 0.0,
        })
        bar.bind_paint(() => {
          Some({
            ..@engine.PaintStyle::default(),
            bg: self.palette.get().bg_active,
            radius: @nb.Corners::all(2.0),
          })
        })
        if snap {
          let end = stops.length() - 1
          let choose = (v : Float) => {
            index.set(v.round().to_int().clamp(min=0, max=end))
          }
          self.adjust_grip(
            s,
            grip,
            () => title,
            true,
            () => (0, Float::from_int(index.get()), Float::from_int(end)),
            choose,
            reverse=true,
            always,
            1,
            1,
            text=() => {
              self.word(
                Points(extent.get().round().to_int()),
                "\{extent.get().round().to_int()} pt",
              )
            },
          )
          driver.bind_cursor(grip, _ => Some(ResizeRow)) |> ignore
          let timer = driver.timer(s, () => ())
          let mut start : Float = 0
          driver.on_drag(grip, touch_y=true, e => {
            let dy = e.window_y - start
            let height = stops[index.peek()].min(driver.viewport().1) - dy
            match e.phase {
              Down => {
                start = e.window_y
                timer.start(180)
              }
              Move => sliding.set(Some(height))
              Up | Cancel => {
                sliding.set(None)
                if e.phase is Up {
                  if dismiss_on_outside && height < stops[0] * 0.7 {
                    on_dismiss(Cancel)
                  } else if timer.is_pending() && dy.abs() > 12 {
                    choose(
                      Float::from_int(index.peek()) +
                      (if dy > 0 { -1 } else { 1 }),
                    )
                  } else {
                    index.set(nearest(height))
                  }
                }
                timer.stop()
              }
            }
          })
          |> ignore
          return
        }
        driver.set_ax_hidden(grip, true) |> ignore
        driver.bind_cursor(grip, grab_cursor) |> ignore
        driver.on_drag(grip, touch_x=horizontal, touch_y=!horizontal, event => {
          let moved = if horizontal {
            self.inline_delta(s, event.x - event.start_x)
          } else {
            event.y - event.start_y
          }
          let out = (if along { -moved } else { moved }).max(0.0)
          match event.phase {
            Down =>
              // Rigid enough to stay under the pointer. Taking the spring away instead would lose
              // the position the release has to start from.
              slide_on(@engine.SpringConfig::critical(1_000_000.0))
            Move => pulled.set_if_changed(out) |> ignore
            Up | Cancel => {
              slide_on(@engine.SpringConfig::snappy())
              pulled.set_if_changed(0.0) |> ignore
              if event.phase is Up && out * 3.0 > extent.peek() {
                on_dismiss(Cancel)
              }
            }
          }
        })
        |> ignore
      }
      let fill = () => panel.append(content) |> ignore
      if !drag_handle {
        fill()
      } else if along {
        fill()
        grip()
      } else {
        grip()
        fill()
      }
      let heading = self.add_box(s, content, part_key(key, 0x53484844UL))
      heading.bind_layout(() => {
        let m = self.metrics.get()
        {
          ..@engine.LayoutStyle::default(),
          direction: Row,
          flex_shrink: 0.0,
          pad_l: m.space(Lg),
          pad_r: m.space(Lg),
          pad_t: if drag_handle && side is Bottom {
            0.0
          } else {
            m.space(Lg)
          },
          pad_b: m.space(Sm),
        }
      })
      self.add_text(
        s,
        heading,
        part_key(key, 0x53485454UL),
        () => title,
        size=m => m.font_size_pt + 2.0,
        color=p => p.text_primary,
        wrap=true,
        layout={ ..@engine.LayoutStyle::default(), flex_shrink: 1.0, },
      )
      |> ignore
      driver.set_ax_role(heading, Some(Heading(1))) |> ignore
      let body = self.add_box(s, content, part_key(key, 0x53484259UL))
      body.bind_layout(() => {
        let m = self.metrics.get()
        {
          ..@engine.LayoutStyle::default(),
          direction: Column,
          gap: m.space(Md),
          flex_grow: 1.0,
          flex_shrink: 1.0,
          pad_l: m.space(Lg),
          pad_r: m.space(Lg),
          pad_t: m.space(Xs),
          pad_b: m.space(Lg),
          overflow: Clip,
        }
      })
      exit_id = panel.id()
      if motion is Some(ext) {
        slide_on(@engine.SpringConfig::snappy())
        self.transition(root, ext, [
          @engine.SpringSpec::new(
            Bg,
            @engine.SpringConfig::snappy(),
            initial=Color(@nb.Color::rgba(0, 0, 0, 0)),
          ),
        ])
        |> ignore
        ext.bind_transform(panel, () => {
          let out = if when() { pulled.get() } else { extent.get() }
          let offset = if along { -out } else { out }
          let base = @engine.TransformStyle::default()
          if horizontal {
            { ..base, translate_x_pt: self.inline_delta(s, offset), }
          } else {
            { ..base, translate_y_pt: offset, }
          }
        })
      }
      build(s, body)
    },
    on_dismiss~,
    on_exit_done?,
    exit_target=() => exit_id,
  )
}
