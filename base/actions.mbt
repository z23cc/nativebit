///|
pub struct Action[M] {
  priv id : String
  priv title : String
  priv msg : M
  priv context : String
  priv shortcut : String
  priv enabled : Bool
}

///|
pub fn[M] action(
  id : String,
  title : String,
  msg : M,
  context~ : String = "window",
  shortcut~ : String = "",
  enabled~ : Bool = true,
) -> Action[M] {
  { id, title, msg, context, shortcut, enabled, }
}

///|
#derive(Eq, Debug)
pub suberror ActionCatalogError {
  InvalidId(String)
  DuplicateId(String)
  InvalidShortcut(String, String)
  ConflictingShortcut(String, String, String)
}

///|
priv struct CatalogAction[M] {
  action : Action[M]
  chord : UInt32?
  shortcut_label : String
}

///|
pub struct ActionCatalog[M] {
  priv entries : Array[CatalogAction[M]]
  priv by_id : Map[String, Int32]
}

///|
fn valid_action_id(id : String) -> Bool {
  for i = 0; i < id.length(); i = i + 1 {
    let cp = id.code_unit_at(i).to_int()
    let alphanumeric = (48 <= cp && cp <= 57) ||
      (65 <= cp && cp <= 90) ||
      (97 <= cp && cp <= 122)
    let separator = cp == 45 || cp == 46 || cp == 58 || cp == 95
    if !alphanumeric && !(i > 0 && separator) {
      return false
    }
  }
  id.length() > 0
}

///|
/// IDs start with an ASCII letter or digit and may also contain `-`, `.`, `:`,
/// or `_` after the first character. IDs and contexts are case-sensitive.
pub fn[M] ActionCatalog::new(
  actions : Array[Action[M]],
  primary_mod~ : UInt32 = @engine.mod_meta,
) -> ActionCatalog[M] raise ActionCatalogError {
  let entries = Array(capacity=actions.length())
  let by_id : Map[String, Int32] = Map([])
  let by_chord : Map[(String, UInt32), String] = Map([])
  for index, action in actions {
    if !valid_action_id(action.id) {
      raise InvalidId(action.id)
    }
    if by_id.get(action.id) is Some(_) {
      raise DuplicateId(action.id)
    }
    let chord = if action.shortcut == "" {
      None
    } else {
      guard parse_chord_with_primary(action.shortcut, primary_mod)
        is Some(chord) else {
        raise InvalidShortcut(action.id, action.shortcut)
      }
      let key = (action.context, chord)
      if by_chord.get(key) is Some(other_id) {
        raise ConflictingShortcut(action.context, other_id, action.id)
      }
      by_chord[key] = action.id
      Some(chord)
    }
    by_id[action.id] = index
    entries.push({
      action,
      chord,
      shortcut_label: match chord {
        Some(chord) => format_chord(chord)
        None => ""
      },
    })
  }
  { entries, by_id, }
}

///|
pub fn[M] ActionCatalog::resolve(self : ActionCatalog[M], id : String) -> M? {
  guard self.by_id.get(id) is Some(index) else { return None }
  let action = self.entries[index].action
  if action.enabled {
    Some(action.msg)
  } else {
    None
  }
}

///|
fn catalog_command(index : Int32) -> UInt32 {
  index.reinterpret_as_uint() + 1U
}

///|
/// Command numbers are local to this catalog and follow declaration order,
/// including disabled entries.
pub fn[M] ActionCatalog::id_for(
  self : ActionCatalog[M],
  command : UInt32,
) -> String? {
  if command == 0U || command > self.entries.length().reinterpret_as_uint() {
    None
  } else {
    Some(self.entries[(command - 1U).reinterpret_as_int()].action.id)
  }
}

///|
pub fn[M] ActionCatalog::items(self : ActionCatalog[M]) -> Array[CommandItem] {
  let items = []
  for index, entry in self.entries {
    if entry.action.enabled {
      items.push(
        command_item(
          catalog_command(index),
          entry.action.title,
          shortcut_label=entry.shortcut_label,
        ),
      )
    }
  }
  items
}

///|
pub fn[M] ActionCatalog::menu_items(self : ActionCatalog[M]) -> Array[MenuItem] {
  self.entries.mapi((index, entry) => {
    let command = catalog_command(index)
    menu_action(
      command.to_uint64(),
      entry.action.title,
      command,
      shortcut_label=entry.shortcut_label,
      disabled=!entry.action.enabled,
    )
  })
}

///|
pub fn[M] ActionCatalog::bind(
  self : ActionCatalog[M],
  el : @element.Element[M],
  lift : (String) -> M,
  context~ : String = "window",
) -> @element.Element[M] {
  let shortcuts : Array[Shortcut] = []
  for index, entry in self.entries {
    if entry.action.enabled &&
      entry.action.context == context &&
      entry.chord is Some(chord) {
      shortcuts.push({
        chord,
        command: catalog_command(index),
        label: entry.shortcut_label,
      })
    }
  }
  bind_shortcuts(el, shortcuts, command => {
    let index = (command - 1U).reinterpret_as_int()
    lift(self.entries[index].action.id)
  })
}

///|
pub fn[M] ActionCatalog::json(self : ActionCatalog[M]) -> String {
  let metadata = Json::array(
    self.entries.map(entry => {
      let action = entry.action
      {
        "id": Json::string(action.id),
        "title": Json::string(action.title),
        "enabled": Json::boolean(action.enabled),
        "shortcut": Json::string(action.shortcut),
        "context": Json::string(action.context),
      }
    }),
  )
  metadata.stringify()
}
