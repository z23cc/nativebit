///|
/// How long a step button is held before it repeats, and the time between repeats.
let hold_delay_ms : Int32 = 400

///|
let hold_every_ms : Int32 = 60

///|
/// What values a number field takes, all in decimal. The limits are rounded inwards to the decimals
/// shown, once and here, so that a limit itself can be shown and accepted.
priv struct NumberSpec {
  decimals : Int32?
  step : Decimal
  min : Decimal?
  max : Decimal?
}

///|
/// The decimals `v` is rounded to: as many as asked for, else up to 10 with at most 15 digits in
/// all, which is what a `Double` holds. What lies beyond is the drift of binary fractions.
fn number_scale(v : Decimal, decimals : Int32?) -> Int32 {
  decimals.unwrap_or_else(() => {
    let whole = v.coef.abs() / ten_to(v.scale)
    let digits = if whole.is_zero() { 0 } else { whole.to_string().length() }
    (15 - digits).clamp(min=0, max=10)
  })
}

///|
fn NumberSpec::new(
  decimals : Int32?,
  step : Double,
  min : Double?,
  max : Double?,
) -> NumberSpec {
  let limit = (v : Double?, how : DecimalRound) => {
    v
    .bind(v => Decimal::of(v))
    .map(d => d.round(number_scale(d, decimals), how))
  }
  let step = match Decimal::of(step) {
    Some(d) if step > 0.0 => d
    _ => { coef: 1N, scale: 0, }
  }
  { decimals, step, min: limit(min, Up), max: limit(max, Down), }
}

///|
/// The value the field accepts for `v`: rounded and within the limits, `min` over `max`. It is what
/// the text of the rounded number reads as, so what is shown and what is accepted never differ.
/// `None` when that is not finite.
fn NumberSpec::settle(self : NumberSpec, v : Decimal) -> Double? {
  let v = v.round(number_scale(v, self.decimals), Nearest)
  let v = if self.max is Some(hi) && v > hi { hi } else { v }
  let v = if self.min is Some(lo) && v < lo { lo } else { v }
  v.to_double()
}

///|
/// `v` in plain notation: exactly `decimals` of them, or as many as it needs. Empty for NaN and
/// the infinities, which have none.
fn NumberSpec::show(self : NumberSpec, v : Double) -> String {
  guard Decimal::of(v) is Some(d) else { return "" }
  let d = d.round(number_scale(d, self.decimals), Nearest)
  (if self.decimals is None { d.trimmed() } else { d }).text()
}

///|
/// What `text` says, when that is a number a `Double` can hold.
fn number_parse(text : String) -> Decimal? {
  match Decimal::parse(text) {
    Some(d) if d.to_double() is Some(_) => Some(d)
    _ => None
  }
}

///|
/// Calls `leave` when an input takes focus from `node`. Disabling a control takes its focus too, but
/// that is not leaving it, and `on_blur` hears of it only with the next input, when the control may
/// be enabled again.
fn Ui::on_leave(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  enabled : () -> Bool,
  leave : () -> Unit,
) -> Unit {
  let focused = self.driver.watch_focus(node)
  let parked = Ref(false)
  sc.effect(() => {
    if focused() {
      parked.val = false
    } else if !enabled() {
      parked.val = true
    }
  })
  self.driver.on_blur(node, () => if enabled() && !parked.val { leave() })
  |> ignore
}

///|
/// A small square button that fires on press and, while held, again and again: after
/// `hold_delay_ms`, then every `hold_every_ms`. It pauses while the pointer is off the button and
/// stops on release, on a cancel, when it is disabled and with its scope.
fn Ui::hold_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  glyph : String,
  label : () -> String,
  fire : () -> Unit,
  enabled : () -> Bool,
) -> Unit {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let h = self.metrics.get().control_h()
    {
      ..@engine.LayoutStyle::default().with_w(Pt(h)).with_h(Pt(h)),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: 1.0,
    }
  })
  let style = () => {
    self.palette.get().control_style(Outline, disabled=!enabled())
  }
  node.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  node.bind_style_deltas(() => style().deltas(2.0))
  // Mouse only: the field has the same steps on its keys, and a press here must not blur it.
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable=false))
  let text = self.add_text(
    sc,
    node,
    0UL,
    () => glyph,
    size=m => m.font_size_pt,
    color=p => p.control_style(Outline, disabled=!enabled()).foreground,
  )
  self.driver.set_ax_hidden(text, true) |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, label)
  let again : Ref[@signal.Timer?] = Ref(None)
  let timer = self.driver.timer(sc, () => {
    if enabled() {
      // Before the application's code, which may end the press: its stop is the last word then.
      if again.val is Some(t) {
        t.start(hold_every_ms)
      }
      fire()
    }
  })
  again.val = Some(timer)
  self.driver.on_drag(node, ev => {
    match ev.phase {
      Down => {
        // It has fired by the time a release would click.
        self.driver.claim_drag() |> ignore
        timer.set_paused(false)
        timer.start(hold_delay_ms)
        fire()
      }
      Move => timer.set_paused(!drag_inside(ev))
      Up | Cancel => timer.stop()
    }
  })
  |> ignore
  // For AX, which has no press to hold.
  self.driver.on_action(node, fire) |> ignore
}

///|
/// A number field with step buttons. The caller owns the value; `on_change` gets the next one when
/// the text is committed (Return or leaving the field) and on every step, never while typing.
///
/// - Up and Down step by `step`, with Shift by ten steps, as do Page Up and Page Down. The buttons
///   step once per press and repeat while held. A step starts from what is typed. When that is not
///   a number, or the result would not be finite, nothing changes.
/// - Home and End go to the limits when both `min` and `max` are given and the text is not being
///   edited; else they move the caret. Where the platform sends them as caret commands (Windows,
///   web) they always do that.
/// - A commit clamps to the limits and rewrites the text. With `precision` a value is rounded to
///   that many decimals, a tie away from zero, and always shows them; without it the text has as
///   many as it needs, up to 10. This is done in decimal, so 0.1 + 0.2 is 0.3 and 1.005 at two
///   decimals is 1.01, and the value passed on is always the one the text shows. The limits are
///   rounded inwards to the same decimals. A `min` above `max` wins over it, as in layout. A typed
///   value need not be a whole number of steps.
/// - Text that is not a number stays, marks the field invalid with `invalid_message` and does not
///   reach `on_change`, whether by a commit or a step. `error` is the caller's own message.
/// - What was typed goes away only with a commit, a step or Escape, which puts the last value back.
///   Another `value` from the caller waits for that, and so does a disabled field, which shows the
///   text dimmed and commits nothing. A caller that ignores a commit gets its own value shown
///   again, and an unmounted field loses what was typed.
/// - A `value` that is NaN or infinite shows an empty field.
/// - AX exposes the editable spin button, its step and any supplied bounds.
///
/// Returns the field node.
pub fn Ui::number_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> Double,
  on_change : (Double) -> Unit,
  min? : Double,
  max? : Double,
  step~ : Double = 1.0,
  precision? : Int32,
  scrub~ : Bool = false,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  invalid_message? : String,
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let spec = NumberSpec::new(
    precision.map(n => n.max(0).min(10)),
    step,
    min,
    max,
  )
  self.value_field(
    sc,
    parent,
    key,
    label,
    value,
    on_change,
    double_ops(spec, () => Some(value())),
    scrub~,
    enabled~,
    error~,
    invalid_message?,
    show_label~,
    width~,
  )
}

///|
/// Like number_input, with None for a blank commit. A step from blank starts
/// at zero. A malformed draft stays invalid and never calls on_change.
pub fn Ui::optional_number_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> Double?,
  on_change : (Double?) -> Unit,
  min? : Double,
  max? : Double,
  step~ : Double = 1.0,
  precision? : Int32,
  scrub~ : Bool = false,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  invalid_message? : String,
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let spec = NumberSpec::new(
    precision.map(n => n.max(0).min(10)),
    step,
    min,
    max,
  )
  let base = double_ops(spec, value)
  let ops : FieldOps[Double?] = {
    display: base.display,
    show: v => match v {
      Some(n) => spec.show(n)
      None => ""
    },
    read: (text, locale) => {
      if text.trim().is_empty() {
        Some(None)
      } else {
        (base.read)(text, locale).map(n => Some(n))
      }
    },
    step_value: (v, n) => Some((base.step_value)(v.unwrap_or(0.0), n)),
    ax_range: v => match v {
      Some(n) => (base.ax_range)(n)
      None => None
    },
    at_lo: v => v is Some(n) && (base.at_lo)(n),
    at_hi: v => v is Some(n) && (base.at_hi)(n),
    empty: Some(None),
    blank_start: Some(None),
    lo_value: (base.lo_value).map(n => Some(n)),
    hi_value: (base.hi_value).map(n => Some(n)),
  }
  self.value_field(
    sc,
    parent,
    key,
    label,
    value,
    on_change,
    ops,
    scrub~,
    enabled~,
    error~,
    invalid_message?,
    show_label~,
    width~,
  )
}

///|
/// The operations of one number type for `value_field`: how its value is
/// shown in the editing locale, read back, stepped, and described to
/// assistive technology. `empty` is what a blank commit sends, if a blank
/// is a value at all; `blank_start` is where a step from blank begins.
priv struct FieldOps[T] {
  display : (Locale?) -> String
  show : (T) -> String
  read : (String, Locale?) -> T?
  step_value : (T, Int64) -> T?
  ax_range : (T) -> @signal.AxRange?
  at_lo : (T) -> Bool
  at_hi : (T) -> Bool
  empty : T?
  blank_start : T?
  lo_value : T?
  hi_value : T?
}

///|
/// The `Double` operations: decimal stepping and settling, grouped display.
fn double_ops(
  spec : NumberSpec,
  value : () -> Double?,
) -> FieldOps[Double] {
  let settled_limit = (d : Decimal?) => d.bind(x => spec.settle(x))
  {
    display: locale => {
      guard value() is Some(n) else { return "" }
      let raw = spec.show(n)
      locale.map(f => f.group(raw)).unwrap_or(raw)
    },
    show: v => spec.show(v),
    read: (text, locale) => {
      let parsed = match locale {
        Some(f) => f.decimal(text)
        None => number_parse(text)
      }
      parsed.bind(d => spec.settle(d))
    },
    step_value: (v, n) => {
      match Decimal::of(v) {
        Some(d) => spec.settle(d.plus(n.to_int(), spec.step))
        None => None
      }
    },
    ax_range: v => {
      let lo = spec.min.bind(d => d.to_double())
      let hi = spec.max
        .bind(d => d.to_double())
        .map(h => h.max(lo.unwrap_or(h)))
      let bounded = v.max(lo.unwrap_or(v))
      @signal.AxRange::optional(
        bounded.min(hi.unwrap_or(bounded)),
        lo,
        hi,
        spec.step.to_double().unwrap_or(1.0),
      )
    },
    at_lo: v =>
      spec.min is Some(lo) && Decimal::of(v) is Some(d) && d <= lo,
    at_hi: v =>
      spec.max is Some(hi) && Decimal::of(v) is Some(d) && d >= hi,
    empty: None,
    blank_start: None,
    lo_value: settled_limit(spec.min),
    hi_value: settled_limit(spec.max),
  }
}

///|
/// One number field for every number type, on `FieldOps`. With `scrub`, a
/// pointer-only handle beside the field drags the value: Shift moves ten
/// times faster, Alt ten times finer. The handle is no Tab stop and is
/// hidden from assistive technology; the field keeps the keyboard path.
fn[T : Eq] Ui::value_field(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> T,
  on_change : (T) -> Unit,
  ops : FieldOps[T],
  scrub~ : Bool = false,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  invalid_message? : String,
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let graph = sc.graph()
  let (buffer, draft, refused, reset) = self.formatted_draft(
    sc,
    locale => (ops.display)(locale),
  )
  let parse = () => (ops.read)(buffer.text(), draft.val)
  let current = () => {
    buffer.display() |> ignore
    if buffer.is_dirty() {
      parse()
    } else {
      Some(value())
    }
  }
  let refuse = () => refused.set_if_changed(true) |> ignore
  let send = (v : T) => {
    if v != graph.untrack(value) {
      on_change(v)
    }
    reset()
  }
  let blank = () =>
    ops.empty is Some(_) && buffer.text().trim().is_empty()
  let commit = () => {
    if buffer.is_dirty() && !buffer.is_composing() {
      if blank() && ops.empty is Some(v) {
        send(v)
        return
      }
      match parse() {
        Some(v) => send(v)
        None => refuse()
      }
    }
  }
  let move_by = (steps : Int64) => {
    if !buffer.is_composing() {
      let start = if blank() {
        ops.blank_start
      } else {
        graph.untrack(current)
      }
      match start {
        Some(v) =>
          if (ops.step_value)(v, steps) is Some(next) {
            send(next)
          }
        None => refuse()
      }
    }
  }
  let message = () => {
    if refused.get() {
      buffer.display() |> ignore
      if !blank() && parse() is None {
        return invalid_message.unwrap_or_else(() => {
          self.word(InvalidNumber, "Enter a number")
        })
      }
    }
    error()
  }
  let at_min = () =>
    current() is Some(v) && (ops.at_lo)(v)
  let at_max = () =>
    current() is Some(v) && (ops.at_hi)(v)
  let drag_start : Ref[T?] = Ref(None)
  let field = self.text_input_with(
    sc,
    parent,
    key,
    buffer,
    label,
    show_label,
    message,
    enabled,
    None,
    false,
    width,
    self.metrics.peek().control_h(),
    identity_layout,
    row => {
      if scrub {
        let handle = self.add_box(sc, row, part_key(key, 0x53435242UL))
        handle.bind_layout(() => {
          let h = self.metrics.get().control_h()
          {
            ..@engine.LayoutStyle::default()
              .with_w(Pt(h))
              .with_h(Pt(h)),
            direction: Row,
            align_items: Center,
            justify_content: Center,
            flex_shrink: 0.0,
            border_width: 1.0,
          }
        })
        handle.bind_paint(() => {
          Some(
            self.palette
              .get()
              .control_style(Outline, disabled=!enabled())
              .paint(self.metrics.get().radius(Md)),
          )
        })
        handle.bind_control_flags(() => {
          control_flags(enabled(), 0U, focusable=false)
        })
        let glyph = self.add_text(
          sc,
          handle,
          0UL,
          () => "↔",
          size=m => m.font_size_pt,
          color=p => p.text_muted,
        )
        self.driver.set_ax_hidden(glyph, true) |> ignore
        self.driver.set_ax_hidden(handle, true) |> ignore
        self.driver.on_drag(handle, ev => {
          guard enabled() && !buffer.is_composing() else { return }
          match ev.phase {
            Down => drag_start.val = graph.untrack(current)
            Move =>
              if drag_start.val is Some(v0) {
                let steps = scrub_steps(
                  (ev.x - ev.start_x).to_double(),
                  shift=(ev.mods & @engine.mod_shift) != 0U,
                  alt=(ev.mods & @engine.mod_alt) != 0U,
                )
                let next = (ops.step_value)(v0, steps)
                if next is Some(next) && next != graph.untrack(value) {
                  on_change(next)
                }
                // Show what the app holds, accepted or refused.
                buffer.set_text(
                  (ops.show)(graph.untrack(value)),
                )
                |> ignore
              }
            Up | Cancel => drag_start.val = None
          }
        })
        |> ignore
      }
      self.hold_button(
        sc,
        row,
        part_key(key, 0x44454352UL),
        "−",
        () => self.word(Decrease(label), "Decrease \{label}"),
        () => move_by(-1L),
        () => enabled() && !at_min(),
      )
      self.hold_button(
        sc,
        row,
        part_key(key, 0x494E4352UL),
        "+",
        () => self.word(Increase(label), "Increase \{label}"),
        () => move_by(1L),
        () => enabled() && !at_max(),
      )
    },
  )
  self.driver.on_ax_step(field, n => move_by(n.to_int64())) |> ignore
  sc.effect(() => {
    let role : @signal.AxRole = match current() {
      Some(v) =>
        match (ops.ax_range)(v) {
          Some(r) => SpinButton(r)
          None => TextField
        }
      None => TextField
    }
    self.driver.set_ax_role(field, Some(role)) |> ignore
    if current() is Some(v) {
      self.driver.set_ax_value(field, (ops.show)(v)) |> ignore
    }
  })
  self.on_leave(sc, field, enabled, commit)
  self.driver.on_keys(
    field,
    () => {
      guard enabled() else { return [] }
      let shift = @engine.mod_shift
      let keys = [
        (return_chord(), commit),
        (@engine.chord_key(0U, @engine.vk_up), () => move_by(1L)),
        (@engine.chord_key(0U, @engine.vk_down), () => move_by(-1L)),
        (@engine.chord_key(shift, @engine.vk_up), () => move_by(10L)),
        (@engine.chord_key(shift, @engine.vk_down), () => move_by(-10L)),
        (@engine.chord_key(0U, @engine.vk_page_up), () => move_by(10L)),
        (@engine.chord_key(0U, @engine.vk_page_down), () => move_by(-10L)),
      ]
      if buffer.is_dirty() {
        keys.push((@engine.chord_key(0U, @engine.vk_escape), reset))
      } else if ops.lo_value is Some(lo) && ops.hi_value is Some(hi) {
        keys.push((@engine.chord_key(0U, @engine.vk_home), () => send(lo)))
        keys.push((@engine.chord_key(0U, @engine.vk_end), () => send(hi)))
      }
      keys
    },
    repeat=arrow_repeats,
  )
  |> ignore
  field
}

///|
/// Keep the editing locale until commit or reset, even across IME composition.
fn Ui::formatted_draft(
  self : Ui,
  sc : @signal.Scope,
  show : (Locale?) -> String,
) -> (@signal.TextBuffer, Ref[Locale?], @signal.Signal[Bool], () -> Unit) {
  let draft = Ref(self.locale_now())
  let refused = sc.signal(false)
  let buffer = @signal.TextBuffer::new(
    sc,
    initial=sc.graph().untrack(() => show(draft.val)),
  )
  let reset = () => {
    refused.set_if_changed(false) |> ignore
    draft.val = self.locale_now()
    buffer.set_text(sc.graph().untrack(() => show(draft.val))) |> ignore
  }
  let composing = sc.memo(() => {
    buffer.display() |> ignore
    buffer.is_composing()
  })
  sc.effect(() => {
    let l = self.locale_now()
    let text = show(l)
    if !composing.get() && !buffer.is_dirty() {
      draft.val = l
      if buffer.text() != text {
        buffer.set_text(text) |> ignore
      }
    }
  })
  (buffer, draft, refused, reset)
}
