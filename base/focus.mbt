///|
/// Thin stateless Focus modifiers (`docs/phase2-batch2-spec.md` §2.5 D2).
/// Focus & roving memory live strictly inside `engine::Scene`; `base/focus` holds zero duplicate state.

///|
pub fn[Msg] focus_scope(
  el : @element.Element[Msg],
  trap~ : Bool = false,
  restore~ : Bool = false,
  autofocus~ : Bool = false,
) -> @element.Element[Msg] {
  el.focus_scope(trap~, restore~, autofocus~)
}

///|
/// Configure a modal dialog / palette focus scope (`trap=true, restore=true, autofocus=true`).
pub fn[Msg] modal_scope(
  el : @element.Element[Msg],
  autofocus~ : Bool = true,
  restore~ : Bool = true,
) -> @element.Element[Msg] {
  el.focus_scope(trap=true, restore~, autofocus~)
}

///|
/// Attach a Roving Tabindex focus group (`focus_group_roving_h / v / both`).
pub fn[Msg] roving(
  el : @element.Element[Msg],
  mode : UInt32,
) -> @element.Element[Msg] {
  el.focus_group(mode)
}

///|
pub fn[Msg] roving_horizontal(
  el : @element.Element[Msg],
) -> @element.Element[Msg] {
  el.focus_group(@engine.focus_group_roving_h)
}

///|
pub fn[Msg] roving_vertical(
  el : @element.Element[Msg],
) -> @element.Element[Msg] {
  el.focus_group(@engine.focus_group_roving_v)
}

///|
pub fn[Msg] roving_both(el : @element.Element[Msg]) -> @element.Element[Msg] {
  el.focus_group(@engine.focus_group_roving_both)
}
