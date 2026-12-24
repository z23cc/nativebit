///|
/// One step of a wizard. `key` is non-zero and unique in the stepper. A step before the
/// current one reads as done, the current one as current and later ones as open, unless
/// the step is `disabled` or carries an `error`.
#derive(Eq, Debug)
pub struct Step {
  key : UInt64
  label : String
  description : String
  disabled : Bool
  error : Bool
}

///|
pub fn Step::new(
  key : UInt64,
  label : String,
  description~ : String = "",
  disabled~ : Bool = false,
  error~ : Bool = false,
) -> Step {
  { key, label, description, disabled, error, }
}

///|
/// The state a step shows, said in words by `Ui::stepper`.
#derive(Eq, Debug)
pub(all) enum StepState {
  Done
  Current
  Open
  Error
  Disabled
}

///|
/// The state of step `index` when `current` is the step the wizard is on. Out-of-range
/// positions clamp to the ends, a disabled step stays disabled and an error beats done.
pub fn step_state(
  index : Int32,
  current : Int32,
  disabled : Bool,
  error : Bool,
) -> StepState {
  if disabled {
    Disabled
  } else if index == current {
    Current
  } else if error {
    Error
  } else if index < current {
    Done
  } else {
    Open
  }
}

///|
/// The steps of a wizard, in a row, or in a column with `vertical`. The caller owns
/// `current`, counted from 0 and clamped to the steps there are. Each step shows its
/// state with a mark — a check for done, its number otherwise, an exclamation for an
/// error — and may carry a `description` under its name.
///
/// With `on_open`, an enabled step answers clicks and, as one Tab stop for the whole
/// stepper, the arrow keys of its direction plus Space and Return; without it the steps
/// take no input. AX reads a `List` named `label`; each step is a `ListItem` whose name
/// says its position and state in words, for example "Payment, current step".
///
/// A horizontal stepper that has no room for its steps folds to one line, "Step 2 of 5"
/// with the name of the current step. Disabled steps never answer, and a disabled
/// stepper (`enabled`) dims every step.
pub fn Ui::stepper(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  steps : () -> Array[Step],
  current : () -> Int32,
  on_open? : (UInt64) -> Unit,
  vertical~ : Bool = false,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let source = sc.memo(() => steps().copy())
  let at = sc.memo(() => {
    let n = source.get().length()
    if n == 0 {
      0
    } else {
      current().clamp(min=0, max=n - 1)
    }
  })
  let state_at = (i : Int32) => {
    match source.get().get(i) {
      Some(s) => step_state(i, at.get(), s.disabled, s.error)
      None => Open
    }
  }
  let fold = self.fold_row(sc, parent, key)
  let { node: root, row, room, .. } = fold
  if vertical {
    // The fold lane is horizontal; a vertical stepper lays out in the root instead.
    root.write_layout({
      ..@engine.LayoutStyle::default(),
      direction: Column,
      align_items: Start,
      flex_shrink: 1.0,
      overflow: Clip,
    })
    |> ignore
    fold.strut.write_layout({
      ..@engine.LayoutStyle::default(),
      direction: Column,
      align_items: Start,
      flex_shrink: 1.0,
    })
    |> ignore
  }
  row.write_layout({
    ..@engine.LayoutStyle::default(),
    direction: if vertical {
      Column
    } else {
      Row
    },
    align_items: Start,
    flex_shrink: 0.0,
    gap: 0.0,
  })
  |> ignore
  self.driver.set_ax_role(root, Some(List)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  if on_open is Some(_) {
    if vertical {
      roving_vertical(row) |> ignore
    } else {
      roving_horizontal(row) |> ignore
    }
  }
  let body_widths : Map[UInt64, () -> Float] = Map([])
  let body_slots = sc.signal(0)
  let need = () => {
    body_slots.get() |> ignore
    let mut w : Float = 0.0
    let all = source.get()
    for i, s in all {
      match body_widths.get(s.key) {
        Some(read) if read() > 0.0 => {
          w = w + read()
          if i + 1 < all.length() {
            w = w + 28.0 + self.metrics.peek().space(Sm)
          }
        }
        _ => return (0.0 : Float)
      }
    }
    w
  }
  fold.ask(() => need())
  let short = sc.memo(() => !vertical && room() is Some(w) && w + 0.5 < need())
  sc.effect(() => {
    source.get() |> ignore
    // Folded steps have no layout, so new ones are shown once to be measured.
    if short.peek() {
      body_widths.clear()
      body_slots.update(n => n + 1)
    }
  })
  let mark_key = part_key(key, 0x5354454DUL)
  @signal.for_each_in(
    sc,
    row,
    () => {
      if short.get() {
        return [mark_key]
      }
      let out : Array[UInt64] = []
      for s in source.get() {
        out.push(s.key)
      }
      out
    },
    (s, k) => {
      if k == mark_key {
        let text = self.new_text(
          s,
          0UL,
          () => {
            let all = source.get()
            let i = at.get()
            let pos = self.word(
              StepPosition(i + 1, all.length()),
              "Step \{i + 1} of \{all.length()}",
            )
            match all.get(i) {
              Some(step) => "\{pos}: \{step.label}"
              None => pos
            }
          },
          size=m => m.font_size_pt,
          color=p => p.text_primary,
          layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
        )
        text
      } else {
        let index = s.memo(() => {
          source.get().search_by(step => step.key == k).unwrap_or(-1)
        })
        let step = () => source.get().get(index.get())
        let state = () => state_at(index.get())
        let clickable = () => {
          on_open is Some(_) &&
          enabled() &&
          step() is Some({ disabled: false, .. })
        }
        let scoped = part_key_at(key, 0x53545053UL, k)
        let host = self.new_box(s, scoped)
        host.bind_layout(() => {
          let m = self.metrics.get()
          {
            ..@engine.LayoutStyle::default(),
            direction: if vertical {
              Column
            } else {
              Row
            },
            align_items: Start,
            flex_shrink: 0.0,
            gap: m.space(Sm),
          }
        })
        let body = self.add_box(s, host, part_key(scoped, 0x53544244UL))
        self.track_width(body_widths, body_slots, k, body)
        body.bind_layout(() => {
          let m = self.metrics.get()
          {
            ..@engine.LayoutStyle::default(),
            direction: Row,
            align_items: Start,
            flex_shrink: 0.0,
            gap: m.space(Sm),
            pad_l: m.space(Xs),
            pad_r: m.space(Xs),
          }
        })
        let mark = self.add_box(s, body, part_key(scoped, 0x53544D4BUL))
        mark.bind_layout(() => {
          ..@engine.LayoutStyle::default().with_w(Pt(26.0)).with_h(Pt(26.0)),
          direction: Row,
          align_items: Center,
          justify_content: Center,
          flex_shrink: 0.0,
          border_width: 1.5,
        })
        mark.bind_paint(() => {
          let p = self.palette.get()
          let (bg, border) = match state() {
            Done => (p.accent, p.accent)
            Current => (p.bg_surface, p.accent)
            Error => (p.bg_surface, p.text_error)
            Disabled => (p.bg_surface, p.border)
            Open => (p.bg_surface, p.text_muted)
          }
          let border = if state() is Current &&
            step() is Some({ error: true, .. }) {
            p.text_error
          } else {
            border
          }
          Some({
            ..@engine.PaintStyle::default(),
            bg: if enabled() {
              bg
            } else {
              p.bg_input
            },
            border_color: border,
            radius: @nb.Corners::all(13.0),
          })
        })
        let glyph = self.add_text(
          s,
          mark,
          part_key(scoped, 0x5354474CUL),
          () => {
            match (step() is Some({ error: true, .. }), state()) {
              (true, _) => "!"
              (_, Done) => "✓"
              _ => "\{index.get() + 1}"
            }
          },
          size=m => m.label_size_pt,
          color=p => {
            match (step() is Some({ error: true, .. }), state()) {
              (true, _) => p.text_error
              (_, Done) => p.bg_surface
              (_, Current) => p.accent
              _ => p.text_muted
            }
          },
        )
        self.driver.set_ax_hidden(glyph, true) |> ignore
        let texts = self.add_box(s, body, part_key(scoped, 0x53545458UL))
        texts.bind_layout(() => {
          ..@engine.LayoutStyle::default(),
          direction: Column,
          gap: 2.0,
          flex_shrink: 0.0,
          pad_t: 3.0,
        })
        let name = self.add_text(
          s,
          texts,
          part_key(scoped, 0x53544E4DUL),
          () => step().map(s2 => s2.label).unwrap_or(""),
          size=m => m.font_size_pt,
          color=p => {
            if !enabled() || state() is Disabled {
              p.text_disabled
            } else if state() is Current {
              p.text_primary
            } else {
              p.text_muted
            }
          },
        )
        self.driver.set_ax_hidden(name, true) |> ignore
        @signal.show_in(
          s,
          texts,
          () => step() is Some({ description, .. }) && !description.is_empty(),
          child => {
            let desc = self.new_text(
              child,
              part_key(scoped, 0x53544453UL),
              () => step().map(s2 => s2.description).unwrap_or(""),
              size=m => m.label_size_pt,
              color=p => p.text_muted,
              wrap=true,
            )
            self.driver.set_ax_hidden(desc, true) |> ignore
            desc
          },
        )
        if on_open is Some(open_step) {
          body.bind_control_flags(() => {
            control_flags(
              clickable(),
              if state() is Current {
                @engine.ctrl_roving_choice | @engine.ctrl_roving_selected
              } else {
                @engine.ctrl_roving_choice
              },
            )
          })
          self.driver.on_action(body, () => {
            if clickable() && step() is Some(s2) {
              open_step(s2.key)
            }
          })
          |> ignore
        }
        self.bind_ax_label(s, body, () => {
          let name = step().map(s2 => s2.label).unwrap_or("")
          if state() is Current && step() is Some({ error: true, .. }) {
            self.word(
              CurrentStep(self.word(ErrorStep(name), "\{name}, error")),
              "\{name}, error, current step",
            )
          } else {
            match state() {
              Current => self.word(CurrentStep(name), "\{name}, current step")
              Done => self.word(DoneStep(name), "\{name}, completed")
              Error => self.word(ErrorStep(name), "\{name}, error")
              _ => name
            }
          }
        })
        s.effect(() => {
          let n = source.get().length()
          let pos = @signal.AxPosition::new((index.get() + 1).max(1), n.max(1))
          self.driver.set_ax_role(
            body,
            Some(
              match pos {
                Some(p) => ListItem(p)
                None => Group
              },
            ),
          )
          |> ignore
        })
        // The line to the next step, in the direction of travel.
        @signal.show_in(
          s,
          host,
          () => index.get() >= 0 && index.get() < source.get().length() - 1,
          child => {
            let line = self.new_box(child, part_key(scoped, 0x53544C4EUL))
            line.bind_layout(() => {
              let m = self.metrics.get()
              if vertical {
                {
                  ..@engine.LayoutStyle::default()
                  .with_w(Pt(2.0))
                  .with_h(Pt(18.0)),
                  flex_shrink: 0.0,
                  margin_l: m.space(Xs) + 12.0,
                }
              } else {
                {
                  ..@engine.LayoutStyle::default()
                  .with_w(Pt(28.0))
                  .with_h(Pt(2.0)),
                  flex_shrink: 0.0,
                  margin_t: 12.0,
                }
              }
            })
            line.bind_paint(() => {
              Some({
                ..@engine.PaintStyle::default(),
                bg: if state() is Done {
                  self.palette.get().accent
                } else {
                  self.palette.get().border
                },
              })
            })
            line
          },
        )
        host
      }
    },
  )
  root
}
