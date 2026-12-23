///|
priv struct RenameFile {
  path : String
  ranges : Array[Json]
}

///|
/// Only the unversioned changes form negotiated with moon-lsp. Never turn
/// a partially understood workspace edit into a partial rename.
fn rename_edits(
  root : String,
  answer : Json,
  new_name : String,
) -> Array[RenameFile]? {
  guard answer is Object(obj) &&
    obj.length() == 1 &&
    obj.get("changes") is Some(Object(changes)) &&
    changes.length() > 0 &&
    changes.length() <= 16 else {
    return None
  }
  let files : Array[RenameFile] = []
  let mut count = 0
  for uri, edits in changes {
    guard definition_path(root, uri) is Some(path) &&
      !files.any(f => f.path == path) &&
      edits is Array(rows) &&
      !rows.is_empty() &&
      rows.length() <= 512 - count else {
      return None
    }
    count += rows.length()
    let sorted = []
    for edit in rows {
      guard edit is Object(fields) &&
        fields.length() == 2 &&
        edit is { "newText": String(value), "range": range, .. } &&
        value == new_name &&
        navigation_span(range) is Some((a, b)) &&
        a.0 == b.0 else {
        return None
      }
      sorted.push((a, b, range))
    }
    sorted.sort_by_key(entry => entry.0)
    for i in 1..<sorted.length() {
      guard sorted[i - 1].1 <= sorted[i].0 else { return None }
    }
    files.push(RenameFile::{ path, ranges: sorted.map(entry => entry.2), })
  }
  files.sort_by_key(f => f.path)
  Some(files)
}

///|
fn renamed_text(
  source : String,
  file : RenameFile,
  old_name : String,
  new_name : String,
) -> String? {
  let out = StringBuilder()
  let mut offset = 0
  for range in file.ranges {
    guard definition_range(source, range) is Some((a, b)) &&
      a >= offset &&
      source[a:b] == old_name[:] &&
      @engine.word_range_at(source, a) == (a, b) else {
      return None
    }
    out.write_view(source[offset:a])
    out.write_string(new_name)
    offset = b
  }
  out.write_view(source[offset:])
  Some(out.to_string())
}

///|
fn rename_identifier(name : String) -> Bool {
  guard !name.is_empty() && name.length() <= 128 && name != "_" else {
    return false
  }
  for i in 0..<name.length() {
    match name[i] {
      'A'..<='Z' | 'a'..<='z' | '_' => ()
      '0'..<='9' if i > 0 => ()
      _ => return false
    }
  }
  match name {
    "as"
    | "async"
    | "break"
    | "catch"
    | "const"
    | "continue"
    | "derive"
    | "else"
    | "enum"
    | "extern"
    | "false"
    | "fn"
    | "for"
    | "guard"
    | "if"
    | "impl"
    | "in"
    | "is"
    | "let"
    | "loop"
    | "match"
    | "mut"
    | "priv"
    | "pub"
    | "raise"
    | "return"
    | "struct"
    | "suberror"
    | "test"
    | "trait"
    | "true"
    | "try"
    | "type"
    | "while"
    | "with"
    | "using"
    | "and"
    | "declare"
    | "import"
    | "letrec"
    | "noraise"
    | "readonly"
    | "throw"
    | "var"
    | "defer"
    | "where" => false
    _ => true
  }
}
