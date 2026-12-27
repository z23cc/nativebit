///|
#borrow(value)
extern "C" fn publish_editor(
  session : UInt32,
  value : String,
  length : Int32,
  start : Int32,
  end : Int32,
  from : Int32,
  to : Int32,
  show : Int32,
  x : Float,
  y : Float,
  height : Float,
) -> Unit = "nb_ui_model"

///|
/// Also sample turns without submission. Filter refusals and repeated taps
/// need an answer even when SignalHost deduplicates the frame's model.
pub fn Window::sync_editor(
  self : Window,
  accepted : Bool,
  tap : Bool,
  x : Float,
  y : Float,
  show_owner~ : UInt64 = 0UL,
) -> Unit {
  let driver = self.host.host().driver()
  let next = driver.ime_model()
  let changed = self.editor != next
  self.editor = next
  guard next is Some(m) && m.active else {
    if changed {
      publish_editor(0U, "", 0, 0, 0, -1, -1, 0, 0, 0, 0)
    }
    return
  }
  let show = (
      show_owner != 0UL &&
      driver.ime_owner_id() is Some(owner) &&
      (
        (owner.gen.to_uint64() << 32) |
        owner.idx.reinterpret_as_uint().to_uint64()
      ) ==
      show_owner
    ) ||
    (
      tap &&
      driver.ime_owner_id() == Some(driver.scene().hit_test_accepted_ext(x, y))
    )
  if !changed && !accepted && !show {
    return
  }
  let (left, top, height) = if accepted &&
    driver.ime_caret_rect() is Some((_, r)) {
    (r.x, r.y, r.h)
  } else {
    (0.0, 0.0, 0.0)
  }
  publish_editor(
    m.session,
    m.text,
    m.text.length(),
    m.sel_start,
    m.sel_start + m.sel_len,
    m.marked_start,
    m.marked_start + m.marked_len,
    (if show { 1 } else { 0 }) +
    (if accepted && driver.ime_caret_visible() { 2 } else { 0 }),
    left,
    top,
    height,
  )
}

///|
pub fn Window::edit(
  self : Window,
  session : UInt32,
  text : String,
  start : Int32,
  end : Int32,
  from : Int32,
  to : Int32,
  replace_start : Int32,
  replace_end : Int32,
) -> Int32 {
  let driver = self.host.host().driver()
  let applied = self.editor is Some(before) &&
    driver.apply_ime_snapshot(
      before,
      {
        active: true,
        session,
        text,
        sel_start: start,
        sel_len: end - start,
        marked_start: from,
        marked_len: to - from,
      },
      replace_start~,
      replace_end~,
    )
  self.sync_editor(false, false, 0, 0)
  if applied {
    0
  } else {
    1
  }
}
