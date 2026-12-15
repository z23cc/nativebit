///|
priv struct Document {
  key : UInt64
  mut buffer : @editor.State
  mut file : @files.DocumentFile?
  mut confirm_reload : Bool
  mut conflict : Bool
  mut recovered : Bool
  mut error : String
  initial : String
  detached : String
}

///|
fn Document::new(
  key : UInt64,
  buffer : @editor.State,
  file : @files.DocumentFile?,
) -> Document {
  {
    key,
    buffer,
    initial: buffer.text(),
    detached: "",
    file,
    confirm_reload: false,
    conflict: false,
    recovered: false,
    error: "",
  }
}

///|
fn Document::dirty(self : Document) -> Bool {
  match self.file {
    Some(file) => self.buffer.text() != file.text()
    None => self.conflict || self.buffer.text() != self.initial
  }
}

///|
fn open_document(
  root : String,
  path : String,
  key : UInt64,
) -> Document raise @files.DocumentError {
  let file = @files.DocumentFile::open(root, path)
  Document::new(
    key,
    @editor.State::new(
      file.text(),
      language=if path.has_suffix(".mbt") { MoonBit } else { PlainText },
    ),
    Some(file),
  )
}

///|
fn document_error(err : @files.DocumentError) -> String {
  match err {
    Conflict => "Save conflict · draft kept"
    InvalidPath | NotRegular => "Unavailable file"
    InvalidText => "Expected UTF-8 text without NUL"
    TooLarge => "Exceeds 128 KiB"
    ReadOnly => "Read-only file"
    Io(_) => "File operation failed"
  }
}
