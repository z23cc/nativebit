///|
priv struct ProjectSymbol {
  item : @widgets.CommandItem
  path : String
  name : String
  range : Json
}

///|
priv struct SymbolPicker {
  model : @signal.Signal[@widgets.CommandPaletteModel]
  hits : @signal.Signal[Array[ProjectSymbol]]
  status : @signal.Signal[String]
  mut term : String
  mut due : UInt64
}

///|
fn SymbolPicker::new(sc : @signal.Scope) -> SymbolPicker {
  {
    model: sc.signal(@widgets.CommandPaletteModel::closed()),
    hits: sc.signal([]),
    status: sc.signal(""),
    term: "",
    due: 0UL,
  }
}

///|
fn LanguageSession::location_picker_open(self : LanguageSession) -> Bool {
  self.problems.model.get().open ||
  self.problems.preview.get() is Some(_) ||
  self.references.get().open ||
  self.symbols.model.get().open ||
  !(self.rename.phase.get() is Closed)
}

///|
fn SymbolPicker::open(self : SymbolPicker) -> Unit {
  self.term = ""
  self.hits.set([])
  self.status.set("Type a symbol name")
  self.model.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
}

///|
fn project_symbols(
  root : String,
  serial : Int32,
  answer : Json,
) -> Array[ProjectSymbol] {
  guard answer is Array(rows) else { return [] }
  let hits = []
  let seen : Map[(String, Int32, Int32, String), Bool] = Map([])
  for row in rows {
    guard row
      is {
        "name": String(name),
        "location": { "uri": String(uri), "range": range, .. },
        ..
      } &&
      !name.trim().is_empty() &&
      name.length() <= 256 &&
      !name.contains("\n") &&
      !name.contains("\r") &&
      definition_path(root, uri) is Some(path) &&
      navigation_span(range) is Some(((line, column), _)) &&
      line < 2147483647 else {
      continue
    }
    let key = (path, line, column, name)
    if seen.contains(key) {
      continue
    }
    seen[key] = true
    // A queued activation from an older server reply cannot reuse a row id.
    let id = (serial.reinterpret_as_uint() << 10) |
      (hits.length() + 1).reinterpret_as_uint()
    let item = @widgets.CommandItem::new(id, "\{name} · \{path}:\{line+1}")
    hits.push({ item, path, name, range, })
    if hits.length() == 512 {
      break
    }
  }
  hits
}

///|
fn SymbolPicker::publish(
  self : SymbolPicker,
  root : String,
  serial : Int32,
  answer : Json,
) -> Unit {
  let m = self.model.peek()
  guard m.open && m.query == self.term else { return }
  let hits = project_symbols(root, serial, answer)
  self.hits.set(hits)
  self.status.set("No matching project symbols")
}

///|
/// moon-lsp often spans the whole declaration. Only match its header, never
/// an occurrence of the old name in a replacement function's body.
fn declaration_name(
  text : String,
  span : (Int32, Int32),
  name : String,
) -> (Int32, Int32)? {
  let (start, end) = span
  let parts = name.split(" ").to_array()
  let qualified = parts[parts.length() - 1]
  let names = qualified.split("::").to_array()
  let leaf = names[names.length() - 1]
  guard !leaf.is_empty() else { return None }
  let mut rest = text[start:end].trim_start()
  // A narrow location, including an enum case, can start at the leaf itself.
  let narrow = end - rest.length()
  if !rest.has_prefix(leaf) ||
    @engine.word_range_at(text, narrow) != (narrow, narrow + leaf.length()) {
    for i in 0..<(parts.length() - 1) {
      guard rest.strip_prefix(parts[i]) is Some(after) else { return None }
      rest = after.trim_start()
      if rest.has_prefix("[") {
        guard rest.find("]") is Some(close) else { return None }
        rest = rest[close + 1:].trim_start()
      }
    }
    guard rest.has_prefix(qualified) else { return None }
    rest = rest[qualified.length() - leaf.length():]
  }
  let left = end - rest.length()
  guard rest.has_prefix(leaf) &&
    @engine.word_range_at(text, left) == (left, left + leaf.length()) else {
    return None
  }
  Some((left, left + leaf.length()))
}

///|
fn Studio::symbol_picker(
  self : Studio,
  ui : @widgets.Ui,
  sc : @signal.Scope,
  session : LanguageSession,
) -> Unit {
  let picker = session.symbols
  sc.effect(() => {
    let model = picker.model.get()
    sc
    .graph()
    .untrack(() => {
      if !model.open {
        if session.query is Some(q) && q.rpc_name == "workspace/symbol" {
          session.cancel_symbol()
        }
        return
      }
      if model.query == picker.term {
        return
      }
      session.cancel_symbol()
      picker.term = model.query
      picker.hits.set([])
      if session.inbox.offline {
        picker.status.set("Language service unavailable")
      } else if model.query.trim().is_empty() {
        picker.status.set("Type a symbol name")
      } else {
        picker.status.set("Searching project…")
        picker.due = @host.host_now_ns() + 120000000UL
        session.query = Some({
          rpc_name: "workspace/symbol",
          revision: session.revision.get(),
          offset: 0,
          id: None,
          answer: None,
        })
      }
    })
  })
  ui.command_palette(
    sc,
    ui.next_key(),
    picker.model,
    () => picker.hits.get().map(hit => hit.item),
    id => {
      let model = picker.model.peek()
      let hits = picker.hits.peek()
      guard self.language is Some(active) &&
        physical_equal(active, session) &&
        !self.overlay_open() &&
        !self.exit_ready &&
        self.documents.get(self.path) is Some(doc) &&
        physical_equal(doc.buffer, session.editor) &&
        model.query == picker.term &&
        hits.search_by(hit => hit.item.id == id) is Some(index) else {
        return
      }
      let hit = hits[index]
      self.jump_to_symbol(session, hit.path, hit.range, Declaration(hit.name))
    },
    title=() => "Project symbols",
    placeholder="Search symbols",
    empty_text=() => picker.status.get(),
    width=(self.bounds().w - 24).clamp(min=180, max=600),
  )
  |> ignore
}
