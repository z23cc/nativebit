///|
/// Advances the manual clock by `ms` in display frames of 16 ms, with timers and animations running
/// in the order they are due, never in real time.
pub fn App::run_for(self : App, ms : Int32) -> Unit raise {
  guard ms >= 0 else { fail("testkit: run_for takes a non-negative time") }
  let mut left = ms
  while left > 0 {
    self.frame_once() |> ignore
    left = left - 16
  }
  self.settle()
}

///|
/// Jumps the clock by `ms` in one step and then lets the app settle, so timers see one jump rather
/// than the frames in between.
pub fn App::skip(self : App, ms : Int32) -> Unit raise {
  guard ms >= 0 else { fail("testkit: skip takes a non-negative time") }
  self.now_ms = self.now_ms + ms.to_uint64()
  self.settle()
}

///|
/// Moves the clock until the one match appears, at most `limit_ms` (2 s by default).
pub fn App::wait_for(
  self : App,
  sel : Selector,
  limit_ms~ : Int32 = 2000,
) -> Unit raise {
  self.wait_until(sel, true, limit_ms)
}

///|
/// Moves the clock until nothing matches any more, at most `limit_ms`.
pub fn App::wait_gone(
  self : App,
  sel : Selector,
  limit_ms~ : Int32 = 2000,
) -> Unit raise {
  self.wait_until(sel, false, limit_ms)
}

///|
fn App::wait_until(
  self : App,
  sel : Selector,
  present : Bool,
  limit_ms : Int32,
) -> Unit raise {
  let mut waited = 0
  while true {
    let found = !self.matches(self.snapshot(), sel).is_empty()
    if found == present {
      return
    }
    if waited >= limit_ms {
      fail(
        "testkit: gave up waiting after \{limit_ms} ms. On screen: \{self.screen_text()}",
      )
    }
    self.frame_once() |> ignore
    waited = waited + 16
  }
}

///|
/// Every text on the screen, labels and field values, in tree order.
pub fn App::texts(self : App) -> Array[String] raise {
  let out : Array[String] = []
  for n in self.snapshot() {
    if !n.label.is_empty() {
      out.push(n.label)
    }
    if !n.inline_value.is_empty() {
      out.push(n.inline_value)
    }
  }
  out
}

///|
/// The label of the one match (for a field, its value).
pub fn App::text_of(self : App, sel : Selector) -> String raise {
  let n = self.find(sel)
  if n.label.is_empty() {
    n.inline_value
  } else {
    n.label
  }
}

///|
/// The value of the one match: a field's text, a combo box's choice.
pub fn App::value_of(self : App, sel : Selector) -> String raise {
  self.find(sel).inline_value
}

///|
fn App::flag(self : App, sel : Selector, bit : UInt32) -> Bool raise {
  (self.find(sel).flags & bit) != 0U
}

///|
pub fn App::enabled(self : App, sel : Selector) -> Bool raise {
  self.flag(sel, @host.ax_node_flag_enabled)
}

///|
pub fn App::checked(self : App, sel : Selector) -> Bool raise {
  self.flag(sel, @host.ax_node_flag_checked)
}

///|
pub fn App::selected(self : App, sel : Selector) -> Bool raise {
  self.flag(sel, @host.ax_node_flag_selected)
}

///|
pub fn App::expanded(self : App, sel : Selector) -> Bool raise {
  self.flag(sel, @host.ax_node_flag_expanded)
}

///|
pub fn App::focused(self : App, sel : Selector) -> Bool raise {
  self.flag(sel, @host.ax_node_flag_focused)
}

///|
/// The bounds of the one match, in window points.
pub fn App::bounds(self : App, sel : Selector) -> @nb.Rect raise {
  self.find(sel).rect
}

///|
/// How many nodes match. Unlike the steps, this never fails.
pub fn App::count(self : App, sel : Selector) -> Int32 raise {
  self.matches(self.snapshot(), sel).length()
}

///|
/// What the app last put on the clipboard (through the kit's writer).
pub fn App::clipboard(self : App) -> String {
  self.clip
}

///|
/// The texts of the status nodes on screen: what the app last announced to a screen reader, in tree
/// order.
pub fn App::status_messages(self : App) -> Array[String] raise {
  let out : Array[String] = []
  for n in self.snapshot() {
    if n.role is Status && !n.label.is_empty() {
      out.push(n.label)
    }
  }
  out
}

///|
/// The titles of the file dialogs the app asked for, in order.
pub fn App::dialog_requests(self : App) -> Array[String] {
  self.dialogs.requests.copy()
}

///|
/// Answers the pending file dialog with these paths, as a user picking them would, and fails when
/// no dialog is waiting.
pub fn App::answer_dialog(self : App, paths : Array[String]) -> Unit raise {
  guard self.dialogs.pending != 0UL else {
    fail("testkit: no file dialog is waiting for an answer")
  }
  let id = self.dialogs.pending
  self.dialogs.pending = 0UL
  self.driver.push_dialog_completed(id, @host.Selected(paths)) |> ignore
  self.settle()
}

///|
/// The work counts of the frames so far; take two readings and `diff` them, because the counts are
/// the same on every machine.
pub fn App::work(self : App) -> Work {
  let (computed, reused) = self.driver.scene().layout_work()
  {
    frames: self.driver.accepted_frames(),
    layout_computed: computed,
    layout_reused: reused,
    nodes: self.driver.scene().live_node_count(),
    packets: self.driver.staged_frames(),
  }
}
