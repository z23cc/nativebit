///|
priv struct Document {
  key : UInt64
  mut buffer : @editor.State
}

///|
priv struct Studio {
  root : String
  tree : @filetree.Tree
  mut rows : Array[@filetree.Row]
  mut list : @base.VirtualListModel
  documents : Map[String, Document]
  mut path : String
  mut dock : @dock.DockState
  mut width : Int32
  mut height : Int32
  shell : Shell
  mut command : @base.TextInputModel
  mut notice : String
  mut file_notice : String
}

///|
priv enum Msg {
  Dock(@dock.DockEvent)
  Resize(Int32, Int32)
  Files(@base.VirtualListEvent, String?)
  Refresh
  Edit(String, @editor.Msg)
  Input(@base.TextInputEvent)
  TerminalChanged
  FilesChanged
}

///|
#borrow(root, path, buffer)
extern "c" fn read_document(
  root : Bytes,
  path : Bytes,
  buffer : FixedArray[Byte],
  capacity : Int32,
) -> Int32 = "nb_studio_document"

///|
fn Studio::reload_rows(self : Studio) -> Unit {
  let active = self.rows.get(self.list.active).map(r => r.path)
  let selected = self.tree.selected()
  self.rows = self.tree.rows()
  let index = fn(path : String?) {
    self.rows.search_by(r => Some(r.path) == path).unwrap_or(-1)
  }
  self.list = { ..self.list, active: index(active), selected: index(selected), }
}

///|
fn Studio::activate(self : Studio, path : String) -> Unit {
  guard self.rows.search_by(r => r.path == path) is Some(index) else { return }
  let row = self.rows[index]
  ignore(self.tree.select(path))
  self.file_notice = ""
  if row.kind == Directory {
    if path == "" {
      ignore(self.tree.refresh(""))
    } else if !self.tree.toggle(path) {
      self.file_notice = "Folder limit reached"
    }
    self.reload_rows()
    return
  }
  guard row.kind == File else {
    self.notice = "Only regular files can be opened"
    return
  }
  if self.documents.get(path) is None {
    guard self.documents.length() < 17 else {
      self.notice = "16 buffers open · restart to discard drafts"
      return
    }
    let capacity = 128 * 1024 + 1
    let buffer : FixedArray[Byte] = FixedArray::make(capacity, 0)
    let n = read_document(
      @utf8.encode(self.root) + b"\x00",
      @utf8.encode(path) + b"\x00",
      buffer,
      capacity,
    )
    self.notice = "Cannot open · choose UTF-8 text up to 128 KiB"
    guard n >= 0 else { return }
    let bytes = Bytes::from_array(buffer[:n])
    let text = @utf8.decode(bytes[:]) catch { _ => return }
    guard !text.contains("\u0000") else { return }
    self.documents[path] = {
      key: 10000UL + self.documents.length().to_uint64(),
      buffer: @editor.State::new(
        text,
        language=if path.has_suffix(".mbt") { MoonBit } else { PlainText },
      ),
    }
  }
  self.path = path
  self.notice = "In memory · changes are discarded on exit"
  self.dock = @dock.DockState::new(
    self.dock.layout().select("Editor") catch {
      _ => return
    },
  )
}

///|
fn update(s : Studio, msg : Msg) -> Studio {
  match msg {
    Resize(w, h) => {
      s.width = w
      s.height = h
    }
    Dock(event) => s.dock = s.dock.update(event)
    Files(event, path) => {
      // A list event may have been queued before a watch changed row order.
      let event = match (event, path) {
        (Activate(_), Some(name)) | (SetActive(_), Some(name)) => {
          guard s.rows.search_by(r => r.path == name) is Some(i) else {
            return s
          }
          if event is Activate(_) {
            @base.VirtualListEvent::Activate(i)
          } else {
            @base.VirtualListEvent::SetActive(i)
          }
        }
        _ => event
      }
      let (list, outcome) = @base.virtual_list_update(
        s.list,
        event,
        s.rows.length(),
      )
      s.list = list
      if outcome is Activated(_) && path is Some(name) {
        s.activate(name)
      }
    }
    Refresh => {
      s.file_notice = ""
      for row in s.rows {
        if row.folder is Some(_) {
          ignore(s.tree.refresh(row.path))
        }
      }
      s.reload_rows()
    }
    Edit(path, event) =>
      if s.documents.get(path) is Some(doc) {
        doc.buffer = @editor.update(doc.buffer, event)
      }
    Input(event) => {
      let (input, result) = @base.text_input_update(s.command, event)
      s.command = input
      if result is Submitted(line) && s.shell.enqueue(line) {
        s.command = @base.TextInputModel::new()
      }
    }
    TerminalChanged => ()
    FilesChanged => s.reload_rows()
  }
  s
}
