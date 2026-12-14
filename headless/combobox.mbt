///|
/// Wire a single-line editor to the filtered options passed to select_list.
/// Pass signed navigation deltas to the same reducer as the trigger. It owns
/// disabled-item skipping and the current window. Activation uses a stable key.
pub fn[Msg] combo_box_input(
  input : @element.Element[Msg],
  label : String,
  key : UInt64,
  options : Array[SelectItem],
  active : Int32,
  row_h_pt : Double,
  step : (Int32) -> Msg,
  pick : (UInt64) -> Msg,
) -> @element.Element[Msg] {
  let editor = input.key(part_key(key, 0x434F4D424F5F494EUL)).ax(label~)
  if options.is_empty() {
    return editor
  }
  let target = select_list_key(key)
  guard active >= 0 && active < options.length() && !options[active].disabled else {
    // No row can be activated. The reducer needs only the direction to
    // resume from this page, so leave one step on either side of neutral.
    return editor.active_descendant(target, 3, 1, row_h_pt, i => step(i - 1))
  }
  editor.active_descendant(
    target,
    options.length(),
    active,
    row_h_pt,
    row => step(row - active),
    on_activate=row => pick(options[row].key),
  )
}
