///|
/// Clamp the first visible row to the list and keep the active option in view.
/// Pass a positive row count and -1 when there is no active option.
pub fn select_window_top(
  top : Int32,
  active : Int32,
  n : Int32,
  rows : Int32,
) -> Int32 {
  if n <= rows {
    return 0
  }
  // The viewport may have grown or the options may have shrunk.
  let start = top.clamp(min=0, max=n - rows)
  if active < 0 || active >= n {
    return start
  }
  start.clamp(min=active - rows + 1, max=active)
}

///|
/// One choice of a Select. `key` must be unique within the options.
#derive(Eq, Debug)
pub(all) struct SelectOption {
  key : UInt64
  label : String
  disabled : Bool
}

///|
pub fn SelectOption::new(
  key : UInt64,
  label : String,
  disabled~ : Bool = false,
) -> SelectOption {
  { key, label, disabled, }
}

///|
/// `active` indexes the options (-1 = none); `top` is the first visible option.
#derive(Eq, Debug)
pub(all) struct SelectModel {
  open : Bool
  active : Int32
  top : Int32
}

///|
pub fn SelectModel::closed() -> SelectModel {
  { open: false, active: -1, top: 0, }
}

///|
/// `Open` is idempotent (AX Expand); `Close` is idempotent (AX Collapse, Esc).
/// `Confirm` (Enter/Space), `Step(delta)` (arrows) and `Edge(last)` (Home/End) open a closed
/// list without committing. `Page(pages)` (▲/▼) scrolls an open list by whole pages without
/// committing. `Pick(key)` commits an enabled option.
#derive(Eq, Debug)
pub(all) enum SelectEvent {
  Open
  Close
  Confirm
  Step(Int32)
  Edge(Bool)
  Page(Int32)
  Pick(UInt64)
}

///|
#derive(Eq, Debug)
pub(all) enum SelectOutcome {
  Idle
  Picked(UInt64)
  Closed
}

///|
fn select_rows(visible_rows : Int32) -> Int32 {
  if visible_rows < 1 {
    1
  } else {
    visible_rows
  }
}

///|
fn select_enabled(options : Array[SelectOption], i : Int32) -> Bool {
  i >= 0 && i < options.length() && !options[i].disabled
}

///|
fn select_edge(options : Array[SelectOption], last : Bool) -> Int32 {
  let n = options.length()
  for k = 0; k < n; k = k + 1 {
    let i = if last { n - 1 - k } else { k }
    if !options[i].disabled {
      return i
    }
  }
  -1
}

///|
/// First enabled option in `[lo, hi)` scanning forward, or backward when `backward`; -1 if none.
fn select_scan(
  options : Array[SelectOption],
  lo : Int32,
  hi : Int32,
  backward : Bool,
) -> Int32 {
  let lo = if lo < 0 { 0 } else { lo }
  let hi = if hi > options.length() { options.length() } else { hi }
  for k = 0; k < hi - lo; k = k + 1 {
    let i = if backward { hi - 1 - k } else { lo + k }
    if !options[i].disabled {
      return i
    }
  }
  -1
}

///|
/// Moves by `delta` and lands on the farthest enabled option not past the target,
/// else the nearest enabled option beyond it, else stays.
/// Without an active option, starts from the visible window `[top, top + rows)`:
/// forward picks the first enabled option at or after `top`, backward the last one at or
/// before the window's end, each falling back to the other direction.
fn select_step(
  options : Array[SelectOption],
  from : Int32,
  delta : Int32,
  top : Int32,
  rows : Int32,
) -> Int32 {
  let n = options.length()
  if from < 0 || from >= n {
    if delta < 0 {
      let a = select_scan(options, 0, top + rows, true)
      return if a >= 0 { a } else { select_scan(options, top + rows, n, false) }
    }
    let a = select_scan(options, top, n, false)
    return if a >= 0 { a } else { select_scan(options, 0, top, true) }
  }
  if delta == 0 {
    return from
  }
  let dir = if delta > 0 { 1 } else { -1 }
  let mut target = from + delta
  if target < 0 {
    target = 0
  } else if target >= n {
    target = n - 1
  }
  let mut i = target
  while i != from {
    if !options[i].disabled {
      return i
    }
    i = i - dir
  }
  let mut j = target + dir
  while j >= 0 && j < n {
    if !options[j].disabled {
      return j
    }
    j = j + dir
  }
  from
}

///|
fn select_initial_active(
  options : Array[SelectOption],
  selected : UInt64,
) -> Int32 {
  for i, opt in options {
    if opt.key == selected && !opt.disabled {
      return i
    }
  }
  select_edge(options, false)
}

///|
/// Pure transition. `selected` seeds the active option on open; `visible_rows` must match the view.
/// Options may change between frames: a stale or disabled `active` counts as none.
/// `Page` moves the window by whole pages (the last page is clamped to end at the last option),
/// keeps `active` if still visible, otherwise moves it to the first (forward) or last (backward)
/// enabled option of the new page, or to none when the page is all disabled. With no active
/// option, `Confirm` on an open list does nothing.
pub fn select_update(
  model : SelectModel,
  event : SelectEvent,
  options : Array[SelectOption],
  selected : UInt64,
  visible_rows~ : Int32 = 8,
) -> (SelectModel, SelectOutcome) {
  let rows = select_rows(visible_rows)
  let n = options.length()
  let cur = if select_enabled(options, model.active) {
    model.active
  } else {
    -1
  }
  // The window the view currently shows.
  let top = select_window_top(model.top, cur, n, rows)
  let move_to = fn(active : Int32) -> (SelectModel, SelectOutcome) {
    (
      { open: true, active, top: select_window_top(top, active, n, rows), },
      Idle,
    )
  }
  match event {
    Open | Confirm | Step(_) | Edge(_) if !model.open => {
      let active = match event {
        Edge(last) => select_edge(options, last)
        _ => select_initial_active(options, selected)
      }
      // Start at the active option, clamped to the last full page.
      let first = select_window_top(active, active, n, rows)
      ({ open: true, active, top: first, }, Idle)
    }
    Open => (model, Idle)
    Close =>
      if model.open {
        (SelectModel::closed(), Closed)
      } else {
        (model, Idle)
      }
    Confirm =>
      if cur >= 0 {
        (SelectModel::closed(), Picked(options[cur].key))
      } else {
        (model, Idle)
      }
    Step(delta) => move_to(select_step(options, cur, delta, top, rows))
    Page(pages) =>
      if !model.open || pages == 0 {
        (model, Idle)
      } else {
        let new_top = select_window_top(top + pages * rows, -1, n, rows)
        let active = if cur >= new_top && cur < new_top + rows {
          cur
        } else {
          select_scan(options, new_top, new_top + rows, pages < 0)
        }
        ({ open: true, active, top: new_top, }, Idle)
      }
    Edge(last) => move_to(select_edge(options, last))
    Pick(key) => {
      for opt in options {
        if opt.key == key {
          if opt.disabled {
            break
          }
          return (SelectModel::closed(), Picked(key))
        }
      }
      (model, Idle)
    }
  }
}
