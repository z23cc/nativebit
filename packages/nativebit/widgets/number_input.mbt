///|
/// How long a step button is held before it repeats, and the time between repeats.
let hold_delay_ms : Int32 = 400

///|
let hold_every_ms : Int32 = 60

///|
/// `10^n` for the decimal counts used here, all exact in a `Double`.
fn pow10(n : Int32) -> Double {
  let mut p = 1.0
  for _ in 0..<n {
    p = p * 10.0
  }
  p
}

///|
/// The decimals of `v` that carry meaning: at most 10, and at most 15 digits in all, which is
/// what a `Double` holds. What lies beyond is the drift of binary fractions.
fn number_decimals(v : Double) -> Int32 {
  let mut left = 15
  let mut rest = v.abs()
  while rest >= 1.0 && left > 0 {
    rest = rest / 10.0
    left -= 1
  }
  left.min(10)
}

///|
/// `v` rounded half away from zero to `decimals`, or to the decimals that carry meaning.
fn number_round(v : Double, decimals : Int32?) -> Double {
  let own = number_decimals(v)
  let p = pow10(decimals.unwrap_or(own).min(own))
  let r = (v.abs() * p + 0.5).floor() / p
  if r == 0.0 {
    0.0
  } else if v < 0.0 {
    -r
  } else {
    r
  }
}

///|
/// `v` in plain decimal notation: exactly `decimals` of them, or as many as it needs.
fn number_text(v : Double, decimals : Int32?) -> String {
  let own = number_decimals(v)
  if own == 0 {
    return v.to_string()
  }
  let v = number_round(v, decimals)
  let shown = decimals.unwrap_or(own).min(own)
  let size = v.abs()
  let whole = size.floor()
  let p = pow10(shown)
  let part = ((size - whole) * p).round()
  // The part can round up to a whole one.
  let (whole, part) = if part >= p { (whole + 1.0, 0.0) } else { (whole, part) }
  let mut digits = part.to_int64().to_string()
  while digits.length() < shown {
    digits = "0" + digits
  }
  if shown == 0 {
    digits = ""
  }
  match decimals {
    Some(n) =>
      while digits.length() < n {
        digits = digits + "0"
      }
    None =>
      while digits.has_suffix("0") {
        digits = digits[:digits.length() - 1].to_owned()
      }
  }
  let sign = if v < 0.0 { "-" } else { "" }
  let whole = whole.to_int64().to_string()
  if digits.is_empty() {
    sign + whole
  } else {
    sign + whole + "." + digits
  }
}

///|
/// The number `text` spells: an optional sign, digits and at most one decimal point, in ASCII or
/// full-width forms. A comma is refused, since it groups digits in one locale and starts the
/// decimals in another.
fn number_parse(text : String) -> Double? {
  let mut negative = false
  let mut started = false
  let mut digits = 0
  let mut value = 0.0
  let mut decimals : Int32? = None
  for c in trim_spaces(text) {
    let code = c.to_int()
    let code = if code >= 0xFF01 && code <= 0xFF5E {
      code - 0xFEE0
    } else if c == '。' {
      '.'.to_int()
    } else if c == '−' {
      '-'.to_int()
    } else {
      code
    }
    if code >= '0'.to_int() && code <= '9'.to_int() {
      digits += 1
      match decimals {
        // Digits this far down cannot change the result, and `pow10` stays exact.
        Some(n) if n >= 20 => ()
        Some(n) => {
          value = value * 10.0 + (code - '0'.to_int()).to_double()
          decimals = Some(n + 1)
        }
        None => value = value * 10.0 + (code - '0'.to_int()).to_double()
      }
    } else if code == '.'.to_int() && decimals is None {
      decimals = Some(0)
    } else if !started && (code == '-'.to_int() || code == '+'.to_int()) {
      negative = code == '-'.to_int()
    } else {
      return None
    }
    started = true
  }
  guard digits > 0 && !value.is_inf() else { return None }
  let value = value / pow10(decimals.unwrap_or(0))
  Some(if negative && value != 0.0 { -value } else { value })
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
  label : String,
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
  self.driver.set_ax_label(node, label) |> ignore
  let again : Ref[@signal.Timer?] = Ref(None)
  let timer = self.driver.timer(sc, () => {
    if enabled() {
      fire()
      if again.val is Some(t) {
        t.start(hold_every_ms)
      }
    }
  })
  again.val = Some(timer)
  let inside = (ev : @signal.DragEvent) => {
    ev.x >= ev.rect.x &&
    ev.x < ev.rect.x + ev.rect.w &&
    ev.y >= ev.rect.y &&
    ev.y < ev.rect.y + ev.rect.h
  }
  // A release inside also clicks, for a press that has already fired.
  let click_done = Ref(false)
  self.driver.on_drag(node, ev => {
    match ev.phase {
      Down => {
        click_done.val = false
        timer.set_paused(false)
        timer.start(hold_delay_ms)
        fire()
      }
      Move => timer.set_paused(!inside(ev))
      Up => {
        timer.stop()
        click_done.val = inside(ev)
      }
      Cancel => {
        timer.stop()
        click_done.val = false
      }
    }
  })
  |> ignore
  self.driver.on_action(node, () => {
    if click_done.val {
      click_done.val = false
    } else {
      fire()
    }
  })
  |> ignore
}

///|
/// A number field with step buttons. The caller owns the value; `on_change` gets the next one when
/// the text is committed (Return or leaving the field) and on every step, never while typing.
///
/// - Up and Down step by `step`, with Shift by ten steps, as do Page Up and Page Down. The buttons
///   step once per press and repeat while held. A step starts from what is typed when that is a
///   number.
/// - Home and End go to the limits when both `min` and `max` are given and the text is not being
///   edited; else they move the caret. Where the platform sends them as caret commands (Windows,
///   web) they always do that.
/// - A commit clamps to the limits and rewrites the text. With `precision` a value is rounded to
///   that many decimals and always shows them; without it the text has as many as it needs, up to
///   10. Values are rounded in decimal, so 0.1 + 0.2 is 0.3. A typed value need not be a whole
///   number of steps.
/// - Text that is not a number stays, marks the field invalid with `invalid_message` and does not
///   reach `on_change`. Escape puts the last value back. `error` is the caller's own message.
/// - AX: no stepper role exists in NBAX v5, so it is a text field named `label` whose text is the
///   value, beside two buttons.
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
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  invalid_message~ : String = "Enter a number",
  show_label~ : Bool = true,
  width~ : Float = 200.0,
) -> @signal.NodeHandle {
  let decimals = precision.map(n => n.max(0).min(10))
  let step = if step > 0.0 { step } else { 1.0 }
  let settle = (v : Double) => {
    let v = number_round(v, decimals)
    let v = if max is Some(hi) && v > hi { hi } else { v }
    if min is Some(lo) && v < lo {
      lo
    } else {
      v
    }
  }
  let show = (v : Double) => number_text(v, decimals)
  let graph = sc.graph()
  let buffer = @signal.TextBuffer::new(sc, initial=show(graph.untrack(value)))
  let refused = sc.signal(false)
  // What is typed when that is a number, else the caller's value.
  let current = () => {
    buffer.display() |> ignore
    let own = value()
    if buffer.is_dirty() {
      number_parse(buffer.text()).unwrap_or(own)
    } else {
      own
    }
  }
  let reset = () => {
    refused.set_if_changed(false) |> ignore
    buffer.set_text(show(graph.untrack(value))) |> ignore
  }
  let send = (v : Double) => {
    if v != graph.untrack(value) {
      on_change(v)
    }
    reset()
  }
  let commit = () => {
    if buffer.is_dirty() && !buffer.is_composing() {
      match number_parse(buffer.text()) {
        Some(v) => send(settle(v))
        None => refused.set_if_changed(true) |> ignore
      }
    }
  }
  let move_by = (steps : Double) => {
    if !buffer.is_composing() {
      send(settle(graph.untrack(current) + steps * step))
    }
  }
  let message = () => {
    if refused.get() {
      buffer.display() |> ignore
      if number_parse(buffer.text()) is None {
        return invalid_message
      }
    }
    error()
  }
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
      self.hold_button(
        sc,
        row,
        part_key(key, 0x44454352UL),
        "−",
        "Decrease \{label}",
        () => move_by(-1.0),
        () => enabled() && !(min is Some(lo) && current() <= lo),
      )
      self.hold_button(
        sc,
        row,
        part_key(key, 0x494E4352UL),
        "+",
        "Increase \{label}",
        () => move_by(1.0),
        () => enabled() && !(max is Some(hi) && current() >= hi),
      )
    },
  )
  // The caller's value replaces the text, except under someone who is typing.
  sc.effect(() => {
    let text = show(value())
    graph.untrack(() => {
      let typing = buffer.is_dirty() &&
        field.is_alive() &&
        self.scene().focused_id() == field.id()
      if !typing {
        refused.set_if_changed(false) |> ignore
        buffer.set_text(text) |> ignore
      }
    })
  })
  self.driver.on_blur(field, () => if enabled() { commit() }) |> ignore
  self.driver.on_keys(
    field,
    () => {
      guard enabled() else { return [] }
      let shift = @engine.mod_shift
      let keys = [
        (return_chord(), commit),
        (@engine.chord_key(0U, @engine.vk_up), () => move_by(1.0)),
        (@engine.chord_key(0U, @engine.vk_down), () => move_by(-1.0)),
        (@engine.chord_key(shift, @engine.vk_up), () => move_by(10.0)),
        (@engine.chord_key(shift, @engine.vk_down), () => move_by(-10.0)),
        (@engine.chord_key(0U, @engine.vk_page_up), () => move_by(10.0)),
        (@engine.chord_key(0U, @engine.vk_page_down), () => move_by(-10.0)),
      ]
      if buffer.is_dirty() {
        keys.push((@engine.chord_key(0U, @engine.vk_escape), reset))
      } else if min is Some(lo) && max is Some(hi) {
        keys.push(
          (@engine.chord_key(0U, @engine.vk_home), () => send(settle(lo))),
        )
        keys.push(
          (@engine.chord_key(0U, @engine.vk_end), () => send(settle(hi))),
        )
      }
      keys
    },
    repeat=arrow_repeats,
  )
  |> ignore
  sc.effect(() => if !enabled() { reset() })
  field
}
