///|
/// The FNV-1a key of a node name, the scheme the workbench has always keyed its nodes with.
pub fn wb_key(s : String) -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  let prime : UInt64 = 0x100000001b3UL
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int().to_uint64()
    h = (h ^ (cu & 0xFFUL)) * prime
    h = (h ^ ((cu >> 8) & 0xFFUL)) * prime
  }
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
pub let wb_vl_key : UInt64 = wb_key("wb-virtual-list")

///|
pub let wb_var_vl_key : UInt64 = wb_key("wb-var-virtual-list")

///|
pub let wb_drag_spacer_key : UInt64 = wb_key("wb-drag-spacer")

///|
pub let wb_search_key : UInt64 = wb_key("wb-search-input")

///|
pub let wb_editor_key : UInt64 = wb_key("wb-ime-editor")

///|
pub let wb_menu_anchor_key : UInt64 = wb_key("wb-btn-menu")

///|
pub let wb_palette_id : UInt64 = wb_key("wb-command-palette")

///|
pub let wb_menu_root_id : UInt64 = wb_key("wb-menu-root")

///|
pub let wb_menu_nav_id : UInt64 = wb_key("wb-menu-nav")

///|
pub let wb_menu_stream_id : UInt64 = wb_key("wb-menu-stream")

///|
pub let wb_stream_replace_id : UInt32 = 10U

///|
pub let wb_stream_append_id : UInt32 = 5U

///|
pub let wb_row_h_pt : Double = 20.0

///|
pub let wb_cmd_open_palette : UInt32 = 100U

///|
pub let wb_cmd_toggle_theme : UInt32 = 101U

///|
pub let wb_cmd_toggle_menu : UInt32 = 102U

///|
pub let wb_cmd_toggle_streams : UInt32 = 103U

///|
pub let wb_cmd_cancel_stream : UInt32 = 104U

///|
pub let wb_cmd_next_epoch : UInt32 = 105U

///|
pub let wb_cmd_jump_top : UInt32 = 106U

///|
pub let wb_cmd_jump_mid : UInt32 = 107U

///|
pub let wb_cmd_jump_bot : UInt32 = 108U

///|
pub let wb_cmd_clear_search : UInt32 = 109U

///|
pub let wb_cmd_undo : UInt32 = 110U

///|
pub let wb_cmd_redo : UInt32 = 111U

///|
pub let wb_cmd_toggle_var_vl : UInt32 = 112U

///|
pub let wb_cmd_toggle_surface_demo : UInt32 = 113U

///|
pub let wb_menu_cmd_undo : UInt32 = 21U

///|
pub let wb_menu_cmd_cut : UInt32 = 22U

///|
pub let wb_menu_cmd_copy : UInt32 = 23U

///|
pub let wb_menu_cmd_paste : UInt32 = 24U

///|
pub let wb_menu_cmd_select_all : UInt32 = 25U

///|
pub let wb_menu_cmd_redo : UInt32 = 26U

///|
pub let wb_menu_cmd_open_file : UInt32 = 201U

///|
pub let wb_menu_cmd_save_file : UInt32 = 202U

///|
pub let wb_menu_cmd_close_win : UInt32 = 203U

///|
pub let wb_menu_cmd_toggle_peer2 : UInt32 = 204U

///|
/// A keyboard shortcut of the workbench: the chord, the command it runs and the label hints
/// show for it.
#derive(Eq, Debug)
pub(all) struct WbShortcut {
  chord : UInt32
  command : UInt32
  label : String
}

///|
/// The native macOS `NSMenu` bar of a workbench `Peer` window (`docs/phase3-spec.md` §2.2.1),
/// with one owner per shortcut (H2):
/// - system `keyEquivalent`: Quit (`Cmd+Q`), Hide (`Cmd+H`), Open (`Cmd+O`), Save (`Cmd+S`),
///   Close (`Cmd+W`);
/// - runtime only (`keyEquivalent = ""`): `Cmd+K`, `Cmd+M` (no Minimize), `Cmd+A/C/X/V/Z`,
///   `Cmd+Shift+T/S`.
pub fn wb_native_menu_bar(
  rev : UInt64,
  dark : Bool,
  can_undo~ : Bool = false,
  can_redo~ : Bool = false,
  var_vl_mode~ : Bool = false,
  surface_demo_mode~ : Bool = false,
  peer2_open~ : Bool = false,
) -> @menu_codec.MenuSnapshot {
  let sys = (k : String) => {
    @menu_codec.MenuShortcut::system(k, @engine.mod_meta)
  }
  let rt = @menu_codec.MenuShortcut::runtime_only()
  {
    revision: rev,
    items: [
      @menu_codec.MenuRow::submenu(1U, 0U, "NativeBit"),
      @menu_codec.MenuRow::action(
        2U,
        1U,
        "Hide NativeBit",
        shortcut=sys("h"),
        role=AppHide,
      ),
      @menu_codec.MenuRow::separator(1U),
      @menu_codec.MenuRow::action(
        3U,
        1U,
        "Quit NativeBit",
        shortcut=sys("q"),
        role=AppQuit,
      ),
      @menu_codec.MenuRow::submenu(10U, 0U, "File"),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_open_file,
        10U,
        "Open File...",
        shortcut=sys("o"),
      ),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_save_file,
        10U,
        "Save File...",
        shortcut=sys("s"),
      ),
      @menu_codec.MenuRow::separator(10U),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_close_win,
        10U,
        "Close Window",
        shortcut=sys("w"),
      ),
      @menu_codec.MenuRow::submenu(20U, 0U, "Edit"),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_undo,
        20U,
        "Undo (Cmd+Z)",
        enabled=can_undo,
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_redo,
        20U,
        "Redo (Shift+Cmd+Z)",
        enabled=can_redo,
        shortcut=rt,
      ),
      @menu_codec.MenuRow::separator(20U),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_cut,
        20U,
        "Cut (Cmd+X)",
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_copy,
        20U,
        "Copy (Cmd+C)",
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_paste,
        20U,
        "Paste (Cmd+V)",
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_select_all,
        20U,
        "Select All (Cmd+A)",
        shortcut=rt,
      ),
      @menu_codec.MenuRow::submenu(30U, 0U, "View"),
      @menu_codec.MenuRow::action(
        wb_cmd_toggle_theme,
        30U,
        "Dark Theme (Shift+Cmd+T)",
        checked=dark,
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_cmd_toggle_menu,
        30U,
        "Toggle Workbench Menu (Cmd+M)",
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_cmd_open_palette,
        30U,
        "Command Palette (Cmd+K)",
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_cmd_toggle_streams,
        30U,
        "Toggle StreamGate (Shift+Cmd+S)",
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_cmd_toggle_var_vl,
        30U,
        "Variable-Height VirtualList (Shift+Cmd+V)",
        checked=var_vl_mode,
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_cmd_toggle_surface_demo,
        30U,
        "Metal SurfaceQuad Demo (Shift+Cmd+G)",
        checked=surface_demo_mode,
        shortcut=rt,
      ),
      @menu_codec.MenuRow::action(
        wb_menu_cmd_toggle_peer2,
        30U,
        "Second Peer Window: VarVL + Surface (Shift+Cmd+P)",
        checked=peer2_open,
        shortcut=rt,
      ),
    ],
  }
}

///|
pub fn wb_context_menu_snapshot(
  rev : UInt64,
  dark : Bool,
) -> @menu_codec.MenuSnapshot {
  {
    revision: rev,
    items: [
      @menu_codec.MenuRow::action(
        wb_cmd_toggle_theme,
        0U,
        "Dark Theme",
        checked=dark,
      ),
      @menu_codec.MenuRow::action(wb_cmd_jump_top, 0U, "Jump Top (#0)"),
      @menu_codec.MenuRow::action(wb_cmd_jump_mid, 0U, "Jump Mid (#50,000)"),
      @menu_codec.MenuRow::action(wb_cmd_jump_bot, 0U, "Jump Bottom (#99,999)"),
      @menu_codec.MenuRow::separator(0U),
      @menu_codec.MenuRow::action(wb_menu_cmd_open_file, 0U, "Open File..."),
      @menu_codec.MenuRow::action(wb_menu_cmd_save_file, 0U, "Save File..."),
    ],
  }
}

///|
/// The macOS label of a primary-modifier chord on a letter, as `⇧⌘T`.
fn wb_mac_label(shift : Bool, key : Char) -> String {
  if shift {
    "⇧⌘\{key}"
  } else {
    "⌘\{key}"
  }
}

///|
fn wb_shortcut(
  primary_mod : UInt32,
  key : Char,
  command : UInt32,
  shift~ : Bool = false,
) -> WbShortcut {
  let ctrl = primary_mod == @engine.mod_ctrl
  let primary = if ctrl { @engine.mod_ctrl } else { @engine.mod_meta }
  let mods = if shift { primary | @engine.mod_shift } else { primary }
  let chord = @engine.chord_char(mods, key)
  let label = if ctrl {
    if shift {
      "Ctrl+Shift+\{key}"
    } else {
      "Ctrl+\{key}"
    }
  } else {
    wb_mac_label(shift, key)
  }
  { chord, command, label, }
}

///|
fn wb_shortcut_label(shortcuts : Array[WbShortcut], command : UInt32) -> String {
  for shortcut in shortcuts {
    if shortcut.command == command {
      return shortcut.label
    }
  }
  ""
}

///|
pub fn wb_shortcuts_for_mod(primary_mod : UInt32) -> Array[WbShortcut] {
  [
    wb_shortcut(primary_mod, 'K', wb_cmd_open_palette),
    wb_shortcut(primary_mod, 'T', wb_cmd_toggle_theme, shift=true),
    wb_shortcut(primary_mod, 'M', wb_cmd_toggle_menu),
    wb_shortcut(primary_mod, 'S', wb_cmd_toggle_streams, shift=true),
    wb_shortcut(primary_mod, 'V', wb_cmd_toggle_var_vl, shift=true),
    wb_shortcut(primary_mod, 'G', wb_cmd_toggle_surface_demo, shift=true),
  ]
}

///|
pub fn wb_shortcuts() -> Array[WbShortcut] {
  wb_shortcuts_for_mod(@engine.mod_meta)
}

///|
pub fn wb_editor_shortcuts_for_mod(primary_mod : UInt32) -> Array[WbShortcut] {
  [
    wb_shortcut(primary_mod, 'Z', wb_cmd_undo),
    wb_shortcut(primary_mod, 'Z', wb_cmd_redo, shift=true),
  ]
}

///|
pub fn wb_editor_shortcuts() -> Array[WbShortcut] {
  wb_editor_shortcuts_for_mod(@engine.mod_meta)
}

///|
pub fn wb_command_items() -> Array[@widgets.CommandItem] {
  wb_commands_with_shortcuts(wb_shortcuts())
}

///|
fn wb_commands_with_shortcuts(
  shortcuts : Array[WbShortcut],
) -> Array[@widgets.CommandItem] {
  let item = (id : UInt32, title : String, subtitle : String, shortcut : Bool) => {
    @widgets.CommandItem::new(
      id,
      title,
      subtitle~,
      shortcut_label=if shortcut {
        wb_shortcut_label(shortcuts, id)
      } else {
        ""
      },
    )
  }
  [
    item(
      wb_cmd_toggle_theme, "切换深浅色主题 · Toggle Theme", "dark light appearance",
      true,
    ),
    item(
      wb_cmd_jump_top, "列表顶部 #0 · Jump Top", "virtual list top row 0", false,
    ),
    item(
      wb_cmd_jump_mid, "列表中部 #50,000 · Jump Mid", "virtual list middle 50k",
      false,
    ),
    item(
      wb_cmd_jump_bot, "列表底部 #99,999 · Jump Bottom", "virtual list bottom end",
      false,
    ),
    item(
      wb_cmd_toggle_streams, "启动/暂停后台流 · Toggle StreamGate", "stream replace append",
      true,
    ),
    item(
      wb_cmd_cancel_stream, "取消当前流世代 · Cancel Stream", "stream cancel epoch",
      false,
    ),
    item(
      wb_cmd_next_epoch, "递增流世代 · Next Stream Epoch", "stream epoch",
      false,
    ),
    item(
      wb_cmd_toggle_menu, "打开工作台菜单 · Open Menu", "nested menu popover",
      true,
    ),
    item(
      wb_cmd_clear_search, "清空搜索框 · Clear Search", "search input clear",
      false,
    ),
    item(
      wb_cmd_toggle_var_vl, "切换可变高 VirtualList / 100k 定高 · Toggle Variable Height VL",
      "p33b sparse avl variable height chat", true,
    ),
    item(
      wb_cmd_toggle_surface_demo, "切换实时 Metal SurfaceQuad 演示 · Toggle GPU Surface Demo",
      "p34 metal 3-slot offscreen surface shared private", true,
    ),
  ]
}

///|
pub fn wb_menu_items(menu_id : UInt64) -> Array[@widgets.MenuItem] {
  wb_menu_with_shortcuts(menu_id, wb_shortcuts())
}

///|
fn wb_menu_with_shortcuts(
  menu_id : UInt64,
  shortcuts : Array[WbShortcut],
) -> Array[@widgets.MenuItem] {
  if menu_id == wb_menu_root_id {
    [
      @widgets.menu_action(
        1UL,
        "命令面板…",
        wb_cmd_open_palette,
        shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_open_palette),
      ),
      @widgets.menu_submenu(2UL, "导航跳转", wb_menu_nav_id),
      @widgets.menu_separator(3UL),
      @widgets.menu_submenu(4UL, "后台流控制", wb_menu_stream_id),
      @widgets.menu_separator(5UL),
      @widgets.menu_action(
        6UL,
        "切换深浅色主题",
        wb_cmd_toggle_theme,
        shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_theme),
      ),
      @widgets.menu_action(7UL, "禁用占位项", 999U, disabled=true),
    ]
  } else if menu_id == wb_menu_nav_id {
    [
      @widgets.menu_action(11UL, "列表顶部 #0", wb_cmd_jump_top),
      @widgets.menu_action(12UL, "列表中部 #50,000", wb_cmd_jump_mid),
      @widgets.menu_action(13UL, "列表底部 #99,999", wb_cmd_jump_bot),
    ]
  } else if menu_id == wb_menu_stream_id {
    [
      @widgets.menu_action(
        21UL,
        "切换后台流",
        wb_cmd_toggle_streams,
        shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_streams),
      ),
      @widgets.menu_action(22UL, "取消当前世代", wb_cmd_cancel_stream),
      @widgets.menu_action(23UL, "递增世代 Epoch+", wb_cmd_next_epoch),
    ]
  } else {
    []
  }
}

///|
pub fn wb_max_f(a : Float, b : Float) -> Float {
  if a >= b {
    a
  } else {
    b
  }
}

///|
pub fn wb_min_f(a : Float, b : Float) -> Float {
  if a <= b {
    a
  } else {
    b
  }
}

///|
/// The last `max_u16` UTF-16 code units of `s`, never starting inside a surrogate pair.
pub fn wb_trim_log_tail(s : String, max_u16 : Int32) -> String {
  if s.length() <= max_u16 {
    return s
  }
  let mut start = s.length() - max_u16
  if start > 0 && start < s.length() {
    let cu = s.code_unit_at(start).to_int()
    if cu >= 0xDC00 && cu <= 0xDFFF {
      start = start + 1
    }
  }
  s.unsafe_substring(start~, end=s.length())
}

///|
pub fn wb_parse_i32_simple(s : String) -> Int32? {
  if s.length() == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  if s.code_unit_at(0).to_int() == 45 {
    neg = true
    i = 1
    if i >= s.length() {
      return None
    }
  }
  let limit : Int64 = if neg { 2147483648L } else { 2147483647L }
  let mut acc : Int64 = 0L
  while i < s.length() {
    let cu = s.code_unit_at(i).to_int()
    if cu < 48 || cu > 57 {
      return None
    }
    acc = acc * 10L + (cu - 48).to_int64()
    if acc > limit {
      return None
    }
    i = i + 1
  }
  Some((if neg { -acc } else { acc }).to_int())
}

///|
pub fn wb_bytes_eq(a : FixedArray[Byte], b : FixedArray[Byte]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
pub fn wb_event_window_id(ev : @engine.HostEvent) -> UInt32 {
  match ev {
    Pointer(wid, _, _, _, _, _, _, _) => wid
    Scroll(wid, _, _, _, _, _, _, _, _, _) => wid
    Key(wid, _, _, _, _, _, _, _, _, _, _) => wid
    Signal(wid, _, _) => wid
  }
}

///|
pub fn utf8_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu < 0x80 {
      out.push(cu.to_byte())
    } else if cu < 0x800 {
      out.push((0xC0 | (cu >> 6)).to_byte())
      out.push((0x80 | (cu & 0x3F)).to_byte())
    } else {
      out.push((0xE0 | (cu >> 12)).to_byte())
      out.push((0x80 | ((cu >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cu & 0x3F)).to_byte())
    }
  }
  Bytes::from_array(out)
}
