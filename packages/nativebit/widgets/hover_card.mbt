///|
/// A card keyed `key` with more about `anchor`, such as who a name is or where a link leads. The
/// caller owns `open`; `on_open` gets the next value. It is asked to open `open_delay_ms` after the
/// pointer or keyboard focus reaches the anchor, stays while either is on the anchor or in the
/// card, and is asked to close `close_delay_ms` after both have left, which is the time the
/// pointer has to cross from one to the other. A card the caller opens itself stays until
/// something has been on it and left.
///
/// The card takes no focus when it opens. Escape closes it; closed by Escape or by the caller, it
/// stays closed until pointer and focus have left the anchor. Disabled, it does not open. Put
/// nothing in it that is not also reachable elsewhere: a touch or a screen reader may never see it.
///
/// `build` fills the card as in `Ui::popover`, which also gives `placement`, `width`, `fade_out`
/// and the `Dialog` role named `label`. Returns `false`, declaring nothing, where it would.
pub fn Ui::hover_card(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  anchor : @signal.NodeHandle,
  open : () -> Bool,
  on_open : (Bool) -> Unit,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  label~ : String = "",
  placement~ : @engine.Placement = BottomStart,
  width~ : () -> Float = () => 260.0,
  open_delay_ms~ : Int32 = 500,
  close_delay_ms~ : Int32 = 250,
  enabled~ : () -> Bool = always,
  fade_out? : @signal.WorkbenchExt,
) -> Bool {
  let card : @signal.Signal[(() -> Bool)?] = sc.signal(None)
  let shown = self.popover(
    sc,
    key,
    anchor,
    open,
    (s, panel) => {
      let hover = self.driver.watch_hover(panel)
      let focus = self.driver.watch_focus(panel)
      card.set(Some(() => hover() || focus()))
      s.on_cleanup(() => if !sc.is_disposed() { card.set(None) })
      build(s, panel)
    },
    _ => on_open(false),
    label~,
    placement~,
    width~,
    dismiss_on_outside=false,
    autofocus=false,
    fade_out?,
  )
  guard shown else { return false }
  let hover = self.driver.watch_hover(anchor)
  let focus = self.driver.watch_focus(anchor)
  let inside = sc.memo(() => {
    enabled() && (hover() || focus() || (card.get() is Some(on) && on()))
  })
  let opener = self.driver.timer(sc, () => {
    if anchor.is_alive() {
      on_open(true)
    }
  })
  let closer = self.driver.timer(sc, () => on_open(false))
  let mut was_inside = false
  let mut was_open = false
  // Closed under the pointer or focus: not to open again before they have left.
  let mut spent = false
  sc.effect(() => {
    let here = inside.get()
    let up = open()
    spent = here && (spent || (was_open && !up))
    if here && !up && !spent {
      if !opener.is_pending() {
        opener.start(open_delay_ms)
      }
    } else {
      opener.stop()
    }
    if here || !up {
      closer.stop()
    } else if was_inside {
      closer.start(close_delay_ms)
    }
    was_inside = here
    was_open = up
  })
  true
}
