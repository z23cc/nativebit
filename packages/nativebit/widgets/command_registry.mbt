///|
/// A command with a typed action. `id` is what a palette runs and what `shortcut` must name.
/// `enabled` is a reactive read: a disabled command is omitted from items() and never run.
pub struct Command[A] {
  id : UInt32
  title : String
  action : A
  group : String
  second : UInt32
  subtitle : String
  shortcut : Shortcut[UInt32]?
  priv enabled : () -> Bool
  priv checked : (() -> Bool)?
}

///|
/// `checked` is a reactive read for a command that turns something on and off; menus mark it.
pub fn[A] Command::new(
  id : UInt32,
  title : String,
  action : A,
  group~ : String = "",
  second~ : UInt32 = 0U,
  subtitle~ : String = "",
  shortcut? : Shortcut[UInt32],
  enabled~ : () -> Bool = () => true,
  checked? : () -> Bool,
) -> Command[A] {
  { id, title, group, second, action, subtitle, shortcut, enabled, checked, }
}

///|
/// One registered command. Captured bindings hold this rather than the command, so ending the
/// registration disarms them and releases the action.
priv struct CommandEntry[A] {
  scope : @signal.Scope
  mut command : Command[A]?
}

///|
impl[A] Eq for CommandEntry[A] with fn equal(a, b) {
  physical_equal(a, b)
}

///|
fn[A] CommandEntry::live(self : CommandEntry[A]) -> Command[A]? {
  // Teardown callbacks can run after the scope is disposed but before its lease ends.
  if self.scope.is_disposed() {
    None
  } else {
    self.command
  }
}

///|
priv struct CommandGroup[A] {
  /// Child of the registering scope. Unlike a cleanup it can be released early, so a scope that
  /// outlives the registry keeps nothing.
  lease : @signal.Scope
  entries : Array[CommandEntry[A]]
}

///|
/// The commands registered by live scopes, in registration order. `items` feeds
/// `Ui::command_palette`, `run` its `on_run`, and `bindings` a `SceneDriver::on_keys` handler.
struct CommandRegistry[A] {
  owner : @signal.Scope
  groups : @signal.Signal[Array[CommandGroup[A]]]
  driver : @signal.SceneDriver?
  edits : @signal.Signal[Map[UInt32, Sequence]]
  contexts : Map[UInt64, () -> Array[String]]
  pending : @signal.Signal[UInt32]
  mut send : ((A) -> Unit)?
}

///|
/// A registry that sends actions to `send` until `owner` is disposed.
pub fn[A] CommandRegistry::new(
  owner : @signal.Scope,
  send : (A) -> Unit,
  driver? : @signal.SceneDriver,
) -> CommandRegistry[A] {
  let registry : CommandRegistry[A] = {
    owner,
    driver: driver.filter(d => physical_equal(owner.graph(), d.graph())),
    edits: owner.signal(Map([])),
    contexts: Map([]),
    pending: owner.signal(0U),
    groups: owner.signal([]),
    send: Some(send),
  }
  // Registered after the signal, so readers outside `owner` are notified before it is released.
  owner.on_cleanup(() => {
    registry.contexts.clear()
    registry.send = None
    registry.pending.set(0U)
    let groups = registry.groups.peek()
    registry.groups.set([])
    for group in groups {
      group.lease.dispose()
    }
  })
  registry
}

///|
/// Adds `commands` until `sc` or the registry's owner is disposed. All or nothing: `false`, with
/// nothing added, if either scope is disposed, they belong to different graphs, an id or chord is
/// already taken (a disabled command keeps its own), or a shortcut has no chord or names another
/// command.
pub fn[A] CommandRegistry::register(
  self : CommandRegistry[A],
  sc : @signal.Scope,
  commands : Array[Command[A]],
) -> Bool {
  guard !self.owner.is_disposed() &&
    !sc.is_disposed() &&
    physical_equal(sc.graph(), self.owner.graph()) else {
    return false
  }
  if commands.is_empty() {
    return true
  }
  let ids : Map[UInt32, Unit] = Map([])
  let chords : Map[(UInt32, UInt32), Unit] = Map([])
  for group in self.groups.peek() {
    for entry in group.entries {
      if entry.live() is Some(command) {
        ids[command.id] = ()
        if command.shortcut is Some(shortcut) {
          chords[(shortcut.chord, command.second)] = ()
        }
      }
    }
  }
  for command in commands {
    guard !ids.contains(command.id) else { return false }
    ids[command.id] = ()
    if command.second != 0U {
      guard command.shortcut is Some(s) &&
        self.valid_keys(s.chord, command.second) else {
        return false
      }
    }
    if command.shortcut is Some(shortcut) {
      guard shortcut.command == command.id &&
        shortcut.chord != 0U &&
        !chords.contains((shortcut.chord, command.second)) else {
        return false
      }
      chords[(shortcut.chord, command.second)] = ()
    }
  }
  let group : CommandGroup[A] = {
    lease: sc.child(),
    entries: commands.map(command => { scope: sc, command: Some(command), }),
  }
  self.groups.set([..self.groups.peek(), group])
  group.lease.on_cleanup(() => {
    for entry in group.entries {
      entry.command = None
    }
    // The owner's teardown has already emptied the list.
    if !self.owner.is_disposed() {
      self.groups.set(self.groups.peek().filter(g => !physical_equal(g, group)))
    }
  })
  true
}

///|
/// The enabled commands as palette items. A reactive read.
pub fn[A] CommandRegistry::items(
  self : CommandRegistry[A],
) -> Array[CommandItem] {
  let out = []
  for (_, c, k) in self.resolved() {
    if (c.enabled)() {
      out.push(c.item(k.label))
    }
  }
  out
}

///|
fn[A] Command::item(self : Command[A], label : String) -> CommandItem {
  let { id, title, subtitle, .. } = self
  CommandItem::new(id, title, subtitle~, shortcut_label=label)
}

///|
/// The menu row of command `id`: its title or `label`, its shortcut, and disabled and checked as
/// the command is now. A command that is not registered gives a disabled row, so a menu keeps its
/// shape while the part of the app that answers it is away. The row picks `id`, which `run` takes.
/// A reactive read.
pub fn[A] CommandRegistry::menu_item(
  self : CommandRegistry[A],
  id : UInt32,
  label~ : String = "",
) -> MenuItem {
  let row = (title : String) => if label.is_empty() { title } else { label }
  let none = menu_action(id.to_uint64(), row(""), id, disabled=true)
  for (_, c, k) in self.resolved() {
    if c.id == id {
      return {
        ..menu_action(
          id.to_uint64(),
          row(c.title),
          id,
          shortcut_label=k.label,
          disabled=!(c.enabled)(),
        ),
        checked: c.checked.map(on => Check(if on() { On } else { Off })),
      }
    }
  }
  none
}

///|
/// The enabled commands' shortcuts for `SceneDriver::on_keys`. A reactive read. A binding kept
/// past its registration does nothing, even if the id or chord is registered again.
pub fn[A] CommandRegistry::bindings(
  self : CommandRegistry[A],
) -> Array[(UInt32, () -> Unit)] {
  let out : Array[(UInt32, () -> Unit)] = []
  let revision = () => (self.groups.writes(), self.edits.writes())
  let bound = revision()
  let seen = Map([])
  for (_, c, k) in self.resolved() {
    if k.first != 0U &&
      !seen.contains(k.first) &&
      (c.enabled)() &&
      !(self.driver is Some(d) && !d.accepts_shortcut(k.second != 0U)) &&
      self.rank(k) >= 0 {
      seen[k.first] = ()
      out.push(
        (
          k.first,
          () => {
            guard revision() == bound && !self.owner.is_disposed() else {
              return
            }
            let decide = (keys : Array[UInt32], settled) => {
              if revision() != bound ||
                keys.is_empty() ||
                self.owner.is_disposed() {
                self.pending.set(0U)
                Some(keys.length())
              } else {
                self.stroke(keys, settled)
              }
            }
            if self.driver is Some(driver) {
              driver.match_keys(self.owner, k.first, decide)
            } else {
              decide([k.first], true) |> ignore
            }
          },
        ),
      )
    }
  }
  out
}

///|
/// Sends the action of command `id` if it is registered and enabled now, and returns whether it
/// did.
pub fn[A] CommandRegistry::run(self : CommandRegistry[A], id : UInt32) -> Bool {
  for group in self.groups.peek() {
    for entry in group.entries {
      if entry.live() is Some(command) && command.id == id {
        return self.dispatch(entry)
      }
    }
  }
  false
}

///|
fn[A] CommandRegistry::dispatch(
  self : CommandRegistry[A],
  entry : CommandEntry[A],
) -> Bool {
  guard !self.owner.is_disposed() &&
    self.send is Some(send) &&
    entry.live() is Some(command) else {
    return false
  }
  self.owner
  .graph()
  .untrack(() => {
    guard (command.enabled)() else { return false }
    send(command.action)
    true
  })
}

///|
/// Unlike the enabled-only items projection, this palette also shows disabled commands.
pub fn[A] CommandRegistry::palette(
  self : CommandRegistry[A],
  ui : Ui,
  sc : @signal.Scope,
  key : UInt64,
  model : @signal.Signal[CommandPaletteModel],
  details~ : (UInt32) -> CommandDetails = _ => CommandDetails::new(),
) -> Bool {
  let entries = sc.memo(() => {
    let index = Map([])
    let rows = []
    for (entry, c, k) in self.resolved() {
      index[c.id] = entry
      rows.push(c.item(k.label))
    }
    (index, rows)
  })
  let read = (id : UInt32) => {
    guard entries.get().0.get(id) is Some(entry) && entry.live() is Some(c) else {
      return CommandDetails::new(enabled=false)
    }
    let d = details(id)
    {
      ..d,
      group: if d.group == "" {
        c.group
      } else {
        d.group
      },
      enabled: (c.enabled)(),
      checked: c.checked.map(on => Check(if on() { On } else { Off })),
    }
  }
  ui.command_palette(
    sc,
    key,
    model,
    () => entries.get().1,
    id => self.run(id) |> ignore,
    options=CommandOptions::new(details=read),
  )
}

///|
fn[A] CommandRegistry::stroke(
  self : CommandRegistry[A],
  pressed : Array[UInt32],
  timeout : Bool,
) -> Int32? {
  let mut best = None
  let mut length = 0
  let mut rank = -1
  let mut longer = false
  for (entry, c, k) in self.resolved() {
    let n = k.keys.length()
    guard n > 0 &&
      (c.enabled)() &&
      k.keys[:n.min(pressed.length())] == pressed[:n.min(pressed.length())] else {
      continue
    }
    let score = self.rank(k)
    guard score >= 0 else { continue }
    if n > pressed.length() {
      longer = true
    } else if n > length || (n == length && score > rank) {
      best = Some(entry)
      length = n
      rank = score
    }
  }
  if longer && !timeout {
    self.pending.set_if_changed(pressed[0]) |> ignore
    return None
  }
  self.pending.set_if_changed(0U) |> ignore
  if best is Some(entry) {
    self.dispatch(entry) |> ignore
  }
  Some(length)
}
