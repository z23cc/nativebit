///|
let wb_vl_key : UInt64 = @element.hash_key_str("wb-virtual-list")

///|
let wb_var_vl_key : UInt64 = @element.hash_key_str("wb-var-virtual-list")

///|
let wb_drag_spacer_key : UInt64 = @element.hash_key_str("wb-drag-spacer")

///|
let wb_search_key : UInt64 = @element.hash_key_str("wb-search-input")

///|
let wb_editor_key : UInt64 = @element.hash_key_str("wb-ime-editor")

///|
let wb_menu_anchor_key : UInt64 = @element.hash_key_str("wb-btn-menu")

///|
let wb_palette_id : UInt64 = @element.hash_key_str("wb-command-palette")

///|
let wb_menu_root_id : UInt64 = @element.hash_key_str("wb-menu-root")

///|
let wb_menu_nav_id : UInt64 = @element.hash_key_str("wb-menu-nav")

///|
let wb_menu_stream_id : UInt64 = @element.hash_key_str("wb-menu-stream")

///|
let wb_stream_replace_id : UInt32 = 10U

///|
let wb_stream_append_id : UInt32 = 5U

///|
let wb_row_h_pt : Double = 20.0

///|
let wb_cmd_open_palette : UInt32 = 100U

///|
let wb_cmd_toggle_theme : UInt32 = 101U

///|
let wb_cmd_toggle_menu : UInt32 = 102U

///|
let wb_cmd_toggle_streams : UInt32 = 103U

///|
let wb_cmd_cancel_stream : UInt32 = 104U

///|
let wb_cmd_next_epoch : UInt32 = 105U

///|
let wb_cmd_jump_top : UInt32 = 106U

///|
let wb_cmd_jump_mid : UInt32 = 107U

///|
let wb_cmd_jump_bot : UInt32 = 108U

///|
let wb_cmd_clear_search : UInt32 = 109U

///|
let wb_cmd_undo : UInt32 = 110U

///|
let wb_cmd_redo : UInt32 = 111U

///|
let wb_cmd_toggle_var_vl : UInt32 = 112U

///|
let wb_cmd_toggle_surface_demo : UInt32 = 113U

///|
let wb_menu_cmd_undo : UInt32 = 21U

///|
let wb_menu_cmd_cut : UInt32 = 22U

///|
let wb_menu_cmd_copy : UInt32 = 23U

///|
let wb_menu_cmd_paste : UInt32 = 24U

///|
let wb_menu_cmd_select_all : UInt32 = 25U

///|
let wb_menu_cmd_redo : UInt32 = 26U

///|
let wb_menu_cmd_open_file : UInt32 = 201U

///|
let wb_menu_cmd_save_file : UInt32 = 202U

///|
let wb_menu_cmd_close_win : UInt32 = 203U

///|
let wb_menu_cmd_toggle_peer2 : UInt32 = 204U

///|
/// Build the native macOS `NSMenu` bar for the workbench `Peer` window (`docs/phase3-spec.md` §2.2.1).
/// Enforces H2 single shortcut ownership:
/// - System `keyEquivalent`: Quit (`Cmd+Q`), Hide (`Cmd+H`), Open (`Cmd+O`), Save (`Cmd+S`), Close (`Cmd+W`).
/// - Runtime-only (`keyEquivalent = ""`): `Cmd+K`, `Cmd+M` (NO Minimize `Cmd+M`!), `Cmd+A/C/X/V/Z`, `Cmd+Shift+T/S`.
fn wb_native_menu_bar(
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
fn wb_context_menu_snapshot(rev : UInt64, dark : Bool) -> @element.MenuSnapshot {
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
fn wb_shortcuts() -> Array[@base.Shortcut] {
  let out : Array[@base.Shortcut] = []
  let specs : Array[(String, UInt32)] = [
    ("cmd+k", wb_cmd_open_palette),
    ("cmd+shift+t", wb_cmd_toggle_theme),
    ("cmd+m", wb_cmd_toggle_menu),
    ("cmd+shift+s", wb_cmd_toggle_streams),
    ("cmd+shift+v", wb_cmd_toggle_var_vl),
    ("cmd+shift+g", wb_cmd_toggle_surface_demo),
  ]
  for pair in specs {
    if @base.shortcut(pair.0, pair.1) is Some(sc) {
      out.push(sc)
    }
  }
  out
}

///|
fn wb_editor_shortcuts() -> Array[@base.Shortcut] {
  let out : Array[@base.Shortcut] = []
  let specs : Array[(String, UInt32)] = [
    ("cmd+z", wb_cmd_undo),
    ("cmd+shift+z", wb_cmd_redo),
  ]
  for pair in specs {
    if @base.shortcut(pair.0, pair.1) is Some(sc) {
      out.push(sc)
    }
  }
  out
}

///|
fn wb_is_editor_focused(
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg],
) -> Bool {
  let fid = rt.scene().focused_id()
  let ed_id = rt.scene().find_unique_by_key(wb_editor_key)
  fid.is_present() && ed_id.is_present() && fid == ed_id
}

///|
fn wb_can_undo_focused(
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg],
) -> Bool {
  wb_is_editor_focused(rt) && rt.state().editor.can_undo()
}

///|
fn wb_can_redo_focused(
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg],
) -> Bool {
  wb_is_editor_focused(rt) && rt.state().editor.can_redo()
}

///|
fn wb_command_items() -> Array[@base.CommandItem] {
  [
    @base.command_item(
      wb_cmd_toggle_theme,
      "切换深浅色主题 · Toggle Theme",
      subtitle="dark light appearance",
      shortcut_label="⇧⌘T",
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
      shortcut_label="⇧⌘S",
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
      shortcut_label="⌘M",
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
      shortcut_label="⇧⌘V",
    ),
    @base.command_item(
      wb_cmd_toggle_surface_demo,
      "切换实时 Metal SurfaceQuad 演示 · Toggle GPU Surface Demo",
      subtitle="p34 metal 3-slot offscreen surface shared private",
      shortcut_label="⇧⌘G",
    ),
  ]
}

///|
fn wb_menu_items(menu_id : UInt64) -> Array[@base.MenuItem] {
  if menu_id == wb_menu_root_id {
    [
      @base.menu_action(
        1UL,
        "命令面板…",
        wb_cmd_open_palette,
        shortcut_label="⌘K",
      ),
      @base.menu_submenu(2UL, "导航跳转", wb_menu_nav_id),
      @base.menu_separator(3UL),
      @base.menu_submenu(4UL, "后台流控制", wb_menu_stream_id),
      @base.menu_separator(5UL),
      @base.menu_action(
        6UL,
        "切换深浅色主题",
        wb_cmd_toggle_theme,
        shortcut_label="⇧⌘T",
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
        shortcut_label="⇧⌘S",
      ),
      @base.menu_action(22UL, "取消当前世代", wb_cmd_cancel_stream),
      @base.menu_action(23UL, "递增世代 Epoch+", wb_cmd_next_epoch),
    ]
  } else {
    []
  }
}

///|
enum WorkbenchMsg {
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
struct WorkbenchState {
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
}

///|
fn WorkbenchState::theme(self : WorkbenchState) -> @base.Theme {
  if self.dark {
    @base.Theme::dark()
  } else {
    @base.Theme::light()
  }
}

///|
fn WorkbenchState::initial(
  w_px~ : Int32,
  h_px~ : Int32,
  scale~ : Float,
  titlebar_h~ : Float = 32.0,
  safe_left~ : Float = 78.0,
  unified_titlebar~ : Bool = true,
) -> WorkbenchState {
  let total_rows = 100_000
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
      text="NativeBit Phase 2 迷你工作台 🚀\n支持不断连中文 IME 组合输入与触控板滚动\nLine 03: 10 万行 VirtualList + Double 虚拟原点\nLine 04: StreamGate Replace / Append 过期世代丢弃\nLine 05: 试试开启右上角「启动流」并在本框内打中文拼音\nLine 06: 候选窗应实时跟随光标且零断连\nLine 07: Cmd+A / Cmd+C / Cmd+X / Cmd+V 剪贴板联调\nLine 08: 拖动窗口顶部融合标题栏空白区可拖窗 / 双击缩放\nLine 09: 左侧 100,000 行列表支持滚轮、惯性与 Up/Down 导航\nLine 10: 点击 Top / #50k / Bottom 按钮一步跳转\nLine 11: 底部 +0.1pt 微滚保持 IEEE-754 Double 精度\nLine 12: 桶内滚动 view_runs 与 layout_runs 增量为 0\nLine 13: 跨桶滚动当帧收敛零空白帧\nLine 14: TextOverlay 四层绘制：选区下 / 字形中 / 下划线与光标上\nLine 15: 单行搜索框支持 Return 提交状态回显\nLine 16: 流开关关闭时主循环进入 wait_ms=-1 零 CPU 休眠\nLine 17: 流开关开启时按 16ms 时间步进避免打字加速灌流\nLine 18: Replace 覆盖流仅保留字典序最新 (epoch, seq)\nLine 19: Append 追加流严格到达序合并并显式标记缺号\nLine 20: Cancel 立即丢弃旧世代待发载荷与迟到块\nLine 21: Epoch+ 切代重置流上下文\nLine 22: 按 Cmd+K 打开命令面板（支持中文 IME 不断连过滤）\nLine 23: 按 Cmd+M 或点击「菜单 ▾」体验嵌套子菜单与翻边\nLine 24: 按 Cmd+Shift+T 或系统深浅色切换零布局热换 Theme\nLine 25: 鼠标悬停文本框自动切 IBeam，移出恢复 Arrow\nLine 26: 组合态期间触控板上下滚动，候选窗实时跟随\nLine 27: 点击候选窗选词或按空格提交，零重复派发\nLine 28: 在这里继续输入中文、英文与 Emoji ✨",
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
  }
}

///|
fn wb_max_f(a : Float, b : Float) -> Float {
  if a >= b {
    a
  } else {
    b
  }
}

///|
fn wb_min_f(a : Float, b : Float) -> Float {
  if a <= b {
    a
  } else {
    b
  }
}

///|
fn wb_trim_log_tail(s : String, max_u16 : Int32) -> String {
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
fn wb_jump_to_row(state : WorkbenchState, row : Int32) -> WorkbenchState {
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
fn wb_execute_command(state : WorkbenchState, cmd : UInt32) -> WorkbenchState {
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
fn workbench_update(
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
fn workbench_on_host(sig : @engine.HostSignal) -> WorkbenchMsg? {
  match sig {
    CloseRequested => Some(Quit)
    ViewportChanged(w_px, h_px, sc) => Some(SetViewportOnly(w_px, h_px, sc))
    AppearanceChanged(is_dark) => Some(SetDark(is_dark))
    _ => None
  }
}

///|
fn wb_parse_i32_simple(s : String) -> Int32? {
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
fn workbench_persist_hooks() -> @element.PersistHooks[WorkbenchState] {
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
fn workbench_titlebar_h(state : WorkbenchState) -> Float {
  if state.unified_titlebar {
    wb_max_f(32.0, state.titlebar_h)
  } else {
    36.0
  }
}

///|
fn workbench_view(state : WorkbenchState) -> @element.Element[WorkbenchMsg] {
  let theme = state.theme()
  let safe_s : Float = if state.scale > 0.0 { state.scale } else { 1.0 }
  let win_w : Float = Float::from_int(state.w_px) / safe_s
  let win_h : Float = Float::from_int(state.h_px) / safe_s
  let bar_h = workbench_titlebar_h(state)
  let body_pad : Float = 12.0
  let body_h = wb_max_f(0.0, win_h - bar_h - body_pad * 2.0)
  let left_hdr_h : Float = if state.var_vl_mode { 64.0 } else { 34.0 }
  let left_gap : Float = 8.0
  let left_pad : Float = 10.0
  let left_border : Float = 1.0
  let list_h = wb_max_f(
    0.0,
    body_h - left_hdr_h - left_gap - (left_pad + left_border) * 2.0,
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
  let titlebar_actions = @base.roving_horizontal(
    @element.div()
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
    .child(mk_btn_s("wb-btn-palette", "⌘K", OpenPalette, state.palette.open))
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
    .child(mk_btn_s("wb-btn-theme", "主题", ToggleTheme, !state.dark)),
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
          if state.var_vl_mode {
            let mode_s = match state.var_vl_anchor_mode {
              TopAnchor => "Top"
              BottomAnchor => "Bottom"
            }
            "NativeBit Workbench · 可变高 VL (\{state.var_vl_total} 行 · 窗口 \{state.var_vl_win_s}..\{state.var_vl_win_e} · 锚:\{mode_s}) · ⌘K"
          } else {
            "NativeBit Workbench · 100k VL (bucket #\{state.vl.bucket} · row #\{state.vl.active}) · ⌘K · IME"
          },
          size_pt=12.0,
          color=text_primary,
          wrap=false,
        ).overflow(Clip),
      ),
    )
    .child(titlebar_actions)

  let left_w = wb_max_f(280.0, (win_w - body_pad * 2.0 - 12.0) * (0.48 : Float))
  let left_inner_w = wb_max_f(100.0, left_w - (left_pad + left_border) * 2.0)
  let right_w = wb_max_f(220.0, win_w - body_pad * 2.0 - 12.0 - left_w)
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
      .overflow(Clip)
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
    .h_pt(body_h)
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
    .h_pt(body_h)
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
    "单行输入 · 中文 IME / Return 提交 / ⌘K 命令面板"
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
    .h_pt(body_h)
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
          "⌘⇧G 退出",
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
    .h_pt(body_h)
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
          "多行中文 IME 编辑器 · 组字中触控板滚动不断连 · 流运行期零位移",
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
          .w(Pct(100.0))
          .flex_grow(1.0)
          .padding(8.0)
          .radius(8.0)
          .bg(bg_input)
          .border(1.0, border_c)
          .focus_outline(2.0, focus_ring, offset_pt=2.0),
          wb_editor_shortcuts(),
          fn(cmd) { RunCommand(cmd) },
        ),
      ),
    )
    .child(
      // Fixed-height Clip stream status card strictly BELOW both editors so live stream ticks
      // NEVER shift TextInput geometry or bounce the Chinese IME candidate window.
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
  }

  let body = @element.div()
    .key_str("wb-body")
    .row()
    .w(Pct(100.0))
    .h_pt(body_h + body_pad * 2.0)
    .padding(body_pad)
    .gap(12.0)
    .overflow(Clip)
    .child(left_pane)
    .child(right_pane)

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
    wb_shortcuts(),
    fn(cmd) { RunCommand(cmd) },
  ).on_context_menu(fn(x, y, seq) { ContextMenuRequested(x, y, seq) })

  // Permanent ordered overlay stack: nested Menu + modal Cmd+K Command Palette
  let layers : Array[@element.OverlayEntry[WorkbenchMsg]] = @base.menu_view(
    state.menu,
    fn(ev) { MenuEv(ev) },
    theme,
    wb_menu_anchor_key,
    wb_menu_items,
    width_pt=220.0,
    root_placement=BottomEnd,
  )
  if @base.command_palette_view(
      state.palette,
      fn(ev) { PaletteEv(ev) },
      theme,
      wb_palette_id,
      wb_command_items(),
      width_pt=460.0,
      list_h_pt=220.0,
      placeholder_header="NativeBit 命令面板",
    )
    is Some(pal_entry) {
    layers.push(pal_entry)
  }

  @element.layer_stack(main_root, layers)
}

///|
fn workbench_app() -> @element.App[WorkbenchState, WorkbenchMsg] {
  {
    update: workbench_update,
    view: workbench_view,
    on_host: workbench_on_host,
  }
}

///|
struct WorkbenchHostAdapter {
  win : @macos_host.NativeWindow
  mut model_syncs : Int32
  mut geom_syncs : Int32
  mut discards : Int32
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn sync_ime_model(
  self,
  active,
  session_id,
  confirmed_seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.model_syncs = self.model_syncs + 1
  self.win.sync_ime_model(
    active, session_id, confirmed_seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn sync_ime_geometry(
  self,
  session_id,
  caret_utf16,
  rect,
  invalidate_coords,
) {
  self.geom_syncs = self.geom_syncs + 1
  self.win.sync_ime_geometry(session_id, caret_utf16, rect, invalidate_coords~)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn discard_ime(
  self,
  session_id,
) {
  self.discards = self.discards + 1
  self.win.discard_ime(session_id)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn set_cursor(
  self,
  cursor,
) {
  let native_c : @macos_host.CursorKind = match cursor {
    Arrow => Arrow
    IBeam => IBeam
    PointingHand => PointingHand
  }
  self.win.set_cursor(native_c)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.win.set_drag_rects(metrics_gen, rects)
}

///|
struct WorkbenchSystemClipboard {}

///|
impl @element.ClipboardPort for WorkbenchSystemClipboard with fn get_text(_self) {
  @macos_host.clipboard_get_text()
}

///|
impl @element.ClipboardPort for WorkbenchSystemClipboard with fn set_text(
  _self,
  text,
) {
  @macos_host.clipboard_set_text(text)
}

///|
/// Compute safe flipped-view `pt` drag rectangles from the accepted `drag-spacer` rect,
/// excluding traffic lights (`safe_left`), interactive titlebar buttons, 4pt window edges,
/// and disabling native window dragging while any overlay (Command Palette / Menu) is open
/// so AppKit never intercepts overlay interactions or OutsideClick dismissal.
fn compute_safe_drag_rects(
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
/// Built-in deterministic scripts for `--script <name>` CLI & CI verification.
fn builtin_script_source(name : String) -> String? {
  match name {
    "builtin" | "ime-scroll-retry" => {
      let s =
        #|# Phase 2 Batch 1 proof script: Chinese IME composition + scroll + GPU Retry + candidate commit + background stream
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# Click inside right-pane multi-line Chinese IME editor (x=760, y=220 on 1080x700 viewport)
        #|ptr down x=760 y=220 seq=1 btn=primary
        #|ptr up x=760 y=220 seq=1 btn=primary
        #|frame 3000 accepted
        #|# Start Chinese composition with 2 clauses + concurrent background Replace/Append streams
        #|stream_replace 10 1 1 "diag-1"
        #|stream_replace 10 1 2 "diag-2"
        #|stream_append 5 1 0 "[tok0]"
        #|stream_append 5 1 1 "[tok1]"
        #|key down code=45 session=1 seq=1 unmod="n" ;; set_marked repl=-1,0 sel=0,5 text="nihao" clause=0,2,selected clause=2,3,unselected
        #|frame 4000 retry
        #|# Trackpad scroll DOWN inside editor during composition while GPU returns Retry
        #|scroll changed x=760 y=220 dx=0 dy=16 precise=1 momentum=none
        #|frame 5000 accepted
        #|# Next frame Accepted: caret geometry updates without breaking IME
        #|scroll changed x=760 y=220 dx=0 dy=4 precise=1 momentum=none
        #|frame 6000 accepted
        #|# Candidate selection commit + paste check
        #|paste "🚀"
        #|key down code=4294967295 composing synthetic session=1 seq=2 ;; insert repl=-1,0 text="你好"
        #|frame 7000 accepted
        #|key down code=9 mod=meta session=1 seq=0 unmod="v"
      Some(s)
    }
    "vl-100k" =>
      Some(
        "# 100k VirtualList Level 2.5 keyboard nav + bottom jump + Double +0.1pt micro-scroll\n" +
        "frame 1000 accepted\n" +
        "frame 2000 accepted\n" +
        "ptr down x=120 y=105 seq=1 btn=primary\n" +
        "ptr up x=120 y=105 seq=1 btn=primary\n" +
        "key down code=125 session=0 seq=0\n" +
        "key down code=125 session=0 seq=0\n" +
        "frame 3000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.0\n" +
        "frame 4000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.1",
      )
    "stream-flood" => {
      let s =
        #|# StreamGate Replace overwrite + Append arrival-order gap/cancel/new-epoch
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|stream_replace 10 2 1 "r1"
        #|stream_replace 10 2 2 "r2"
        #|stream_replace 10 2 3 "r3"
        #|stream_replace 10 1 99 "stale-epoch"
        #|stream_append 5 1 0 "A"
        #|stream_append 5 1 2 "C"
        #|stream_append 5 1 1 "LATE_B"
        #|frame 3000 accepted
        #|stream_cancel 5 1
        #|stream_append 5 1 3 "CANCELED"
        #|stream_append 5 2 0 "FRESH"
      Some(s)
    }
    "focus-keymap" => {
      let s =
        #|# P2.9b gate 1: roving horizontal toolbar (1 Tab stop, Right arrow roves) + global Cmd+Shift+S shortcut
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# First Tab lands on roving titlebar toolbar (wb-btn-menu)
        #|key down code=48 session=0 seq=0
        #|frame 3000 accepted
        #|# Right arrow roves inside toolbar (wb-btn-menu -> wb-btn-palette)
        #|key down code=124 session=0 seq=0
        #|frame 4000 accepted
        #|# Tab leaves the entire roving toolbar in a single stop (lands on wb-jump-top)
        #|key down code=48 session=0 seq=0
        #|frame 5000 accepted
        #|# Global Cmd+Shift+S via base::bind_shortcuts toggles background streams
        #|key down code=1 mod=meta+shift session=0 seq=0 unmod="s"
      Some(s)
    }
    "nested-menu" => {
      let s =
        #|# P2.9b gate 2: Cmd+M nested menu -> submenu open (Right) -> Esc pops 1 level -> reopen & activate #50k -> OutsideClick closes
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# Open root menu via global Cmd+M
        #|key down code=46 mod=meta session=0 seq=0 unmod="m"
        #|frame 3000 accepted
        #|# Move to row 1 ("导航跳转" submenu) and open child submenu with Right
        #|key down code=125 session=0 seq=0
        #|key down code=124 session=0 seq=0
        #|frame 4000 accepted
        #|# Esc pops ONLY the child submenu (Cancel closes topmost level)
        #|key down code=53 session=0 seq=0
        #|frame 5000 accepted
        #|# Re-open submenu (Right), move to row 1 ("列表中部 #50,000") and activate (Return)
        #|key down code=124 session=0 seq=0
        #|frame 6000 accepted
        #|key down code=125 session=0 seq=0
        #|key down code=36 session=0 seq=0
        #|frame 7000 accepted
        #|# Re-open menu and verify OutsideClick closes the chain cleanly
        #|key down code=46 mod=meta session=0 seq=0 unmod="m"
        #|frame 8000 accepted
        #|ptr down x=120 y=400 seq=1 btn=primary
        #|ptr up x=120 y=400 seq=1 btn=primary
      Some(s)
    }
    "cmd-palette-ime" => {
      let s =
        #|# P2.9b gate 3: Cmd+K modal Command Palette + continuous Chinese IME composition + Ctrl+N/Return activation + focus restore
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# Focus editor first so restore_focus has a known target
        #|ptr down x=760 y=220 seq=1 btn=primary
        #|ptr up x=760 y=220 seq=1 btn=primary
        #|frame 3000 accepted
        #|# Open Command Palette via Cmd+K (auto-focuses palette input; session increments to 2)
        #|key down code=40 mod=meta session=1 seq=0 unmod="k"
        #|frame 4000 accepted
        #|# Start Chinese IME composition "liebiao" (uncommitted: filter must stay on "" with discard_ime == 0)
        #|key down code=37 session=2 seq=1 unmod="l" ;; set_marked repl=-1,0 sel=0,7 text="liebiao" clause=0,7,selected
        #|frame 5000 accepted
        #|# Global Cmd+M must be blocked by L1 during active composition (menu stays closed, discard_ime == 0)
        #|key down code=46 mod=meta composing session=2 seq=1 unmod="m"
        #|frame 6000 accepted
        #|# Commit Chinese "列表" (matches #0, #50,000, #99,999 in deterministic order)
        #|key down code=4294967295 composing synthetic session=2 seq=2 ;; insert repl=-1,0 text="列表"
        #|frame 7000 accepted
        #|# Ctrl+N (move_down selector) moves active 0 -> 1 (#50,000) and Return (insert_newline) runs Jump Mid + restores focus to editor
        #|key down code=45 mod=ctrl session=2 seq=0 unmod="n" ;; selector move_down
        #|frame 8000 accepted
        #|key down code=36 session=2 seq=0 ;; selector insert_newline
      Some(s)
    }
    "theme-hotswap" =>
      Some(
        "# P2.9b gate 4: AppearanceChanged hot-swap Theme with 0 layout_runs delta, 0 discard_ime, and preserved 100k VL scroll\n" +
        "frame 1000 accepted\n" +
        "frame 2000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.1\n" +
        "ptr down x=760 y=220 seq=1 btn=primary\n" +
        "ptr up x=760 y=220 seq=1 btn=primary\n" +
        "frame 3000 accepted\n" +
        "key down code=8 session=1 seq=1 unmod=\"c\" ;; set_marked repl=-1,0 sel=0,5 text=\"ceshi\" clause=0,5,selected\n" +
        "frame 4000 accepted\n" +
        "signal appearance 0\n" +
        "frame 5000 accepted\n" +
        "signal appearance 1\n" +
        "frame 6000 accepted\n" +
        "signal appearance 0",
      )
    "spring-motion" => {
      let s =
        #|# P2.10 gate: deterministic millisecond-stepped closed-form spring motion & convergence
        #|frame 1_000_000_000 accepted
        #|frame 1_008_000_000 accepted
        #|# Trigger Theme Bg spring on toolbar buttons + press-scale spring on wb-btn-theme (x=1040, y=18)
        #|signal appearance 0
        #|ptr move x=1040 y=18 seq=1 btn=primary
        #|ptr down x=1040 y=18 seq=1 btn=primary
        #|frame 1_016_000_000 accepted
        #|frame 1_024_000_000 accepted
        #|ptr up x=1040 y=18 seq=1 btn=primary
        #|frame 1_032_000_000 accepted
        #|frame 1_048_000_000 accepted
        #|frame 1_080_000_000 accepted
        #|frame 1_160_000_000 accepted
        #|frame 1_320_000_000 accepted
        #|frame 2_500_000_000 accepted
        #|frame 2_508_000_000 accepted
      Some(s)
    }
    _ => None
  }
}

///|
fn wb_bytes_eq(a : FixedArray[Byte], b : FixedArray[Byte]) -> Bool {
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
fn wb_event_window_id(ev : @engine.HostEvent) -> UInt32 {
  match ev {
    Pointer(wid, _, _, _, _, _, _, _) => wid
    Scroll(wid, _, _, _, _, _, _, _, _, _) => wid
    Key(wid, _, _, _, _, _, _, _, _, _, _) => wid
    Signal(wid, _, _) => wid
  }
}

///|
fn is_peer2_toggle_key(ev : @engine.HostEvent) -> Bool {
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
fn is_inspector_toggle_key(ev : @engine.HostEvent) -> Bool {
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
/// Deterministic headless P2.11 verification gate (`--script inspector-ext`):
/// exercises `frame_with_host_ext`, rounded clip + R8 icon sidecar, idle zero-submit Inspector
/// materialization, zero-interference Inspector panel clicks & independent text shaping,
/// pure spring `Retry` -> `stale == true`, `NeedIconRefresh` recovery & sticky placeholder
/// fallback + `icon_epoch` restore, and `UnsupportedFeature` sticky downgrade.
fn run_inspector_ext_script() -> Result[String, String] {
  let run_once = fn() -> Result[(String, UInt32, Int32, Int32), String] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let icon_port = @engine.DeterministicIconPort::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let rt = @element.Runtime::new(
      workbench_app(),
      WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
      1080.0,
      700.0,
      2.0,
      clear_color=@base.Theme::dark().bg_surface,
    )
    rt.set_host_caps(@engine.host_cap_all)

    // 1. Initial Accepted frame with rounded clip + SF Symbol icon sidecar.
    let mut sc1_len = 0
    let r1 = rt.frame_with_host_ext(
      [],
      1_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        sc1_len = sc.length()
        Accepted
      },
    ) catch {
      err =>
        return Err("inspector-ext frame 1 failed: \{@debug.to_string(err)}")
    }
    if r1 != Some(Accepted) || sc1_len <= 0 {
      return Err("expected frame 1 Accepted with non-empty NBEX sidecar")
    }
    let audit1 = rt.audit_last_accepted()
    if audit1.stale || audit1.hard_count() != 0 {
      return Err("audit1 failed: \{audit1.format_summary()}")
    }
    let svg1_opt = rt.last_accepted_svg_ext() catch {
      err =>
        return Err("last_accepted_svg_ext failed: \{@debug.to_string(err)}")
    }
    let svg1 = match svg1_opt {
      Some(s) if s.length() > 0 => s
      _ => return Err("expected non-empty last_accepted_svg_ext")
    }
    let frame_id_1 = rt.scene().accepted_frame_id()
    let base_before = match rt.last_accepted_packet() {
      Some(b) => b
      None => return Err("missing last_accepted_packet")
    }
    let sc_before = rt.last_accepted_sidecar()
    let hit_before = rt.scene().hit_test_accepted_ext(120.0, 105.0)

    // 2. Open Inspector on idle clean window -> immediate fresh snapshot with ZERO extra main submit.
    rt.set_inspector_capture(true)
    let snap0 = match rt.capture_inspector_snapshot() {
      Some(s) => s
      None => return Err("expected idle zero-submit initial InspectorSnapshot")
    }
    if snap0.accepted_frame_id != frame_id_1 || snap0.stale {
      return Err("idle InspectorSnapshot frame_id/stale mismatch")
    }
    if rt.scene().accepted_frame_id() != frame_id_1 {
      return Err("idle Inspector open unexpectedly advanced main frame_id")
    }
    if snap0.nodes.length() <= 0 {
      return Err("InspectorSnapshot contained 0 nodes")
    }

    // 3. Spin up an independent Inspector panel Runtime with isolated shaper/icon_port,
    //    click tabs & tree rows, and shape fresh text -> main bytes & hit-test stay 100% identical.
    let insp_shaper = @engine.DeterministicMetricsShaper::new()
    let insp_icon_port = @engine.DeterministicIconPort::new()
    let insp_host = @element.NoopHostOutbound::new()
    let insp_clip = @element.MemoryClipboard::new()
    let insp_snap_ref : Ref[@engine.InspectorSnapshot?] = { val: Some(snap0), }
    let insp_app : @element.App[
      @base.InspectorPanelModel,
      @base.InspectorPanelEvent,
    ] = {
      update: fn(m, ev) {
        @base.inspector_panel_update(m, ev, insp_snap_ref.val)
      },
      view: fn(m) {
        @base.inspector_panel_view(
          m,
          insp_snap_ref.val,
          fn(ev) { ev },
          @base.Theme::dark(),
          width_pt=420.0,
          height_pt=620.0,
        )
      },
      on_host: fn(_) { None },
    }
    let insp_rt = @element.Runtime::new(
      insp_app,
      @base.InspectorPanelModel::new(),
      420.0,
      620.0,
      2.0,
      clear_color=@base.Theme::dark().bg_surface,
    )
    insp_rt.set_host_caps(@engine.host_cap_all)
    let _ = insp_rt.frame_with_host_ext(
      [],
      2_000_000UL,
      insp_shaper,
      insp_icon_port,
      insp_host,
      insp_clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("inspector frame 0 failed: \{@debug.to_string(err)}")
    }
    // Click Tab 1 ("Box & Props"), then Tab 2 ("Perf & Audit"), then Tab 0 ("Tree").
    let insp_click = fn(
      x : Float,
      y : Float,
      seq : UInt32,
      t : UInt64,
    ) -> Array[@engine.HostEvent] {
      [
        Pointer(2U, t, seq, Down, Primary, 0U, x, y),
        Pointer(2U, t + 10UL, seq, Up, Primary, 0U, x, y),
      ]
    }
    let _ = insp_rt.frame_with_host_ext(
      insp_click(210.0, 96.0, 1U, 3_000_000UL),
      3_100_000UL,
      insp_shaper,
      insp_icon_port,
      insp_host,
      insp_clip,
      fn(_, _) { Accepted },
    ) catch {
      err =>
        return Err("inspector click tab 1 failed: \{@debug.to_string(err)}")
    }
    if insp_rt.state().active_tab != 1 {
      return Err("expected Inspector click to switch to tab 1")
    }
    if insp_rt.scene().focused_id().is_present() {
      return Err("Inspector panel must stay mouse-only with zero focused node")
    }
    if insp_rt.audit_last_accepted().hard_count() != 0 {
      return Err("Inspector audit hard_count != 0")
    }
    // Assert zero interference on main window!
    let base_after = rt.last_accepted_packet().unwrap()
    let sc_after = rt.last_accepted_sidecar()
    if !wb_bytes_eq(base_before, base_after) ||
      !wb_bytes_eq(sc_before, sc_after) {
      return Err("Inspector operation perturbed main accepted packets")
    }
    if rt.scene().accepted_frame_id() != frame_id_1 {
      return Err("Inspector operation perturbed main frame_id")
    }
    if rt.scene().hit_test_accepted_ext(120.0, 105.0) != hit_before {
      return Err("Inspector operation perturbed main hit-test")
    }

    // 4. Close Inspector (clears cache), advance main with a theme toggle (triggers spring),
    //    reopen idle -> latest frame fresh; then pure spring-only Retry -> stale == true!
    rt.set_inspector_capture(false)
    rt.dispatch_msg(ToggleTheme)
    let r2 = rt.frame_with_host_ext(
      [],
      10_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("theme toggle frame failed: \{@debug.to_string(err)}")
    }
    if r2 != Some(Accepted) {
      return Err("expected theme toggle frame Accepted")
    }
    let frame_id_2 = rt.scene().accepted_frame_id()
    rt.set_inspector_capture(true)
    let snap2 = match rt.capture_inspector_snapshot() {
      Some(s) => s
      None => return Err("expected fresh snapshot on reopen after frame 2")
    }
    if snap2.accepted_frame_id != frame_id_2 || snap2.stale {
      return Err("reopen snapshot did not advance to latest fresh frame_id")
    }
    // Pure spring-only Retry (no new user msg) must mark InspectorSnapshot.stale == true.
    let r_retry = rt.frame_with_host_ext(
      [],
      26_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Retry },
    ) catch {
      err => return Err("spring retry frame failed: \{@debug.to_string(err)}")
    }
    if r_retry != Some(Retry) {
      return Err("expected pure spring frame to report Retry")
    }
    let snap_stale = rt.capture_inspector_snapshot().unwrap()
    if !snap_stale.stale || snap_stale.accepted_frame_id != frame_id_2 {
      return Err("expected stale == true after pure spring Retry")
    }

    // 5. NeedIconRefresh recovery (1st miss) + persistent fallback (2nd miss) + icon_epoch restore.
    let mut nr_attempts = 0
    let r_nr1 = rt.frame_with_host_ext(
      [],
      34_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        nr_attempts = nr_attempts + 1
        if nr_attempts == 1 && sc.length() > 0 {
          NeedIconRefresh
        } else {
          Accepted
        }
      },
    ) catch {
      err =>
        return Err("NeedIconRefresh recovery failed: \{@debug.to_string(err)}")
    }
    if r_nr1 != Some(Accepted) ||
      nr_attempts != 2 ||
      rt.effective_caps() != @engine.host_cap_all {
      return Err("single NeedIconRefresh recovery mismatch")
    }
    // Persistent NeedIconRefresh strips icon cap cleanly to placeholder fallback.
    rt.dispatch_msg(ToggleTheme)
    let mut nr2_attempts = 0
    let r_nr2 = rt.frame_with_host_ext(
      [],
      42_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        nr2_attempts = nr2_attempts + 1
        if nr2_attempts <= 2 && sc.length() > 0 {
          NeedIconRefresh
        } else {
          Accepted
        }
      },
    ) catch {
      err =>
        return Err("NeedIconRefresh fallback failed: \{@debug.to_string(err)}")
    }
    if r_nr2 != Some(Accepted) ||
      (rt.effective_caps() & @engine.host_cap_r8_icon_atlas) != 0U {
      return Err("persistent NeedIconRefresh did not strip icon cap")
    }
    // Bumping host icon_epoch restores icon capability automatically.
    let _ = icon_port.bump_icon_epoch()
    rt.dispatch_msg(ToggleTheme)
    let r_restore = rt.frame_with_host_ext(
      [],
      50_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("icon_epoch restore failed: \{@debug.to_string(err)}")
    }
    if r_restore != Some(Accepted) ||
      rt.effective_caps() != @engine.host_cap_all {
      return Err("icon_epoch bump did not restore host_cap_r8_icon_atlas")
    }

    // 6. UnsupportedFeature sticky downgrade + single-frame fallback Accepted.
    rt.dispatch_msg(ToggleTheme)
    let mut uf_attempts = 0
    let r_uf = rt.frame_with_host_ext(
      [],
      58_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        uf_attempts = uf_attempts + 1
        if sc.length() > 0 {
          UnsupportedFeature
        } else {
          Accepted
        }
      },
    ) catch {
      err =>
        return Err(
          "UnsupportedFeature fallback failed: \{@debug.to_string(err)}",
        )
    }
    if r_uf != Some(Accepted) ||
      uf_attempts != 2 ||
      (
        rt.effective_caps() &
        (@engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas)
      ) !=
      0U {
      return Err("UnsupportedFeature sticky downgrade mismatch")
    }

    insp_rt.release_icons(insp_icon_port)
    rt.release_icons(icon_port)
    Ok((svg1, rt.scene().accepted_frame_id(), snap0.nodes.length(), sc1_len))
  }
  let res_a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let res_b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if res_a != res_b {
    return Err("non-deterministic inspector-ext run")
  }
  Ok(
    "NativeBit workbench --script inspector-ext: PASS (svg_bytes=\{res_a.0.length()} frames=\{res_a.1} nodes=\{res_a.2} sidecar_bytes=\{res_a.3})",
  )
}

///|
/// Deterministic headless P3.5 `--script ax-tree` gate (`docs/phase3-spec.md` §4.1 & §5).
/// Runs twice on fresh Runtimes and verifies byte-identical `NBAX` v1 packets, idle zero-submit
/// first-frame materialization, role inference (Button/TextField/TextArea/List/Row/Dialog),
/// inert-background hiding when Cmd+K opens, and double-verified `Press`/`Focus`/`SetValue`.
fn run_ax_tree_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, UInt32), String] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let icon_port = @engine.DeterministicIconPort::new()
    let host = @element.NoopHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let rt = @element.Runtime::new(
      workbench_app(),
      WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
      1080.0,
      700.0,
      1.0,
    )
    rt.set_host_caps(@engine.host_cap_all)

    // 1. Initial Accepted frame with AX still inactive (zero AX allocation cost).
    let r1 = rt.frame_with_host_ext(
      [],
      1_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("ax-tree frame 1 failed: \{@debug.to_string(err)}")
    }
    if r1 != Some(Accepted) {
      return Err("expected frame 1 Accepted")
    }
    let (_, _, enc_before) = rt.stats()

    // 2. Idle activation: capture first AxSnapshot with ZERO extra submission!
    rt.set_ax_capture(true)
    let snap1 = match rt.capture_ax_snapshot() {
      Some(s) => s
      None => return Err("expected zero-submit idle AxSnapshot on activation")
    }
    let (_, _, enc_after) = rt.stats()
    if enc_after != enc_before {
      return Err("idle AX activation must not submit an extra frame")
    }
    let pkt1 = rt.encode_next_ax_packet(snap1)
    let dec1 = match @element.decode_nbax_v1(pkt1.bytes) {
      Ok(d) => d
      Err(e) => return Err("decode_nbax_v1 frame 1 failed: \{e}")
    }
    rt.commit_ax_publish_success(pkt1.next_published_values)

    let mut saw_list = false
    let mut saw_row = false
    let mut saw_tf = false
    let mut saw_ta = false
    let mut theme_btn_pk : UInt64 = 0UL
    let mut search_pk : UInt64 = 0UL
    for nd in dec1.nodes {
      match nd.role {
        List => if nd.row_count == 100_000 { saw_list = true }
        Row =>
          if nd.row_index >= 0 && nd.row_count == 100_000 {
            saw_row = true
          }
        TextField => {
          saw_tf = true
          if search_pk == 0UL {
            search_pk = nd.packed_id
          }
        }
        TextArea => saw_ta = true
        Button => if nd.label == "主题" { theme_btn_pk = nd.packed_id }
        _ => ()
      }
    }
    if !saw_list ||
      !saw_row ||
      !saw_tf ||
      !saw_ta ||
      theme_btn_pk == 0UL ||
      search_pk == 0UL {
      return Err(
        "ax-tree missing expected roles (List/Row/TextField/TextArea/ThemeButton)",
      )
    }

    // 3. Double-verified AX actions: Press theme button, Focus + SetValue search box!
    let dark_before = rt.state().dark
    if !rt.apply_ax_action(Press(theme_btn_pk)) {
      return Err("Press on theme button was rejected")
    }
    if rt.state().dark == dark_before {
      return Err("Press on theme button did not toggle dark theme")
    }
    if !rt.apply_ax_action(Focus(search_pk)) {
      return Err("Focus on search TextField was rejected")
    }
    if !rt.apply_ax_action(SetValue(search_pk, "AX_QUERY")) {
      return Err("SetValue on search TextField was rejected")
    }
    if rt.state().search.edit.edit.text != "AX_QUERY" {
      return Err("SetValue did not update controlled search state")
    }

    // 4. Open modal Cmd+K Command Palette -> Dialog exposed, background inert nodes hidden!
    rt.dispatch_msg(OpenPalette)
    let r2 = rt.frame_with_host_ext(
      [],
      2_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err =>
        return Err("ax-tree palette frame failed: \{@debug.to_string(err)}")
    }
    if r2 != Some(Accepted) {
      return Err("expected palette frame Accepted")
    }
    let snap2 = match rt.capture_ax_snapshot() {
      Some(s) => s
      None => return Err("expected AxSnapshot after palette open")
    }
    let pkt2 = rt.encode_next_ax_packet(snap2)
    let dec2 = match @element.decode_nbax_v1(pkt2.bytes) {
      Ok(d) => d
      Err(e) => return Err("decode_nbax_v1 frame 2 failed: \{e}")
    }
    rt.commit_ax_publish_success(pkt2.next_published_values)
    let mut saw_dialog = false
    let mut saw_inert_theme_btn = false
    for nd in dec2.nodes {
      if nd.role is Dialog {
        saw_dialog = true
      }
      if nd.packed_id == theme_btn_pk {
        saw_inert_theme_btn = true
      }
    }
    if !saw_dialog || saw_inert_theme_btn {
      return Err("modal Dialog must be exposed and inert background hidden")
    }
    // Stale action against now-inert background theme button MUST be rejected!
    if rt.apply_ax_action(Press(theme_btn_pk)) {
      return Err("AX Press on inert background button must be rejected")
    }
    if rt.audit_last_accepted().hard_count() != 0 {
      return Err("ax-tree audit hard_count != 0")
    }

    rt.dispose(shaper, icon_port)
    Ok(
      (dec1.nodes.length(), dec2.nodes.length(), pkt1.bytes.length(), pkt2.rev),
    )
  }
  let a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if a != b {
    return Err("non-deterministic ax-tree run")
  }
  Ok(
    "NativeBit workbench --script ax-tree: PASS (nodes=\{a.0} modal_nodes=\{a.1} nbax_bytes=\{a.2} rev=\{a.3})",
  )
}

///|
/// Run a built-in workbench script headlessly twice on brand-new Runtimes and assert
/// byte-identical `dump_tree` + hard Phase 2 invariants. Returns `Ok(summary)` or `Err(msg)`.
fn run_headless_script(name : String) -> Result[String, String] {
  if name == "inspector-ext" {
    return run_inspector_ext_script()
  }
  if name == "ax-tree" {
    return run_ax_tree_script()
  }
  if name == "multi-window-shell" {
    return run_multi_window_shell_script()
  }
  if name == "editor-varlist" {
    return run_editor_varlist_script()
  }
  if name == "surface-ext" {
    return run_surface_ext_script()
  }
  let src = match builtin_script_source(name) {
    Some(s) => s
    None =>
      return Err(
        "unknown script '\{name}' (expected: builtin | ime-scroll-retry | vl-100k | stream-flood | focus-keymap | nested-menu | cmd-palette-ime | theme-hotswap | spring-motion | inspector-ext | multi-window-shell | editor-varlist | surface-ext | ax-tree)",
      )
  }
  let run_once = fn() -> Result[
    (String, WorkbenchState, Int32, Int32, Double, @engine.StreamGateStats),
    String,
  ] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let rt = @element.Runtime::new(
      workbench_app(),
      WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
      1080.0,
      700.0,
      2.0,
      clear_color=@base.Theme::dark().bg_surface,
    )
    rt.open_replace_stream(wb_stream_replace_id)
    rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })
    let results = @element.replay_script(rt, src, shaper, host, clip, replace_mapper=fn(
      sid,
      payload,
    ) {
      if sid == wb_stream_replace_id {
        Some(ReplaceDiag(payload))
      } else {
        None
      }
    }) catch {
      err => return Err("replay failed: \{@debug.to_string(err)}")
    }
    if name == "builtin" || name == "ime-scroll-retry" {
      if results.length() != 7 || results[3] != Some(Retry) {
        return Err("expected 7 frames with Retry at frame 3")
      }
      if host.discard_ime_count != 0 {
        return Err("discard_ime_count must be 0 during composition scroll")
      }
      if !rt.state().editor.edit.edit.text.contains("你好🚀") {
        return Err(
          "expected editor to contain '你好🚀', got '\{rt.state().editor.edit.edit.text}'",
        )
      }
      if rt.state().replace_status != "diag-2" ||
        rt.state().append_log != "[tok0][tok1]" {
        return Err("stream results did not match expected Replace/Append state")
      }
      // Verify caret_y actually moved up when scrolling DOWN during composition
      let geom_ys : Array[Float] = []
      for c in host.calls {
        match c {
          SyncImeGeometry(_, _, r, _) => geom_ys.push(r.y)
          _ => ()
        }
      }
      if geom_ys.length() < 3 {
        return Err("expected >= 3 SyncImeGeometry calls")
      }
      let y0 = geom_ys[0]
      let mut min_y = y0
      for y in geom_ys {
        if y < min_y {
          min_y = y
        }
      }
      if !(min_y < y0) {
        return Err(
          "expected caret_y to move up when scrolling down during composition",
        )
      }
    } else if name == "vl-100k" {
      let vl_id = rt.scene().find_by_key(wb_vl_key)
      match rt.scene().scroll_offset_d(vl_id) {
        Some((_, sy)) =>
          if sy != 1_999_000.1 {
            return Err("expected exact Double scroll_y 1_999_000.1, got \{sy}")
          }
        None => return Err("missing VirtualList scroll offset")
      }
      if rt.state().vl.active != 2 {
        return Err("expected vl.active == 2 after Down+Down")
      }
      if rt.state().vl.selected != 0 {
        return Err("expected vl.selected == 0 after clicking row 0")
      }
    } else if name == "stream-flood" {
      if rt.state().replace_status != "r3" ||
        rt.state().append_log != "FRESH" ||
        !rt.state().append_saw_gap {
        return Err("stream-flood invariant mismatch")
      }
    } else if name == "focus-keymap" {
      if !rt.state().streams_on {
        return Err("expected Cmd+Shift+S to toggle streams_on == true")
      }
      if rt.state().last_command != wb_cmd_toggle_streams {
        return Err("expected last_command == wb_cmd_toggle_streams")
      }
      let jump_top_id = rt
        .scene()
        .find_by_key(@element.hash_key_str("wb-jump-top"))
      if rt.scene().focused_id() != jump_top_id {
        return Err("expected Tab out of roving toolbar to land on wb-jump-top")
      }
    } else if name == "nested-menu" {
      if rt.state().menu.is_open() {
        return Err("expected menu to be closed after OutsideClick")
      }
      if rt.state().vl.active != 50_000 || rt.state().jump_req_row != 50_000 {
        return Err(
          "expected nested menu submenu action to jump to row 50,000, got active=\{rt.state().vl.active}",
        )
      }
      if rt.state().last_command != wb_cmd_toggle_menu {
        return Err(
          "expected last_command == wb_cmd_toggle_menu after reopen + OutsideClick",
        )
      }
    } else if name == "cmd-palette-ime" {
      if rt.state().palette.open {
        return Err("expected Command Palette to close after Return activation")
      }
      if rt.state().menu.is_open() {
        return Err("Cmd+M during active IME composition leaked into menu")
      }
      // 0 discards during composition; exactly 1 clean unmount discard when the palette input closes on Return.
      if host.discard_ime_count != 1 {
        return Err(
          "expected exactly 1 unmount discard_ime on palette close (0 during composition), got \{host.discard_ime_count}",
        )
      }
      if rt.state().vl.active != 50_000 ||
        rt.state().last_command != wb_cmd_jump_mid {
        return Err(
          "expected Cmd+K Chinese filter '列表' + Ctrl+N + Return to run Jump Mid (#50,000), got active=\{rt.state().vl.active} cmd=\{rt.state().last_command}",
        )
      }
      let ed_id = rt.scene().find_by_key(wb_editor_key)
      if rt.scene().focused_id() != ed_id {
        return Err("expected restore_focus to return focus to wb-ime-editor")
      }
    } else if name == "theme-hotswap" {
      if rt.state().dark {
        return Err("expected final theme to be Light (dark == false)")
      }
      if host.discard_ime_count != 0 {
        return Err("expected discard_ime_count == 0 across Theme hot-swaps")
      }
      if !rt.state().editor.has_marked() {
        return Err(
          "expected editor IME composition to remain active after Theme swap",
        )
      }
      let vl_id = rt.scene().find_by_key(wb_vl_key)
      match rt.scene().scroll_offset_d(vl_id) {
        Some((_, sy)) =>
          if sy != 1_999_000.1 {
            return Err(
              "expected 100k VL scroll_y 1_999_000.1 preserved, got \{sy}",
            )
          }
        None => return Err("missing VirtualList scroll offset after Theme swap")
      }
      let (_, layout_runs, _) = rt.stats()
      // Initial frame (1) + 100k VL bucket convergence (1) + editor composition frame (1) = 3;
      // the 3 AppearanceChanged Theme hot-swaps MUST add 0 layout runs!
      if layout_runs != 3 {
        return Err(
          "expected 0 layout_runs added by AppearanceChanged Theme swaps (total == 3), got total layout_runs=\{layout_runs}",
        )
      }
    } else if name == "spring-motion" {
      if rt.scene().active_spring_count() != 0 {
        return Err(
          "expected all springs converged at end of spring-motion, got active=\{rt.scene().active_spring_count()}",
        )
      }
      if rt.needs_tick() {
        return Err("expected needs_tick() == false after spring convergence")
      }
      let (_, layout_runs, encode_runs) = rt.stats()
      if layout_runs != 1 {
        return Err(
          "expected 0 extra layout_runs during spring motion (total == 1), got layout_runs=\{layout_runs}",
        )
      }
      if encode_runs < 6 {
        return Err(
          "expected spring-only intermediate frames to encode cleanly, got encode_runs=\{encode_runs}",
        )
      }
    }
    let audit = rt.audit_last_accepted()
    if audit.stale || audit.hard_count() != 0 {
      return Err("audit_last_accepted failed: \{audit.format_summary()}")
    }
    let vl_id = rt.scene().find_by_key(wb_vl_key)
    let sy = match rt.scene().scroll_offset_d(vl_id) {
      Some((_, y)) => y
      None => 0.0
    }
    let mut geom_count = 0
    for c in host.calls {
      if c is SyncImeGeometry(_, _, _, _) {
        geom_count = geom_count + 1
      }
    }
    Ok(
      (
        rt.scene().dump_tree(),
        rt.state(),
        host.discard_ime_count,
        geom_count,
        sy,
        rt.stream_total_stats(),
      ),
    )
  }
  let res_a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let res_b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let (dump_a, st_a, disc_a, geom_a, sy_a, stats_a) = res_a
  let (dump_b, _, disc_b, geom_b, _, _) = res_b
  if dump_a != dump_b || disc_a != disc_b || geom_a != geom_b {
    return Err("non-deterministic dump_tree between runs")
  }
  Ok(
    "NativeBit workbench --script \{name}: PASS (dump_bytes=\{dump_a.length()} discard_ime=\{disc_a} geom_syncs=\{geom_a} vl_y=\{sy_a} active=\{st_a.vl.active} dropped_stale=\{stats_a.dropped_stale} dropped_dup=\{stats_a.dropped_dup} dropped_canceled=\{stats_a.dropped_canceled})",
  )
}

///|
fn utf8_bytes(s : String) -> Bytes {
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

///|
fn run_offscreen_snap(path : String) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let host = @element.NoopHostOutbound::new()
  let clip = @element.NoopClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  rt.set_host_caps(app.caps())
  let res = rt.frame_with_host_ext(
    [],
    @macos_host.host_now_ns(),
    shaper,
    icon_port,
    host,
    clip,
    fn(base, sc) { target.submit_packet_ext(base, sc) },
  )
  target.save_png(utf8_bytes(path))
  println(
    "NativeBit workbench --snap: arc=\{@macos_host.host_arc_enabled()} metal=\{app.metal_available()} caps=\{app.caps()} submit=\{@debug.to_string(res)} png=\{path}",
  )
  rt.release_icons(icon_port)
  target.destroy()
  app.destroy()
}

///|
/// Sandwich-read `(consistent, metrics_gen, w_px, h_px, scale, titlebar_h, safe_left)`.
fn read_window_metrics_snapshot(
  win : @macos_host.NativeWindow,
) -> (Bool, UInt32, Int32, Int32, Float, Float, Float) {
  for _i = 0; _i < 3; _i = _i + 1 {
    let g0 = win.metrics_gen()
    let (w_px, h_px, sc) = win.metrics()
    let (tb_h, safe_l) = win.titlebar_insets()
    let g1 = win.metrics_gen()
    if g0 == g1 {
      return (
        true,
        g0,
        w_px,
        h_px,
        if sc > 0.0 {
          sc
        } else {
          1.0
        },
        tb_h,
        safe_l,
      )
    }
  }
  let g = win.metrics_gen()
  let (w_px, h_px, sc) = win.metrics()
  let (tb_h, safe_l) = win.titlebar_insets()
  (false, g, w_px, h_px, if sc > 0.0 { sc } else { 1.0 }, tb_h, safe_l)
}

///|
priv struct LiveInspectorState {
  win : @macos_host.NativeWindow
  win_id : UInt32
  shaper : @macos_host.MacosTextShaper
  icon_port : @macos_host.MacosIconPort
  rt : @element.Runtime[@base.InspectorPanelModel, @base.InspectorPanelEvent]
  snap_ref : Ref[@engine.InspectorSnapshot?]
  theme_dark_ref : Ref[Bool]
  dim_ref : Ref[(Float, Float)]
  mut last_push_ns : UInt64
  mut last_pushed_snap : @engine.InspectorSnapshot?
  mut last_pushed_token : (UInt32, Bool)?
  mut pending_snap_push : Bool
  mut next_push_due_ns : UInt64
  ax_sync : @macos_host.WindowAxSync
}

///|
/// Second live `Peer` window hosting variable-height stream + live `SurfaceQuad` Metal canvas
/// under the single foreground `AppContext` coordinator (`docs/phase3-spec.md` §4.3.1).
priv struct LiveSecondPeerState {
  win : @macos_host.NativeWindow
  win_id : UInt32
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg]
  host_adapter : WorkbenchHostAdapter
  ax_sync : @macos_host.WindowAxSync
}

///|

///|
fn wb_tri_u8(v : Int32) -> Int32 {
  let m = v & 511
  if m < 256 {
    m
  } else {
    511 - m
  }
}

///|
/// Render an animated straight-alpha BGRA8 plasma + moving glowing orb into `buf` (size >= w*h*4).
/// Outer 6px border is fully transparent with hidden RGB=(255,0,0,0) so `Stretch` visibly proves
/// premultiplied-linear filtering has zero edge bleed!
fn wb_render_surface_plasma_bgra(
  buf : FixedArray[Byte],
  w : Int32,
  h : Int32,
  tick : Int32,
) -> Unit {
  if w <= 0 || h <= 0 || buf.length() < w * h * 4 {
    return
  }
  let cx = w / 2 + (wb_tri_u8(tick * 3) - 128) * w / 360
  let cy = h / 2 + (wb_tri_u8(tick * 5 + 90) - 128) * h / 360
  let rad2 : Int32 = 34 * 34
  let halo2 : Int32 = 54 * 54
  let t2 = tick * 2
  let t3 = tick * 3
  for y = 0; y < h; y = y + 1 {
    let dy = y - cy
    let dy2 = dy * dy
    let row_off = y * w * 4
    let y_edge = y < 6 || y >= h - 6
    for x = 0; x < w; x = x + 1 {
      let off = row_off + x * 4
      if y_edge || x < 6 || x >= w - 6 {
        // Transparent margin with deliberate hidden red RGB to visually verify zero straight-alpha bleed!
        buf[off + 0] = b'\x00'
        buf[off + 1] = b'\x00'
        buf[off + 2] = b'\xFF'
        buf[off + 3] = b'\x00'
        continue
      }
      let dx = x - cx
      let d2 = dx * dx + dy2
      let mut r = wb_tri_u8(x * 2 + y + t3)
      let mut g = wb_tri_u8(x + y * 3 - t2 + 170)
      let mut b = wb_tri_u8(x * 3 - y * 2 + t2 + 340)
      let mut a : Int32 = 235
      if d2 < rad2 {
        // Warm glowing core orb
        r = 255
        g = 240 - d2 * 80 / rad2
        b = 120 + d2 * 100 / rad2
        a = 255
      } else if d2 < halo2 {
        let blend = (halo2 - d2) * 160 / (halo2 - rad2)
        r = (r + blend).clamp(min=0, max=255)
        g = (g + blend / 2).clamp(min=0, max=255)
        b = (b + blend).clamp(min=0, max=255)
        a = 245
      }
      // Subtle grid lines every 32px so 1:1 vs Stretch sharpness is unmistakable
      if (x & 31) == 0 || (y & 31) == 0 {
        r = (r + 48).clamp(min=0, max=255)
        g = (g + 48).clamp(min=0, max=255)
        b = (b + 48).clamp(min=0, max=255)
      }
      buf[off + 0] = b.to_byte()
      buf[off + 1] = g.to_byte()
      buf[off + 2] = r.to_byte()
      buf[off + 3] = a.to_byte()
    }
  }
}

///|
fn wb_cycle_priv_color(tick : Int32) -> @nb.Color {
  let r = 40 + wb_tri_u8(tick * 2) * 180 / 255
  let g = 40 + wb_tri_u8(tick * 2 + 170) * 180 / 255
  let b = 60 + wb_tri_u8(tick * 2 + 340) * 190 / 255
  @nb.Color::rgb(r, g, b)
}

///|
fn run_live_window() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
  let win = @macos_host.NativeWindow::new(
    app, b"NativeBit Phase 2 Workbench", 1080, 700,
  )
  let main_win_id = win.window_id()
  win.set_unified_titlebar(true)
  win.show()
  let host_adapter : WorkbenchHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip_adapter = WorkbenchSystemClipboard::{ }
  let (_, _, init_w_px, init_h_px, init_sc, init_tb_h, init_safe_l) = read_window_metrics_snapshot(
    win,
  )
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(
      w_px=init_w_px,
      h_px=init_h_px,
      scale=init_sc,
      titlebar_h=init_tb_h,
      safe_left=init_safe_l,
      unified_titlebar=true,
    ),
    Float::from_int(init_w_px) / init_sc,
    Float::from_int(init_h_px) / init_sc,
    init_sc,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  rt.set_host_caps(app.caps())
  rt.open_replace_stream(wb_stream_replace_id)
  rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })
  rt.set_persist_hooks(workbench_persist_hooks())

  let mut inspector : LiveInspectorState? = None
  let mut peer2 : LiveSecondPeerState? = None
  let insp_noop_host = @element.NoopHostOutbound::new()
  let insp_noop_clip = @element.NoopClipboard::new()

  let close_peer2 = fn() -> Unit {
    match peer2 {
      Some(p2) => {
        p2.win.set_frame_demand(false)
        p2.rt.dispose(shaper, icon_port)
        p2.win.destroy()
        peer2 = None
      }
      None => ()
    }
  }

  let close_inspector = fn() -> Unit {
    match inspector {
      Some(insp) => {
        rt.set_inspector_capture(false)
        insp.win.set_frame_demand(false)
        insp.rt.dispose(insp.shaper, insp.icon_port)
        insp.win.destroy()
        inspector = None
      }
      None => ()
    }
  }

  let open_inspector = fn() -> Unit raise {
    if inspector is Some(_) {
      return
    }
    let pwin = @macos_host.NativeWindow::new_inspector_panel(
      app, b"NativeBit Inspector", 420, 620,
    )
    pwin.show()
    let p_shaper = @macos_host.MacosTextShaper::for_window(app, pwin)
    let p_icon_port = @macos_host.MacosIconPort::for_window(app, pwin)
    let (pw_px, ph_px, p_sc0) = pwin.metrics()
    let p_sc : Float = if p_sc0 > 0.0 { p_sc0 } else { 1.0 }
    let pw_pt : Float = if pw_px > 0 {
      Float::from_int(pw_px) / p_sc
    } else {
      420.0
    }
    let ph_pt : Float = if ph_px > 0 {
      Float::from_int(ph_px) / p_sc
    } else {
      620.0
    }
    rt.set_inspector_capture(true)
    let init_snap = rt.capture_inspector_snapshot()
    let snap_ref : Ref[@engine.InspectorSnapshot?] = { val: init_snap, }
    let theme_dark_ref : Ref[Bool] = { val: rt.state().dark, }
    let dim_ref : Ref[(Float, Float)] = { val: (pw_pt, ph_pt), }
    let p_app : @element.App[
      @base.InspectorPanelModel,
      @base.InspectorPanelEvent,
    ] = {
      update: fn(m, ev) { @base.inspector_panel_update(m, ev, snap_ref.val) },
      view: fn(m) {
        let th = if theme_dark_ref.val {
          @base.Theme::dark()
        } else {
          @base.Theme::light()
        }
        let (w_pt, h_pt) = dim_ref.val
        @base.inspector_panel_view(
          m,
          snap_ref.val,
          fn(ev) { ev },
          th,
          width_pt=w_pt,
          height_pt=h_pt,
        )
      },
      on_host: fn(_) { None },
    }
    let p_rt = @element.Runtime::new(
      p_app,
      @base.InspectorPanelModel::new(),
      pw_pt,
      ph_pt,
      p_sc,
      clear_color=rt.state().theme().bg_surface,
    )
    p_rt.set_host_caps(app.caps())
    inspector = Some({
      win: pwin,
      win_id: pwin.window_id(),
      shaper: p_shaper,
      icon_port: p_icon_port,
      rt: p_rt,
      snap_ref,
      theme_dark_ref,
      dim_ref,
      last_push_ns: @macos_host.host_now_ns(),
      last_pushed_snap: init_snap,
      last_pushed_token: Some(rt.inspector_snapshot_token()),
      pending_snap_push: false,
      next_push_due_ns: 0UL,
      ax_sync: @macos_host.WindowAxSync::new(),
    })
  }

  let mut last_published_drag : (UInt32, Array[@nb.Rect])? = None
  let mut last_dark = true
  let mut menu_synced_dark = true
  let mut menu_synced_undo = false
  let mut menu_synced_redo = false
  let mut menu_synced_var_vl = false
  let mut menu_synced_surface_demo = false
  let mut menu_synced_peer2_open = false
  let mut menu_rev : UInt64 = 1UL
  let mut ctx_menu_rev : UInt64 = 1000UL
  let mut deferred_dialog_kind : @element.FileDialogKind? = None
  rt.set_double_click_interval_ns(@macos_host.double_click_interval_ns())
  let _ = win.set_menu(
    wb_native_menu_bar(
      menu_rev,
      menu_synced_dark,
      can_undo=menu_synced_undo,
      can_redo=menu_synced_redo,
      var_vl_mode=menu_synced_var_vl,
      surface_demo_mode=menu_synced_surface_demo,
    ),
  )
  let mut last_jump_gen = 0
  let mut last_var_jump_gen = 0
  let mut last_cancel_gen = 0
  let mut last_epoch_gen = 0
  let mut sim_epoch = 1UL
  let mut sim_replace_seq = 0UL
  let mut sim_append_seq = 0UL
  let mut next_emit_ns = 0UL

  let sync_insets_before_frame = fn(
    w_px : Int32,
    h_px : Int32,
    sc : Float,
    tb_h : Float,
    safe_l : Float,
  ) -> Unit {
    let st = rt.state()
    if st.w_px != w_px ||
      st.h_px != h_px ||
      st.scale != sc ||
      st.titlebar_h != tb_h ||
      st.safe_left != safe_l {
      let _ = rt.set_viewport(
        Float::from_int(w_px) / sc,
        Float::from_int(h_px) / sc,
        sc,
      )
      rt.dispatch_msg(SetWinMetrics(w_px, h_px, sc, tb_h, safe_l))
    }
  }

  let apply_metrics_on_need_full = fn() -> UInt32 {
    let (_, g, w_px, h_px, sc, tb_h, safe_l) = read_window_metrics_snapshot(win)
    rt.apply_need_full_metrics(
      Float::from_int(w_px) / sc,
      Float::from_int(h_px) / sc,
      sc,
    )
    rt.dispatch_msg(SetWinMetrics(w_px, h_px, sc, tb_h, safe_l))
    g
  }

  let render_step = fn(evs : Array[@engine.HostEvent]) -> Unit raise {
    let mut step_evs = evs
    let mut retries = 0
    while !rt.state().should_close {
      let now_ns = @macos_host.host_now_ns()
      // Time-driven background stream simulator (paused when streams_on==false or window occluded)
      if rt.state().streams_on && !rt.is_occluded() {
        let interval_ns : UInt64 = 16_000_000UL
        if next_emit_ns == 0UL {
          next_emit_ns = now_ns
        }
        if now_ns >= next_emit_ns {
          let elapsed = now_ns - next_emit_ns
          let raw_batches = elapsed / interval_ns + 1UL
          let batches = if raw_batches > 4UL { 4UL } else { raw_batches }
          next_emit_ns = now_ns + interval_ns
          for _b = 0UL; _b < batches; _b = _b + 1UL {
            // Burst 50 Replace ticks per batch (49 stale dropped by StreamGate!)
            for _r = 0; _r < 50; _r = _r + 1 {
              sim_replace_seq = sim_replace_seq + 1UL
              let _ = rt.post_stream_replace(
                wb_stream_replace_id,
                sim_epoch,
                sim_replace_seq,
                ReplaceDiag("e\{sim_epoch} seq=\{sim_replace_seq}"),
              )
            }
            // Append 4 tokens per batch
            for _a = 0; _a < 4; _a = _a + 1 {
              let _ = rt.post_stream_append(
                wb_stream_append_id,
                sim_epoch,
                sim_append_seq,
                "[\{sim_epoch}:\{sim_append_seq}] ",
              )
              sim_append_seq = sim_append_seq + 1UL
            }
          }
        }
      } else {
        next_emit_ns = 0UL
      }

      // Sandwich-read metrics_gen + insets BEFORE frame_with_host so drag_rects carry the exact pre-layout gen
      let (
        snap_consistent,
        frame_gen,
        cur_w_px,
        cur_h_px,
        cur_sc,
        cur_tb_h,
        cur_safe_l,
      ) = read_window_metrics_snapshot(win)
      sync_insets_before_frame(cur_w_px, cur_h_px, cur_sc, cur_tb_h, cur_safe_l)

      let res = rt.frame_with_host_ext(
        step_evs,
        now_ns,
        shaper,
        icon_port,
        host_adapter,
        clip_adapter,
        fn(base, sc) { win.submit_packet_ext(base, sc) },
      )
      step_evs = []

      // Process pure State-side jump / cancel / epoch / theme clear_color updates cleanly after frame
      let st_after = rt.state()
      if st_after.dark != last_dark {
        last_dark = st_after.dark
        rt.set_clear_color(st_after.theme().bg_surface)
      }
      if st_after.jump_req_gen != last_jump_gen {
        last_jump_gen = st_after.jump_req_gen
        rt.request_scroll(
          wb_vl_key,
          0.0,
          st_after.jump_req_row.to_double() * wb_row_h_pt,
        )
      }
      if st_after.var_vl_jump_gen != last_var_jump_gen {
        last_var_jump_gen = st_after.var_vl_jump_gen
        rt.request_scroll(wb_var_vl_key, 0.0, st_after.var_vl_jump_y)
      }
      if st_after.cancel_req_gen != last_cancel_gen {
        last_cancel_gen = st_after.cancel_req_gen
        rt.cancel_stream(wb_stream_append_id, sim_epoch)
        rt.cancel_stream(wb_stream_replace_id, sim_epoch)
        sim_epoch = sim_epoch + 1UL
        sim_replace_seq = 0UL
        sim_append_seq = 0UL
      }
      if st_after.new_epoch_req_gen != last_epoch_gen {
        last_epoch_gen = st_after.new_epoch_req_gen
        sim_epoch = sim_epoch + 1UL
        sim_replace_seq = 0UL
        sim_append_seq = 0UL
      }

      match res {
        Some(Accepted) => {
          // Publish versioned drag_rects STRICTLY after Accepted using pre-frame `frame_gen`
          // (skip publish if sandwich read observed an in-flight metricsGen transition).
          if snap_consistent {
            let rects = compute_safe_drag_rects(rt.scene(), rt.state())
            let should_pub = match last_published_drag {
              Some((pg, pr)) => pg != frame_gen || pr != rects
              None => true
            }
            if should_pub {
              last_published_drag = Some((frame_gen, rects))
              win.set_drag_rects(frame_gen, rects)
            }
          }
          break
        }
        Some(NeedFull) => {
          let _ = apply_metrics_on_need_full()
          if retries < 2 {
            retries = retries + 1
            continue
          }
          break
        }
        Some(NeedReshape) =>
          if retries < 2 {
            retries = retries + 1
            continue
          } else {
            break
          }
        Some(UnsupportedFeature) => break
        Some(NeedIconRefresh) =>
          if retries < 2 {
            retries = retries + 1
            continue
          } else {
            break
          }
        _ => break
      }
    }
  }

  let render_inspector_step = fn(
    insp_evs : Array[@engine.HostEvent],
  ) -> Unit raise {
    match inspector {
      None => ()
      Some(insp) => {
        let now_ns = @macos_host.host_now_ns()
        // Account for visibility signals arriving in this batch before the occlusion guard.
        let mut will_be_occluded = insp.rt.is_occluded()
        for ev in insp_evs {
          match ev {
            Signal(_, _, WindowOccluded) => will_be_occluded = true
            Signal(_, _, WindowExposed) => will_be_occluded = false
            _ => ()
          }
        }
        // Sync theme and <= 10Hz Eq-deduped Accepted snapshot using an O(1) token check so we
        // never deep-copy snapshot arrays before the throttle window expires.
        if !will_be_occluded {
          let mut need_refresh = false
          if insp.theme_dark_ref.val != rt.state().dark {
            insp.theme_dark_ref.val = rt.state().dark
            insp.rt.set_clear_color(rt.state().theme().bg_surface)
            need_refresh = true
          }
          let throttle_ns : UInt64 = 100_000_000UL
          let cur_tok = rt.inspector_snapshot_token()
          let tok_changed = match insp.last_pushed_token {
            Some(prev) => prev != cur_tok
            None => true
          }
          if tok_changed {
            if insp.last_push_ns == 0UL ||
              now_ns >= insp.last_push_ns + throttle_ns {
              let cur_snap = rt.capture_inspector_snapshot()
              insp.last_pushed_token = Some(cur_tok)
              insp.pending_snap_push = false
              insp.next_push_due_ns = 0UL
              if cur_snap != insp.last_pushed_snap {
                insp.last_pushed_snap = cur_snap
                insp.snap_ref.val = cur_snap
                insp.last_push_ns = now_ns
                need_refresh = true
              }
            } else {
              insp.pending_snap_push = true
              insp.next_push_due_ns = insp.last_push_ns + throttle_ns
            }
          } else {
            insp.pending_snap_push = false
            insp.next_push_due_ns = 0UL
          }
          if need_refresh {
            insp.rt.dispatch_msg(SelectTab(insp.rt.state().active_tab))
          }
        }
        // Sync Inspector viewport metrics before frame.
        let (pw_px, ph_px, p_sc0) = insp.win.metrics()
        let p_sc : Float = if p_sc0 > 0.0 { p_sc0 } else { 1.0 }
        if pw_px > 0 && ph_px > 0 {
          let pw_pt = Float::from_int(pw_px) / p_sc
          let ph_pt = Float::from_int(ph_px) / p_sc
          let (old_w, old_h) = insp.dim_ref.val
          if old_w != pw_pt || old_h != ph_pt {
            insp.dim_ref.val = (pw_pt, ph_pt)
            let _ = insp.rt.set_viewport(pw_pt, ph_pt, p_sc)
            insp.rt.dispatch_msg(SelectTab(insp.rt.state().active_tab))
          }
        }
        let mut step_evs = insp_evs
        let mut retries = 0
        while retries <= 2 {
          let r = insp.rt.frame_with_host_ext(
            step_evs,
            @macos_host.host_now_ns(),
            insp.shaper,
            insp.icon_port,
            insp_noop_host,
            insp_noop_clip,
            fn(base, sc) { insp.win.submit_packet_ext(base, sc) },
          )
          step_evs = []
          match r {
            Some(NeedFull) => {
              let (nw, nh, nsc0) = insp.win.metrics()
              let nsc : Float = if nsc0 > 0.0 { nsc0 } else { 1.0 }
              if nw > 0 && nh > 0 {
                let nw_pt = Float::from_int(nw) / nsc
                let nh_pt = Float::from_int(nh) / nsc
                insp.dim_ref.val = (nw_pt, nh_pt)
                insp.rt.apply_need_full_metrics(nw_pt, nh_pt, nsc)
                insp.rt.dispatch_msg(SelectTab(insp.rt.state().active_tab))
              }
              retries = retries + 1
            }
            Some(NeedReshape) => retries = retries + 1
            _ => break
          }
        }
      }
    }
  }

  let mut pending_quit_token : UInt64 = 0UL
  let mut quit_requested = false
  let mut deferred_toggle_inspector = false
  let mut deferred_close_inspector = false
  let mut deferred_toggle_peer2 = false
  let mut deferred_close_peer2 = false
  let mut main_last_display_tick : UInt64 = 0UL
  let mut main_next_due_ns : UInt64 = 0UL
  let mut peer2_last_display_tick : UInt64 = 0UL
  let mut peer2_next_due_ns : UInt64 = 0UL
  let mut insp_last_display_tick : UInt64 = 0UL
  let mut insp_next_due_ns : UInt64 = 0UL

  let render_peer2_step = fn(p2_evs : Array[@engine.HostEvent]) -> Unit raise {
    match peer2 {
      None => ()
      Some(p2) => {
        let (pw_px, ph_px, p_sc0) = p2.win.metrics()
        let p_sc : Float = if p_sc0 > 0.0 { p_sc0 } else { 1.0 }
        if pw_px > 0 && ph_px > 0 {
          let pw_pt = Float::from_int(pw_px) / p_sc
          let ph_pt = Float::from_int(ph_px) / p_sc
          let st2 = p2.rt.state()
          if st2.w_px != pw_px || st2.h_px != ph_px || st2.scale != p_sc {
            p2.rt.dispatch_msg(SetViewportOnly(pw_px, ph_px, p_sc))
            let _ = p2.rt.set_viewport(pw_pt, ph_pt, p_sc)
          }
        }
        let mut step_evs = p2_evs
        let mut retries = 0
        while retries <= 2 {
          let res = p2.rt.frame_with_host_ext(
            step_evs,
            @macos_host.host_now_ns(),
            shaper,
            icon_port,
            p2.host_adapter,
            clip_adapter,
            fn(base, sidecar) { p2.win.submit_packet_ext(base, sidecar) },
          )
          step_evs = []
          match res {
            Some(Accepted) => break
            Some(NeedFull) | Some(NeedReshape) | Some(NeedIconRefresh) =>
              if retries < 2 {
                retries = retries + 1
                continue
              } else {
                break
              }
            _ => break
          }
        }
      }
    }
  }

  // Ingest one ordered DispatchBatch strictly in arrival order (zero rendering inside!).
  // When `defer_window_ops` is true (live-resize trampoline), Inspector/Peer2 open/close is deferred
  // to the outer loop so no window is ever created or destroyed while g_nb_in_live_resize_tick == YES.
  let process_batch_events = fn(
    batch : @macos_host.DispatchBatch,
    defer_window_ops : Bool,
  ) -> (Bool, Bool, Bool) {
    let now_ns = @macos_host.host_now_ns()
    let mut main_had_input = false
    let mut peer2_had_input = false
    let mut insp_had_input = false
    for item in batch.items {
      match item {
        Command(AppQuitRequested(tok)) => {
          pending_quit_token = tok
          quit_requested = true
        }
        Command(MenuCommand(cw_id, _rev, item_id)) =>
          if item_id == wb_menu_cmd_toggle_peer2 {
            deferred_toggle_peer2 = !deferred_toggle_peer2
            main_had_input = true
          } else if peer2 is Some(p2) && cw_id == p2.win_id {
            peer2_had_input = true
            if item_id == wb_menu_cmd_close_win {
              deferred_close_peer2 = true
            } else if item_id == wb_menu_cmd_undo {
              if wb_is_editor_focused(p2.rt) {
                p2.rt.dispatch_msg(RunCommand(wb_cmd_undo))
              }
            } else if item_id == wb_menu_cmd_redo {
              if wb_is_editor_focused(p2.rt) {
                p2.rt.dispatch_msg(RunCommand(wb_cmd_redo))
              }
            } else if item_id == wb_menu_cmd_cut {
              let _ = p2.rt.apply_standard_edit(
                Cut,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id == wb_menu_cmd_copy {
              let _ = p2.rt.apply_standard_edit(
                Copy,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id == wb_menu_cmd_paste {
              let _ = p2.rt.apply_standard_edit(
                Paste,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id == wb_menu_cmd_select_all {
              let _ = p2.rt.apply_standard_edit(
                SelectAll,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id >= 100U && item_id < 200U {
              p2.rt.dispatch_msg(RunCommand(item_id))
            }
          } else if cw_id == main_win_id || cw_id == 0U {
            main_had_input = true
            if item_id == wb_menu_cmd_close_win {
              rt.dispatch_msg(Quit)
            } else if item_id == wb_menu_cmd_open_file {
              deferred_dialog_kind = Some(OpenOne)
            } else if item_id == wb_menu_cmd_save_file {
              deferred_dialog_kind = Some(Save)
            } else if item_id == wb_menu_cmd_undo {
              if wb_is_editor_focused(rt) {
                rt.dispatch_msg(RunCommand(wb_cmd_undo))
              }
            } else if item_id == wb_menu_cmd_redo {
              if wb_is_editor_focused(rt) {
                rt.dispatch_msg(RunCommand(wb_cmd_redo))
              }
            } else if item_id == wb_menu_cmd_cut {
              let _ = rt.apply_standard_edit(Cut, host_adapter, clip_adapter)
            } else if item_id == wb_menu_cmd_copy {
              let _ = rt.apply_standard_edit(Copy, host_adapter, clip_adapter)
            } else if item_id == wb_menu_cmd_paste {
              let _ = rt.apply_standard_edit(Paste, host_adapter, clip_adapter)
            } else if item_id == wb_menu_cmd_select_all {
              let _ = rt.apply_standard_edit(
                SelectAll,
                host_adapter,
                clip_adapter,
              )
            } else if item_id >= 100U && item_id < 200U {
              rt.dispatch_msg(RunCommand(item_id))
            }
          }
        Command(DialogCompleted(req_id, res)) => {
          main_had_input = true
          let desc = match res {
            Selected(paths) =>
              "dialog#\{req_id} selected (\{paths.length()}): " +
              (if paths.is_empty() { "" } else { paths[0] })
            Cancelled => "dialog#\{req_id} cancelled"
            Failed(msg) => "dialog#\{req_id} failed: \{msg}"
          }
          rt.dispatch_msg(DialogStatusUpdated(desc))
        }
        Command(_) => ()
        AxAction(wid, ax_act) =>
          if wid == main_win_id {
            if rt.apply_ax_action_with_host(ax_act, host_adapter) {
              main_had_input = true
            }
          } else if peer2 is Some(p2) && wid == p2.win_id {
            if p2.rt.apply_ax_action_with_host(ax_act, p2.host_adapter) {
              peer2_had_input = true
            }
          } else {
            match inspector {
              Some(insp) if wid == insp.win_id =>
                if insp.rt.apply_ax_action_with_host(
                    ax_act,
                    @element.NoopHostOutbound::new(),
                  ) {
                  insp_had_input = true
                }
              _ => ()
            }
          }
        Events(wid, evs) => {
          let filtered : Array[@engine.HostEvent] = []
          for ev in evs {
            if is_inspector_toggle_key(ev) {
              deferred_toggle_inspector = !deferred_toggle_inspector
              continue
            }
            if is_peer2_toggle_key(ev) {
              deferred_toggle_peer2 = !deferred_toggle_peer2
              continue
            }
            let ev_wid = if wid != 0U { wid } else { wb_event_window_id(ev) }
            if ev_wid == main_win_id {
              filtered.push(ev)
            } else if peer2 is Some(p2) && ev_wid == p2.win_id {
              if ev is Signal(_, _, CloseRequested) {
                deferred_close_peer2 = true
              } else {
                filtered.push(ev)
              }
            } else {
              match inspector {
                Some(insp) if ev_wid == insp.win_id =>
                  if ev is Signal(_, _, CloseRequested) {
                    deferred_close_inspector = true
                  } else {
                    filtered.push(ev)
                  }
                _ => ()
              }
            }
          }
          if !filtered.is_empty() {
            let target_wid = if wid != 0U {
              wid
            } else {
              wb_event_window_id(filtered[0])
            }
            if target_wid == main_win_id {
              main_had_input = true
              rt.process_events_with_host(
                filtered, now_ns, shaper, host_adapter, clip_adapter,
              )
            } else if peer2 is Some(p2) && target_wid == p2.win_id {
              peer2_had_input = true
              p2.rt.process_events_with_host(
                filtered,
                now_ns,
                shaper,
                p2.host_adapter,
                clip_adapter,
              )
            } else {
              match inspector {
                Some(insp) if target_wid == insp.win_id => {
                  insp_had_input = true
                  insp.rt.process_events_with_host(
                    filtered,
                    now_ns,
                    insp.shaper,
                    insp_noop_host,
                    insp_noop_clip,
                  )
                }
                _ => ()
              }
            }
          }
        }
      }
    }
    if batch.max_barrier_serial != 0UL {
      app.ack_barrier(batch.max_barrier_serial)
    }
    if !defer_window_ops && deferred_close_inspector {
      deferred_close_inspector = false
      close_inspector()
    }
    if !defer_window_ops && deferred_close_peer2 {
      deferred_close_peer2 = false
      close_peer2()
    }
    (main_had_input, peer2_had_input, insp_had_input)
  }

  let on_live_resize = fn() -> Unit {
    try {
      while true {
        let batch = app.poll_dispatch(wait_ms=0)
        let empty = batch.items.is_empty()
        let _ = process_batch_events(batch, true)
        if empty {
          break
        }
      }
      // Always attempt one resize frame even on an empty ledger so an 8ms Retry timer tick
      // re-presents the pending frame instead of clearing liveResizeDirty!
      if !quit_requested && !rt.state().should_close {
        let sp = @macos_host.MacosSurfacePort::new(app)
        let _ = rt.poll_surfaces(sp)
        render_step([])
        if peer2 is Some(p2) {
          let _ = p2.rt.poll_surfaces(sp)
          render_peer2_step([])
        }
      }
    } catch {
      err => println("workbench live resize error: \{@debug.to_string(err)}")
    }
  }

  let mut main_pending_render = false
  let mut peer2_pending_render = false
  let mut insp_pending_render = false
  let surface_port = @macos_host.MacosSurfacePort::new(app)
  let mut demo_surf_shared = @engine.SurfaceRef::invalid()
  let mut demo_surf_priv = @engine.SurfaceRef::invalid()
  let mut demo_surf_inited = false
  let mut demo_surf_w : Int32 = 320
  let mut demo_surf_h : Int32 = 180
  let mut demo_surf_buf : FixedArray[Byte] = FixedArray::make(
    320 * 180 * 4,
    b'\x00',
  )
  let mut demo_surf_tick : Int32 = 0
  let mut demo_surf_next_ns : UInt64 = 0UL
  let mut last_surf_resize_gen : Int32 = 0
  let mut last_surf_destroy_gen : Int32 = 0
  let mut last_surf_recreate_gen : Int32 = 0
  let main_ax = @macos_host.WindowAxSync::new()
  let sync_ax_for_all = fn(now_ns : UInt64) -> Unit {
    if main_ax.sync(win, rt, now_ns) {
      main_pending_render = true
    }
    match peer2 {
      Some(p2) =>
        if p2.ax_sync.sync(p2.win, p2.rt, now_ns) {
          peer2_pending_render = true
        }
      None => ()
    }
    match inspector {
      Some(insp) =>
        if insp.ax_sync.sync(insp.win, insp.rt, now_ns) {
          insp_pending_render = true
        }
      None => ()
    }
  }
  let ensure_demo_surfaces = fn(force_recreate : Bool) -> Unit {
    if !force_recreate && demo_surf_inited {
      return
    }
    if demo_surf_shared.is_valid() {
      surface_port.release(demo_surf_shared)
    }
    if demo_surf_priv.is_valid() {
      surface_port.release(demo_surf_priv)
    }
    let st = rt.state()
    demo_surf_w = st.surface_shared_w_px
    demo_surf_h = st.surface_shared_h_px
    if demo_surf_buf.length() < demo_surf_w * demo_surf_h * 4 {
      demo_surf_buf = FixedArray::make(demo_surf_w * demo_surf_h * 4, b'\x00')
    }
    demo_surf_shared = surface_port.create(
      demo_surf_w,
      demo_surf_h,
      storage=Shared,
    )
    demo_surf_priv = surface_port.create(240, 120, storage=Private)
    demo_surf_inited = true
    wb_render_surface_plasma_bgra(
      demo_surf_buf, demo_surf_w, demo_surf_h, demo_surf_tick,
    )
    let _ = surface_port.upload_bgra8(
      demo_surf_shared,
      demo_surf_buf,
      demo_surf_w,
      demo_surf_h,
      demo_surf_w * 4,
    )
    let _ = surface_port.gpu_fill_rgba(
      demo_surf_priv,
      wb_cycle_priv_color(demo_surf_tick),
    )
    rt.dispatch_msg(SetSurfaceRefs(demo_surf_shared, demo_surf_priv))
    if peer2 is Some(p2) {
      p2.rt.dispatch_msg(SetSurfaceRefs(demo_surf_shared, demo_surf_priv))
      peer2_pending_render = true
    }
    main_pending_render = true
  }
  let open_peer2 = fn() -> Unit raise {
    if peer2 is Some(_) {
      return
    }
    ensure_demo_surfaces(false)
    let p2win = @macos_host.NativeWindow::open(app, {
      title_utf8: b"NativeBit Peer 2 · VarVL + SurfaceQuad",
      width_pt: 860,
      height_pt: 560,
      role: Peer,
      domain_policy: MainShared,
      owner_window_id: 0U,
    })
    p2win.show()
    let (w2_px0, h2_px0, sc2_0) = p2win.metrics()
    let sc2 : Float = if sc2_0 > 0.0 { sc2_0 } else { 1.0 }
    let w2_px = if w2_px0 > 0 { w2_px0 } else { 860 }
    let h2_px = if h2_px0 > 0 { h2_px0 } else { 560 }
    let p2_rt = @element.Runtime::new(
      workbench_app(),
      {
        ..WorkbenchState::initial(w_px=w2_px, h_px=h2_px, scale=sc2),
        dark: rt.state().dark,
        var_vl_mode: true,
        surface_demo_mode: true,
        surface_shared_ref: demo_surf_shared,
        surface_priv_ref: demo_surf_priv,
      },
      Float::from_int(w2_px) / sc2,
      Float::from_int(h2_px) / sc2,
      sc2,
      clear_color=rt.state().theme().bg_surface,
    )
    p2_rt.set_host_caps(app.caps())
    p2_rt.set_double_click_interval_ns(@macos_host.double_click_interval_ns())
    peer2 = Some({
      win: p2win,
      win_id: p2win.window_id(),
      rt: p2_rt,
      host_adapter: { win: p2win, model_syncs: 0, geom_syncs: 0, discards: 0, },
      ax_sync: @macos_host.WindowAxSync::new(),
    })
  }
  let poll_all_surfaces = fn() -> Unit {
    if rt.poll_surfaces(surface_port) {
      main_pending_render = true
    }
    match peer2 {
      Some(p2) =>
        if p2.rt.poll_surfaces(surface_port) {
          peer2_pending_render = true
        }
      None => ()
    }
    match inspector {
      Some(insp) =>
        if insp.rt.poll_surfaces(surface_port) {
          insp_pending_render = true
        }
      None => ()
    }
  }
  render_step([])
  while !quit_requested && !rt.state().should_close {
    poll_all_surfaces()
    let now_pre = @macos_host.host_now_ns()
    sync_ax_for_all(now_pre)
    let main_fps = win.max_fps()
    let main_frame_ns : UInt64 = 1_000_000_000UL /
      (if main_fps > 0 { main_fps } else { 60 }).to_uint64()
    let main_tick = main_pending_render || rt.needs_tick()
    win.set_frame_demand(main_tick)

    let mut min_wait_ms : Int32 = -1
    if main_tick {
      let rem_ms = if now_pre >= main_next_due_ns {
        ((main_frame_ns + 999_999UL) / 1_000_000UL)
        .to_int()
        .clamp(min=4, max=33)
      } else {
        ((main_next_due_ns - now_pre + 999_999UL) / 1_000_000UL)
        .to_int()
        .clamp(min=1, max=33)
      }
      min_wait_ms = rem_ms
    } else if (
        rt.state().streams_on ||
        (rt.state().surface_demo_mode && rt.state().surface_demo_playing)
      ) &&
      !rt.is_occluded() {
      min_wait_ms = 16
    }
    // P3.5: bounded wake for trailing-edge AX push, failure backoff, or 30s inactivity check.
    min_wait_ms = main_ax.next_wait_ms(now_pre, min_wait_ms)

    match peer2 {
      Some(p2) => {
        let p2_tick = peer2_pending_render || p2.rt.needs_tick()
        p2.win.set_frame_demand(p2_tick)
        if p2_tick {
          let p2fps = p2.win.max_fps()
          let p2frame_ns : UInt64 = 1_000_000_000UL /
            (if p2fps > 0 { p2fps } else { 60 }).to_uint64()
          let p2rem = if now_pre >= peer2_next_due_ns {
            ((p2frame_ns + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=4, max=33)
          } else {
            ((peer2_next_due_ns - now_pre + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=1, max=33)
          }
          if min_wait_ms < 0 || p2rem < min_wait_ms {
            min_wait_ms = p2rem
          }
        } else if p2.rt.state().surface_demo_playing && !p2.rt.is_occluded() {
          if min_wait_ms < 0 || 16 < min_wait_ms {
            min_wait_ms = 16
          }
        }
        min_wait_ms = p2.ax_sync.next_wait_ms(now_pre, min_wait_ms)
      }
      None => ()
    }

    match inspector {
      Some(insp) => {
        let insp_tick = insp_pending_render || insp.rt.needs_tick()
        insp.win.set_frame_demand(insp_tick)
        if insp_tick {
          let ifps = insp.win.max_fps()
          let iframe_ns : UInt64 = 1_000_000_000UL /
            (if ifps > 0 { ifps } else { 60 }).to_uint64()
          let irem = if now_pre >= insp_next_due_ns {
            ((iframe_ns + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=4, max=33)
          } else {
            ((insp_next_due_ns - now_pre + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=1, max=33)
          }
          if min_wait_ms < 0 || irem < min_wait_ms {
            min_wait_ms = irem
          }
        }
        if insp.pending_snap_push && !insp.rt.is_occluded() {
          let rem_ms = if now_pre >= insp.next_push_due_ns {
            1
          } else {
            ((insp.next_push_due_ns - now_pre + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=1, max=100)
          }
          if min_wait_ms < 0 || rem_ms < min_wait_ms {
            min_wait_ms = rem_ms
          }
        }
        min_wait_ms = insp.ax_sync.next_wait_ms(now_pre, min_wait_ms)
      }
      None => ()
    }

    let batch = app.poll_dispatch(wait_ms=min_wait_ms, on_live_resize~)
    let (main_had_input, peer2_had_input, insp_had_input) = process_batch_events(
      batch, false,
    )
    if main_had_input {
      main_pending_render = true
    }
    if peer2_had_input {
      peer2_pending_render = true
    }
    if insp_had_input {
      insp_pending_render = true
    }
    if deferred_toggle_peer2 {
      deferred_toggle_peer2 = false
      if peer2 is Some(_) {
        close_peer2()
        peer2_pending_render = false
      } else {
        open_peer2()
        peer2_last_display_tick = 0UL
        peer2_next_due_ns = 0UL
        peer2_pending_render = true
      }
    }
    if deferred_toggle_inspector {
      deferred_toggle_inspector = false
      if inspector is Some(_) {
        close_inspector()
        insp_pending_render = false
      } else {
        open_inspector()
        insp_last_display_tick = 0UL
        insp_next_due_ns = 0UL
        insp_pending_render = true
      }
    }
    if quit_requested || rt.state().should_close {
      break
    }
    // Outer safe-point P3.2 host operations (never inside liveResize trampoline or AppKit callback):
    // 1. Keep native NSMenu bar checked/enabled states in sync via revision-deduped set_menu
    //    (tracked independently of render_step's last_dark so liveResize toggles never go stale).
    let cur_can_undo = wb_can_undo_focused(rt)
    let cur_can_redo = wb_can_redo_focused(rt)
    let cur_var_vl = rt.state().var_vl_mode
    let cur_surface_demo = rt.state().surface_demo_mode
    let cur_peer2_open = peer2 is Some(_)
    if rt.state().dark != menu_synced_dark ||
      cur_can_undo != menu_synced_undo ||
      cur_can_redo != menu_synced_redo ||
      cur_var_vl != menu_synced_var_vl ||
      cur_surface_demo != menu_synced_surface_demo ||
      cur_peer2_open != menu_synced_peer2_open {
      menu_synced_dark = rt.state().dark
      menu_synced_undo = cur_can_undo
      menu_synced_redo = cur_can_redo
      menu_synced_var_vl = cur_var_vl
      menu_synced_surface_demo = cur_surface_demo
      menu_synced_peer2_open = cur_peer2_open
      menu_rev = menu_rev + 1UL
      let _ = win.set_menu(
        wb_native_menu_bar(
          menu_rev,
          menu_synced_dark,
          can_undo=menu_synced_undo,
          can_redo=menu_synced_redo,
          var_vl_mode=menu_synced_var_vl,
          surface_demo_mode=menu_synced_surface_demo,
          peer2_open=menu_synced_peer2_open,
        ),
      )
    }
    // 1b. Live Metal SurfaceQuad demo lifecycle (active when either Peer 1 or Peer 2 shows surfaces).
    let surface_active_any = rt.state().surface_demo_mode ||
      (match peer2 {
        Some(p2) => p2.rt.state().surface_demo_mode
        None => false
      })
    if surface_active_any {
      ensure_demo_surfaces(false)
      let st_sf = rt.state()
      if st_sf.surface_recreate_req_gen != last_surf_recreate_gen {
        last_surf_recreate_gen = st_sf.surface_recreate_req_gen
        ensure_demo_surfaces(true)
      }
      if st_sf.surface_destroy_req_gen != last_surf_destroy_gen {
        last_surf_destroy_gen = st_sf.surface_destroy_req_gen
        // Intentionally destroy native surfaces WITHOUT clearing WorkbenchState refs
        // so Metal immediately demonstrates graceful placeholder fallback (Accepted, 0 crash).
        if demo_surf_shared.is_valid() {
          surface_port.release(demo_surf_shared)
        }
        if demo_surf_priv.is_valid() {
          surface_port.release(demo_surf_priv)
        }
      }
      if st_sf.surface_resize_req_gen != last_surf_resize_gen {
        last_surf_resize_gen = st_sf.surface_resize_req_gen
        demo_surf_w = st_sf.surface_shared_w_px
        demo_surf_h = st_sf.surface_shared_h_px
        if demo_surf_buf.length() < demo_surf_w * demo_surf_h * 4 {
          demo_surf_buf = FixedArray::make(
            demo_surf_w * demo_surf_h * 4,
            b'\x00',
          )
        }
        if surface_port.resize(demo_surf_shared, demo_surf_w, demo_surf_h) {
          wb_render_surface_plasma_bgra(
            demo_surf_buf, demo_surf_w, demo_surf_h, demo_surf_tick,
          )
          let _ = surface_port.upload_bgra8(
            demo_surf_shared,
            demo_surf_buf,
            demo_surf_w,
            demo_surf_h,
            demo_surf_w * 4,
          )
        }
      }
      let now_sf = @macos_host.host_now_ns()
      let peer2_playing = match peer2 {
        Some(p2) => p2.rt.state().surface_demo_playing && !p2.rt.is_occluded()
        None => false
      }
      if ((st_sf.surface_demo_playing && !rt.is_occluded()) || peer2_playing) &&
        now_sf >= demo_surf_next_ns {
        demo_surf_next_ns = now_sf + 16_000_000UL
        demo_surf_tick = demo_surf_tick + 1
        if surface_port.is_alive(demo_surf_shared) {
          wb_render_surface_plasma_bgra(
            demo_surf_buf, demo_surf_w, demo_surf_h, demo_surf_tick,
          )
          let _ = surface_port.upload_bgra8(
            demo_surf_shared,
            demo_surf_buf,
            demo_surf_w,
            demo_surf_h,
            demo_surf_w * 4,
          )
        }
        if surface_port.is_alive(demo_surf_priv) {
          let _ = surface_port.gpu_fill_rgba(
            demo_surf_priv,
            wb_cycle_priv_color(demo_surf_tick),
          )
        }
      }
    }
    // 2. Open deferred non-blocking NSOpenPanel / NSSavePanel sheet.
    match deferred_dialog_kind {
      Some(dkind) => {
        deferred_dialog_kind = None
        let dspec = match dkind {
          Save =>
            @element.FileDialogSpec::new(
              title="Save NativeBit Note",
              default_name="nativebit-note.txt",
            )
          _ =>
            @element.FileDialogSpec::new(title="Open File in NativeBit", allowed_extensions=[
              "mbt", "md", "txt",
            ])
        }
        let _ = app.begin_file_dialog(win, dkind, dspec) catch { _ => 0UL }
      }
      None => ()
    }
    // 3. Present synchronous context menu AFTER cancelling active pointer capture in MoonBit first!
    match rt.state().pending_ctx_menu {
      Some((cx, cy, trigger_seq)) => {
        rt.dispatch_msg(ClearContextMenuRequest)
        let _ = rt.cancel_pointer_capture()
        ctx_menu_rev = ctx_menu_rev + 1UL
        let _ = win.popup_context_menu(
          wb_context_menu_snapshot(ctx_menu_rev, rt.state().dark),
          cx,
          cy,
          trigger_seq,
        )
        main_pending_render = true
      }
      None => ()
    }

    // Per-screen display pacing: input is dispatched & acked immediately above, while rendering
    // coalesces strictly to each window's own per-screen vblank tick (or fallback deadline).
    poll_all_surfaces()
    let now_post = @macos_host.host_now_ns()
    let main_cur_tick = win.display_tick_serial()
    let main_vblank_due = if main_cur_tick > 0UL {
      main_cur_tick != main_last_display_tick
    } else {
      now_post >= main_next_due_ns
    }
    let main_stream_due = rt.state().streams_on &&
      !rt.is_occluded() &&
      now_post >= main_next_due_ns
    if main_stream_due {
      main_pending_render = true
    }
    if (main_pending_render || rt.needs_tick()) && main_vblank_due {
      if main_cur_tick > 0UL {
        main_last_display_tick = main_cur_tick
      }
      main_next_due_ns = now_post + main_frame_ns
      main_pending_render = false
      render_step([])
    }
    sync_ax_for_all(@macos_host.host_now_ns())

    if !rt.state().should_close {
      match peer2 {
        Some(p2) => {
          let p2fps = p2.win.max_fps()
          let p2frame_ns : UInt64 = 1_000_000_000UL /
            (if p2fps > 0 { p2fps } else { 60 }).to_uint64()
          let p2_cur_tick = p2.win.display_tick_serial()
          let p2_vblank_due = if p2_cur_tick > 0UL {
            p2_cur_tick != peer2_last_display_tick
          } else {
            now_post >= peer2_next_due_ns
          }
          if (peer2_pending_render || p2.rt.needs_tick()) && p2_vblank_due {
            if p2_cur_tick > 0UL {
              peer2_last_display_tick = p2_cur_tick
            }
            peer2_next_due_ns = now_post + p2frame_ns
            peer2_pending_render = false
            render_peer2_step([])
          }
          if p2.ax_sync.sync(p2.win, p2.rt, @macos_host.host_now_ns()) {
            peer2_pending_render = true
          }
        }
        None => ()
      }
      match inspector {
        Some(insp) => {
          let ifps = insp.win.max_fps()
          let iframe_ns : UInt64 = 1_000_000_000UL /
            (if ifps > 0 { ifps } else { 60 }).to_uint64()
          let icur_tick = insp.win.display_tick_serial()
          let ivblank_due = if icur_tick > 0UL {
            icur_tick != insp_last_display_tick
          } else {
            now_post >= insp_next_due_ns
          }
          let snap_due = insp.pending_snap_push &&
            now_post >= insp.next_push_due_ns
          let tok_changed = insp.last_pushed_token !=
            Some(rt.inspector_snapshot_token())
          if snap_due || tok_changed {
            insp_pending_render = true
          }
          if (insp_pending_render || insp.rt.needs_tick()) && ivblank_due {
            if icur_tick > 0UL {
              insp_last_display_tick = icur_tick
            }
            insp_next_due_ns = now_post + iframe_ns
            insp_pending_render = false
            render_inspector_step([])
          }
          if insp.ax_sync.sync(insp.win, insp.rt, @macos_host.host_now_ns()) {
            insp_pending_render = true
          }
        }
        None => ()
      }
    }
  }

  close_peer2()
  close_inspector()
  if demo_surf_shared.is_valid() {
    surface_port.release(demo_surf_shared)
  }
  if demo_surf_priv.is_valid() {
    surface_port.release(demo_surf_priv)
  }
  win.set_frame_demand(false)
  rt.dispose(shaper, icon_port)
  win.destroy()
  if pending_quit_token != 0UL {
    let _ = app.confirm_quit(pending_quit_token)
  }
  app.destroy()
}

///|
enum CliMode {
  LiveWindow
  OffscreenSnap(String)
  HeadlessScript(String)
  LiveBench(String, UInt64?, UInt64)
}

///|
fn parse_cli_args(args : Array[String]) -> Result[CliMode, String] {
  let mut snap_path : String? = None
  let mut script_name : String? = None
  let mut bench_workload : String? = None
  let mut spawn_ns : UInt64? = None
  let mut idle_ms : UInt64 = 10_000UL
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--snap" {
      if snap_path is Some(_) {
        return Err("duplicate --snap flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        snap_path = Some(args[i + 1])
        i = i + 2
      } else {
        snap_path = Some("/tmp/nativebit_workbench.png")
        i = i + 1
      }
    } else if a == "--script" {
      if script_name is Some(_) {
        return Err("duplicate --script flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        script_name = Some(args[i + 1])
        i = i + 2
      } else {
        return Err("--script requires a script name (e.g. builtin)")
      }
    } else if a == "--bench-live" {
      if bench_workload is Some(_) {
        return Err("duplicate --bench-live flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        bench_workload = Some(args[i + 1])
        i = i + 2
      } else {
        return Err("--bench-live requires a workload (W0..W7)")
      }
    } else if a == "--spawn-ns" {
      if i + 1 < args.length() {
        match bench_parse_u64(args[i + 1]) {
          Some(v) => {
            spawn_ns = Some(v)
            i = i + 2
          }
          None => return Err("invalid --spawn-ns integer")
        }
      } else {
        return Err("--spawn-ns requires an integer value")
      }
    } else if a == "--idle-ms" {
      if i + 1 < args.length() {
        match bench_parse_u64(args[i + 1]) {
          Some(v) => {
            idle_ms = v
            i = i + 2
          }
          None => return Err("invalid --idle-ms integer")
        }
      } else {
        return Err("--idle-ms requires an integer value")
      }
    } else {
      return Err("unknown argument: \{a}")
    }
  }
  let mut mode_count = 0
  if snap_path is Some(_) {
    mode_count = mode_count + 1
  }
  if script_name is Some(_) {
    mode_count = mode_count + 1
  }
  if bench_workload is Some(_) {
    mode_count = mode_count + 1
  }
  if mode_count > 1 {
    return Err("--snap, --script, and --bench-live are mutually exclusive")
  }
  match (snap_path, script_name, bench_workload) {
    (Some(p), _, _) => Ok(OffscreenSnap(p))
    (_, Some(n), _) => Ok(HeadlessScript(n))
    (_, _, Some(w)) => Ok(LiveBench(w, spawn_ns, idle_ms))
    (None, None, None) => Ok(LiveWindow)
  }
}

///|
fn main {
  let entry_ns = @macos_host.host_now_ns()
  match parse_cli_args(@env.args()) {
    Err(msg) => {
      println("workbench CLI error: \{msg}")
      @env.exit(1)
    }
    Ok(HeadlessScript(name)) =>
      match run_headless_script(name) {
        Ok(summary) => println(summary)
        Err(msg) => {
          println("workbench --script error: \{msg}")
          @env.exit(1)
        }
      }
    Ok(OffscreenSnap(path)) =>
      run_offscreen_snap(path) catch {
        err => {
          println("workbench --snap failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
    Ok(LiveBench(workload, spawn_ns, idle_ms)) =>
      run_live_bench(workload, entry_ns, spawn_ns, idle_ms) catch {
        err => {
          println("workbench --bench-live failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
    Ok(LiveWindow) =>
      run_live_window() catch {
        err => {
          println("workbench failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
  }
}
