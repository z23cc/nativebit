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
