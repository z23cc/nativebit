///|
/// Parse a whole `Int64` from decimal text: an optional sign, then digits.
/// Nothing else is admitted, and a value outside the range is `None`, so
/// 9007199254740993 and the extremes keep every digit (no `Double` is
/// involved). Surrounding spaces are ignored.
fn parse_int64_exact(text : String) -> Int64? {
  let text = text.trim()
  guard !text.is_empty() else { return None }
  let negative = text.has_prefix("-")
  let digits = if negative || text.has_prefix("+") { text[1:] } else { text }
  guard !digits.is_empty() && digits.iter().all(c => c >= '0' && c <= '9') else {
    return None
  }
  let limit : UInt64 = if negative {
    9223372036854775808UL
  } else {
    9223372036854775807UL
  }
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
      Some(-acc.reinterpret_as_int64())
    }
  } else {
    Some(acc.reinterpret_as_int64())
  }
}

///|
/// Parse a whole `UInt64` from decimal text: an optional `+`, then digits.
/// A minus, anything else, or a value above the maximum is `None`.
fn parse_uint64_exact(text : String) -> UInt64? {
  let text = text.trim()
  guard !text.is_empty() else { return None }
  let digits = if text.has_prefix("+") { text[1:] } else { text }
  guard !digits.is_empty() && digits.iter().all(c => c >= '0' && c <= '9') else {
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
/// A non-positive step counts as 1. Constant time: the distance to the
/// limit is divided by the step, in the unsigned order-preserving domain.
fn int64_stepped(
  value : Int64,
  steps : Int64,
  step : Int64,
  min? : Int64,
  max? : Int64,
) -> Int64 {
  let flip = 0x8000000000000000UL
  let ordered = (v : Int64) => v.reinterpret_as_uint64() ^ flip
  let back = (u : UInt64) => (u ^ flip).reinterpret_as_int64()
  let lo = min.unwrap_or(-9223372036854775807L - 1L)
  let hi = max.unwrap_or(9223372036854775807L).max(lo)
  let step = if step > 0L { step } else { 1L }
  let step_u = step.reinterpret_as_uint64()
  let v = ordered(value.clamp(min=lo, max=hi))
  if steps == 0L {
    return back(v)
  }
  if steps > 0L {
    let room = ordered(hi) - v
    let count = steps.reinterpret_as_uint64()
    if count > room / step_u {
      hi
    } else {
      back(v + count * step_u)
    }
  } else {
    let room = v - ordered(lo)
    let count = 0UL - steps.reinterpret_as_uint64()
    if count > room / step_u {
      lo
    } else {
      back(v - count * step_u)
    }
  }
}

///|
/// `value` moved by `steps` steps of `step` for `UInt64`; see `int64_stepped`.
fn uint64_stepped(
  value : UInt64,
  steps : Int64,
  step : UInt64,
  min? : UInt64,
  max? : UInt64,
) -> UInt64 {
  let lo = min.unwrap_or(0UL)
  let hi = max.unwrap_or(18446744073709551615UL).max(lo)
  let step = if step > 0UL { step } else { 1UL }
  let v = value.clamp(min=lo, max=hi)
  if steps == 0L {
    return v
  }
  if steps > 0L {
    let count = steps.reinterpret_as_uint64()
    if count > (hi - v) / step {
      hi
    } else {
      v + count * step
    }
  } else {
    let count = 0UL - steps.reinterpret_as_uint64()
    if count > (v - lo) / step {
      lo
    } else {
      v - count * step
    }
  }
}

///|
/// Whole steps for a scrub drag of `dx` pixels: half a step per pixel,
/// Shift ten times larger, Alt ten times finer. The sign follows `dx`;
/// fractions are dropped, so a fine drag must travel to count.
fn scrub_steps(dx : Double, shift~ : Bool, alt~ : Bool) -> Int64 {
  guard dx.is_finite() else { return 0L }
  let per_pixel = if shift { 5.0 } else if alt { 0.05 } else { 0.5 }
  (dx * per_pixel).to_int64()
}

///|
/// An exact integer field on `Int64`. The value never passes through a
/// `Double`, so 9007199254740993 stays itself. Commit, step buttons, keys
/// and limits follow `Ui::number_input`; the text may carry a sign.
/// With `scrub` a pointer-only handle beside the field drags the value:
/// Shift moves ten times faster, Alt ten times finer (see `scrub_steps`).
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
  self.value_field(
    sc,
    parent,
    key,
    label,
    value,
    on_change,
    {
      display: _ => value().to_string(),
      show: v => v.to_string(),
      read: (text, _) => {
        parse_int64_exact(text).map(v => {
          int64_stepped(v, 0L, step, min?=lo, max?=hi)
        })
      },
      step_value: (v, n) => Some(int64_stepped(v, n, step, min?=lo, max?=hi)),
      ax_range: v => {
        @signal.AxRange::optional(
          v.to_double(),
          lo.map(x => x.to_double()),
          hi.map(x => x.to_double()),
          step.to_double(),
        )
      },
      at_lo: v => lo is Some(l) && v <= l,
      at_hi: v => hi is Some(h) && v >= h,
      empty: None,
      blank_start: None,
      lo_value: lo,
      hi_value: hi,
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
  self.value_field(
    sc,
    parent,
    key,
    label,
    value,
    on_change,
    {
      display: _ => value().to_string(),
      show: v => v.to_string(),
      read: (text, _) => {
        parse_uint64_exact(text).map(v => {
          uint64_stepped(v, 0L, step, min?=lo, max?=hi)
        })
      },
      step_value: (v, n) => Some(uint64_stepped(v, n, step, min?=lo, max?=hi)),
      ax_range: v => {
        @signal.AxRange::optional(
          v.to_double(),
          lo.map(x => x.to_double()),
          hi.map(x => x.to_double()),
          step.to_double(),
        )
      },
      at_lo: v => lo is Some(l) && v <= l,
      at_hi: v => hi is Some(h) && v >= h,
      empty: None,
      blank_start: None,
      lo_value: lo,
      hi_value: hi,
    },
    scrub~,
    enabled~,
    error~,
    invalid_message?,
    show_label~,
    width~,
  )
}
