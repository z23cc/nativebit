///|
priv struct WebDialogs {
  session : Int32
  mut next : Int32
}

///|
pub fn[A] SignalWebEntry::file_drag(
  self : SignalWebEntry[A],
  x : Float,
  y : Float,
  types : String,
  keys : String,
) -> Bool {
  guard self.web is Some(web) else { return false }
  let d = web.driver()
  if keys == "" {
    return d.push_file_drag(x, y, types)
  }
  d.push_file_drag(
    x,
    y,
    types,
    paths=if types == "text/plain" {
      [keys]
    } else {
      keys.split("\u{0}").map(s => s.to_owned()).to_array()
    },
  )
}

///|
fn pick(
  session : Int32,
  id : Int32,
  mode : UInt32,
  name : String,
  extensions : String,
) -> Unit = "host" "pick_file"

///|
fn file_info(key : String) -> String = "host" "file_info"

///|
fn save_file(
  id : Int32,
  session : Int32,
  generation : Int32,
  key : String,
  data : String,
  size : Int32,
) -> Unit = "host" "save_file"

///|
impl @host.DialogPort for WebDialogs with fn begin_file_dialog(
  self,
  window,
  kind,
  spec,
) {
  guard window == 1U else { return Err("wrong window") }
  self.next += 1
  let mode = if spec.can_choose_directories && kind != Save {
    4U
  } else {
    kind.to_wire_u32()
  }
  pick(
    self.session,
    self.next,
    mode,
    spec.default_name,
    spec.allowed_extensions.join("\u{0}"),
  )
  Ok(self.next.to_uint64())
}

///|
impl @host.DialogPort for WebDialogs with fn cancel_file_dialog(self, id) {
  pick(self.session, id.to_int(), 0U, "", "")
  true
}

///|
fn metadata(key : String) -> @signal.PasteFile? {
  let (name, mime, size) : (String, String, Double) = @json.from_json(
    @json.parse(file_info(key)),
  ) catch {
    _ => return None
  }
  Some({ name, mime, size: size.to_int64(), key, })
}

///|
pub fn[A] SignalWebEntry::with_files(
  self : SignalWebEntry[A],
) -> SignalWebEntry[A] {
  let prev = self.on_session
  self.on_session = web => {
    prev(web)
    let d = web.driver()
    let port : WebDialogs = { session: web.copy_session, next: 0, }
    guard d.bind_window(1U, dialogs=port) else { return }
    let serial = d.window_serial()
    web.end_files = Some(() => {
      d.detach_window(serial) |> ignore
      pick(web.copy_session, 0, 0U, "", "")
    })
    d.set_web_files(metadata, (key, bytes, done) => {
      web.next_copy += 1
      web.copies[web.next_copy] = done
      save_file(
        web.next_copy,
        web.copy_session,
        web.host.generation(),
        key,
        @web.pack_bytes_view_u16(bytes[:]),
        bytes.length(),
      )
    })
  }
  self
}

///|
pub fn[A] SignalWebEntry::file_result(
  self : SignalWebEntry[A],
  session : Int32,
  id : Int32,
  status : Int32,
  data : String,
) -> Bool {
  guard self.web is Some(web) && session == web.copy_session else {
    return false
  }
  let result : @host.DialogResult = match status {
    0 => Selected(data.split("\u{0}").map(s => s.to_owned()).to_array())
    1 => Cancelled
    _ => Failed(data)
  }
  web.driver().push_dialog_completed(id.to_uint64(), result)
}
