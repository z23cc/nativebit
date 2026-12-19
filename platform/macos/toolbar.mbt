///|
/// A native toolbar button. The pure action is evaluated to enable the
/// button and again on delivery against the owning window's latest state.
/// Return None while the command is unavailable.
pub(all) struct ToolbarItem[S, M] {
  label : String
  symbol : String
  action : (S) -> M?
}

///|
/// An AppKit toolbar with fixed item order. AppKit chooses the system material.
pub struct Toolbar[S, M] {
  priv items : Array[ToolbarItem[S, M]]
  priv placement : Array[Int32]
  priv dark : Bool
}

///|
/// Provide 1 to 32 items with nonempty labels and SF Symbol names.
/// Omit dark to follow the system, or pass true for a fixed dark canvas.
pub fn[S, M] Toolbar::new(
  items : Array[ToolbarItem[S, M]],
  dark~ : Bool = false,
) -> Toolbar[S, M] {
  Toolbar::grouped([items], dark~)
}

///|
/// Place navigation next to the title and separate related command groups.
/// Empty groups are skipped. Only actions consume indices (navigation first).
pub fn[S, M] Toolbar::grouped(
  groups : Array[Array[ToolbarItem[S, M]]],
  navigation~ : Array[ToolbarItem[S, M]] = [],
  dark~ : Bool = false,
) -> Toolbar[S, M] {
  let (items, placement) = toolbar_layout(groups, navigation)
  { items, placement, dark, }
}

///|
/// Items in toolbar order, navigation first, and each item's placement: `1` next to the title,
/// `2` opening a new group, `0` otherwise.
fn[T] toolbar_layout(
  groups : Array[Array[T]],
  navigation : Array[T],
) -> (Array[T], Array[Int32]) {
  let items = navigation.copy()
  let placement = Array::make(items.length(), 1)
  for group in groups {
    for i, item in group {
      let separator = i == 0 && items.length() > navigation.length()
      placement.push(if separator { 2 } else { 0 })
      items.push(item)
    }
  }
  (items, placement)
}

///|
/// Installs `(label, symbol, placement)` items on `win` with `mask` enabled.
fn install_toolbar_items(
  win : NativeWindow,
  specs : Array[(String, String, Int32)],
  mask : UInt32,
  dark : Bool,
) -> Unit raise HostError {
  guard specs.length() <= 32 else { raise WindowInitFailed }
  let json = @utf8.encode(@json.ToJson::to_json(specs).stringify())
  guard install_toolbar(
      win.handle,
      json,
      json.length(),
      mask,
      if dark {
        1
      } else {
        0
      },
    ) ==
    1 else {
    raise WindowInitFailed
  }
}

///|
#borrow(json)
extern "C" fn install_toolbar(
  handle : Int64,
  json : Bytes,
  len : Int32,
  mask : UInt32,
  dark : Int32,
) -> Int32 = "nb_host_window_install_toolbar"

///|
extern "C" fn toolbar_enable(handle : Int64, mask : UInt32) = "nb_host_window_toolbar_enable"

///|
fn[S, M] Toolbar::enabled(self : Toolbar[S, M], state : S) -> UInt32 {
  let mut mask = 0U
  for i, item in self.items {
    if (item.action)(state) is Some(_) {
      mask = mask | (1U << i)
    }
  }
  mask
}

///|
fn[S, M] Toolbar::install(
  self : Toolbar[S, M],
  win : NativeWindow,
  state : S,
) -> Unit raise HostError {
  let specs = self.items.mapi((i, item) => {
    (item.label, item.symbol, self.placement[i])
  })
  install_toolbar_items(win, specs, self.enabled(state), self.dark)
}

///|
fn[S, M] Toolbar::activate(
  self : Toolbar[S, M],
  state : S,
  index : UInt32,
) -> M? {
  guard index < self.items.length().reinterpret_as_uint() else { return None }
  (self.items[index.reinterpret_as_int()].action)(state)
}
