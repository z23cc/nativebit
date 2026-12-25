///|
fn Ui::group_row(
  self : Ui,
  sc : @signal.Scope,
  item : @signal.NodeHandle,
  header : ((@signal.Scope, @signal.NodeHandle, () -> String) -> Unit)?,
  heading : () -> String,
) -> @signal.NodeHandle {
  let box = self.new_box(sc, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0,
  })
  @signal.show_in(sc, box, () => !heading().is_empty(), s => {
    if header is Some(build) {
      let holder = self.new_box(s, 0UL, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(22)),
        overflow: Clip,
      })
      self.driver.set_ax_hidden(holder, true) |> ignore
      build(s, holder, heading)
      return holder
    }
    let text = self.new_text(
      s,
      0UL,
      heading,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
      layout={
        ..@engine.LayoutStyle::default().with_h(Pt(22)),
        pad_l: 8,
        pad_t: 3,
        overflow: Clip,
      },
    )
    self.driver.set_ax_hidden(text, true) |> ignore
    text
  })
  box.append(item) |> ignore
  box
}

///|
fn grouped_name(group : String, name : String) -> String {
  if group.is_empty() {
    name
  } else {
    group + " · " + name
  }
}

///|
pub struct CommandDetails {
  group : String
  keywords : Array[String]
  enabled : Bool
  checked : MenuMark?
}

///|
pub fn CommandDetails::new(
  group~ : String = "",
  keywords~ : Array[String] = [],
  enabled~ : Bool = true,
  checked? : MenuMark,
) -> CommandDetails {
  { group, keywords, enabled, checked, }
}

///|
struct CommandOptions {
  row_height : Float?
  row : ((@signal.Scope, @signal.NodeHandle, UInt32, () -> Bool, () -> Bool) -> Unit)?
  header : ((@signal.Scope, @signal.NodeHandle, () -> String) -> Unit)?
  details : (UInt32) -> CommandDetails
  searching : (() -> Bool)?
}

///|
/// Supplying searching delegates filtering and ordering to the application.
pub fn CommandOptions::new(
  details~ : (UInt32) -> CommandDetails = _ => CommandDetails::new(),
  searching? : () -> Bool,
  row_height? : Float,
  row? : (@signal.Scope, @signal.NodeHandle, UInt32, () -> Bool, () -> Bool) -> Unit,
  header? : (@signal.Scope, @signal.NodeHandle, () -> String) -> Unit,
) -> CommandOptions {
  { row_height, row, header, details, searching, }
}

///|
fn command_cursor(
  m : CommandPaletteModel,
  ms : Array[CommandMatch],
  read : (UInt32) -> CommandDetails,
  direction : Int32,
  rows : Int32,
) -> CommandPaletteModel {
  for d in [direction, -direction] {
    for i = m.active; i >= 0 && i < ms.length(); i = i + d {
      if read(ms[i].id).enabled {
        return {
          ..m,
          active: i,
          top: select_window_top(m.top, i, ms.length(), rows),
        }
      }
    }
  }
  { ..m, active: -1, top: 0, }
}

///|
fn command_mark(mark : MenuMark?) -> String {
  match mark {
    Some(Check(On)) => "✓  "
    Some(Check(Mixed)) => "–  "
    Some(Radio(true)) => "●  "
    _ => ""
  }
}

///|
struct SelectParts {
  row_height : Float?
  row : ((@signal.Scope, @signal.NodeHandle, UInt64, () -> Bool, () -> Bool) -> Unit)?
  header : ((@signal.Scope, @signal.NodeHandle, () -> String) -> Unit)?
  tag : ((@signal.Scope, @signal.NodeHandle, UInt64) -> Unit)?
  group : ((UInt64) -> String)?
  before : ((@signal.Scope, @signal.NodeHandle) -> Unit)?
  above : ((@signal.Scope, @signal.NodeHandle) -> Unit)?
  below : ((@signal.Scope, @signal.NodeHandle) -> Unit)?
  clear : (() -> Unit)?
}

///|
/// The top and bottom builders each get one control-height row in popup sizing.
/// Clear is also available on the trigger with primary + Backspace.
pub fn SelectParts::new(
  group? : (UInt64) -> String,
  before? : (@signal.Scope, @signal.NodeHandle) -> Unit,
  above? : (@signal.Scope, @signal.NodeHandle) -> Unit,
  below? : (@signal.Scope, @signal.NodeHandle) -> Unit,
  clear? : () -> Unit,
  row_height? : Float,
  row? : (@signal.Scope, @signal.NodeHandle, UInt64, () -> Bool, () -> Bool) -> Unit,
  header? : (@signal.Scope, @signal.NodeHandle, () -> String) -> Unit,
  tag? : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
) -> SelectParts {
  { row_height, row, header, tag, group, before, above, below, clear, }
}

///|
fn SelectParts::interactive(self : SelectParts) -> Bool {
  self.above is Some(_) || self.below is Some(_)
}

///|
fn Ui::clear_choice(
  self : Ui,
  sc : @signal.Scope,
  trigger : @signal.NodeHandle,
  parts : SelectParts,
  enabled : () -> Bool,
  has_value : () -> Bool,
) -> () -> Array[(UInt32, () -> Unit)] {
  guard parts.clear is Some(clear) else { return () => [] }
  let present = sc.memo(has_value)
  let has_value = () => present.get()
  let run = () => if enabled() && has_value() { clear() }
  @signal.show_in(sc, trigger, has_value, s => {
    let holder = self.new_box(s, 0UL)
    self.button_body(
      s,
      holder,
      part_key(trigger.key(), 0x434C52UL),
      () => "×",
      () => self.word(Clear, "Clear"),
      run,
      enabled,
      false,
      Ghost,
      Accent,
      l => { ..l.with_w(Pt(22)).with_h(Pt(22)), pad_l: 0, pad_r: 0, },
    )
    |> ignore
    holder
  })
  let keys = [
    (@engine.chord_key(self.driver.primary_mod(), @engine.vk_backspace), run),
  ]
  () => if has_value() { keys } else { [] }
}

///|
fn Ui::option_row(
  self : Ui,
  sc : @signal.Scope,
  item : @signal.NodeHandle,
  parts : SelectParts,
  options : () -> Array[SelectOption],
  row : () -> Int32,
  top : () -> Int32,
) -> @signal.NodeHandle {
  guard parts.group is Some(group) else { return item }
  let at = (i : Int32) => options().get(i).map_or("", o => group(o.key))
  self.group_row(sc, item, parts.header, () => {
    let i = row()
    let name = at(i)
    if i == top() || name != at(i - 1) {
      name
    } else {
      ""
    }
  })
}

///|
fn option_height(height : Float?, fallback : Double) -> Float {
  match height {
    Some(h) if h.is_finite() && h >= 1 => h
    _ => Float::from_double(fallback)
  }
}

///|
/// A recycled slot can switch records on search or paging. Keep the drawing
/// keyed to the record while its highlight and selection change in place.
fn Ui::option_drawing(
  self : Ui,
  sc : @signal.Scope,
  item : @signal.NodeHandle,
  key : () -> UInt64?,
  build : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
) -> Unit {
  @signal.for_each_in(
    sc,
    item,
    () => {
      match key() {
        Some(k) => [k]
        None => []
      }
    },
    (s, k) => {
      let box = self.new_box(s, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Row,
        align_items: Center,
        gap: 8,
        flex_grow: 1,
        overflow: Clip,
      })
      self.driver.set_ax_hidden(box, true) |> ignore
      build(s, box, k)
      box
    },
  )
}
