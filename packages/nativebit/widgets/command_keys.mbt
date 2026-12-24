///|
/// The first two strokes are also exposed separately. Zero means absent.
#derive(Eq, Debug)
pub struct CommandKeys {
  id : UInt32
  title : String
  group : String
  first : UInt32
  second : UInt32
  keys : Array[UInt32]
  condition : String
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
fn pair(first : UInt32, second : UInt32) -> Array[UInt32] {
  if second != 0U {
    [first, second]
  } else if first != 0U {
    [first]
  } else {
    []
  }
}

///|
fn[A] CommandRegistry::resolved(
  self : CommandRegistry[A],
) -> Array[(CommandEntry[A], Command[A], CommandKeys)] {
  guard !self.owner.is_disposed() else { return [] }
  let edits = self.edits.get()
  let overridden = Map([])
  for seq in edits.values() {
    if seq.condition == "" && seq.keys.length() <= 2 && !seq.keys.is_empty() {
      overridden[(seq.keys[0], seq.keys.get(1).unwrap_or(0U))] = ()
    }
  }
  let out = []
  for group in self.groups.get() {
    for entry in group.entries {
      guard entry.live() is Some(c) else { continue }
      let (keys, condition) = match edits.get(c.id) {
        Some(seq) => (seq.keys.copy(), seq.condition)
        None => {
          let first = c.shortcut.map_or(0U, s => s.chord)
          if overridden.contains((first, c.second)) {
            ([], "")
          } else {
            (pair(first, c.second), "")
          }
        }
      }
      let labels = keys.map(k => chord_label(k, self.primary()))
      if !keys.is_empty() && !edits.contains(c.id) {
        labels[0] = c.shortcut.unwrap().label
      }
      let k : CommandKeys = {
        id: c.id,
        title: c.title,
        group: c.group,
        first: keys.get(0).unwrap_or(0U),
        second: keys.get(1).unwrap_or(0U),
        keys,
        condition,
        label: labels.join("  "),
      }
      out.push((entry, c, k))
    }
  }
  out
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
  self.sequence_owner(pair(first, second))
}

///|
pub fn[A] CommandRegistry::sequence_owner(
  self : CommandRegistry[A],
  keys : Array[UInt32],
  condition~ : String = "",
) -> CommandKeys? {
  let pred = predicate(condition).unwrap_or(Always)
  for k in self.shortcuts() {
    if !keys.is_empty() &&
      keys == k.keys &&
      pred.overlaps(self.edits.peek().get(k.id).map_or(Always, s => s.pred)) {
      return Some(k)
    }
  }
  None
}

///|
fn[A] CommandRegistry::sequence(
  self : CommandRegistry[A],
  keys : Array[UInt32],
  condition : String,
) -> Sequence? {
  guard keys.length() <= 4 &&
    !keys.contains(0U) &&
    self.valid_keys(keys.get(0).unwrap_or(0U), keys.get(1).unwrap_or(0U)) &&
    (condition == "" || self.driver is Some(_)) &&
    predicate(condition) is Some(pred) else {
    return None
  }
  for i in 2..<keys.length() {
    guard self.valid_keys(keys[0], keys[i]) else { return None }
  }
  Some({ keys: keys.copy(), condition, pred, })
}

///|
pub fn[A] CommandRegistry::set_sequence(
  self : CommandRegistry[A],
  id : UInt32,
  keys : Array[UInt32],
  condition~ : String = "",
) -> Bool {
  guard self.sequence(keys, condition) is Some(seq) &&
    self.shortcuts().any(k => k.id == id) else {
    return false
  }
  let edits = self.edits.peek()
  for other, old in edits {
    if old.keys == keys && old.condition == condition {
      edits[other] = { keys: [], condition: "", pred: Always, }
    }
  }
  edits[id] = seq
  self.edits.set(edits)
  true
}

///|
pub fn[A] CommandRegistry::set_shortcut(
  self : CommandRegistry[A],
  id : UInt32,
  first : UInt32,
  second~ : UInt32 = 0U,
) -> Bool {
  self.set_sequence(id, pair(first, second))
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
    let fields = keys.keys.map(k => k.to_string())
    while fields.length() < 2 {
      fields.push("0")
    }
    if keys.condition != "" {
      fields.push("when " + keys.condition)
    }
    lines.push(id.to_string() + " " + fields.join(" "))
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
  let used : Array[Sequence] = []
  let edits = Map([])
  let mut errors = 0
  let parse = (x : StringView) => {
    guard x.iter().all(c => c is ('0'..<='9')) else { return None }
    Some(@string.parse_uint(x)) catch {
      _ => None
    }
  }
  fn parse_line(line : StringView) -> Bool {
    guard line.length() <= 256 else { return false }
    let parts = line.split(" when ").to_array()
    guard parts.length() == 1 || (parts.length() == 2 && !parts[1].is_empty()) else {
      return false
    }
    let condition = parts.get(1).map_or("", s => s.to_owned())
    let fields = parts[0].split(" ").to_array()
    guard fields.length() >= 3 &&
      fields.length() <= 5 &&
      parse(fields[0]) is Some(id) &&
      ids.contains(id) else {
      return false
    }
    let keys = []
    for i in 1..<fields.length() {
      guard parse(fields[i]) is Some(k) else { return false }
      if k != 0U || fields.length() != 3 {
        keys.push(k)
      } else if i == 1 && fields[2] != "0" {
        return false
      }
    }
    guard self.sequence(keys, condition) is Some(seq) &&
      (
        keys.is_empty() ||
        !used.any(s => s.keys == keys && s.pred.overlaps(seq.pred))
      ) else {
      return false
    }
    ids.remove(id)
    used.push(seq)
    edits[id] = seq
    true
  }
  for line in text.split("\n") {
    if !line.is_empty() && !parse_line(line) {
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
