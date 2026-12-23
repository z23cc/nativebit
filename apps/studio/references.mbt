///|
priv struct ProjectReference {
  path : String
  line : Int32
  column : Int32
  range : Json
}

///|
priv struct ReferenceResults {
  revision : Int32
  offset : Int32
  locations : Array[ProjectReference]
  items : Array[@widgets.CommandItem]
}

///|
fn project_references(
  root : String,
  answer : Json,
) -> (Array[ProjectReference], Bool) {
  let locations = []
  guard answer is Array(rows) else { return (locations, false) }
  let seen : Map[(String, Int32, Int32), Bool] = Map([])
  let mut limited = false
  for row in rows {
    guard row is { "uri": String(uri), "range": range, .. } &&
      definition_path(root, uri) is Some(path) &&
      navigation_span(range) is Some(((line, column), (last, _))) &&
      line == last &&
      line < 2147483647 else {
      continue
    }
    let key = (path, line, column)
    if seen.contains(key) {
      continue
    }
    if locations.length() >= 512 {
      limited = true
      break
    }
    seen[key] = true
    locations.push({ path, line, column, range, })
  }
  locations.sort_by_key(loc => (loc.path, loc.line, loc.column))
  (locations, limited)
}

///|
/// moon-lsp can resolve references against disk even after didChange.
fn Studio::reference_source_current(self : Studio, doc : Document) -> Bool {
  guard !doc.dirty() && !doc.buffer.is_composing() && doc.file is Some(original) else {
    return false
  }
  let disk = @files.DocumentFile::open(self.root, self.path) catch {
    _ => return false
  }
  original.same_file(disk) && original.version() == disk.version()
}

///|
fn Studio::show_references(
  self : Studio,
  session : LanguageSession,
  origin : Document,
  query : SymbolQuery,
  answer : Json,
) -> Unit {
  guard self.reference_source_current(origin) else {
    return session.notify("File changed · reload before finding references")
  }
  let (locations, limited) = project_references(session.root, answer)
  guard !locations.is_empty() else {
    return session.notify(
      if self.language_drafts {
        "No references in disk index"
      } else {
        "No references in this project"
      },
    )
  }
  let items = locations.mapi((i, loc) => {
    @widgets.CommandItem::new(
      (session.workspace.serial.reinterpret_as_uint() << 10) |
      (i + 1).reinterpret_as_uint(),
      "\{loc.path}:\{loc.line+1}:\{loc.column+1}",
    )
  })
  session.results = Some({
    revision: query.revision,
    offset: query.offset,
    locations,
    items,
  })
  let (model, _) = @widgets.command_palette_update(
    @widgets.CommandPaletteModel::closed(),
    Open,
    items,
    "",
  )
  session.references.set(model)
  if limited {
    session.notify("Showing the first 512 project locations")
  }
  self.touch()
}

///|
fn Studio::pick_reference(
  self : Studio,
  session : LanguageSession,
  id : UInt32,
) -> Unit {
  guard self.language is Some(current) &&
    physical_equal(session, current) &&
    !self.overlay_open() &&
    !self.exit_ready &&
    self.documents.get(self.path) is Some(origin) &&
    physical_equal(session.editor, origin.buffer) &&
    session.results is Some(results) &&
    results.items.search_by(item => item.id == id) is Some(index) else {
    return
  }
  let loc = results.locations[index]
  session.results = None
  guard results.revision == session.revision.get() &&
    self.reference_source_current(origin) else {
    return session.notify("Source changed · search again")
  }
  self.jump_to_symbol(session, loc.path, loc.range, ReferenceAt(results.offset))
}
