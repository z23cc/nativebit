///|
/// Wire a single-line editor to the filtered options passed to select_list.
/// Navigation counts only enabled options, and emits stable keys rather than
/// row numbers. The editor keeps text focus while the list pages underneath.
pub fn[Msg] combo_box_input(
  input : @element.Element[Msg],
  label : String,
  key : UInt64,
  options : Array[SelectItem],
  active : Int32,
  row_h_pt : Double,
  highlight : (UInt64) -> Msg,
  pick : (UInt64) -> Msg,
) -> @element.Element[Msg] {
  let enabled = []
  let mut current = -1
  for i, option in options {
    if !option.disabled {
      if i == active {
        current = enabled.length()
      }
      enabled.push(option.key)
    }
  }
  input
  .key(part_key(key, 0x434F4D424F5F494EUL))
  .ax(label~)
  .active_descendant(
    select_list_key(key),
    enabled.length(),
    current,
    row_h_pt,
    row => highlight(enabled[row]),
    on_activate=row => pick(enabled[row]),
  )
}
