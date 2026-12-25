///|
/// Parse a whole `Int64` from decimal text: an optional sign, then digits.
/// Nothing else is admitted, and a value outside the range is `None`, so
/// 9007199254740993 and the extremes keep every digit (no `Double` is
/// involved). Surrounding spaces are ignored.
pub fn parse_int64_exact(text : String) -> Int64? {
  let text = text.trim()
  guard !text.is_empty() else { return None }
  let negative = text.has_prefix("-")
  let digits = if negative || text.has_prefix("+") { text[1:] } else { text }
  guard !digits.is_empty() &&
    digits.iter().all(c => c >= '0' && c <= '9') else {
    return None
  }
  let limit : UInt64 = if negative { 9223372036854775808UL } else { 9223372036854775807UL }
  let mut acc : UInt64 = 0UL
  for c in digits {
    let d = (c.to_int() - 48).to_uint64()
    if acc > (limit - d) / 10UL {
      return None
    }
    acc = acc * 10UL + d
  }
  if negative {
    if acc == 9223372036854775808UL {
      Some(-9223372036854775807L - 1L)
    } else {
      Some(-(acc.reinterpret_as_int64()))
    }
  } else {
    Some(acc.reinterpret_as_int64())
  }
}

///|
/// Parse a whole `UInt64` from decimal text: an optional `+`, then digits.
/// A minus, anything else, or a value above the maximum is `None`.
pub fn parse_uint64_exact(text : String) -> UInt64? {
  let text = text.trim()
  guard !text.is_empty() else { return None }
  let digits = if text.has_prefix("+") { text[1:] } else { text }
  guard !digits.is_empty() &&
    digits.iter().all(c => c >= '0' && c <= '9') else {
    return None
  }
  let limit = 18446744073709551615UL
  let mut acc : UInt64 = 0UL
  for c in digits {
    let d = (c.to_int() - 48).to_uint64()
    if acc > (limit - d) / 10UL {
      return None
    }
    acc = acc * 10UL + d
  }
  Some(acc)
}

///|
/// `value` moved by `steps` steps of `step`, clamped to the limits (a
/// missing limit is the type's end) and saturated instead of wrapping.
/// A non-positive step counts as 1.
pub fn int64_stepped(
  value : Int64,
  steps : Int64,
  step : Int64,
  min? : Int64,
  max? : Int64,
) -> Int64 {
  let lo = min.unwrap_or(-9223372036854775807L - 1L)
  let hi = max.unwrap_or(9223372036854775807L)
  let hi = hi.max(lo)
  let step = if step > 0L { step } else { 1L }
  let v = value.clamp(min=lo, max=hi)
  if steps == 0L {
    return v
  }
  if steps > 0L {
    let room = (hi.reinterpret_as_uint64() - v.reinterpret_as_uint64())
    // Compare in the unsigned domain only when both share the sign bit area:
    // use the checked path below for the general case.
    let _ = room
    let mut out = v
    let mut left = steps
    while left > 0L {
      if out > hi - step {
        return hi
      }
      out = out + step
      left = left - 1L
    }
    out
  } else {
    let mut out = v
    let mut left = steps
    while left < 0L {
      if out < lo + step {
        return lo
      }
      out = out - step
      left = left + 1L
    }
    out
  }
}

///|
/// `value` moved by `steps` steps of `step` for `UInt64`; see `int64_stepped`.
pub fn uint64_stepped(
  value : UInt64,
  steps : Int64,
  step : UInt64,
  min? : UInt64,
  max? : UInt64,
) -> UInt64 {
  let lo = min.unwrap_or(0UL)
  let hi = max.unwrap_or(18446744073709551615UL)
  let hi = hi.max(lo)
  let step = if step > 0UL { step } else { 1UL }
  let v = value.clamp(min=lo, max=hi)
  let mut out = v
  if steps > 0L {
    let mut left = steps
    while left > 0L {
      if out > hi - step {
        return hi
      }
      out = out + step
      left = left - 1L
    }
  } else {
    let mut left = steps
    while left < 0L {
      if out < lo + step {
        return lo
      }
      out = out - step
      left = left + 1L
    }
  }
  out
}

///|
/// Whole steps for a scrub drag of `dx` pixels: half a step per pixel,
/// Shift ten times larger, Alt ten times finer. The sign follows `dx`;
/// fractions are dropped, so a fine drag must travel to count.
pub fn scrub_steps(dx : Double, shift~ : Bool, alt~ : Bool) -> Int64 {
  guard dx.is_finite() else { return 0L }
  let per_pixel = if shift {
    5.0
  } else if alt {
    0.05
  } else {
    0.5
  }
  (dx * per_pixel).to_int64()
}

///|
priv struct IntOps[T] {
  parse : (String) -> T?
  show : (T) -> String
  stepped : (T, Int64) -> T
  at_lo : (T) -> Bool
  at_hi : (T) -> Bool
  ax_range : (T) -> @signal.AxRange?
}

///|
/// An exact integer field on `Int64`. The value never passes through a
/// `Double`, so 9007199254740993 stays itself. Commit, step buttons, keys
/// and limits follow `Ui::number_input`; the text may carry a sign.
/// With `scrub` a handle beside the field drags the value: Shift moves
/// ten times faster, Alt ten times finer (see `scrub_steps`).
/// The assistive range is the protocol's `Double` approximation; the
/// field's own text and value stay exact.
pub fn Ui::int64_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> Int64,
  on_change : (Int64) -> Unit,
  min? : Int64,
  max? : Int64,
  step~ : Int64 = 1L,
  scrub~ : Bool = false,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  invalid_message? : String,
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let lo = min
  let hi = max
  self.int_field(
    sc,
    parent,
    key,
    label,
    value,
    on_change,
    {
      parse: parse_int64_exact,
      show: v => v.to_string(),
      stepped: (v, n) => int64_stepped(v, n, step, min?=lo, max?=hi),
      at_lo: v => lo is Some(l) && v <= l,
      at_hi: v => hi is Some(h) && v >= h,
      ax_range: v => @signal.AxRange::optional(
        v.to_double(),
        lo.map(x => x.to_double()),
        hi.map(x => x.to_double()),
        step.to_double(),
      ),
    },
    scrub~,
    enabled~,
    error~,
    invalid_message?,
    show_label~,
    width~,
  )
}

///|
/// An exact integer field on `UInt64`; see `Ui::int64_input`. A minus sign
/// is not admitted.
pub fn Ui::uint64_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> UInt64,
  on_change : (UInt64) -> Unit,
  min? : UInt64,
  max? : UInt64,
  step~ : UInt64 = 1UL,
  scrub~ : Bool = false,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  invalid_message? : String,
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let lo = min
  let hi = max
  self.int_field(
    sc,
    parent,
    key,
    label,
    value,
    on_change,
    {
      parse: parse_uint64_exact,
      show: v => v.to_string(),
      stepped: (v, n) => uint64_stepped(v, n, step, min?=lo, max?=hi),
      at_lo: v => lo is Some(l) && v <= l,
      at_hi: v => hi is Some(h) && v >= h,
      ax_range: v => @signal.AxRange::optional(
        v.to_double(),
        lo.map(x => x.to_double()),
        hi.map(x => x.to_double()),
        step.to_double(),
      ),
    },
    scrub~,
    enabled~,
    error~,
    invalid_message?,
    show_label~,
    width~,
  )
}

///|
fn[T : Eq] Ui::int_field(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> T,
  on_change : (T) -> Unit,
  ops : IntOps[T],
  scrub~ : Bool = false,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  invalid_message? : String,
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let graph = sc.graph()
  let refused = sc.signal(false)
  let buffer = @signal.TextBuffer::new(
    sc,
    initial=graph.untrack(() => (ops.show)(value())),
  )
  buffer.keep_history()
  let reset = () => {
    refused.set_if_changed(false) |> ignore
    buffer.set_text(graph.untrack(() => (ops.show)(value()))) |> ignore
  }
  let current = () => {
    buffer.display() |> ignore
    if buffer.is_dirty() {
      (ops.parse)(buffer.text())
    } else {
      Some(value())
    }
  }
  let send = (v : T) => {
    if v != graph.untrack(value) {
      on_change(v)
    }
    reset()
  }
  let commit = () => {
    if buffer.is_dirty() && !buffer.is_composing() {
      match (ops.parse)(buffer.text()) {
        Some(v) => send((ops.stepped)(v, 0L))
        None => refused.set_if_changed(true) |> ignore
      }
    }
  }
  let move_by = (steps : Int64) => {
    if !buffer.is_composing() {
      match graph.untrack(current) {
        Some(v) => send((ops.stepped)(v, steps))
        None => refused.set_if_changed(true) |> ignore
      }
    }
  }
  let message = () => {
    if refused.get() &&
      !buffer.text().trim().is_empty() &&
      (ops.parse)(buffer.text()) is None {
      return invalid_message.unwrap_or_else(() => {
        self.word(InvalidNumber, "Enter a number")
      })
    }
    error()
  }
  sc.effect(() => {
    let shown = (ops.show)(value())
    if !buffer.is_composing() && !buffer.is_dirty() && buffer.text() != shown {
      buffer.set_text(shown) |> ignore
    }
  })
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
            ..@engine.LayoutStyle::default().with_w(Pt(h)).with_h(Pt(h)),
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
        handle.bind_control_flags(() => control_flags(enabled(), 0U))
        let glyph = self.add_text(
          sc,
          handle,
          0UL,
          () => "↔",
          size=m => m.font_size_pt,
          color=p => p.text_muted,
        )
        self.driver.set_ax_hidden(glyph, true) |> ignore
        self.driver.set_ax_role(handle, Some(Button)) |> ignore
        self.bind_ax_label(sc, handle, () => label)
        self.driver.on_drag(handle, ev => {
          guard enabled() && !buffer.is_composing() else { return }
          match ev.phase {
            Down =>
              drag_start.val = graph.untrack(current)
            Move =>
              if drag_start.val is Some(v0) {
                let steps = scrub_steps(
                  (ev.x - ev.start_x).to_double(),
                  shift=(ev.mods & @engine.mod_shift) != 0U,
                  alt=(ev.mods & @engine.mod_alt) != 0U,
                )
                let next = (ops.stepped)(v0, steps)
                if next != value() {
                  on_change(next)
                  refused.set_if_changed(false) |> ignore
                  buffer.set_text((ops.show)(next)) |> ignore
                }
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
        () => {
          enabled() &&
          !(current() is Some(v) && (ops.at_lo)(v))
        },
      )
      self.hold_button(
        sc,
        row,
        part_key(key, 0x494E4352UL),
        "+",
        () => self.word(Increase(label), "Increase \{label}"),
        () => move_by(1L),
        () => {
          enabled() &&
          !(current() is Some(v) && (ops.at_hi)(v))
        },
      )
    },
  )
  self.driver.on_ax_step(field, n => move_by(n.to_int64())) |> ignore
  sc.effect(() => {
    let v = value()
    self.driver.set_ax_role(
      field,
      Some(
        match (ops.ax_range)(v) {
          Some(r) => SpinButton(r)
          None => TextField
        },
      ),
    )
    |> ignore
    self.driver.set_ax_value(field, (ops.show)(v)) |> ignore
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
      }
      keys
    },
    repeat=arrow_repeats,
  )
  |> ignore
  field
}
