///|
pub let wb_vl_key : UInt64 = @element.hash_key_str("wb-virtual-list")

///|
pub let wb_var_vl_key : UInt64 = @element.hash_key_str("wb-var-virtual-list")

///|
pub let wb_drag_spacer_key : UInt64 = @element.hash_key_str("wb-drag-spacer")

///|
pub let wb_search_key : UInt64 = @element.hash_key_str("wb-search-input")

///|
pub let wb_editor_key : UInt64 = @element.hash_key_str("wb-ime-editor")

///|
pub let wb_menu_anchor_key : UInt64 = @element.hash_key_str("wb-btn-menu")

///|
pub let wb_palette_id : UInt64 = @element.hash_key_str("wb-command-palette")

///|
pub let wb_menu_root_id : UInt64 = @element.hash_key_str("wb-menu-root")

///|
pub let wb_menu_nav_id : UInt64 = @element.hash_key_str("wb-menu-nav")

///|
pub let wb_menu_stream_id : UInt64 = @element.hash_key_str("wb-menu-stream")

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
/// Build the native macOS `NSMenu` bar for the workbench `Peer` window (`docs/phase3-spec.md` §2.2.1).
/// Enforces H2 single shortcut ownership:
/// - System `keyEquivalent`: Quit (`Cmd+Q`), Hide (`Cmd+H`), Open (`Cmd+O`), Save (`Cmd+S`), Close (`Cmd+W`).
/// - Runtime-only (`keyEquivalent = ""`): `Cmd+K`, `Cmd+M` (NO Minimize `Cmd+M`!), `Cmd+A/C/X/V/Z`, `Cmd+Shift+T/S`.
pub fn wb_native_menu_bar(
  rev : UInt64,
  dark : Bool,
  can_undo~ : Bool = false,
  can_redo~ : Bool = false,
  var_vl_mode~ : Bool = false,
  surface_demo_mode~ : Bool = false,
  peer2_open~ : Bool = false,
) -> @element.MenuSnapshot {
  {
    revision: rev,
    items: [
      @element.MenuRow::submenu(1U, 0U, "NativeBit"),
      @element.MenuRow::action(
        2U,
        1U,
        "Hide NativeBit",
        shortcut=@element.MenuShortcut::system("h", @engine.mod_meta),
        role=AppHide,
      ),
      @element.MenuRow::separator(1U),
      @element.MenuRow::action(
        3U,
        1U,
        "Quit NativeBit",
        shortcut=@element.MenuShortcut::system("q", @engine.mod_meta),
        role=AppQuit,
      ),
      @element.MenuRow::submenu(10U, 0U, "File"),
      @element.MenuRow::action(
        wb_menu_cmd_open_file,
        10U,
        "Open File...",
        shortcut=@element.MenuShortcut::system("o", @engine.mod_meta),
      ),
      @element.MenuRow::action(
        wb_menu_cmd_save_file,
        10U,
        "Save File...",
        shortcut=@element.MenuShortcut::system("s", @engine.mod_meta),
      ),
      @element.MenuRow::separator(10U),
      @element.MenuRow::action(
        wb_menu_cmd_close_win,
        10U,
        "Close Window",
        shortcut=@element.MenuShortcut::system("w", @engine.mod_meta),
      ),
      @element.MenuRow::submenu(20U, 0U, "Edit"),
      @element.MenuRow::action(
        wb_menu_cmd_undo,
        20U,
        "Undo (Cmd+Z)",
        enabled=can_undo,
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_menu_cmd_redo,
        20U,
        "Redo (Shift+Cmd+Z)",
        enabled=can_redo,
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::separator(20U),
      @element.MenuRow::action(
        wb_menu_cmd_cut,
        20U,
        "Cut (Cmd+X)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_menu_cmd_copy,
        20U,
        "Copy (Cmd+C)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_menu_cmd_paste,
        20U,
        "Paste (Cmd+V)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_menu_cmd_select_all,
        20U,
        "Select All (Cmd+A)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::submenu(30U, 0U, "View"),
      @element.MenuRow::action(
        wb_cmd_toggle_theme,
        30U,
        "Dark Theme (Shift+Cmd+T)",
        checked=dark,
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_cmd_toggle_menu,
        30U,
        "Toggle Workbench Menu (Cmd+M)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_cmd_open_palette,
        30U,
        "Command Palette (Cmd+K)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_cmd_toggle_streams,
        30U,
        "Toggle StreamGate (Shift+Cmd+S)",
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_cmd_toggle_var_vl,
        30U,
        "Variable-Height VirtualList (Shift+Cmd+V)",
        checked=var_vl_mode,
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_cmd_toggle_surface_demo,
        30U,
        "Metal SurfaceQuad Demo (Shift+Cmd+G)",
        checked=surface_demo_mode,
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
      @element.MenuRow::action(
        wb_menu_cmd_toggle_peer2,
        30U,
        "Second Peer Window: VarVL + Surface (Shift+Cmd+P)",
        checked=peer2_open,
        shortcut=@element.MenuShortcut::runtime_only(),
      ),
    ],
  }
}

///|
pub fn wb_context_menu_snapshot(
  rev : UInt64,
  dark : Bool,
) -> @element.MenuSnapshot {
  {
    revision: rev,
    items: [
      @element.MenuRow::action(
        wb_cmd_toggle_theme,
        0U,
        "Dark Theme",
        checked=dark,
      ),
      @element.MenuRow::action(wb_cmd_jump_top, 0U, "Jump Top (#0)"),
      @element.MenuRow::action(wb_cmd_jump_mid, 0U, "Jump Mid (#50,000)"),
      @element.MenuRow::action(wb_cmd_jump_bot, 0U, "Jump Bottom (#99,999)"),
      @element.MenuRow::separator(0U),
      @element.MenuRow::action(wb_menu_cmd_open_file, 0U, "Open File..."),
      @element.MenuRow::action(wb_menu_cmd_save_file, 0U, "Save File..."),
    ],
  }
}

///|
fn wb_shortcut(
  primary_mod : UInt32,
  key : Char,
  command : UInt32,
  shift~ : Bool = false,
) -> @base.Shortcut {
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
    @base.format_chord(chord)
  }
  { chord, command, label, }
}

///|
fn wb_shortcut_label(
  shortcuts : Array[@base.Shortcut],
  command : UInt32,
) -> String {
  for shortcut in shortcuts {
    if shortcut.command == command {
      return shortcut.label
    }
  }
  ""
}

///|
pub fn wb_shortcuts_for_mod(primary_mod : UInt32) -> Array[@base.Shortcut] {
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
pub fn wb_shortcuts() -> Array[@base.Shortcut] {
  wb_shortcuts_for_mod(@engine.mod_meta)
}

///|
pub fn wb_editor_shortcuts_for_mod(
  primary_mod : UInt32,
) -> Array[@base.Shortcut] {
  [
    wb_shortcut(primary_mod, 'Z', wb_cmd_undo),
    wb_shortcut(primary_mod, 'Z', wb_cmd_redo, shift=true),
  ]
}

///|
pub fn wb_editor_shortcuts() -> Array[@base.Shortcut] {
  wb_editor_shortcuts_for_mod(@engine.mod_meta)
}

///|
pub fn wb_is_editor_focused(
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg],
) -> Bool {
  let fid = rt.scene().focused_id()
  let ed_id = rt.scene().find_unique_by_key(wb_editor_key)
  fid.is_present() && ed_id.is_present() && fid == ed_id
}

///|
pub fn wb_can_undo_focused(
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg],
) -> Bool {
  wb_is_editor_focused(rt) && rt.state().editor.can_undo()
}

///|
pub fn wb_can_redo_focused(
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg],
) -> Bool {
  wb_is_editor_focused(rt) && rt.state().editor.can_redo()
}

///|
pub fn wb_command_items() -> Array[@base.CommandItem] {
  wb_commands_with_shortcuts(wb_shortcuts())
}

///|
fn wb_commands_with_shortcuts(
  shortcuts : Array[@base.Shortcut],
) -> Array[@base.CommandItem] {
  [
    @base.command_item(
      wb_cmd_toggle_theme,
      "切换深浅色主题 · Toggle Theme",
      subtitle="dark light appearance",
      shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_theme),
    ),
    @base.command_item(
      wb_cmd_jump_top,
      "列表顶部 #0 · Jump Top",
      subtitle="virtual list top row 0",
    ),
    @base.command_item(
      wb_cmd_jump_mid,
      "列表中部 #50,000 · Jump Mid",
      subtitle="virtual list middle 50k",
    ),
    @base.command_item(
      wb_cmd_jump_bot,
      "列表底部 #99,999 · Jump Bottom",
      subtitle="virtual list bottom end",
    ),
    @base.command_item(
      wb_cmd_toggle_streams,
      "启动/暂停后台流 · Toggle StreamGate",
      subtitle="stream replace append",
      shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_streams),
    ),
    @base.command_item(
      wb_cmd_cancel_stream,
      "取消当前流世代 · Cancel Stream",
      subtitle="stream cancel epoch",
    ),
    @base.command_item(
      wb_cmd_next_epoch,
      "递增流世代 · Next Stream Epoch",
      subtitle="stream epoch",
    ),
    @base.command_item(
      wb_cmd_toggle_menu,
      "打开工作台菜单 · Open Menu",
      subtitle="nested menu popover",
      shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_menu),
    ),
    @base.command_item(
      wb_cmd_clear_search,
      "清空搜索框 · Clear Search",
      subtitle="search input clear",
    ),
    @base.command_item(
      wb_cmd_toggle_var_vl,
      "切换可变高 VirtualList / 100k 定高 · Toggle Variable Height VL",
      subtitle="p33b sparse avl variable height chat",
      shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_var_vl),
    ),
    @base.command_item(
      wb_cmd_toggle_surface_demo,
      "切换实时 Metal SurfaceQuad 演示 · Toggle GPU Surface Demo",
      subtitle="p34 metal 3-slot offscreen surface shared private",
      shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_surface_demo),
    ),
  ]
}

///|
pub fn wb_menu_items(menu_id : UInt64) -> Array[@base.MenuItem] {
  wb_menu_with_shortcuts(menu_id, wb_shortcuts())
}

///|
fn wb_menu_with_shortcuts(
  menu_id : UInt64,
  shortcuts : Array[@base.Shortcut],
) -> Array[@base.MenuItem] {
  if menu_id == wb_menu_root_id {
    [
      @base.menu_action(
        1UL,
        "命令面板…",
        wb_cmd_open_palette,
        shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_open_palette),
      ),
      @base.menu_submenu(2UL, "导航跳转", wb_menu_nav_id),
      @base.menu_separator(3UL),
      @base.menu_submenu(4UL, "后台流控制", wb_menu_stream_id),
      @base.menu_separator(5UL),
      @base.menu_action(
        6UL,
        "切换深浅色主题",
        wb_cmd_toggle_theme,
        shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_theme),
      ),
      @base.menu_action(7UL, "禁用占位项", 999U, disabled=true),
    ]
  } else if menu_id == wb_menu_nav_id {
    [
      @base.menu_action(11UL, "列表顶部 #0", wb_cmd_jump_top),
      @base.menu_action(12UL, "列表中部 #50,000", wb_cmd_jump_mid),
      @base.menu_action(13UL, "列表底部 #99,999", wb_cmd_jump_bot),
    ]
  } else if menu_id == wb_menu_stream_id {
    [
      @base.menu_action(
        21UL,
        "切换后台流",
        wb_cmd_toggle_streams,
        shortcut_label=wb_shortcut_label(shortcuts, wb_cmd_toggle_streams),
      ),
      @base.menu_action(22UL, "取消当前世代", wb_cmd_cancel_stream),
      @base.menu_action(23UL, "递增世代 Epoch+", wb_cmd_next_epoch),
    ]
  } else {
    []
  }
}

///|
pub(all) enum WorkbenchMsg {
  SetWinMetrics(Int32, Int32, Float, Float, Float)
  SetViewportOnly(Int32, Int32, Float)
  SetDark(Bool)
  VlEv(@base.VirtualListEvent)
  JumpToRow(Int32)
  SearchEv(@base.TextInputEvent)
  EditEditor(@engine.TextEditState)
  EditEditorOp(@engine.TextEditState, @engine.EditOp)
  PaletteEv(@base.CommandPaletteEvent)
  MenuEv(@base.MenuEvent)
  RunCommand(UInt32)
  ToggleMenu
  OpenPalette
  ToggleTheme
  ToggleStreams
  ToggleVarVlMode
  ToggleSurfaceDemo
  SetSurfaceRefs(@engine.SurfaceRef, @engine.SurfaceRef)
  SurfaceTogglePlay
  SurfaceToggleFit
  SurfaceToggleTranslucent
  SurfaceRequestResize(Int32, Int32)
  SurfaceRequestDestroy
  SurfaceRequestRecreate
  VarVlSetWindow(Int32, Int32)
  VarVlSetActive(Int32)
  VarVlPrepend(Int32)
  VarVlAppend(Int32)
  VarVlToggleAnchor
  VarVlJumpTop
  VarVlJumpBottom
  RequestCancelStream
  RequestNewEpoch
  ReplaceDiag(String)
  AppendLog(@element.AppendBatch)
  ContextMenuRequested(Float, Float, UInt32)
  ClearContextMenuRequest
  DialogStatusUpdated(String)
  Quit
}

///|
pub(all) struct WorkbenchState {
  w_px : Int32
  h_px : Int32
  scale : Float
  titlebar_h : Float
  safe_left : Float
  unified_titlebar : Bool
  dark : Bool
  should_close : Bool
  total_rows : Int32
  vl : @base.VirtualListModel
  jump_req_gen : Int32
  jump_req_row : Int32
  var_vl_mode : Bool
  var_vl_total : Int32
  var_vl_head_id : Int64
  var_vl_win_s : Int32
  var_vl_win_e : Int32
  var_vl_edit_log : @engine.VarListEditLog
  var_vl_anchor_mode : @engine.VarListAnchorMode
  var_vl_active : Int32
  var_vl_jump_gen : Int32
  var_vl_jump_y : Double
  surface_demo_mode : Bool
  surface_shared_ref : @engine.SurfaceRef
  surface_priv_ref : @engine.SurfaceRef
  surface_demo_playing : Bool
  surface_demo_fit : @engine.SurfaceFit
  surface_demo_translucent : Bool
  surface_shared_w_px : Int32
  surface_shared_h_px : Int32
  surface_resize_req_gen : Int32
  surface_destroy_req_gen : Int32
  surface_recreate_req_gen : Int32
  search : @base.TextInputModel
  last_search : String
  editor : @base.UndoableEditField
  palette : @base.CommandPaletteModel
  menu : @base.MenuModel
  last_command : UInt32
  streams_on : Bool
  replace_status : String
  replace_count : Int32
  append_log : String
  append_epoch : UInt64
  append_batches : Int32
  append_total_chars : Int32
  append_saw_gap : Bool
  cancel_req_gen : Int32
  new_epoch_req_gen : Int32
  pending_ctx_menu : (Float, Float, UInt32)?
  primary_mod : UInt32
}

///|
pub fn WorkbenchState::theme(self : WorkbenchState) -> @base.Theme {
  if self.dark {
    @base.Theme::dark()
  } else {
    @base.Theme::light()
  }
}

///|
pub fn WorkbenchState::initial(
  w_px~ : Int32,
  h_px~ : Int32,
  scale~ : Float,
  titlebar_h~ : Float = 32.0,
  safe_left~ : Float = 78.0,
  unified_titlebar~ : Bool = true,
  primary_mod~ : UInt32 = @engine.mod_meta,
) -> WorkbenchState {
  let total_rows = 100_000
  let primary = if primary_mod == @engine.mod_ctrl { "Ctrl" } else { "Cmd" }
  {
    w_px,
    h_px,
    scale: if scale > 0.0 {
      scale
    } else {
      1.0
    },
    titlebar_h,
    safe_left,
    unified_titlebar,
    dark: true,
    should_close: false,
    total_rows,
    vl: @base.VirtualListModel::new(active=0, bucket=0, selected=-1),
    jump_req_gen: 0,
    jump_req_row: 0,
    var_vl_mode: false,
    var_vl_total: 2_000,
    var_vl_head_id: 0L,
    var_vl_win_s: 0,
    var_vl_win_e: 24,
    var_vl_edit_log: @engine.VarListEditLog::empty(),
    var_vl_anchor_mode: TopAnchor,
    var_vl_active: 0,
    var_vl_jump_gen: 0,
    var_vl_jump_y: 0.0,
    surface_demo_mode: false,
    surface_shared_ref: @engine.SurfaceRef::invalid(),
    surface_priv_ref: @engine.SurfaceRef::invalid(),
    surface_demo_playing: true,
    surface_demo_fit: TopLeft1to1,
    surface_demo_translucent: false,
    surface_shared_w_px: 320,
    surface_shared_h_px: 180,
    surface_resize_req_gen: 0,
    surface_destroy_req_gen: 0,
    surface_recreate_req_gen: 0,
    search: @base.TextInputModel::new(text="搜索或输入命令 🚀"),
    last_search: "",
    editor: @base.UndoableEditField::new(
      text="NativeBit Phase 2 迷你工作台 🚀\n支持不断连中文 IME 组合输入与触控板滚动\nLine 03: 10 万行 VirtualList + Double 虚拟原点\nLine 04: StreamGate Replace / Append 过期世代丢弃\nLine 05: 试试开启右上角「启动流」并在本框内打中文拼音\nLine 06: 候选窗应实时跟随光标且零断连\nLine 07: \{primary}+A / \{primary}+C / \{primary}+X / \{primary}+V 剪贴板联调\nLine 08: 拖动窗口顶部融合标题栏空白区可拖窗 / 双击缩放\nLine 09: 左侧 100,000 行列表支持滚轮、惯性与 Up/Down 导航\nLine 10: 点击 Top / #50k / Bottom 按钮一步跳转\nLine 11: 底部 +0.1pt 微滚保持 IEEE-754 Double 精度\nLine 12: 桶内滚动 view_runs 与 layout_runs 增量为 0\nLine 13: 跨桶滚动当帧收敛零空白帧\nLine 14: TextOverlay 四层绘制：选区下 / 字形中 / 下划线与光标上\nLine 15: 单行搜索框支持 Return 提交状态回显\nLine 16: 流开关关闭时主循环进入 wait_ms=-1 零 CPU 休眠\nLine 17: 流开关开启时按 16ms 时间步进避免打字加速灌流\nLine 18: Replace 覆盖流仅保留字典序最新 (epoch, seq)\nLine 19: Append 追加流严格到达序合并并显式标记缺号\nLine 20: Cancel 立即丢弃旧世代待发载荷与迟到块\nLine 21: Epoch+ 切代重置流上下文\nLine 22: 按 \{primary}+K 打开命令面板（支持中文 IME 不断连过滤）\nLine 23: 按 \{primary}+M 或点击「菜单 ▾」体验嵌套子菜单与翻边\nLine 24: 按 \{primary}+Shift+T 或系统深浅色切换零布局热换 Theme\nLine 25: 鼠标悬停文本框自动切 IBeam，移出恢复 Arrow\nLine 26: 组合态期间触控板上下滚动，候选窗实时跟随\nLine 27: 点击候选窗选词或按空格提交，零重复派发\nLine 28: 在这里继续输入中文、英文与 Emoji ✨",
    ),
    palette: @base.CommandPaletteModel::closed(),
    menu: @base.MenuModel::closed(),
    last_command: 0U,
    streams_on: false,
    replace_status: "idle (0 updates)",
    replace_count: 0,
    append_log: "StreamGate idle — 点击顶部「启动流」注入高频 Append/Replace 突发流",
    append_epoch: 0UL,
    append_batches: 0,
    append_total_chars: 0,
    append_saw_gap: false,
    cancel_req_gen: 0,
    new_epoch_req_gen: 0,
    pending_ctx_menu: None,
    primary_mod,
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
pub fn wb_trim_log_tail(s : String, max_u16 : Int32) -> String {
  if s.length() <= max_u16 {
    return s
  }
  let mut start = s.length() - max_u16
  // Never split a UTF-16 surrogate pair
  if start > 0 && start < s.length() {
    let cu = s.code_unit_at(start).to_int()
    if cu >= 0xDC00 && cu <= 0xDFFF {
      start = start + 1
    }
  }
  s.unsafe_substring(start~, end=s.length())
}

///|
pub fn wb_jump_to_row(state : WorkbenchState, row : Int32) -> WorkbenchState {
  let clamped = if state.total_rows <= 0 {
    0
  } else {
    row.clamp(min=0, max=state.total_rows - 1)
  }
  {
    ..state,
    vl: { ..state.vl, active: clamped, selected: clamped, },
    jump_req_gen: state.jump_req_gen + 1,
    jump_req_row: clamped,
  }
}

///|
pub fn wb_execute_command(
  state : WorkbenchState,
  cmd : UInt32,
) -> WorkbenchState {
  let base_st = { ..state, last_command: cmd, }
  if cmd == wb_cmd_open_palette {
    let (next_pal, _) = @base.command_palette_update(
      base_st.palette,
      Open,
      wb_command_items(),
    )
    { ..base_st, palette: next_pal, menu: @base.MenuModel::closed(), }
  } else if cmd == wb_cmd_toggle_theme {
    { ..base_st, dark: !base_st.dark, }
  } else if cmd == wb_cmd_toggle_menu {
    if base_st.menu.is_open() {
      { ..base_st, menu: @base.MenuModel::closed(), }
    } else {
      let (next_menu, _) = @base.menu_update(
        base_st.menu,
        Open(wb_menu_root_id),
        wb_menu_items,
      )
      {
        ..base_st,
        menu: next_menu,
        palette: @base.CommandPaletteModel::closed(),
      }
    }
  } else if cmd == wb_cmd_toggle_streams {
    { ..base_st, streams_on: !base_st.streams_on, }
  } else if cmd == wb_cmd_cancel_stream {
    { ..base_st, cancel_req_gen: base_st.cancel_req_gen + 1, }
  } else if cmd == wb_cmd_next_epoch {
    { ..base_st, new_epoch_req_gen: base_st.new_epoch_req_gen + 1, }
  } else if cmd == wb_cmd_jump_top {
    wb_jump_to_row(base_st, 0)
  } else if cmd == wb_cmd_jump_mid {
    wb_jump_to_row(base_st, 50_000)
  } else if cmd == wb_cmd_jump_bot {
    wb_jump_to_row(base_st, base_st.total_rows - 1)
  } else if cmd == wb_cmd_clear_search {
    let (next_search, _) = @base.text_input_update(base_st.search, Clear)
    { ..base_st, search: next_search, last_search: "", }
  } else if cmd == wb_cmd_undo {
    let (next_ed, _) = base_st.editor.undo()
    { ..base_st, editor: next_ed, }
  } else if cmd == wb_cmd_redo {
    let (next_ed, _) = base_st.editor.redo()
    { ..base_st, editor: next_ed, }
  } else if cmd == wb_cmd_toggle_var_vl {
    { ..base_st, var_vl_mode: !base_st.var_vl_mode, }
  } else if cmd == wb_cmd_toggle_surface_demo {
    { ..base_st, surface_demo_mode: !base_st.surface_demo_mode, }
  } else {
    base_st
  }
}

///|
pub fn workbench_update(
  state : WorkbenchState,
  msg : WorkbenchMsg,
) -> WorkbenchState {
  match msg {
    SetWinMetrics(w_px, h_px, sc, tb_h, safe_l) =>
      {
        ..state,
        w_px,
        h_px,
        scale: if sc > 0.0 {
          sc
        } else {
          state.scale
        },
        titlebar_h: tb_h,
        safe_left: safe_l,
      }
    SetViewportOnly(w_px, h_px, sc) =>
      { ..state, w_px, h_px, scale: if sc > 0.0 { sc } else { state.scale }, }
    SetDark(is_dark) => { ..state, dark: is_dark, }
    VlEv(ev) => {
      let (next_vl, _) = @base.virtual_list_update(
        state.vl,
        ev,
        state.total_rows,
      )
      { ..state, vl: next_vl, }
    }
    JumpToRow(row) => wb_jump_to_row(state, row)
    SearchEv(ev) => {
      let (next_search, outcome) = @base.text_input_update(state.search, ev)
      let next_last = match outcome {
        Submitted(txt) => txt
        Changed(txt) if txt.length() == 0 => ""
        _ => state.last_search
      }
      { ..state, search: next_search, last_search: next_last, }
    }
    EditEditor(es) => { ..state, editor: state.editor.apply_edit(es), }
    EditEditorOp(es, op) =>
      { ..state, editor: state.editor.apply_edit_op(es, op), }
    PaletteEv(ev) => {
      let (next_pal, outcome) = @base.command_palette_update(
        state.palette,
        ev,
        wb_command_items(),
      )
      let st1 = { ..state, palette: next_pal, }
      match outcome {
        Run(cmd) => wb_execute_command(st1, cmd)
        _ => st1
      }
    }
    MenuEv(ev) => {
      let (next_menu, outcome) = @base.menu_update(
        state.menu,
        ev,
        wb_menu_items,
      )
      let st1 = { ..state, menu: next_menu, }
      match outcome {
        Picked(cmd) => wb_execute_command(st1, cmd)
        _ => st1
      }
    }
    RunCommand(cmd) => wb_execute_command(state, cmd)
    ToggleMenu => wb_execute_command(state, wb_cmd_toggle_menu)
    OpenPalette => wb_execute_command(state, wb_cmd_open_palette)
    ToggleTheme => { ..state, dark: !state.dark, }
    ToggleStreams => { ..state, streams_on: !state.streams_on, }
    ToggleVarVlMode => { ..state, var_vl_mode: !state.var_vl_mode, }
    ToggleSurfaceDemo =>
      { ..state, surface_demo_mode: !state.surface_demo_mode, }
    SetSurfaceRefs(sh_ref, pr_ref) =>
      { ..state, surface_shared_ref: sh_ref, surface_priv_ref: pr_ref, }
    SurfaceTogglePlay =>
      { ..state, surface_demo_playing: !state.surface_demo_playing, }
    SurfaceToggleFit => {
      let next_fit : @engine.SurfaceFit = match state.surface_demo_fit {
        TopLeft1to1 => Stretch
        Stretch => TopLeft1to1
      }
      { ..state, surface_demo_fit: next_fit, }
    }
    SurfaceToggleTranslucent =>
      { ..state, surface_demo_translucent: !state.surface_demo_translucent, }
    SurfaceRequestResize(w, h) =>
      {
        ..state,
        surface_shared_w_px: w,
        surface_shared_h_px: h,
        surface_resize_req_gen: state.surface_resize_req_gen + 1,
      }
    SurfaceRequestDestroy =>
      { ..state, surface_destroy_req_gen: state.surface_destroy_req_gen + 1, }
    SurfaceRequestRecreate =>
      { ..state, surface_recreate_req_gen: state.surface_recreate_req_gen + 1, }
    VarVlSetWindow(ws, we) => { ..state, var_vl_win_s: ws, var_vl_win_e: we, }
    VarVlSetActive(r) => { ..state, var_vl_active: r, }
    VarVlPrepend(cnt) => {
      let c = if cnt > 0 { cnt } else { 0 }
      let next_total = state.var_vl_total + c
      let next_act = if state.var_vl_active >= 0 {
        state.var_vl_active + c
      } else {
        -1
      }
      {
        ..state,
        var_vl_total: next_total,
        var_vl_head_id: state.var_vl_head_id - c.to_int64(),
        var_vl_active: next_act,
        var_vl_edit_log: state.var_vl_edit_log.push(Splice(0, 0, c)),
      }
    }
    VarVlAppend(cnt) => {
      let c = if cnt > 0 { cnt } else { 0 }
      {
        ..state,
        var_vl_total: state.var_vl_total + c,
        var_vl_edit_log: state.var_vl_edit_log.push(Append(c)),
      }
    }
    VarVlToggleAnchor => {
      let next_mode : @engine.VarListAnchorMode = match
        state.var_vl_anchor_mode {
        TopAnchor => BottomAnchor
        BottomAnchor => TopAnchor
      }
      { ..state, var_vl_anchor_mode: next_mode, }
    }
    VarVlJumpTop =>
      {
        ..state,
        var_vl_active: 0,
        var_vl_jump_gen: state.var_vl_jump_gen + 1,
        var_vl_jump_y: 0.0,
      }
    VarVlJumpBottom =>
      {
        ..state,
        var_vl_active: if state.var_vl_total > 0 {
          state.var_vl_total - 1
        } else {
          0
        },
        var_vl_jump_gen: state.var_vl_jump_gen + 1,
        var_vl_jump_y: 1.0e12,
      }
    RequestCancelStream =>
      { ..state, cancel_req_gen: state.cancel_req_gen + 1, }
    RequestNewEpoch =>
      { ..state, new_epoch_req_gen: state.new_epoch_req_gen + 1, }
    ReplaceDiag(s) =>
      { ..state, replace_status: s, replace_count: state.replace_count + 1, }
    AppendLog(batch) => {
      let base = if batch.reset || state.append_batches == 0 {
        ""
      } else {
        state.append_log
      }
      let combined = wb_trim_log_tail(base + batch.text, 480)
      let next_total = if batch.reset {
        batch.text.length()
      } else {
        state.append_total_chars + batch.text.length()
      }
      {
        ..state,
        append_log: combined,
        append_epoch: batch.epoch,
        append_batches: state.append_batches + 1,
        append_total_chars: next_total,
        append_saw_gap: state.append_saw_gap || batch.missing_before,
      }
    }
    ContextMenuRequested(x_pt, y_pt, seq_id) =>
      { ..state, pending_ctx_menu: Some((x_pt, y_pt, seq_id)), }
    ClearContextMenuRequest => { ..state, pending_ctx_menu: None, }
    DialogStatusUpdated(s) => { ..state, replace_status: s, }
    Quit => { ..state, should_close: true, }
  }
}

///|
pub fn workbench_on_host(sig : @engine.HostSignal) -> WorkbenchMsg? {
  match sig {
    CloseRequested => Some(Quit)
    ViewportChanged(w_px, h_px, sc) => Some(SetViewportOnly(w_px, h_px, sc))
    AppearanceChanged(is_dark) => Some(SetDark(is_dark))
    _ => None
  }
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
/// Pure UI persistence hooks for `WorkbenchState` (zero `LiveState`, zero IME marked text).
pub fn workbench_persist_hooks() -> @element.PersistHooks[WorkbenchState] {
  {
    version: 1,
    persist: fn(st) {
      let d = if st.dark { 1 } else { 0 }
      "\{d};\{st.vl.active};\{st.vl.selected}"
    },
    restore: fn(payload, st) {
      let parts : Array[String] = []
      let mut start = 0
      for i = 0; i < payload.length(); i = i + 1 {
        if payload.code_unit_at(i).to_int() == 59 {
          parts.push(payload.unsafe_substring(start~, end=i))
          start = i + 1
        }
      }
      parts.push(payload.unsafe_substring(start~, end=payload.length()))
      if parts.length() != 3 {
        return None
      }
      match
        (
          wb_parse_i32_simple(parts[0]),
          wb_parse_i32_simple(parts[1]),
          wb_parse_i32_simple(parts[2]),
        ) {
        (Some(d), Some(act), Some(sel)) => {
          let clamped_act = if st.total_rows <= 0 {
            -1
          } else {
            act.clamp(min=-1, max=st.total_rows - 1)
          }
          let clamped_sel = if st.total_rows <= 0 {
            -1
          } else {
            sel.clamp(min=-1, max=st.total_rows - 1)
          }
          Some({
            ..st,
            dark: d != 0,
            vl: { ..st.vl, active: clamped_act, selected: clamped_sel, },
          })
        }
        _ => None
      }
    },
  }
}

///|
pub fn workbench_titlebar_h(state : WorkbenchState) -> Float {
  if state.unified_titlebar {
    wb_max_f(32.0, state.titlebar_h)
  } else {
    36.0
  }
}

///|
pub fn workbench_view(state : WorkbenchState) -> @element.Element[WorkbenchMsg] {
  let theme = state.theme()
  let shortcuts = wb_shortcuts_for_mod(state.primary_mod)
  let palette_key = wb_shortcut_label(shortcuts, wb_cmd_open_palette)
  let surface_key = wb_shortcut_label(shortcuts, wb_cmd_toggle_surface_demo)
  let safe_s : Float = if state.scale > 0.0 { state.scale } else { 1.0 }
  let win_w : Float = Float::from_int(state.w_px) / safe_s
  let win_h : Float = Float::from_int(state.h_px) / safe_s
  let bar_h = workbench_titlebar_h(state)
  let body_pad : Float = 12.0
  let body_h = wb_max_f(0.0, win_h - bar_h - body_pad * 2.0)
  let compact = win_w < 640.0
  let pane_gap : Float = 12.0
  let left_h = if compact {
    wb_min_f(body_h * 0.4, wb_max_f(0.0, body_h - pane_gap - 240.0))
  } else {
    body_h
  }
  let right_h = if compact {
    wb_max_f(0.0, body_h - pane_gap - left_h)
  } else {
    body_h
  }
  let left_hdr_h : Float = if state.var_vl_mode { 64.0 } else { 34.0 }
  let left_gap : Float = 8.0
  let left_pad : Float = 10.0
  let left_border : Float = 1.0
  let list_h = wb_max_f(
    0.0,
    left_h - left_hdr_h - left_gap - (left_pad + left_border) * 2.0,
  )

  let bg_root = theme.bg_surface
  let bg_bar = theme.bg_elevated
  let bg_panel = theme.bg_elevated
  let bg_input = theme.bg_input
  let border_c = theme.border
  let text_primary = theme.text_primary
  let text_muted = theme.text_muted
  let row_even_bg = theme.bg_input
  let row_odd_bg = theme.bg_surface
  let row_active_bg = theme.bg_selected
  let btn_bg = theme.bg_input
  let btn_hover = theme.bg_hover
  let btn_active = theme.bg_active
  let btn_accent = theme.accent
  let btn_accent_hover = theme.bg_selected
  let focus_ring = theme.focus_ring
  let ti_overlay = theme.overlay_style

  let mk_btn = fn(
    key_u64 : UInt64,
    label : String,
    msg : WorkbenchMsg,
    accent : Bool,
  ) -> @element.Element[WorkbenchMsg] {
    let b_bg = if accent { btn_accent } else { btn_bg }
    let b_hv = if accent { btn_accent_hover } else { btn_hover }
    let b_tc = if accent { @nb.Color::rgb(255, 255, 255) } else { text_primary }
    @element.div()
    .key(key_u64)
    .h_pt(24.0)
    .flex_shrink(0.0)
    .padding(4.0)
    .radius(6.0)
    .align_items(Center)
    .justify_content(Center)
    .bg(b_bg)
    .focusable()
    .hover_bg(b_hv)
    .active_bg(btn_active)
    .focus_outline(2.0, focus_ring, offset_pt=1.0)
    .state_transform(
      @engine.StateMask::active(),
      @element.transform_patch().scale(0.96, 0.96),
    )
    .spring(Bg, config=@engine.SpringConfig::snappy())
    .spring(ScaleX, config=@engine.SpringConfig::snappy())
    .spring(ScaleY, config=@engine.SpringConfig::snappy())
    .on_click(msg)
    .child(@element.text(label, size_pt=11.5, color=b_tc, wrap=false))
  }

  let mk_btn_s = fn(
    key : String,
    label : String,
    msg : WorkbenchMsg,
    accent : Bool,
  ) -> @element.Element[WorkbenchMsg] {
    mk_btn(@element.hash_key_str(key), label, msg, accent)
  }

  let safe_left_w : Float = if state.unified_titlebar && state.safe_left > 0.0 {
    state.safe_left
  } else {
    12.0
  }

  // Fused titlebar: traffic-light spacer | draggable title spacer | roving interactive toolbar
  let actions = @element.div()
    .key_str("wb-titlebar-actions")
    .row()
    .h(Pct(100.0))
    .flex_shrink(0.0)
    .align_items(Center)
    .padding(4.0)
    .gap(6.0)
    .child(
      mk_btn(wb_menu_anchor_key, "菜单 ▾", ToggleMenu, state.menu.is_open()),
    )
    .child(
      mk_btn_s("wb-btn-palette", palette_key, OpenPalette, state.palette.open),
    )
  let actions = if compact {
    actions.child_opt(
      if state.surface_demo_mode {
        Some(
          mk_btn_s(
            "wb-btn-surface-demo",
            "退出演示",
            ToggleSurfaceDemo,
            true,
          ),
        )
      } else {
        None
      },
    )
  } else {
    actions
    .child(
      mk_btn_s(
        "wb-btn-stream",
        if state.streams_on {
          "⏸ 暂停流"
        } else {
          "▶ 启动流"
        },
        ToggleStreams,
        state.streams_on,
      ),
    )
    .child(mk_btn_s("wb-btn-cancel", "Cancel", RequestCancelStream, false))
    .child(mk_btn_s("wb-btn-epoch", "Epoch+", RequestNewEpoch, false))
    .child(
      mk_btn_s(
        "wb-btn-var-vl",
        if state.var_vl_mode {
          "✓ 可变高"
        } else {
          "可变高"
        },
        ToggleVarVlMode,
        state.var_vl_mode,
      ),
    )
    .child(
      mk_btn_s(
        "wb-btn-surface-demo",
        if state.surface_demo_mode {
          "✓ GPU表面"
        } else {
          "GPU表面"
        },
        ToggleSurfaceDemo,
        state.surface_demo_mode,
      ),
    )
  }
  let titlebar_actions = @base.roving_horizontal(
    actions.child(mk_btn_s("wb-btn-theme", "主题", ToggleTheme, !state.dark)),
  )

  let titlebar = @element.div()
    .key_str("wb-titlebar")
    .row()
    .w(Pct(100.0))
    .h_pt(bar_h)
    .flex_shrink(0.0)
    .align_items(Center)
    .bg(bg_bar)
    .border(1.0, border_c)
    .child(
      @element.div()
      .key_str("wb-traffic-spacer")
      .w_pt(safe_left_w)
      .h(Pct(100.0))
      .flex_shrink(0.0),
    )
    .child(
      @element.div()
      .key(wb_drag_spacer_key)
      .row()
      .flex_grow(1.0)
      .h(Pct(100.0))
      .overflow(Clip)
      .align_items(Center)
      .padding(6.0)
      .gap(6.0)
      .child(
        @element.icon(
          @engine.IconSource::SfSymbol("sparkles", 12.0, 1),
          size_pt=12.0,
          color=theme.accent,
        ).key_str("wb-title-icon"),
      )
      .child(
        @element.text(
          if win_w < 900.0 {
            "NativeBit Workbench"
          } else if state.var_vl_mode {
            let mode_s = match state.var_vl_anchor_mode {
              TopAnchor => "Top"
              BottomAnchor => "Bottom"
            }
            "NativeBit Workbench · 可变高 VL (\{state.var_vl_total} 行 · 窗口 \{state.var_vl_win_s}..\{state.var_vl_win_e} · 锚:\{mode_s}) · \{palette_key}"
          } else {
            "NativeBit Workbench · 100k VL (bucket #\{state.vl.bucket} · row #\{state.vl.active}) · \{palette_key} · IME"
          },
          size_pt=12.0,
          color=text_primary,
          wrap=false,
        ).overflow(Clip),
      ),
    )
    .child(titlebar_actions)

  let inner_w = wb_max_f(0.0, win_w - body_pad * 2.0)
  let left_w = if compact {
    inner_w
  } else {
    wb_max_f(280.0, (inner_w - pane_gap) * (0.48 : Float))
  }
  let left_inner_w = wb_max_f(100.0, left_w - (left_pad + left_border) * 2.0)
  let right_w = if compact { inner_w } else { inner_w - pane_gap - left_w }
  let right_card_inner_w = wb_max_f(180.0, right_w - 22.0)

  // Left pane: 100,000-row fixed-row-height VirtualList via pure `base::virtual_list_view`
  let vl_theme : @base.Theme = { ..theme, row_h_pt: wb_row_h_pt, }
  let vl = @base.virtual_list_view(
    state.vl,
    fn(ev) { VlEv(ev) },
    vl_theme,
    wb_vl_key,
    state.total_rows,
    list_h.to_double(),
    fn(row, is_act, _is_sel) {
      let r_bg = if is_act {
        row_active_bg
      } else if row % 2 == 0 {
        row_even_bg
      } else {
        row_odd_bg
      }
      let r_tc = if is_act {
        @nb.Color::rgb(255, 255, 255)
      } else {
        text_primary
      }
      let tag = match row % 4 {
        0 => "[INFO]"
        1 => "[PERF]"
        2 => "[IME ]"
        _ => "[SYNC]"
      }
      @element.text(
        if is_act {
          "▸ #\{row} \{tag} NativeBit VirtualList row \{row} (Double precision)"
        } else {
          "  #\{row} \{tag} NativeBit VirtualList row \{row}"
        },
        size_pt=12.0,
        color=r_tc,
        wrap=false,
      )
      .w(Pct(100.0))
      .padding(3.0)
      .bg(r_bg)
    },
    overscan=8,
    stride=4,
    width_pt=left_inner_w,
  )

  let left_pane = if state.var_vl_mode {
    let head_id = state.var_vl_head_id
    let row_key_fn = fn(r : Int32) -> UInt64 {
      let rid = head_id + r.to_int64()
      let h = (rid.reinterpret_as_uint64() ^ 0x5033_3362_1122_3344UL) *
        0x9E37_79B9_7F4A_7C15UL
      if h == 0UL {
        1UL
      } else {
        h
      }
    }
    let anchor_label = match state.var_vl_anchor_mode {
      TopAnchor => "锚:顶"
      BottomAnchor => "锚:底"
    }
    let is_bottom_anchor = state.var_vl_anchor_mode is BottomAnchor
    let var_vl = @element.virtual_list_var(
        wb_var_vl_key,
        state.var_vl_total,
        list_h.to_double(),
        state.var_vl_win_s,
        state.var_vl_win_e,
        fn(ws, we) { VarVlSetWindow(ws, we) },
        fn(row) {
          let rid = head_id + row.to_int64()
          let kind = (rid.reinterpret_as_uint64() % 8UL).to_int()
          let is_act = row == state.var_vl_active
          let card_bg = if is_act {
            row_active_bg
          } else if row % 2 == 0 {
            row_even_bg
          } else {
            row_odd_bg
          }
          let tc = if is_act {
            @nb.Color::rgb(255, 255, 255)
          } else {
            text_primary
          }
          let mc = if is_act {
            @nb.Color::rgb(225, 235, 255)
          } else {
            text_muted
          }
          let (badge, body) = match kind {
            0 =>
              (
                "[短讯]",
                "紧凑单行消息 · id=\{rid} · 自然测量高度 ~38pt",
              )
            1 =>
              (
                "[对话]",
                "你好 NativeBit 🚀 这是一条双行中英混排消息（id=\{rid}），用于测试 CoreText 自动换行与 1/64-pt 精确前缀和。",
              )
            2 =>
              (
                "[长文]", "P3.3b 稀疏顺序统计 AVL 索引仅对实测行分配节点，未测行不占内存。\n点击上方「+20顶」会在列表头部插入 20 条不同高度消息，并通过 VarListEditLog::Splice 保持当前视口 0 px 视觉漂移；点击「+10万」则在 O(1) 时间内瞬间追加十万行。",
              )
            3 =>
              ("[系统]", "── 系统分割线 · id=\{rid} · 34pt ──")
            4 =>
              (
                "[代码]",
                "let idx = VarHeightIndex::new(0, initial_est_pt=72.0)\nidx.push(100_000) // O(1), 0 nodes\nlet _ = idx.set_measured(99_999, 128.0) // O(log M), 1 node\nlet r = idx.row_at_y(scroll_y) // exact 1/64-pt\n// id=\{rid} · 多行代码块示例",
              )
            5 =>
              (
                "[摘要]",
                "✨ 摘要卡片（id=\{rid}）：支持 TopAnchor 与 BottomAnchor（4pt 滞回）两种锚定策略。\n在「锚:底」模式下滚到底部后点击「+50尾」会自动贴底跟随；向上回滚离开底部则保持阅读位置不动。",
              )
            6 =>
              (
                "[报告]",
                "诊断卡片 #\{row}（稳定内容键 id=\{rid}）\n• 阶段 1：FrameArena 保持 0 新增列，web_preview.wasm 仅 +87 B（484 funcs / 0 imports）\n• 阶段 2：每帧最多 2 轮有界像素超扫收敛，欠收敛自动通过 needs_tick 续跑\n• 阶段 3：支持键盘 Up/Down/PageUp/PageDown/Home/End 按实际可变行高翻页\n• 阶段 4：audit_scene_ext 校验实测行高与索引偏差 ≤ 0.5pt，零硬错误零告警",
              )
            _ =>
              (
                "[锚点]",
                "提示（id=\{rid}）：滚到任意位置后反复点「+20顶」，观察本行稳稳停在原处不跳动。",
              )
          }
          let header_line = if is_act {
            "▸ #\{row} \{badge}  id=\{rid}"
          } else {
            "  #\{row} \{badge}  id=\{rid}"
          }
          @element.div()
          .w(Pct(100.0))
          .padding(3.0)
          .child(
            @element.div()
            .w(Pct(100.0))
            .padding(7.0)
            .gap(3.0)
            .radius(8.0)
            .bg(card_bg)
            .border(1.0, border_c)
            .on_click(VarVlSetActive(row))
            .child(
              @element.text(header_line, size_pt=11.0, color=mc, wrap=false).overflow(
                Clip,
              ),
            )
            .child(@element.text(body, size_pt=12.0, color=tc, wrap=true)),
          )
        },
        edit_log=state.var_vl_edit_log,
        initial_est_pt=72.0,
        overscan_pt=280.0,
        anchor_mode=state.var_vl_anchor_mode,
        row_key=row_key_fn,
        active_row=state.var_vl_active,
        on_active=fn(r) { VarVlSetActive(r) },
      )
      .w_pt(left_inner_w)
      .focus_outline(2.0, focus_ring, offset_pt=1.0)
    @element.div()
    .key_str("wb-left-pane")
    .w_pt(left_w)
    .h_pt(left_h)
    .flex_shrink(0.0)
    .padding(left_pad)
    .gap(left_gap)
    .radius(12.0)
    .clip_rounded()
    .bg(bg_panel)
    .border(left_border, border_c)
    .child(
      @element.div()
      .key_str("wb-var-left-header")
      .w(Pct(100.0))
      .h_pt(left_hdr_h)
      .flex_shrink(0.0)
      .gap(6.0)
      .child(
        @element.div()
        .key_str("wb-var-hdr-title")
        .row()
        .w(Pct(100.0))
        .h_pt(24.0)
        .align_items(Center)
        .justify_content(SpaceBetween)
        .child(
          @element.text(
            "可变高列表 (\{state.var_vl_total} 行 · 窗口 \{state.var_vl_win_s}..\{state.var_vl_win_e})",
            size_pt=12.5,
            color=text_primary,
            wrap=false,
          ).overflow(Clip),
        )
        .child(
          @element.text(
            "选中 #\{state.var_vl_active}",
            size_pt=11.5,
            color=text_muted,
            wrap=false,
          ),
        ),
      )
      .child(
        @element.div()
        .key_str("wb-var-hdr-actions")
        .row()
        .w(Pct(100.0))
        .h_pt(28.0)
        .gap(5.0)
        .align_items(Center)
        .child(mk_btn_s("wb-var-prepend", "+20顶", VarVlPrepend(20), false))
        .child(mk_btn_s("wb-var-append50", "+50尾", VarVlAppend(50), false))
        .child(
          mk_btn_s("wb-var-append100k", "+10万", VarVlAppend(100_000), false),
        )
        .child(
          mk_btn_s(
            "wb-var-anchor",
            anchor_label,
            VarVlToggleAnchor,
            is_bottom_anchor,
          ),
        )
        .child(mk_btn_s("wb-var-top", "顶", VarVlJumpTop, false))
        .child(mk_btn_s("wb-var-bot", "底", VarVlJumpBottom, false)),
      ),
    )
    .child(var_vl)
  } else {
    @element.div()
    .key_str("wb-left-pane")
    .w_pt(left_w)
    .h_pt(left_h)
    .flex_shrink(0.0)
    .padding(left_pad)
    .gap(left_gap)
    .radius(12.0)
    .clip_rounded()
    .bg(bg_panel)
    .border(left_border, border_c)
    .child(
      @element.div()
      .key_str("wb-left-header")
      .row()
      .w(Pct(100.0))
      .h_pt(left_hdr_h)
      .flex_shrink(0.0)
      .align_items(Center)
      .justify_content(SpaceBetween)
      .child(
        @element.text(
          "日志列表 (\{state.total_rows} 行)",
          size_pt=13.0,
          color=text_primary,
          wrap=false,
        ),
      )
      .child(
        @element.div()
        .key_str("wb-jump-btns")
        .row()
        .gap(5.0)
        .flex_shrink(0.0)
        .child(mk_btn_s("wb-jump-top", "Top", JumpToRow(0), false))
        .child(mk_btn_s("wb-jump-mid", "#50k", JumpToRow(50_000), false))
        .child(
          mk_btn_s(
            "wb-jump-bot",
            "Bottom",
            JumpToRow(state.total_rows - 1),
            false,
          ),
        ),
      ),
    )
    .child(vl)
  }

  let search_label = if state.last_search.length() > 0 {
    "单行输入 · Return 提交成功：「\{state.last_search}」"
  } else {
    "单行输入 · 中文 IME / Return 提交 / \{palette_key} 命令面板"
  }

  // Right pane: either P3.4 Live Metal SurfaceQuad Studio or default search + IME editor + StreamGate
  let right_pane = if state.surface_demo_mode {
    let fit_lbl = match state.surface_demo_fit {
      TopLeft1to1 => "Fit: 1:1"
      Stretch => "Fit: Stretch"
    }
    let surf_w = wb_max_f(180.0, right_card_inner_w - 20.0)
    let shared_card_base = @element.div()
      .key_str("wb-surface-shared-box")
      .w(Pct(100.0))
      .h_pt(236.0)
      .flex_shrink(0.0)
      .padding(8.0)
      .radius(16.0)
      .clip_rounded()
      .bg(bg_input)
      .border(1.0, border_c)
      .child(
        @element.surface(
          state.surface_shared_ref,
          surf_w,
          218.0,
          fit=state.surface_demo_fit,
          straight_alpha=true,
          bg=@nb.Color::rgb(20, 32, 54),
        )
        .key_str("wb-surface-shared")
        .radius(12.0),
      )
    let shared_card = if state.surface_demo_translucent {
      shared_card_base.opacity(0.75)
    } else {
      shared_card_base
    }
    let priv_card_base = @element.div()
      .key_str("wb-surface-priv-box")
      .w(Pct(100.0))
      .h_pt(126.0)
      .flex_shrink(0.0)
      .padding(8.0)
      .radius(16.0)
      .clip_rounded()
      .bg(bg_input)
      .border(1.0, border_c)
      .child(
        @element.surface(
          state.surface_priv_ref,
          surf_w,
          108.0,
          fit=Stretch,
          straight_alpha=false,
          bg=@nb.Color::rgb(42, 24, 52),
        )
        .key_str("wb-surface-priv")
        .radius(12.0),
      )
    let priv_card = if state.surface_demo_translucent {
      priv_card_base.opacity(0.75)
    } else {
      priv_card_base
    }
    @element.div()
    .key_str("wb-right-pane")
    .flex_grow(1.0)
    .h_pt(right_h)
    .padding(12.0)
    .gap(10.0)
    .radius(12.0)
    .clip_rounded()
    .bg(bg_panel)
    .border(1.0, border_c)
    .child(
      @element.div()
      .key_str("wb-surface-hdr")
      .row()
      .w(Pct(100.0))
      .h_pt(24.0)
      .flex_shrink(0.0)
      .align_items(Center)
      .justify_content(SpaceBetween)
      .child(
        @element.text(
          "P3.4 实时 Metal SurfaceQuad 演示 (NBEX kind=3 · 3-Slot 强租约环)",
          size_pt=13.0,
          color=text_primary,
          wrap=false,
        ).overflow(Clip),
      )
      .child(
        @element.text(
          "\{surface_key} 退出",
          size_pt=11.5,
          color=text_muted,
          wrap=false,
        ),
      ),
    )
    .child(
      @element.div()
      .key_str("wb-surface-toolbar-1")
      .row()
      .w(Pct(100.0))
      .h_pt(26.0)
      .flex_shrink(0.0)
      .gap(6.0)
      .align_items(Center)
      .child(
        mk_btn_s(
          "wb-surf-play",
          if state.surface_demo_playing {
            "⏸ 暂停 60Hz"
          } else {
            "▶ 播放 60Hz"
          },
          SurfaceTogglePlay,
          state.surface_demo_playing,
        ),
      )
      .child(
        mk_btn_s(
          "wb-surf-fit",
          fit_lbl,
          SurfaceToggleFit,
          state.surface_demo_fit == Stretch,
        ),
      )
      .child(
        mk_btn_s(
          "wb-surf-alpha",
          if state.surface_demo_translucent {
            "✓ 75%透明+圆角"
          } else {
            "75%透明+圆角"
          },
          SurfaceToggleTranslucent,
          state.surface_demo_translucent,
        ),
      )
      .child(
        mk_btn_s(
          "wb-surf-destroy",
          "销毁回退",
          SurfaceRequestDestroy,
          false,
        ),
      )
      .child(
        mk_btn_s(
          "wb-surf-recreate",
          "重建表面",
          SurfaceRequestRecreate,
          false,
        ),
      ),
    )
    .child(
      @element.div()
      .key_str("wb-surface-toolbar-2")
      .row()
      .w(Pct(100.0))
      .h_pt(26.0)
      .flex_shrink(0.0)
      .gap(6.0)
      .align_items(Center)
      .child(
        @element.text(
          "Resize Shared:",
          size_pt=11.5,
          color=text_muted,
          wrap=false,
        ),
      )
      .child(
        mk_btn_s(
          "wb-surf-sz-sm",
          "160×90",
          SurfaceRequestResize(160, 90),
          state.surface_shared_w_px == 160,
        ),
      )
      .child(
        mk_btn_s(
          "wb-surf-sz-md",
          "320×180",
          SurfaceRequestResize(320, 180),
          state.surface_shared_w_px == 320,
        ),
      )
      .child(
        mk_btn_s(
          "wb-surf-sz-lg",
          "480×270",
          SurfaceRequestResize(480, 270),
          state.surface_shared_w_px == 480,
        ),
      ),
    )
    .child(
      @element.text(
        "Surface A (Shared CPU 3-Slot · straight_alpha · #\{state.surface_shared_ref.id}/g\{state.surface_shared_ref.gen} · \{state.surface_shared_w_px}×\{state.surface_shared_h_px} px)",
        size_pt=11.5,
        color=text_muted,
        wrap=false,
      )
      .flex_shrink(0.0)
      .overflow(Clip),
    )
    .child(shared_card)
    .child(
      @element.text(
        "Surface B (Private GPU 同队列零拷贝 · #\{state.surface_priv_ref.id}/g\{state.surface_priv_ref.gen} · 240×120 px)",
        size_pt=11.5,
        color=text_muted,
        wrap=false,
      )
      .flex_shrink(0.0)
      .overflow(Clip),
    )
    .child(priv_card)
    .child(
      @element.text(
        "60Hz 动画仅调用 upload_bgra8 / gpu_fill_rgba + poll_surfaces -> 0 view / 0 layout 仅重绘；1:1 模式下未覆盖区显示深蓝占位背景；点「销毁回退」验证优雅占位回退零崩溃。",
        size_pt=11.5,
        color=text_muted,
        wrap=true,
      )
      .flex_grow(1.0)
      .overflow(Clip),
    )
  } else {
    @element.div()
    .key_str("wb-right-pane")
    .flex_grow(1.0)
    .h_pt(right_h)
    .gap(10.0)
    .overflow(Clip)
    .child(
      @element.div()
      .key_str("wb-search-card")
      .w(Pct(100.0))
      .h_pt(84.0)
      .flex_shrink(0.0)
      .padding(10.0)
      .radius(12.0)
      .clip_rounded()
      .bg(bg_panel)
      .border(1.0, border_c)
      .child(
        @base.text_input_view(
          state.search,
          fn(ev) { SearchEv(ev) },
          theme,
          wb_search_key,
          label=search_label,
          show_clear=true,
          width_pt=right_card_inner_w,
          input_h_pt=36.0,
        ),
      ),
    )
    .child(
      @element.div()
      .key_str("wb-editor-card")
      .w(Pct(100.0))
      .flex_grow(1.0)
      .padding(10.0)
      .gap(6.0)
      .radius(12.0)
      .bg(bg_panel)
      .border(1.0, border_c)
      .child(
        @element.text(
          if right_card_inner_w < 360.0 {
            "多行中文 IME 编辑器 · 组字时可滚动"
          } else {
            "多行中文 IME 编辑器 · 组字中触控板滚动不断连 · 流运行期零位移"
          },
          size_pt=11.5,
          color=text_muted,
          wrap=false,
        )
        .flex_shrink(0.0)
        .overflow(Clip),
      )
      .child(
        @base.bind_shortcuts(
          @element.text_input(
            state.editor.edit.edit,
            fn(es) { EditEditor(es) },
            size_pt=14.0,
            color=text_primary,
            multiline=true,
            tab_inserts=true,
            overlay_style=ti_overlay,
            on_edit_op=fn(es, op) { EditEditorOp(es, op) },
          )
          .key(wb_editor_key)
          .ax_label("多行中文 IME 编辑器")
          .w(Pct(100.0))
          .flex_grow(1.0)
          .padding(8.0)
          .radius(8.0)
          .bg(bg_input)
          .border(1.0, border_c)
          .focus_outline(2.0, focus_ring, offset_pt=2.0),
          wb_editor_shortcuts_for_mod(state.primary_mod),
          fn(cmd) { RunCommand(cmd) },
        ),
      ),
    )
    .child_opt(
      if compact || body_h < 390.0 {
        None
      } else {
        // Fixed-height Clip stream status card strictly BELOW both editors so live stream ticks
        // NEVER shift TextInput geometry or bounce the Chinese IME candidate window.
        Some(
          @element.div()
          .key_str("wb-stream-card")
          .w(Pct(100.0))
          .h_pt(126.0)
          .flex_shrink(0.0)
          .padding(10.0)
          .gap(6.0)
          .radius(12.0)
          .clip_rounded()
          .bg(bg_panel)
          .border(1.0, border_c)
          .child(
            @element.text(
              "StreamGate · Replace: \{state.replace_status} (#\{state.replace_count}) · Append: epoch \{state.append_epoch} · batches \{state.append_batches} · chars \{state.append_total_chars}",
              size_pt=11.5,
              color=text_primary,
              wrap=false,
            )
            .key_str("wb-stream-header")
            .flex_shrink(0.0)
            .overflow(Clip),
          )
          .child(
            @element.text(
              state.append_log,
              size_pt=11.5,
              color=text_muted,
              wrap=true,
            )
            .key_str("wb-stream-body")
            .flex_grow(1.0)
            .overflow(Clip),
          ),
        )
      },
    )
  }

  let right_pane = right_pane.w_pt(right_w)
  let body = @element.div()
    .key_str("wb-body")
    .w(Pct(100.0))
    .h_pt(body_h + body_pad * 2.0)
    .padding(body_pad)
    .gap(pane_gap)
    .overflow(Clip)
  let body = if compact {
    body.col().child(right_pane).child(left_pane)
  } else {
    body.row().child(left_pane).child(right_pane)
  }

  let main_root = @base.bind_shortcuts(
    @base.focus_scope(
      @element.div()
      .key_str("wb-root")
      .w(Pct(100.0))
      .h(Pct(100.0))
      .overflow(Clip)
      .bg(bg_root)
      .child(titlebar)
      .child(body),
    ),
    shortcuts,
    fn(cmd) { RunCommand(cmd) },
  ).on_context_menu(fn(x, y, seq) { ContextMenuRequested(x, y, seq) })

  // Permanent ordered overlay stack: nested Menu + modal Cmd+K Command Palette
  let layers : Array[@element.OverlayEntry[WorkbenchMsg]] = @base.menu_view(
    state.menu,
    fn(ev) { MenuEv(ev) },
    theme,
    wb_menu_anchor_key,
    fn(id) { wb_menu_with_shortcuts(id, shortcuts) },
    width_pt=220.0,
    root_placement=BottomEnd,
  )
  if @base.command_palette_view(
      state.palette,
      fn(ev) { PaletteEv(ev) },
      theme,
      wb_palette_id,
      wb_commands_with_shortcuts(shortcuts),
      width_pt=wb_min_f(460.0, inner_w),
      list_h_pt=220.0,
      placeholder_header="NativeBit 命令面板",
    )
    is Some(pal_entry) {
    layers.push(pal_entry)
  }

  @element.layer_stack(main_root, layers)
}

///|
pub fn workbench_app() -> @element.App[WorkbenchState, WorkbenchMsg] {
  {
    update: workbench_update,
    view: workbench_view,
    on_host: workbench_on_host,
  }
}

///|
/// Compute safe flipped-view `pt` drag rectangles from the accepted `drag-spacer` rect,
/// excluding traffic lights (`safe_left`), interactive titlebar buttons, 4pt window edges,
/// and disabling native window dragging while any overlay (Command Palette / Menu) is open
/// so AppKit never intercepts overlay interactions or OutsideClick dismissal.
pub fn compute_safe_drag_rects(
  scene : @engine.Scene,
  state : WorkbenchState,
) -> Array[@nb.Rect] {
  if !state.unified_titlebar ||
    state.titlebar_h <= 0.0 ||
    state.palette.open ||
    state.menu.is_open() {
    return []
  }
  let spacer_id = scene.find_by_key(wb_drag_spacer_key)
  if !spacer_id.is_present() {
    return []
  }
  match scene.abs_rect(spacer_id) {
    Some(r) => {
      let safe_s : Float = if state.scale > 0.0 { state.scale } else { 1.0 }
      let win_w : Float = Float::from_int(state.w_px) / safe_s
      let bar_h = workbench_titlebar_h(state)
      let x0 = wb_max_f(r.x, wb_max_f(4.0, state.safe_left))
      let y0 = wb_max_f(r.y, 4.0)
      let x1 = wb_min_f(r.x + r.w, win_w - 4.0)
      let y1 = wb_min_f(r.y + r.h, bar_h)
      if x1 > x0 && y1 > y0 {
        [@nb.Rect::new(x0, y0, x1 - x0, y1 - y0)]
      } else {
        []
      }
    }
    None => []
  }
}

///|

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
pub fn is_peer2_toggle_key(ev : @engine.HostEvent) -> Bool {
  match ev {
    Key(
      _,
      _,
      keycode,
      modifiers,
      Down,
      composing_before,
      synthetic_ime_only,
      _,
      _,
      unmod_chars,
      _,
    ) =>
      !composing_before &&
      !synthetic_ime_only &&
      (modifiers & @engine.mod_meta) != 0U &&
      (modifiers & @engine.mod_shift) != 0U &&
      (modifiers & (@engine.mod_ctrl | @engine.mod_alt)) == 0U &&
      (keycode == 35U || unmod_chars == "p" || unmod_chars == "P")
    _ => false
  }
}

///|
pub fn is_inspector_toggle_key(ev : @engine.HostEvent) -> Bool {
  match ev {
    Key(
      _,
      _,
      keycode,
      modifiers,
      Down,
      composing_before,
      synthetic_ime_only,
      _,
      _,
      unmod_chars,
      _,
    ) =>
      !composing_before &&
      !synthetic_ime_only &&
      (modifiers & @engine.mod_meta) != 0U &&
      (modifiers & @engine.mod_alt) != 0U &&
      (modifiers & (@engine.mod_ctrl | @engine.mod_shift)) == 0U &&
      (keycode == 34U || unmod_chars == "i" || unmod_chars == "I")
    _ => false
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
