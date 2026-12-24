///|
/// A time of day on the 24 hour clock, without date or zone.
#derive(Eq, Compare)
pub struct TimeOfDay {
  hour : Int32
  minute : Int32
  second : Int32
}

///|
/// Hours 0–23, minutes and seconds 0–59.
pub fn TimeOfDay::new(
  hour : Int32,
  minute : Int32,
  second~ : Int32 = 0,
) -> TimeOfDay? {
  guard hour >= 0 &&
    hour <= 23 &&
    minute >= 0 &&
    minute <= 59 &&
    second >= 0 &&
    second <= 59 else {
    return None
  }
  Some({ hour, minute, second, })
}

///|
/// ISO 8601 extended time (HH:MM:SS).
pub fn TimeOfDay::iso(self : TimeOfDay) -> String {
  date_digits(self.hour, 2) +
  ":" +
  date_digits(self.minute, 2) +
  ":" +
  date_digits(self.second, 2)
}

///|
priv enum TimeSegment {
  Hour
  Minute
  Second
  /// AM or PM, as 0 or 1.
  Period
}

///|
fn TimeSegment::name(self : TimeSegment, ui : Ui) -> String {
  match self {
    Hour => ui.word(Hour, "hour")
    Minute => ui.word(Minute, "minute")
    Second => ui.word(Second, "second")
    Period => ui.word(Period, "AM/PM")
  }
}

///|
/// How a time is taken apart into segments, and the limits it is kept in.
priv struct TimeSpec {
  hour12 : Bool
  min : TimeOfDay
  max : TimeOfDay
}

///|
fn TimeSpec::range(self : TimeSpec, segment : TimeSegment) -> (Int32, Int32) {
  match segment {
    Hour => if self.hour12 { (1, 12) } else { (0, 23) }
    Minute | Second => (0, 59)
    Period => (0, 1)
  }
}

///|
fn TimeSpec::read(
  self : TimeSpec,
  time : TimeOfDay,
  segment : TimeSegment,
) -> Int32 {
  match segment {
    Hour if self.hour12 => (time.hour + 11) % 12 + 1
    Hour => time.hour
    Minute => time.minute
    Second => time.second
    Period => time.hour / 12
  }
}

///|
/// `time` with one segment changed. On the 12 hour clock an hour stays in its half of the day.
fn TimeSpec::write(
  self : TimeSpec,
  time : TimeOfDay,
  segment : TimeSegment,
  n : Int32,
) -> TimeOfDay {
  match segment {
    Hour if self.hour12 => { ..time, hour: time.hour / 12 * 12 + n % 12, }
    Hour => { ..time, hour: n, }
    Minute => { ..time, minute: n, }
    Second => { ..time, second: n, }
    Period => { ..time, hour: time.hour % 12 + n * 12, }
  }
}

///|
fn TimeSpec::clamp(self : TimeSpec, time : TimeOfDay) -> TimeOfDay {
  if time < self.min {
    self.min
  } else if time > self.max {
    self.max
  } else {
    time
  }
}

///|
/// One step up or down in a segment. It wraps inside the segment and touches no other one; a step
/// that would pass a limit stops there, and a wrap to a time outside the limits does nothing.
fn TimeSpec::step(
  self : TimeSpec,
  time : TimeOfDay,
  segment : TimeSegment,
  delta : Int32,
) -> TimeOfDay {
  let (low, high) = self.range(segment)
  let size = high - low + 1
  let n = (self.read(time, segment) - low + delta + size) % size + low
  let next = self.write(time, segment, n)
  let limited = self.clamp(next)
  if limited == next {
    next
  } else if segment is Period {
    if self.read(limited, Period) == n {
      limited
    } else {
      time
    }
  } else if (next > time) == (delta > 0) {
    limited
  } else {
    time
  }
}

///|
/// A time in segments: hour, minute, with `seconds` the second, and with `hour12` AM/PM. The
/// caller owns `value`; `on_change` gets the whole next time.
///
/// - Each segment is a Tab stop, and Left and Right move between them. Up and Down step the
///   segment and wrap inside it.
/// - Digits fill the segment and move on once no further digit fits: 9 in the hour is nine at
///   once, 1 waits for a second digit. A second digit that makes no hour, such as 4 after 2, does
///   nothing. A single digit counts with the next change or when the segment loses focus; Backspace
///   or Escape drops it. A and P, or Up and Down, set the half of the day.
/// - A disabled field keeps such a digit, dimmed, and sends nothing. A caller that ignores a change
///   gets its own time shown again, and an unmounted field loses the digit.
/// - `min` and `max` hold: a time past a limit becomes the limit. A `min` after `max` is ignored
///   with it; a range over midnight is not supported.
/// - `error` marks the field and is shown below it.
/// - Each time segment is a spin button with a separate name and formatted value.
///
/// Returns the field's box.
pub fn Ui::time_field(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> TimeOfDay,
  on_change : (TimeOfDay) -> Unit,
  min? : TimeOfDay,
  max? : TimeOfDay,
  seconds~ : Bool = false,
  hour12? : Bool,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  show_label~ : Bool = true,
) -> @signal.NodeHandle {
  self.live_time_field(
    sc,
    parent,
    key,
    () => label,
    value,
    on_change,
    min?,
    max?,
    seconds~,
    hour12?,
    enabled~,
    error~,
    show_label~,
  )
}

///|
fn Ui::live_time_field(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  value : () -> TimeOfDay,
  on_change : (TimeOfDay) -> Unit,
  min? : TimeOfDay,
  max? : TimeOfDay,
  seconds~ : Bool = false,
  hour12? : Bool,
  enabled~ : () -> Bool = always,
  error~ : () -> String = no_error,
  show_label~ : Bool = true,
) -> @signal.NodeHandle {
  let day_start : TimeOfDay = { hour: 0, minute: 0, second: 0, }
  let day_end : TimeOfDay = { hour: 23, minute: 59, second: 59, }
  let low = min.unwrap_or(day_start)
  let high = max.unwrap_or(day_end)
  let has_error = () => !error().is_empty()
  let outer = self.add_box(sc, parent, part_key(key, 0x4F555445UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    align_items: Start,
    flex_shrink: 0.0,
    gap: 4.0,
  })
  if show_label && !label().is_empty() {
    let caption = self.add_text(
      sc,
      outer,
      part_key(key, 0x4C41424CUL),
      label,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
    )
    self.driver.set_ax_hidden(caption, true) |> ignore
  }
  let field = self.add_box(sc, outer, key)
  field.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: 1.0,
      border_width: 1.0,
      pad_l: m.padding_pt,
      pad_r: m.padding_pt,
    }
  })
  let inside = self.driver.watch_focus(field)
  field.bind_paint(() => {
    let p = self.palette.get()
    let style = p.input_style(disabled=!enabled(), invalid=has_error())
    let paint = style.paint(self.metrics.get().radius(Md))
    Some(
      if inside() && enabled() && !has_error() {
        { ..paint, border_color: p.focus_ring, }
      } else {
        paint
      },
    )
  })
  self.driver.set_ax_role(field, Some(Group)) |> ignore
  self.bind_ax_label(sc, field, label)
  fn mount(
    sc : @signal.Scope,
    field : @signal.NodeHandle,
    hour12 : Bool,
    prefix : Bool,
  ) -> Unit {
    let spec : TimeSpec = if low > high {
      { hour12, min: day_start, max: day_end, }
    } else {
      { hour12, min: low, max: high, }
    }
    let graph = sc.graph()
    let now = () => graph.untrack(value)
    let segments : Array[TimeSegment] = [Hour, Minute]
    if seconds {
      segments.push(Second)
    }
    if hour12 {
      if prefix {
        segments.insert(0, Period)
      } else {
        segments.push(Period)
      }
    }
    // Per segment, a first digit that waits for its second.
    let pending : Array[@signal.Signal[Int32?]] = segments.map(_ => {
      sc.signal(None)
    })
    // The waiting digit of segment `i` when it is a value by itself, as 0 is not for a 12 hour clock.
    let waiting = (i : Int32) => {
      match pending[i].peek() {
        Some(n) if n >= spec.range(segments[i]).0 => Some(n)
        _ => None
      }
    }
    // The time as shown: the caller's, with the digits that wait in it. Every change starts here and
    // goes out as one, so a digit left waiting while the field was disabled is not lost to the next.
    let shown = () => {
      let mut time = now()
      for i, segment in segments {
        if waiting(i) is Some(n) {
          time = spec.write(time, segment, n)
        }
      }
      spec.clamp(time)
    }
    let send = (next : TimeOfDay) => {
      for i in 0..<segments.length() {
        if waiting(i) is Some(_) {
          pending[i].set(None)
        }
      }
      if next != now() {
        on_change(next)
      }
    }
    let settle = (i : Int32) => {
      if waiting(i) is Some(_) {
        send(shown())
      } else {
        pending[i].set_if_changed(None) |> ignore
      }
    }
    let nodes : Array[@signal.NodeHandle] = []
    let focus_at = (i : Int32) => {
      if nodes.get(i) is Some(node) {
        self.driver.focus_id(node.id()) |> ignore
      }
    }
    for i, segment in segments {
      if segment is (Minute | Second) {
        let colon = self.add_text(
          sc,
          field,
          0UL,
          () => ":",
          size=m => m.font_size_pt,
          color=p => if enabled() { p.text_muted } else { p.text_disabled },
        )
        self.driver.set_ax_hidden(colon, true) |> ignore
      }
      let node = self.add_box(
        sc,
        field,
        part_key_at(
          key,
          0x53454700UL,
          match segment {
            Hour => 0UL
            Minute => 1UL
            Second => 2UL
            Period => 3UL
          },
        ),
      )
      nodes.push(node)
      let focused = self.driver.watch_focus(node)
      let lit = () => focused() && enabled()
      let text = () => {
        if pending[i].get() is Some(n) {
          return date_digits(n, 2)
        }
        spec.segment_text(self, value(), segment)
      }
      node.bind_layout(() => {
        let m = self.metrics.get()
        let em : Float = if segment is Period { 2.0 } else { 1.6 }
        {
          ..@engine.LayoutStyle::default()
          .with_w(Pt(m.font_size_pt * em))
          .with_h(Pt(m.font_size_pt + 8.0)),
          direction: Row,
          align_items: Center,
          justify_content: Center,
          flex_shrink: 0.0,
          margin_l: if segment is Period {
            m.space(Xs)
          } else {
            0.0
          },
        }
      })
      node.bind_paint(() => {
        let base = @engine.PaintStyle::default()
        let p = self.palette.get()
        Some({
          ..base,
          bg: if lit() {
            p.accent
          } else {
            base.bg
          },
          radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
        })
      })
      node.bind_style_deltas(() => {
        if enabled() {
          [
            {
              mask: @engine.StateMask::hover(),
              patch: @engine.patch().bg(
                if lit() {
                  self.palette.get().accent
                } else {
                  self.palette.get().bg_hover
                },
              ),
            },
          ]
        } else {
          []
        }
      })
      node.bind_control_flags(() => control_flags(enabled(), 0U))
      let glyphs = self.add_text(
        sc,
        node,
        0UL,
        text,
        size=m => m.font_size_pt,
        color=p => {
          if lit() {
            p.control_style(Solid).foreground
          } else if enabled() {
            p.text_primary
          } else {
            p.text_disabled
          }
        },
      )
      self.driver.set_ax_hidden(glyphs, true) |> ignore
      sc.effect(() => {
        let (lo, hi) = spec.range(segment)
        let v = spec.read(shown(), segment)
        let range = @signal.AxRange::new(
          v.to_double(),
          lo.to_double(),
          hi.to_double(),
          1.0,
        ).unwrap()
        self.driver.set_ax_role(node, Some(SpinButton(range))) |> ignore
        self.driver.set_ax_value(node, text()) |> ignore
      })
      self.bind_ax_label(sc, node, () => "\{label()} \{segment.name(self)}")
      self.on_leave(sc, node, enabled, () => settle(i))
      let step = (delta : Int32) => {
        () => {
          // A digit that is no value yet has nothing to step from.
          if pending[i].peek() is None || waiting(i) is Some(_) {
            send(spec.step(shown(), segment, delta))
          }
        }
      }
      self.driver.on_ax_step(node, delta => step(delta)()) |> ignore
      let go = (to : Int32) => {
        () => {
          settle(i)
          focus_at(to)
        }
      }
      let digit = (d : Int32) => {
        () => {
          let (low, high) = spec.range(segment)
          let first = pending[i].peek()
          let n = first.unwrap_or(0) * 10 + d
          if first is None && d * 10 <= high {
            pending[i].set(Some(d))
          } else if n >= low && n <= high {
            pending[i].set(Some(n))
            send(shown())
            focus_at(i + 1)
          }
        }
      }
      self.driver.on_keys(
        node,
        () => {
          guard enabled() else { return [] }
          let keys = [
            (@engine.chord_key(0U, @engine.vk_up), step(1)),
            (@engine.chord_key(0U, @engine.vk_down), step(-1)),
            (@engine.chord_key(0U, @engine.vk_left), go(i - 1)),
            (@engine.chord_key(0U, @engine.vk_right), go(i + 1)),
          ]
          if segment is Period {
            let half = (n : Int32) => {
              () => {
                if spec.read(shown(), Period) != n {
                  send(spec.step(shown(), Period, 1))
                }
              }
            }
            keys.push((@engine.chord_char(0U, 'a'), half(0)))
            keys.push((@engine.chord_char(0U, 'p'), half(1)))
          } else {
            for d in 0..<10 {
              keys.push(
                (
                  @engine.chord_char(0U, ('0'.to_int() + d).unsafe_to_char()),
                  digit(d),
                ),
              )
            }
          }
          // Bound only with a digit to drop, so Escape still closes a dialog around the field.
          if pending[i].peek() is Some(_) {
            for vk in [@engine.vk_backspace, @engine.vk_escape] {
              keys.push((@engine.chord_key(0U, vk), () => pending[i].set(None)))
            }
          }
          keys
        },
        repeat=arrow_repeats,
      )
      |> ignore
    }
  }
  if self.locale is Some(read) {
    let mode = () => {
      let l = read()
      if !hour12.unwrap_or(!l.hour24) {
        return [1UL]
      }
      [if l.east() { 2UL } else { 3UL }]
    }
    @signal.for_each_in(sc, field, mode, (s, id) => {
      let row = self.new_box(s, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Row,
        align_items: Center,
        gap: 1,
      })
      mount(s, row, id != 1UL, id == 2UL)
      row
    })
  } else {
    mount(sc, field, hour12.unwrap_or(false), false)
  }
  @signal.show_in(sc, outer, has_error, child => {
    let message = self.new_text(
      child,
      part_key(key, 0x4552524FUL),
      error,
      size=m => m.label_size_pt,
      color=p => p.text_error,
    )
    self.driver.set_ax_error_message(message, Some(field)) |> ignore
    message
  })
  field
}

///|
fn TimeSpec::segment_text(
  self : TimeSpec,
  ui : Ui,
  time : TimeOfDay,
  segment : TimeSegment,
) -> String {
  let n = self.read(time, segment)
  match segment {
    Period =>
      if n == 0 {
        ui.word(Morning, "AM")
      } else {
        ui.word(Afternoon, "PM")
      }
    _ => date_digits(n, 2)
  }
}
