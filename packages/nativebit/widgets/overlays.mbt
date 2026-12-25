///|
/// One declaration scope per key in `keys()`, in `sc`: a key that appears gets a child scope and
/// `build` runs in it (untracked); a key that leaves has its scope disposed, which retires every
/// layer declared there. Keys that leave go first, so a key that comes back in the same pass is
/// a new declaration. Nothing is added to the scene by the helper itself.
fn[K : Eq] keyed_scopes(
  sc : @signal.Scope,
  keys : () -> Array[K],
  build : (@signal.Scope, K) -> Unit,
) -> Unit {
  let graph = sc.graph()
  let live : Array[(K, @signal.Scope)] = []
  sc.effect(() => {
    let wanted = keys()
    let kept : Array[(K, @signal.Scope)] = []
    for entry in live {
      if wanted.contains(entry.0) {
        kept.push(entry)
      } else {
        entry.1.dispose()
      }
    }
    live.clear()
    for k in wanted {
      match kept.search_by(e => e.0 == k) {
        Some(i) => live.push(kept[i])
        None =>
          if !live.iter().any(e => e.0 == k) {
            let child = sc.child()
            live.push((k, child))
            graph.untrack(() => build(child, k))
          }
      }
    }
  })
  sc.on_cleanup(() => {
    for entry in live {
      entry.1.dispose()
    }
    live.clear()
  })
}

///|
/// The raised surface of a dialog: elevated fill, border, rounded corners and a drop shadow.
fn Ui::overlay_paint(
  self : Ui,
  alpha : Int32,
  blur : Float,
  dy : Float,
) -> @engine.PaintStyle {
  let p = self.palette.get()
  {
    ..@engine.PaintStyle::default(),
    bg: p.bg_elevated,
    border_color: p.border,
    radius: @nb.Corners::all(self.metrics.get().radius_pt),
    shadows: [
      @engine.Shadow::new(
        @nb.Color::rgba(0, 0, 0, alpha),
        blur_pt=blur,
        offset_y_pt=dy,
      ),
    ],
  }
}

///|
/// A themed modal dialog keyed `key`, open while `when()` holds: a raised panel named `title`
/// (`ModalDialog`), centered with a 12 pt margin. Focus moves to the first focusable control
/// inside, Tab stays inside, and focus returns to the opener when it closes. `build` fills the
/// panel below the title: the message and the buttons, Cancel first; there is no default Enter
/// action. Escape, and an outside press when `dismiss_on_outside`, call `on_dismiss`; the caller
/// closes the dialog by making `when()` false. The title is a level-one heading.
/// Returns `false` where `SceneDriver::show_layer` would.
pub fn Ui::dialog(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  when : () -> Bool,
  title : String,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  on_dismiss : (@signal.DismissReason) -> Unit,
  width~ : () -> Float = () => 320.0,
  dismiss_on_outside~ : Bool = true,
) -> Bool {
  self.live_dialog(
    sc,
    key,
    when,
    () => title,
    build,
    on_dismiss,
    width~,
    dismiss_on_outside~,
  )
}

///|
/// `Ui::dialog` with a title that follows what it reads, for one that goes through several steps.
pub fn Ui::live_dialog(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  when : () -> Bool,
  title : () -> String,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  on_dismiss : (@signal.DismissReason) -> Unit,
  width~ : () -> Float = () => 320.0,
  dismiss_on_outside~ : Bool = true,
) -> Bool {
  let spec = @signal.LayerSpec::new(
    key,
    modal=true,
    autofocus=true,
    restore_focus=true,
    dismiss_on_outside~,
    margin_pt=12.0,
  )
  self.driver.show_layer(
    sc,
    when,
    spec,
    (s, mount) => {
      // A row, as Elm's dialog root: the panel's width is on the main axis, so it shrinks
      // inside the 12 pt margins of a window narrower than `width`.
      mount.write_layout({ ..@engine.LayoutStyle::default(), direction: Row, })
      |> ignore
      let panel = self.add_box(s, mount, part_key(key, 0x444C475F50414E4CUL))
      panel.bind_layout(() => {
        let m = self.metrics.get()
        let pad = m.padding_pt * 2.0
        {
          ..@engine.LayoutStyle::default().with_w(Pt(width())),
          direction: Column,
          gap: m.padding_pt * 1.5,
          flex_shrink: 1.0,
          border_width: 1.0,
          pad_l: pad,
          pad_r: pad,
          pad_t: pad,
          pad_b: pad,
        }
      })
      panel.bind_paint(() => Some(self.overlay_paint(96, 16.0, 6.0)))
      self.driver.set_ax_role(panel, Some(ModalDialog)) |> ignore
      self.bind_ax_label(s, panel, title)
      let heading = self.add_text(
        s,
        panel,
        part_key(key, 0x444C475F54544CUL),
        title,
        size=m => m.font_size_pt + 2.0,
        color=p => p.text_primary,
        wrap=true,
      )
      self.driver.set_ax_role(heading, Some(Heading(1))) |> ignore
      build(s, panel)
    },
    on_dismiss~,
  )
}

///|
/// A polite status toast keyed `key()` near the bottom-right corner of the window, shown while
/// `key()` is not `0`. It takes no focus, no pointer input and no Escape: the caller owns its
/// lifetime. A new key is a new announcement, even with the same text. AX publishes one `Status`
/// named `text()`; the card itself is hidden.
pub fn Ui::toast(
  self : Ui,
  sc : @signal.Scope,
  key : () -> UInt64,
  text : () -> String,
  width~ : Float = 256.0,
) -> Unit {
  // Bound to the layered root mounted now (rule J1): nothing without one.
  guard self.driver.layer_scope(sc) is Some(sc) else { return }
  keyed_scopes(
    sc,
    () => {
      let k = key()
      if k == 0UL {
        []
      } else {
        [k]
      }
    },
    (s, k) => {
      // The placement clamps the offset to the bottom-right margin.
      let spec = @signal.LayerSpec::new(
        k,
        placement=ViewportOffset(1000000.0, 1000000.0),
        margin_pt=16.0,
      )
      self.driver.show_layer(s, () => true, spec, (ls, mount) => {
        let status = self.add_box(ls, mount, part_key(k, 0x5453545F524F4F54UL))
        self.driver.set_ax_role(status, Some(Status)) |> ignore
        ls.effect(() => self.driver.set_ax_label(status, text()) |> ignore)
        let card = self.add_box(ls, status, part_key(k, 0x5453545F43415244UL))
        card.bind_layout(() => {
          let m = self.metrics.get()
          {
            ..@engine.LayoutStyle::default().with_w(Pt(width)),
            direction: Row,
            align_items: Center,
            gap: m.padding_pt,
            flex_shrink: 1.0,
            border_width: 1.0,
            pad_l: m.padding_pt * 1.5,
            pad_r: m.padding_pt * 1.5,
            pad_t: m.padding_pt,
            pad_b: m.padding_pt,
          }
        })
        card.bind_paint(() => Some(self.overlay_paint(72, 12.0, 4.0)))
        card.bind_control_flags(() => @engine.ctrl_disabled)
        self.driver.set_ax_hidden(card, true) |> ignore
        let bar = self.add_box(ls, card, part_key(k, 0x5453545F42415220UL))
        bar.bind_layout(() => {
          ..@engine.LayoutStyle::default()
          .with_w(Pt(4.0))
          .with_h(Pt(self.metrics.get().font_size_pt + 4.0)),
          flex_shrink: 0.0,
        })
        bar.bind_paint(() => {
          Some({
            ..@engine.PaintStyle::default(),
            bg: self.palette.get().accent,
            radius: @nb.Corners::all(2.0),
          })
        })
        self.add_text(
          ls,
          card,
          part_key(k, 0x5453545F54585400UL),
          text,
          size=m => m.font_size_pt,
          color=p => p.text_primary,
          wrap=true,
          layout={ ..@engine.LayoutStyle::default(), flex_shrink: 1.0, },
        )
        |> ignore
      })
      |> ignore
    },
  )
}

///|
/// A tooltip keyed `key` that names `anchor`: shown while the anchor is hovered or focused and
/// may take input, one tooltip at a time, above the anchor (below when there is no room). It
/// takes no pointer, focus or Escape of its own; Escape hides it until hover and focus have both
/// left the anchor. Declared while `when()` holds. AX publishes a `Tooltip` named `text()` that
/// describes the anchor.
pub fn Ui::tooltip(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  anchor : @signal.NodeHandle,
  text : () -> String,
  when~ : () -> Bool = always,
  width~ : Float = 220.0,
) -> Unit {
  guard self.driver.layer_scope(sc) is Some(sc) else { return }
  keyed_scopes(sc, () => if when() { [key] } else { [] }, (s, k) => {
    self.driver.tooltip(s, k, anchor.key(), (ls, mount) => {
      let tip = self.add_box(ls, mount, part_key(k, 0x5449505F524F4F54UL))
      self.driver.set_ax_role(tip, Some(Tooltip)) |> ignore
      self.driver.set_ax_owner(tip, Some(anchor)) |> ignore
      ls.effect(() => self.driver.set_ax_label(tip, text()) |> ignore)
      let bubble = self.add_box(ls, tip, part_key(k, 0x5449505F42554242UL))
      bubble.bind_layout(() => {
        let m = self.metrics.get()
        {
          ..@engine.LayoutStyle::default().with_w(Pt(width)),
          flex_shrink: 1.0,
          pad_l: m.padding_pt,
          pad_r: m.padding_pt,
          pad_t: m.padding_pt * 0.75,
          pad_b: m.padding_pt * 0.75,
        }
      })
      bubble.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: self.palette.get().text_primary,
          radius: @nb.Corners::all(self.metrics.get().radius_pt * 0.75),
        })
      })
      self.driver.set_ax_hidden(bubble, true) |> ignore
      self.add_text(
        ls,
        bubble,
        part_key(k, 0x5449505F54585400UL),
        self.display_literals(ls, text),
        size=m => m.label_size_pt,
        color=p => p.bg_surface,
        wrap=true,
      )
      |> ignore
    })
    |> ignore
  })
}
