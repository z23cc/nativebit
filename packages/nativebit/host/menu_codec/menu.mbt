///|
/// Pure-value menu snapshot types and strict little-endian binary codec for native macOS
/// `NSMenu` (app menu bar and context popup menus) (`docs/phase3-spec.md` §2.2.1).
/// Strictly outside `engine/` so `examples/web_preview.wasm` stays +0 B / +0 funcs.
pub let menu_wire_magic : UInt32 = 0x4E424D4EU // "NBMN"

///|
pub let menu_wire_version : UInt32 = 1U

///|
pub let menu_max_items : Int32 = 4096

///|
pub let menu_max_title_utf8_bytes : Int32 = 1024

///|
pub let menu_max_key_utf8_bytes : Int32 = 16

///|
#derive(Eq, Debug)
pub(all) enum MenuItemKind {
  Action
  Submenu
  Separator
}

///|
/// Enforces H2 single shortcut ownership:
/// - `System`: bound as native `NSMenuItem.keyEquivalent` (e.g. Quit `Cmd+Q`, Close `Cmd+W`,
///   Hide `Cmd+H`, Open `Cmd+O`, Save `Cmd+S`).
/// - `Runtime`: owned strictly by MoonBit L0–L4 keymap/text arbitration; encoded with empty
///   native `keyEquivalent = ""` and `key_mods = 0` so AppKit never intercepts it.
#derive(Eq, Debug)
pub(all) enum MenuKeyOwner {
  System
  Runtime
}

///|
#derive(Eq, Debug)
pub(all) enum MenuRole {
  Normal
  AppQuit
  AppHide
  Standard(StandardItem)
}

///|
/// Order in the menu wire is fixed by standard_items below.
#derive(Eq, Debug)
pub(all) enum StandardItem {
  Services
  Edit
  Window
  About
  HideOthers
  ShowAll
  Undo
  Redo
  Cut
  Copy
  Paste
  SelectAll
  Minimize
  Zoom
  BringAllToFront
}

///|
let standard_items : Array[(StandardItem, String)] = [
  (Services, "Services"),
  (Edit, "Edit"),
  (Window, "Window"),
  (About, "About {app}"),
  (HideOthers, "Hide Others"),
  (ShowAll, "Show All"),
  (Undo, "Undo"),
  (Redo, "Redo"),
  (Cut, "Cut"),
  (Copy, "Copy"),
  (Paste, "Paste"),
  (SelectAll, "Select All"),
  (Minimize, "Minimize"),
  (Zoom, "Zoom"),
  (BringAllToFront, "Bring All to Front"),
]

///|
fn StandardItem::index(self : StandardItem) -> Int32 {
  // Keep the label table out of clients that only encode custom menus.
  match self {
    Services => 0
    Edit => 1
    Window => 2
    About => 3
    HideOthers => 4
    ShowAll => 5
    Undo => 6
    Redo => 7
    Cut => 8
    Copy => 9
    Paste => 10
    SelectAll => 11
    Minimize => 12
    Zoom => 13
    BringAllToFront => 14
  }
}

///|
/// Stable host code used by both the menu wire and in-window commands.
pub fn MenuRole::system_code(self : MenuRole) -> Int32 {
  match self {
    Normal => 0
    AppQuit => 1
    AppHide => 2
    Standard(item) => 16 + item.index()
  }
}

///|
/// Pass ui.menu_word as words. A word holds `{app}` where the app's name goes.
/// Edit and Window consume seven and four consecutive ids respectively. All
/// other entries consume one.
pub fn standard_menu(
  role : MenuRole,
  id : UInt32,
  parent : UInt32,
  words~ : (String) -> String,
  app~ : String,
) -> Array[MenuRow] {
  let word = (s : String) => words(s).replace(old="{app}", new=app)
  fn row(item : StandardItem, i : UInt32, p : UInt32) -> MenuRow {
    let title = word(standard_items[item.index()].1)
    let kind : MenuItemKind = if item.index() < 3 { Submenu } else { Action }
    { ..MenuRow::action(i, p, title, role=Standard(item)), kind, }
  }
  match role {
    Normal => []
    AppQuit | AppHide => {
      let (key, label) = if role is AppQuit {
        ("q", "Quit {app}")
      } else {
        ("h", "Hide {app}")
      }
      [
        MenuRow::action(
          id,
          parent,
          word(label),
          role~,
          shortcut=MenuShortcut::system(key, @engine.mod_meta),
        ),
      ]
    }
    Standard(item) => {
      let rows = [row(item, id, parent)]
      let children : Array[StandardItem] = match item {
        Edit => [Undo, Redo, Cut, Copy, Paste, SelectAll]
        Window => [Minimize, Zoom, BringAllToFront]
        _ => []
      }
      for child in children {
        rows.push(row(child, id + rows.length().reinterpret_as_uint(), id))
      }
      rows
    }
  }
}

///|
#derive(Eq, Debug)
pub(all) struct MenuShortcut {
  key : String
  modifiers : UInt32
  owner : MenuKeyOwner
}

///|
pub fn MenuShortcut::system(key : String, modifiers : UInt32) -> MenuShortcut {
  { key, modifiers, owner: System, }
}

///|
pub fn MenuShortcut::runtime_only() -> MenuShortcut {
  { key: "", modifiers: 0U, owner: Runtime, }
}

///|
#derive(Eq, Debug)
pub(all) struct MenuRow {
  id : UInt32
  parent_id : UInt32
  kind : MenuItemKind
  title : String
  enabled : Bool
  checked : Bool
  shortcut : MenuShortcut?
  role : MenuRole
}

///|
pub fn MenuRow::submenu(
  id : UInt32,
  parent_id : UInt32,
  title : String,
  enabled~ : Bool = true,
) -> MenuRow {
  {
    id,
    parent_id,
    kind: Submenu,
    title,
    enabled,
    checked: false,
    shortcut: None,
    role: Normal,
  }
}

///|
pub fn MenuRow::action(
  id : UInt32,
  parent_id : UInt32,
  title : String,
  enabled~ : Bool = true,
  checked~ : Bool = false,
  shortcut? : MenuShortcut,
  role~ : MenuRole = Normal,
) -> MenuRow {
  { id, parent_id, kind: Action, title, enabled, checked, shortcut, role, }
}

///|
pub fn MenuRow::separator(parent_id : UInt32, id~ : UInt32 = 0U) -> MenuRow {
  {
    id,
    parent_id,
    kind: Separator,
    title: "",
    enabled: false,
    checked: false,
    shortcut: None,
    role: Normal,
  }
}

///|
#derive(Eq, Debug)
pub(all) struct MenuSnapshot {
  revision : UInt64
  items : Array[MenuRow]
}

///|
pub fn MenuSnapshot::empty() -> MenuSnapshot {
  { revision: 0UL, items: [], }
}

///|
#derive(Eq, Debug)
pub suberror MenuCodecError {
  TruncatedHeader
  BadMagic(UInt32)
  UnsupportedVersion(UInt32)
  NonZeroReservedFlags(UInt32)
  TooManyItems(Int32)
  TruncatedPayload
  TrailingBytes(Int32)
  InvalidItemId(Int32, UInt32)
  DuplicateItemId(Int32, UInt32)
  InvalidParentId(Int32, UInt32)
  InvalidItemKind(Int32, UInt32)
  InvalidItemFlags(Int32, UInt32)
  InvalidUtf8(Int32)
  InvalidShortcut(Int32, String)
  DuplicateSystemShortcut(Int32, String)
  TitleTooLong(Int32, Int32)
}

///|
fn write_u16_le(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
}

///|
fn write_u32_le(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
  out.push(((v >> 16) & 0xFFU).to_byte())
  out.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn write_u64_le(out : Array[Byte], v : UInt64) -> Unit {
  write_u32_le(out, (v & 0xFFFFFFFFUL).to_uint())
  write_u32_le(out, ((v >> 32) & 0xFFFFFFFFUL).to_uint())
}

///|
fn read_u16_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() | (buf[off + 1].to_uint() << 8)
}

///|
fn read_u32_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() |
  (buf[off + 1].to_uint() << 8) |
  (buf[off + 2].to_uint() << 16) |
  (buf[off + 3].to_uint() << 24)
}

///|
fn read_u64_le(buf : FixedArray[Byte], off : Int32) -> UInt64 {
  read_u32_le(buf, off).to_uint64() |
  (read_u32_le(buf, off + 4).to_uint64() << 32)
}

///|
/// Enforces §2.2.1 H2 single shortcut ownership identically in MoonBit and native C:
/// `System` native `keyEquivalent` is strictly restricted to the five Cmd-only ASCII system
/// commands (`q`, `w`, `h`, `o`, `s`); `Cmd+M` is explicitly reserved for Runtime.
fn normalize_system_shortcut_key_byte(kb : Bytes) -> Int32? {
  if kb.length() != 1 {
    return None
  }
  let mut b = kb[0].to_int()
  if b >= 0x41 && b <= 0x5A {
    b = b + 32
  }
  if b == 0x71 || b == 0x77 || b == 0x68 || b == 0x6F || b == 0x73 {
    Some(b)
  } else {
    None
  }
}

///|
fn bytes_contain_nul(b : Bytes) -> Bool {
  for i = 0; i < b.length(); i = i + 1 {
    if b[i] == b'\x00' {
      return true
    }
  }
  false
}

///|
fn valid_utf8_no_nul(buf : FixedArray[Byte], off : Int32, len : Int32) -> Bool {
  let mut i = off
  let end = off + len
  while i < end {
    let b0 = buf[i].to_int()
    if b0 == 0 {
      return false
    } else if b0 < 0x80 {
      i = i + 1
    } else if b0 >= 0xC2 && b0 <= 0xDF {
      if i + 1 >= end {
        return false
      }
      let b1 = buf[i + 1].to_int()
      if (b1 & 0xC0) != 0x80 {
        return false
      }
      i = i + 2
    } else if b0 >= 0xE0 && b0 <= 0xEF {
      if i + 2 >= end {
        return false
      }
      let b1 = buf[i + 1].to_int()
      let b2 = buf[i + 2].to_int()
      if (b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 {
        return false
      }
      if (b0 == 0xE0 && b1 < 0xA0) || (b0 == 0xED && b1 >= 0xA0) {
        return false
      }
      i = i + 3
    } else if b0 >= 0xF0 && b0 <= 0xF4 {
      if i + 3 >= end {
        return false
      }
      let b1 = buf[i + 1].to_int()
      let b2 = buf[i + 2].to_int()
      let b3 = buf[i + 3].to_int()
      if (b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80 {
        return false
      }
      if (b0 == 0xF0 && b1 < 0x90) || (b0 == 0xF4 && b1 >= 0x90) {
        return false
      }
      i = i + 4
    } else {
      return false
    }
  }
  true
}

///|
/// Encode a `MenuSnapshot` into the strict little-endian `NBMN` v1 binary wire format.
/// Enforces parent-before-child DAG, unique non-zero IDs, valid UTF-8 (no NUL), empty native
/// `keyEquivalent` for `Runtime`-owned shortcuts, and H2 single-owner uniqueness for `System`
/// shortcuts.
pub fn encode_menu_snapshot(
  snap : MenuSnapshot,
) -> FixedArray[Byte] raise MenuCodecError {
  let n = snap.items.length()
  if n > menu_max_items {
    raise TooManyItems(n)
  }
  let seen_ids : Map[UInt32, Bool] = Map([])
  let seen_submenus : Map[UInt32, Bool] = Map([])
  let seen_sys_shortcuts : Map[Int32, Bool] = Map([])
  let out : Array[Byte] = Array(capacity=24 + n * 32)
  write_u32_le(out, menu_wire_magic)
  write_u32_le(out, menu_wire_version)
  write_u32_le(out, 0U) // reserved flags
  write_u64_le(out, snap.revision)
  write_u32_le(out, n.reinterpret_as_uint())

  for i = 0; i < n; i = i + 1 {
    let row = snap.items[i]
    if row.parent_id != 0U && seen_submenus.get(row.parent_id) is None {
      raise InvalidParentId(i, row.parent_id)
    }
    match row.kind {
      Action | Submenu => if row.id == 0U { raise InvalidItemId(i, row.id) }
      Separator => ()
    }
    if row.id != 0U {
      if seen_ids.get(row.id) is Some(_) {
        raise DuplicateItemId(i, row.id)
      }
      seen_ids[row.id] = true
    }
    let mut kind_u8 : UInt32 = match row.kind {
      Action => 0U
      Submenu => 1U
      Separator => 2U
    }
    let role_bits : UInt32 = match row.role {
      Normal => 0U
      AppQuit => 1U
      AppHide => 2U
      Standard(_) => {
        let code = row.role.system_code()
        if kind_u8 != (if code < 19 { 1U } else { 0U }) ||
          row.checked ||
          row.shortcut is Some(_) {
          raise InvalidItemFlags(i, kind_u8)
        }
        kind_u8 = code.reinterpret_as_uint()
        0U
      }
    }
    if !(row.kind is Action) && role_bits != 0U {
      raise InvalidItemFlags(i, role_bits << 4)
    }
    if !(row.kind is Action) && row.checked {
      raise InvalidItemFlags(i, 2U)
    }
    let title_bytes : Bytes = match row.kind {
      Separator => {
        if row.title.length() > 0 {
          raise InvalidItemFlags(i, 0x100U)
        }
        Bytes::make(0, b'\x00')
      }
      Action | Submenu => {
        let tb = @utf8.encode(row.title)
        if tb.length() > menu_max_title_utf8_bytes {
          raise TitleTooLong(i, tb.length())
        }
        if bytes_contain_nul(tb) {
          raise InvalidUtf8(i)
        }
        tb
      }
    }
    let mut flags_u8 : UInt32 = role_bits << 4
    if row.enabled && !(row.kind is Separator) {
      flags_u8 = flags_u8 | 1U
    }
    if row.checked {
      flags_u8 = flags_u8 | 2U
    }
    let mut key_mods : UInt32 = 0U
    let mut key_bytes : Bytes = Bytes::make(0, b'\x00')
    match row.shortcut {
      Some(sc) => {
        if !(row.kind is Action) {
          raise InvalidShortcut(i, "only Action items may carry shortcuts")
        }
        match sc.owner {
          System => {
            if sc.modifiers != @engine.mod_meta &&
              sc.modifiers != @engine.mod_ctrl {
              raise InvalidShortcut(
                i, "system shortcut must use single primary modifier (Meta or Ctrl)",
              )
            }
            let kb = @utf8.encode(sc.key)
            let norm_b = match normalize_system_shortcut_key_byte(kb) {
              Some(b) => b
              None =>
                raise InvalidShortcut(
                  i, "system shortcut key must be one of q/w/h/o/s",
                )
            }
            if seen_sys_shortcuts.get(norm_b) is Some(_) {
              raise DuplicateSystemShortcut(i, sc.key)
            }
            seen_sys_shortcuts[norm_b] = true
            flags_u8 = flags_u8 | 4U | 8U
            key_mods = sc.modifiers
            key_bytes = Bytes::make(1, norm_b.to_byte())
          }
          Runtime =>
            // Runtime-owned shortcuts ALWAYS emit empty native keyEquivalent = "" and mods = 0.
            flags_u8 = flags_u8 | 4U
        }
      }
      None => ()
    }
    if row.kind is Submenu {
      seen_submenus[row.id] = true
    }
    write_u32_le(out, row.id)
    write_u32_le(out, row.parent_id)
    out.push(kind_u8.to_byte())
    out.push(flags_u8.to_byte())
    write_u16_le(out, key_mods)
    write_u16_le(out, title_bytes.length().reinterpret_as_uint())
    write_u16_le(out, key_bytes.length().reinterpret_as_uint())
    for j = 0; j < title_bytes.length(); j = j + 1 {
      out.push(title_bytes[j])
    }
    for j = 0; j < key_bytes.length(); j = j + 1 {
      out.push(key_bytes[j])
    }
  }
  FixedArray::makei(out.length(), fn(i) { out[i] })
}

///|
/// Strict validator & decoder matching native `nb_validate_and_build_menu` 1:1.
pub fn decode_menu_snapshot(
  buf : FixedArray[Byte],
) -> MenuSnapshot raise MenuCodecError {
  if buf.length() < 24 {
    raise TruncatedHeader
  }
  let magic = read_u32_le(buf, 0)
  if magic != menu_wire_magic {
    raise BadMagic(magic)
  }
  let version = read_u32_le(buf, 4)
  if version != menu_wire_version {
    raise UnsupportedVersion(version)
  }
  let hdr_flags = read_u32_le(buf, 8)
  if hdr_flags != 0U {
    raise NonZeroReservedFlags(hdr_flags)
  }
  let revision = read_u64_le(buf, 12)
  let count_u = read_u32_le(buf, 20)
  if count_u > menu_max_items.reinterpret_as_uint() {
    raise TooManyItems(count_u.reinterpret_as_int())
  }
  let count = count_u.reinterpret_as_int()
  let seen_ids : Map[UInt32, Bool] = Map([])
  let seen_submenus : Map[UInt32, Bool] = Map([])
  let seen_sys_shortcuts : Map[Int32, Bool] = Map([])
  let items : Array[MenuRow] = Array(capacity=count)
  let mut off : Int32 = 24
  for i = 0; i < count; i = i + 1 {
    if off + 16 > buf.length() {
      raise TruncatedPayload
    }
    let id = read_u32_le(buf, off)
    let parent_id = read_u32_le(buf, off + 4)
    let kind_u8 = buf[off + 8].to_uint()
    let flags_u8 = buf[off + 9].to_uint()
    let key_mods = read_u16_le(buf, off + 10)
    let title_len = read_u16_le(buf, off + 12).reinterpret_as_int()
    let key_len = read_u16_le(buf, off + 14).reinterpret_as_int()
    off = off + 16
    if off + title_len + key_len > buf.length() {
      raise TruncatedPayload
    }
    if (flags_u8 & 0xC0U) != 0U {
      raise InvalidItemFlags(i, flags_u8)
    }
    let kind : MenuItemKind = match kind_u8 {
      0U => Action
      1U => Submenu
      2U => Separator
      16U..<=18U => Submenu
      19U..<=30U => Action
      _ => raise InvalidItemKind(i, kind_u8)
    }
    let role_bits = (flags_u8 >> 4) & 3U
    let role : MenuRole = match role_bits {
      _ if kind_u8 >= 16U => {
        guard flags_u8 <= 1U else { raise InvalidItemFlags(i, flags_u8) }
        Standard(standard_items[kind_u8.reinterpret_as_int() - 16].0)
      }
      0U => Normal
      1U => AppQuit
      2U => AppHide
      _ => raise InvalidItemFlags(i, flags_u8)
    }
    if parent_id != 0U && seen_submenus.get(parent_id) is None {
      raise InvalidParentId(i, parent_id)
    }
    if !(kind is Separator) && id == 0U {
      raise InvalidItemId(i, id)
    }
    if id != 0U {
      if seen_ids.get(id) is Some(_) {
        raise DuplicateItemId(i, id)
      }
      seen_ids[id] = true
    }
    let enabled = (flags_u8 & 1U) != 0U
    let checked = (flags_u8 & 2U) != 0U
    let has_sc = (flags_u8 & 4U) != 0U
    let sc_sys = (flags_u8 & 8U) != 0U
    if !(kind is Action) && (role_bits != 0U || checked || has_sc || sc_sys) {
      raise InvalidItemFlags(i, flags_u8)
    }
    if kind is Separator && (enabled || title_len != 0 || key_len != 0) {
      raise InvalidItemFlags(i, flags_u8)
    }
    if title_len > menu_max_title_utf8_bytes {
      raise TitleTooLong(i, title_len)
    }
    if !valid_utf8_no_nul(buf, off, title_len) {
      raise InvalidUtf8(i)
    }
    let title = if title_len == 0 {
      ""
    } else {
      @utf8.decode_lossy(Bytes::makei(title_len, fn(k) { buf[off + k] }))
    }
    off = off + title_len
    if key_len > menu_max_key_utf8_bytes {
      raise InvalidShortcut(i, "key too long")
    }
    if !valid_utf8_no_nul(buf, off, key_len) {
      raise InvalidUtf8(i)
    }
    let key_str = if key_len == 0 {
      ""
    } else {
      @utf8.decode_lossy(Bytes::makei(key_len, fn(k) { buf[off + k] }))
    }
    off = off + key_len
    let shortcut : MenuShortcut? = if !has_sc {
      if sc_sys || key_mods != 0U || key_len != 0 {
        raise InvalidShortcut(i, "shortcut fields set without flag")
      }
      None
    } else if sc_sys {
      if key_mods != @engine.mod_meta && key_mods != @engine.mod_ctrl {
        raise InvalidShortcut(
          i, "system shortcut must use single primary modifier (Meta or Ctrl)",
        )
      }
      let kb = @utf8.encode(key_str)
      let norm_b = match normalize_system_shortcut_key_byte(kb) {
        Some(b) => b
        None =>
          raise InvalidShortcut(
            i, "system shortcut key must be one of q/w/h/o/s",
          )
      }
      if seen_sys_shortcuts.get(norm_b) is Some(_) {
        raise DuplicateSystemShortcut(i, key_str)
      }
      seen_sys_shortcuts[norm_b] = true
      Some({
        key: @utf8.decode_lossy(Bytes::make(1, norm_b.to_byte())),
        modifiers: key_mods,
        owner: System,
      })
    } else {
      if key_mods != 0U || key_len != 0 {
        raise InvalidShortcut(
          i, "runtime shortcut must have empty native keyEquivalent",
        )
      }
      Some(MenuShortcut::runtime_only())
    }
    if kind is Submenu {
      seen_submenus[id] = true
    }
    items.push({ id, parent_id, kind, title, enabled, checked, shortcut, role, })
  }
  if off != buf.length() {
    raise TrailingBytes(buf.length() - off)
  }
  { revision, items, }
}
