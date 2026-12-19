///|
/// A native toolbar button for a Signal app. `enabled` reads the app's Signals; it enables the
/// button each turn and is checked again when a press arrives, so `on_click` only runs while the
/// command is available.
pub(all) struct SignalToolbarItem {
  label : String
  symbol : String
  enabled : () -> Bool
  on_click : () -> Unit
}

///|
/// An AppKit toolbar for `run_signal`, with fixed item order. AppKit chooses the system material.
pub struct SignalToolbar {
  priv items : Array[SignalToolbarItem]
  priv placement : Array[Int32]
  priv dark : Bool
  /// The enabled mask the window was last given.
  priv mut mask : UInt32
}

///|
/// Provide 1 to 32 items with nonempty labels and SF Symbol names.
/// Omit dark to follow the system, or pass true for a fixed dark canvas.
pub fn SignalToolbar::new(
  items : Array[SignalToolbarItem],
  dark~ : Bool = false,
) -> SignalToolbar {
  SignalToolbar::grouped([items], dark~)
}

///|
/// Place navigation next to the title and separate related command groups.
/// Empty groups are skipped. Item indices count navigation first.
pub fn SignalToolbar::grouped(
  groups : Array[Array[SignalToolbarItem]],
  navigation~ : Array[SignalToolbarItem] = [],
  dark~ : Bool = false,
) -> SignalToolbar {
  let (items, placement) = toolbar_layout(groups, navigation)
  { items, placement, dark, mask: 0U, }
}

///|
fn SignalToolbar::enabled_mask(self : SignalToolbar) -> UInt32 {
  let mut mask = 0U
  for i, item in self.items {
    if (item.enabled)() {
      mask = mask | (1U << i)
    }
  }
  mask
}

///|
fn SignalToolbar::install(
  self : SignalToolbar,
  win : NativeWindow,
) -> Unit raise HostError {
  let specs = self.items.mapi((i, item) => {
    (item.label, item.symbol, self.placement[i])
  })
  let mask = self.enabled_mask()
  install_toolbar_items(win, specs, mask, self.dark)
  self.mask = mask
}

///|
/// Gives the window the current enabled mask when it changed.
fn SignalToolbar::sync(self : SignalToolbar, win : NativeWindow) -> Unit {
  let mask = self.enabled_mask()
  if mask != self.mask {
    self.mask = mask
    toolbar_enable(win.handle, mask)
  }
}

///|
/// Runs the item at `index` if it is still enabled.
fn SignalToolbar::activate(self : SignalToolbar, index : UInt32) -> Unit {
  guard index < self.items.length().reinterpret_as_uint() else { return }
  let item = self.items[index.reinterpret_as_int()]
  if (item.enabled)() {
    (item.on_click)()
  }
}
