///|
/// A single stroke or the first and second strokes of a sequence. Zero means absent.
#derive(Eq, Debug)
pub struct CommandKeys {
  id : UInt32
  title : String
  group : String
  first : UInt32
  second : UInt32
  label : String
}

///|
fn[A] CommandRegistry::primary(self : CommandRegistry[A]) -> UInt32 {
  self.driver.map_or(@engine.mod_meta, d => d.primary_mod())
}

///|
fn[A] CommandRegistry::valid_keys(
  self : CommandRegistry[A],
  first : UInt32,
  second : UInt32,
) -> Bool {
  let valid = (k : UInt32) => {
    k != @engine.chord_key(k & 0xFU, @engine.vk_escape) &&
    !chord_label(k, self.primary()).is_empty()
  }
  if first == 0U {
    return second == 0U
  }
  valid(first) &&
  (second == 0U || (self.driver is Some(_) && valid(second))) &&
  !['q', 'w', 'h', 'o', 's'].any(c => {
    @engine.chord_char(self.primary(), c) == first
  })
}

///|
/// Resolve user choices before defaults, including disabled commands. A sequence
/// reserves its prefix, so a shadowed single stroke has no label either.
fn[A] CommandRegistry::resolved(
  self : CommandRegistry[A],
) -> Array[(CommandEntry[A], Command[A], CommandKeys)] {
  guard !self.owner.is_disposed() else { return [] }
  let edits = self.edits.get()
  let live = []
  let winners = Map([])
  let prefixes = Map([])
  for group in self.groups.get() {
    for entry in group.entries {
      if entry.live() is Some(c) {
        let keys = edits
          .get(c.id)
          .unwrap_or((c.shortcut.map_or(0U, s => s.chord), c.second))
        live.push((entry, c, keys))
        if keys.1 != 0U {
          prefixes[keys.0] = ()
        }
        if edits.contains(c.id) || !winners.contains(keys) {
          winners[keys] = c.id
        }
      }
    }
  }
  live.map(row => {
    let (entry, c, keys) = row
    let (first, second) = if winners.get(keys) != Some(c.id) ||
      (keys.1 == 0U && prefixes.contains(keys.0)) {
      (0U, 0U)
    } else {
      keys
    }
    let label = if first == 0U {
      ""
    } else {
      let head = if edits.contains(c.id) {
        chord_label(first, self.primary())
      } else {
        c.shortcut.unwrap().label
      }
      if second == 0U {
        head
      } else {
        head + "  " + chord_label(second, self.primary())
      }
    }
    let k : CommandKeys = {
      id: c.id,
      title: c.title,
      group: c.group,
      first,
      second,
      label,
    }
    (entry, c, k)
  })
}

///|
pub fn[A] CommandRegistry::shortcuts(
  self : CommandRegistry[A],
  after~ : UInt32 = 0U,
) -> Array[CommandKeys] {
  let out = []
  for (_, c, k) in self.resolved() {
    if after == 0U || (k.first == after && k.second != 0U && (c.enabled)()) {
      out.push(k)
    }
  }
  out
}

///|
pub fn[A] CommandRegistry::shortcut_owner(
  self : CommandRegistry[A],
  first : UInt32,
  second~ : UInt32 = 0U,
) -> CommandKeys? {
  for k in self.shortcuts() {
    if first != 0U && k.first == first && k.second == second {
      return Some(k)
    }
  }
  None
}

///|
/// Set a shortcut, or pass zero to remove it. The latest user choice wins.
pub fn[A] CommandRegistry::set_shortcut(
  self : CommandRegistry[A],
  id : UInt32,
  first : UInt32,
  second~ : UInt32 = 0U,
) -> Bool {
  guard self.valid_keys(first, second) && self.shortcuts().any(k => k.id == id) else {
    return false
  }
  let edits = self.edits.peek()
  for other, keys in edits {
    if keys == (first, second) && first != 0U {
      edits[other] = (0U, 0U)
    }
  }
  edits[id] = (first, second)
  self.edits.set(edits)
  true
}

///|
pub fn[A] CommandRegistry::reset_shortcut(
  self : CommandRegistry[A],
  id : UInt32,
) -> Unit {
  guard !self.owner.is_disposed() else { return }
  let edits = self.edits.peek()
  edits.remove(id)
  self.edits.set(edits)
}

///|
pub fn[A] CommandRegistry::export_shortcuts(
  self : CommandRegistry[A],
) -> String {
  let lines = []
  for id, keys in self.edits.peek() {
    lines.push("\{id} \{keys.0} \{keys.1}")
  }
  lines.join("\n")
}

///|
/// Load a saved change set. The first valid row for an id or shortcut wins.
/// Returns the number of rejected rows without retaining input text.
pub fn[A] CommandRegistry::import_shortcuts(
  self : CommandRegistry[A],
  text : String,
) -> Int32 {
  let ids = Map([])
  for k in self.shortcuts() {
    ids[k.id] = ()
  }
  let used = Map([])
  let edits = Map([])
  let mut errors = 0
  let parse = (x : StringView) => {
    guard x.iter().all(c => c is ('0'..<='9')) else { return None }
    Some(@string.parse_uint(x)) catch {
      _ => None
    }
  }
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    if line.length() <= 32 &&
      line.split(" ").to_array() is [a, b, c] &&
      parse(a) is Some(id) &&
      ids.contains(id) &&
      parse(b) is Some(first) &&
      parse(c) is Some(second) &&
      self.valid_keys(first, second) &&
      (first == 0U || !used.contains((first, second))) {
      ids.remove(id)
      used[(first, second)] = ()
      edits[id] = (first, second)
    } else {
      errors += 1
    }
  }
  if !self.owner.is_disposed() && (!used.is_empty() || text.is_empty()) {
    self.edits.set(edits)
  }
  errors
}

///|
/// The first stroke while waiting, zero otherwise. A reactive read.
pub fn[A] CommandRegistry::pending_shortcut(
  self : CommandRegistry[A],
) -> UInt32 {
  guard !self.owner.is_disposed() else { return 0U }
  self.pending.get()
}
