///|
/// One stop of a `Ui::tour`: a spotlight on `target`, a real node of the app, with a card
/// that says `title` and `text` beside it.
pub struct TourStep {
  target : @signal.NodeHandle
  title : String
  text : String
}

///|
pub fn TourStep::new(
  target : @signal.NodeHandle,
  title : String,
  text : String,
) -> TourStep {
  { target, title, text, }
}

///|
/// A guided tour over the app's own nodes. The app gives the `steps` and owns `step`, the
/// signal of the open one (`None` closes the tour); Back, Next and Skip write that signal,
/// and Next on the last step closes. The page dims everywhere except around the target,
/// which is ringed; the card is a popover on the target, so it flips and clamps as a
/// popover does, takes focus first and gives it back when the tour ends. Escape ends the
/// tour. Opening a step focuses its target when the target takes focus, which scrolls it
/// into view in any scroll area around it.
///
/// A step whose target is not mounted — disposed, or hidden with its page — is skipped:
/// `on_missing` hears its index and the tour moves on, or ends when none is left. With
/// `locked`, the dim is modal and the target cannot be used while its step is open;
/// without it the target stays usable through the opening. Needs a layered root;
/// returns `false` without one, or when a target belongs to another scene.
pub fn Ui::tour(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  steps : () -> Array[TourStep],
  step : @signal.Signal[Int32?],
  on_missing? : (Int32) -> Unit,
  locked~ : Bool = false,
) -> Bool {
  guard self.driver.layer_scope(sc) is Some(_) else { return false }
  let mounted = (s : TourStep) => {
    s.target.is_alive() &&
    physical_equal(s.target.scene(), self.driver.scene()) &&
    !self.driver.is_hidden(s.target.id())
  }
  let advance = (from : Int32) => {
    let all = steps()
    let mut next : Int32? = None
    for i in (from + 1)..<all.length() {
      if mounted(all[i]) {
        next = Some(i)
        break
      } else if on_missing is Some(note) {
        note(i)
      }
    }
    step.set(next)
  }
  let prev_mounted = (from : Int32) => {
    let mut found : Int32? = None
    for i, stop in steps() {
      if i < from && mounted(stop) {
        found = Some(i)
      }
    }
    found
  }
  let mut saved_focus = @engine.StableId::invalid()
  sc.effect(() => {
    if step.get() is Some(_) && saved_focus == @engine.StableId::invalid() {
      saved_focus = self.scene().focused_id()
    }
    if step.get() is None && saved_focus != @engine.StableId::invalid() {
      self.driver.focus_id(saved_focus) |> ignore
      saved_focus = @engine.StableId::invalid()
    }
  })
  // A step that opens on a missing target is skipped at once.
  sc.effect(() => {
    guard step.get() is Some(i) else { return }
    let all = steps()
    if i < 0 || i >= all.length() {
      step.set(None)
    } else if !mounted(all[i]) {
      if on_missing is Some(note) {
        note(i)
      }
      advance(i)
    }
  })
  keyed_scopes(
    sc,
    () => {
      match step.get() {
        Some(i) => [i]
        None => []
      }
    },
    (s, i) => {
      let all = steps()
      guard all.get(i) is Some(stop) && mounted(stop) else { return }
      let target = stop.target
      self.scene().reveal(target.id())
      let rect = self.driver.watch_window_rect(target)
      let hole = () => {
        let r = rect()
        let (vw, vh) = self.driver.watch_viewport()
        (
          (r.x - 6.0).max(0.0),
          (r.y - 6.0).max(0.0),
          ((r.x + r.w + 6.0).min(vw) - (r.x - 6.0).max(0.0)).max(0.0),
          ((r.y + r.h + 6.0).min(vh) - (r.y - 6.0).max(0.0)).max(0.0),
        )
      }
      let dim_paint = () => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgba(0, 0, 0, 120),
        })
      }
      let dim_key = part_key(key, 0x54554C52UL)
      self.driver.show_layer(
        s,
        () => true,
        @signal.LayerSpec::new(
          dim_key,
          modal=locked,
          passive=!locked,
          placement=ViewportOffset(0.0, 0.0),
          margin_pt=0.0,
        ),
        (ls, mount) => {
          let root = self.add_box(ls, mount, part_key(dim_key, 0x54554C54UL))
          root.bind_layout(() => {
            let (vw, vh) = self.driver.watch_viewport()
            {
              ..@engine.LayoutStyle::default().with_w(Pt(vw)).with_h(Pt(vh)),
              direction: Column,
              flex_shrink: 0.0,
            }
          })
          let dim = (
            child : @signal.Scope,
            parent : @signal.NodeHandle,
            k : UInt64,
            layout : () -> @engine.LayoutStyle,
          ) => {
            let box = self.add_box(child, parent, k)
            box.bind_layout(layout)
            box.bind_paint(dim_paint)
            box
          }
          dim(ls, root, part_key(dim_key, 0x54554C31UL), () => {
            ..@engine.LayoutStyle::default().with_h(Pt(hole().1)),
            flex_shrink: 0.0,
          })
          |> ignore
          let mid = self.add_box(ls, root, part_key(dim_key, 0x54554C32UL))
          mid.bind_layout(() => {
            ..@engine.LayoutStyle::default().with_h(Pt(hole().3)),
            direction: Row,
            flex_shrink: 0.0,
          })
          let side = (first : Bool) => {
            () => {
              let (hx, _, hw, _) = hole()
              let (vw, _) = self.driver.watch_viewport()
              let outer = (vw - hx - hw).max(0.0)
              let w = if (self.driver.direction(sc) is Rtl) == first {
                outer
              } else {
                hx
              }
              {
                ..@engine.LayoutStyle::default().with_w(Pt(w)),
                flex_shrink: 0.0,
              }
            }
          }
          dim(ls, mid, part_key(dim_key, 0x54554C33UL), side(true)) |> ignore
          let ring = self.add_box(ls, mid, part_key(dim_key, 0x54554C34UL))
          ring.bind_layout(() => {
            ..@engine.LayoutStyle::default()
            .with_w(Pt(hole().2))
            .with_h(Pt(hole().3)),
            flex_shrink: 0.0,
            border_width: 2.0,
          })
          ring.bind_paint(() => {
            Some({
              ..@engine.PaintStyle::default(),
              border_color: self.palette.get().accent,
              radius: @nb.Corners::all(self.metrics.get().radius(Md)),
            })
          })
          dim(ls, mid, part_key(dim_key, 0x54554C35UL), side(false)) |> ignore
          dim(ls, root, part_key(dim_key, 0x54554C36UL), () => {
            ..@engine.LayoutStyle::default(),
            flex_grow: 1.0,
          })
          |> ignore
        },
      )
      |> ignore
      self.popover(
        s,
        part_key(key, 0x54555243UL),
        target,
        () => true,
        (cs, panel) => {
          let title = self.add_text(
            cs,
            panel,
            part_key(key, 0x54555454UL),
            () => stop.title,
            size=m => m.font_size_pt + 2.0,
            color=p => p.text_primary,
            wrap=true,
          )
          self.driver.set_ax_role(title, Some(Heading(2))) |> ignore
          self.add_text(
            cs,
            panel,
            part_key(key, 0x54555458UL),
            () => stop.text,
            size=m => m.font_size_pt,
            color=p => p.text_muted,
            wrap=true,
          )
          |> ignore
          let progress = self.add_text(
            cs,
            panel,
            part_key(key, 0x54555047UL),
            () => {
              let n = steps().length()
              self.word(StepPosition(i + 1, n), "Step \{i + 1} of \{n}")
            },
            size=m => m.label_size_pt,
            color=p => p.text_muted,
          )
          self.driver.set_ax_hidden(progress, true) |> ignore
          let foot = self.add_box(cs, panel, part_key(key, 0x54554654UL))
          foot.bind_layout(() => {
            ..@engine.LayoutStyle::default(),
            direction: Row,
            align_items: Center,
            justify_content: End,
            gap: self.metrics.get().space(Sm),
            flex_shrink: 0.0,
          })
          if prev_mounted(i) is Some(prev) {
            self.button(
              cs,
              foot,
              part_key(key, 0x5455424BUL),
              () => self.word(Back, "Back"),
              () => step.set(Some(prev)),
              variant=Ghost,
            )
            |> ignore
          }
          self.button(
            cs,
            foot,
            part_key(key, 0x5455534BUL),
            () => self.word(SkipTour, "Skip"),
            () => step.set(None),
            variant=Ghost,
          )
          |> ignore
          self.button(
            cs,
            foot,
            part_key(key, 0x54554E58UL),
            () => {
              if i + 1 >= steps().length() {
                self.word(Complete, "Done")
              } else {
                self.word(Next, "Next")
              }
            },
            () => advance(i),
            primary=true,
          )
          |> ignore
        },
        reason => {
          match reason {
            Cancel => step.set(None)
            AnchorLost => advance(i)
            OutsideClick => ()
          }
        },
        dismiss_on_outside=false,
        topmost=true,
        gap_pt=12.0,
        restore_focus=false,
        label=stop.title,
      )
      |> ignore
    },
  )
  true
}
