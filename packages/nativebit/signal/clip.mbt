///|
/// What a copy puts on the clipboard, or a paste takes from it.
#derive(Eq, Debug)
pub(all) struct Clip {
  text : String
  /// The same with its formatting, as HTML. "" for none. What a paste brings can be from anywhere.
  html : String
}

///|
/// The longest HTML that a paste takes, in UTF-16 units. A host asks for the length before it copies
/// anything, and gives only the text when there is more.
pub let max_clip_html : Int32 = 2000000

///|
/// A single non-text paste, offered only to a field that registered for it.
#derive(Eq, Debug)
pub(all) enum ClipData {
  Png(Bytes)
  Files(Array[String])
  WebFiles(Array[PasteFile])
}

///|
#derive(Eq, Debug)
pub(all) struct PasteFile {
  name : String
  mime : String
  size : Int64
  key : String
}

///|
#derive(Eq, Debug)
pub(all) enum CopyResult {
  Done
  Invalid
  TooLarge
  Unsupported
  Denied
}

///|
pub const MAX_CLIP_BYTES : Int32 = 67108864

///|
pub fn SceneDriver::set_data_writer(
  self : SceneDriver,
  write : ((Bytes, String, String, (CopyResult) -> Unit) -> Unit)?,
) -> Unit {
  self.data_writer = write
}

///|
pub fn SceneDriver::copy_data(
  self : SceneDriver,
  data : ClipData,
  text~ : String = "",
  done : (CopyResult) -> Unit,
) -> Unit {
  guard self.data_writer is Some(write) else { return done(Unsupported) }
  match prepare_transfer(Some(data), text) {
    Ok((png, paths)) => write(png, paths, text, done)
    Err(e) => done(e)
  }
}

///|
fn prepare_transfer(
  data : ClipData?,
  text : String,
) -> Result[(Bytes, String), CopyResult] {
  guard text.length() <= MAX_CLIP_BYTES / 2 else { return Err(TooLarge) }
  guard !text.contains_char('\u{0}') else { return Err(Invalid) }
  let left = MAX_CLIP_BYTES - text.length() * 2
  match data {
    None => if text.is_empty() { Err(Invalid) } else { Ok((b"", "")) }
    Some(WebFiles(_)) => Err(Unsupported)
    Some(Png(bytes)) => {
      guard bytes.length() <= left else { return Err(TooLarge) }
      guard bytes.has_prefix(b"\x89PNG\r\n\x1a\n") else { return Err(Invalid) }
      Ok((bytes, ""))
    }
    Some(Files(paths)) => {
      guard !paths.is_empty() else { return Err(Invalid) }
      let mut space = left / 2 - 1
      for p in paths {
        guard !p.is_empty() && !p.contains_char('\u{0}') else {
          return Err(Invalid)
        }
        guard p.length() < space else { return Err(TooLarge) }
        space -= p.length() + 1
      }
      Ok((b"", paths.join("\u{0}")))
    }
  }
}

///|
pub(all) enum DragPayload {
  Text(String)
  Url(String)
  Data(ClipData)
}

///|
#derive(Eq, Debug)
pub(all) enum DragResult {
  Copied
  Moved
  Cancelled
  Unsupported
}

///|
pub fn SceneDriver::set_drag_writer(
  self : SceneDriver,
  writer : ((Int32, Bytes, String, String) -> Int32)?,
) -> Unit {
  self.drag_writer = writer
  if writer is None {
    self.poll_drag()
  }
}

///|
pub fn SceneDriver::drag_out(
  self : SceneDriver,
  payload : DragPayload,
  done : (DragResult) -> Unit,
) -> Bool {
  let (kind, data, text) = match payload {
    Text(s) => (1, None, s)
    Url(s) => (2, None, s)
    Data(d) => (1, Some(d), "")
  }
  guard self.drag_done is None &&
    self.drag_writer is Some(write) &&
    prepare_transfer(data, text) is Ok((png, paths)) &&
    write(kind, png, paths, text) == 1 else {
    done(Unsupported)
    return false
  }
  self.drag_done = Some(done)
  true
}

///|
pub fn SceneDriver::drag_pending(self : SceneDriver) -> Bool {
  self.drag_done is Some(_)
}

///|
pub fn SceneDriver::poll_drag(self : SceneDriver) -> Unit {
  guard self.drag_done is Some(done) else { return }
  let status = match self.drag_writer {
    Some(write) => write(-1, b"", "", "")
    None => -1
  }
  if status != 0 {
    self.drag_done = None
    let result : DragResult = match status {
      1 => Copied
      2 => Moved
      _ => Cancelled
    }
    self.invoke_app(() => done(result))
  }
}

///|
/// Register on the field returned by text_input or rich_editor.
pub fn SceneDriver::on_paste_data(
  self : SceneDriver,
  field : NodeHandle,
  take : (ClipData) -> Unit,
) -> Unit {
  guard field.is_alive() && physical_equal(self.scene, field.scene()) else {
    return
  }
  let id = pack_id(field.id())
  let handlers = self.paste_handlers.unwrap_or(Map([]))
  handlers[id] = take
  self.paste_handlers = Some(handlers)
  field.scope().on_cleanup(() => handlers.remove(id))
}

///|
fn SceneDriver::paste_handler(self : SceneDriver) -> ((ClipData) -> Unit)? {
  guard self.paste_handlers is Some(handlers) &&
    self.focused_field() is Some(field) &&
    !field_composing(field) else {
    return None
  }
  match field {
    Secret(_, _) => None
    Doc(t, _) if (t.is_read_only)() => None
    _ => handlers.get(pack_id(self.input_focus()))
  }
}

///|
pub fn SceneDriver::takes_clip_data(self : SceneDriver) -> Bool {
  self.paste_handler() is Some(_)
}

///|
fn SceneDriver::deliver_data(
  self : SceneDriver,
  session : UInt32,
  data : ClipData,
) -> Unit {
  if session == self.ime_session && self.paste_handler() is Some(take) {
    self.invoke_app(() => take(data))
  }
}

///|
pub fn SceneDriver::push_png(
  self : SceneDriver,
  session : UInt32,
  png : Bytes,
) -> Unit {
  guard png.length() <= MAX_CLIP_BYTES && png.has_prefix(b"\x89PNG\r\n\x1a\n") else {
    return
  }
  self.push_clip_data(session, Png(png))
}

///|
pub fn SceneDriver::push_clip_data(
  self : SceneDriver,
  session : UInt32,
  data : ClipData,
) -> Unit {
  let apply = () => self.deliver_data(session, data)
  if self.begin_consume(Deliver(apply)) {
    apply()
    self.end_consume()
  }
}

///|
pub fn Clip::text(text : String) -> Clip {
  { text, html: "", }
}

///|
fn Clip::is_empty(self : Clip) -> Bool {
  self.text.is_empty() && self.html.is_empty()
}

///|
fn Clip::within_limit(self : Clip) -> Clip {
  if self.html.length() > max_clip_html {
    Clip::text(self.text)
  } else {
    self
  }
}

///|
/// Primary-mod `V` with Shift, a paste of the text alone. Only a field that keeps its text itself
/// has it. For any other one it is the app's to bind.
fn SceneDriver::is_bare_paste(self : SceneDriver, chord : UInt32) -> Bool {
  chord == @engine.chord_char(self.primary_mod | @engine.mod_shift, 'v')
}

///|
/// The clipboard of the host now, in one read. HTML is asked for only with `rich`.
fn SceneDriver::read_clip(
  self : SceneDriver,
  read : () -> String,
  rich : Bool,
) -> Clip {
  match self.clipboard_rich {
    Some(read) if rich => read().within_limit()
    _ => Clip::text(read())
  }
}

///|
/// Whether the field with the focus has a use for HTML. A host asks before it reads any.
pub fn SceneDriver::takes_html(self : SceneDriver) -> Bool {
  self.focused_field() is Some(Doc(_, _))
}
