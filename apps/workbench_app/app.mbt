///|
pub let contract_version : String = "workbench@1"

///|
pub let wb_editor_initial_rows : Int32 = 28

///|
/// The editor's starting document, its shortcut hints naming `primary` (`Cmd` or `Ctrl`).
pub fn wb_editor_text(primary : String) -> String {
  "NativeBit Phase 2 迷你工作台 🚀\n支持不断连中文 IME 组合输入与触控板滚动\nLine 03: 10 万行 VirtualList + Double 虚拟原点\nLine 04: StreamGate Replace / Append 过期世代丢弃\nLine 05: 试试开启右上角「启动流」并在本框内打中文拼音\nLine 06: 候选窗应实时跟随光标且零断连\nLine 07: \{primary}+A / \{primary}+C / \{primary}+X / \{primary}+V 剪贴板联调\nLine 08: 拖动窗口顶部融合标题栏空白区可拖窗 / 双击缩放\nLine 09: 左侧 100,000 行列表支持滚轮、惯性与 Up/Down 导航\nLine 10: 点击 Top / #50k / Bottom 按钮一步跳转\nLine 11: 底部 +0.1pt 微滚保持 IEEE-754 Double 精度\nLine 12: 桶内滚动 view_runs 与 layout_runs 增量为 0\nLine 13: 跨桶滚动当帧收敛零空白帧\nLine 14: TextOverlay 四层绘制：选区下 / 字形中 / 下划线与光标上\nLine 15: 单行搜索框支持 Return 提交状态回显\nLine 16: 流开关关闭时主循环进入 wait_ms=-1 零 CPU 休眠\nLine 17: 流开关开启时按 16ms 时间步进避免打字加速灌流\nLine 18: Replace 覆盖流仅保留字典序最新 (epoch, seq)\nLine 19: Append 追加流严格到达序合并并显式标记缺号\nLine 20: Cancel 立即丢弃旧世代待发载荷与迟到块\nLine 21: Epoch+ 切代重置流上下文\nLine 22: 按 \{primary}+K 打开命令面板（支持中文 IME 不断连过滤）\nLine 23: 按 \{primary}+M 或点击「菜单 ▾」体验嵌套子菜单与翻边\nLine 24: 按 \{primary}+Shift+T 或系统深浅色切换零布局热换 Theme\nLine 25: 鼠标悬停文本框自动切 IBeam，移出恢复 Arrow\nLine 26: 组合态期间触控板上下滚动，候选窗实时跟随\nLine 27: 点击候选窗选词或按空格提交，零重复派发\nLine 28: 在这里继续输入中文、英文与 Emoji ✨"
}

///|
/// The workbench's reactive state, owned by the root scope of its window.
priv struct State {
  ui : @widgets.Ui
  /// The fused titlebar’s height and traffic-light inset.
  bar : @signal.Signal[(Float, Float)]
  dark : @signal.Signal[Bool]
  total_rows : Int32
  vl_active : @signal.Signal[Int32]
  vl_selected : @signal.Signal[Int32]
  jump_row : @signal.Signal[Int32]
  var_vl_mode : @signal.Signal[Bool]
  var_vl_total : @signal.Signal[Int32]
  var_vl_head_id : @signal.Signal[Int64]
  var_vl_window : @signal.Signal[(Int32, Int32)]
  var_vl_edit_log : @signal.Signal[@engine.VarListEditLog]
  var_vl_anchor : @signal.Signal[@engine.VarListAnchorMode]
  var_vl_active : @signal.Signal[Int32]
  var_list : Ref[@signal.VarListHandle?]
  surface_demo_mode : @signal.Signal[Bool]
  surface_shared_ref : @signal.Signal[@engine.SurfaceRef]
  surface_priv_ref : @signal.Signal[@engine.SurfaceRef]
  surface_playing : @signal.Signal[Bool]
  surface_fit : @signal.Signal[@engine.SurfaceFit]
  surface_translucent : @signal.Signal[Bool]
  surface_shared_size : @signal.Signal[(Int32, Int32)]
  surface_resize_gen : @signal.Signal[Int32]
  surface_destroy_gen : @signal.Signal[Int32]
  surface_recreate_gen : @signal.Signal[Int32]
  search : @signal.TextBuffer
  last_search : @signal.Signal[String]
  editor : @widgets.CodeEditor
  palette : @signal.Signal[@widgets.CommandPaletteModel]
  menu : @signal.Signal[@widgets.MenuModel]
  last_command : @signal.Signal[UInt32]
  streams_on : @signal.Signal[Bool]
  replace_status : @signal.Signal[String]
  replace_count : @signal.Signal[Int32]
  append_log : @signal.Signal[String]
  append_epoch : @signal.Signal[UInt64]
  append_batches : @signal.Signal[Int32]
  append_total_chars : @signal.Signal[Int32]
  append_saw_gap : @signal.Signal[Bool]
  peer2_gen : @signal.Signal[Int32]
  inspector_gen : @signal.Signal[Int32]
  menu_rev : Ref[UInt64]
  /// The editor's focusable text node, absent while the editor is not mounted.
  editor_field : Ref[@engine.StableId]
}

///|
/// The shared workbench on a `RuntimeHost`: a 100,000-row list, a variable-height list, a
/// multiline IME editor, a search field, a command palette, a nested menu, background streams
/// and a GPU surface demo. Every host (macOS, Windows, the Web and the probes) runs this one
/// app; a host adds windows, native chrome and its ports.
struct Workbench {
  host : @runtime_abi.RuntimeHost
  ext : @signal.WorkbenchExt
  work : @signal_work.FrameWork
  primary_mod : UInt32
  unified_titlebar : Bool
  mut initial_bar : (Float, Float)
  initial_surface : @engine.SurfaceRef
  start_var_vl : Bool
  start_surface_demo : Bool
  mut state : State?
  mut replace_stream : @signal_work.ReplaceStream?
  mut append_stream : @signal_work.AppendStream?
  mut sim_epoch : UInt64
  mut sim_replace_seq : UInt64
  mut sim_append_seq : UInt64
  mut sim_next_ns : UInt64
  stream_clock : (() -> UInt64)?
}

///|
/// A workbench ready for a window: the first step mounts it. `width` and `height` are the
/// window in points; `titlebar_h` and `safe_left` the fused titlebar a host reports, which
/// `unified_titlebar = false` replaces with a plain 36 pt bar. `host_caps` are the extended
/// capabilities the window draws, `clock` the frame time springs run on (the driver's frame
/// clock by default). `surface` is a host-owned surface the GPU demo shows until the host sets
/// its own; `var_vl` and `surface_demo` start the window in those modes, `dark` in that theme until
/// the window reports its appearance. With `stream_clock` the background streams run on it.
pub fn Workbench::load(
  platform~ : String,
  width~ : Float = 1080.0,
  height~ : Float = 700.0,
  titlebar_h~ : Float = 32.0,
  safe_left~ : Float = 78.0,
  unified_titlebar~ : Bool = true,
  primary_mod~ : UInt32 = @engine.mod_meta,
  host_caps~ : UInt32 = 0U,
  clock? : () -> UInt64,
  icon_port? : &@engine.IconPort,
  surface~ : @engine.SurfaceRef = @engine.SurfaceRef::invalid(),
  var_vl~ : Bool = false,
  surface_demo~ : Bool = false,
  stream_clock? : () -> UInt64,
  dark~ : Bool = true,
) -> Workbench raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=width,
    viewport_h=height,
  )
  driver.set_primary_mod(primary_mod)
  // The host's first `AppearanceChanged` that differs from `dark` switches the theme.
  driver.push_appearance(dark)
  let ext = @signal.WorkbenchExt::new(driver, host_caps~, clock?, icon_port?)
  guard ext.install() else { fail("workbench: extension refused") }
  guard @signal_work.FrameWork::install(driver) is Some(work) else {
    fail("workbench: frame work refused")
  }
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version~, platform~, mount_root=(
      d,
      owner,
      key,
      layout,
    ) => d.mount_layered_root_in(owner, key, layout~)),
  )
  let wb : Workbench = {
    host,
    ext,
    work,
    primary_mod,
    unified_titlebar,
    initial_bar: (titlebar_h, safe_left),
    initial_surface: surface,
    start_var_vl: var_vl,
    start_surface_demo: surface_demo,
    state: None,
    replace_stream: None,
    append_stream: None,
    sim_epoch: 1UL,
    sim_replace_seq: 0UL,
    sim_append_seq: 0UL,
    sim_next_ns: 0UL,
    stream_clock,
  }
  let rc = host.load_static(wb)
  guard rc == 0 else { fail("workbench: load failed with \{rc}") }
  wb
}

///|
pub fn Workbench::host(self : Workbench) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn Workbench::driver(self : Workbench) -> @signal.SceneDriver {
  self.host.driver()
}

///|
pub fn Workbench::ext(self : Workbench) -> @signal.WorkbenchExt {
  self.ext
}

///|
/// The window's command queue, which owns the Replace (`wb_stream_replace_id`) and Append
/// (`wb_stream_append_id`) streams once mounted.
pub fn Workbench::work(self : Workbench) -> @signal_work.FrameWork {
  self.work
}

///|
fn Workbench::st(self : Workbench) -> State {
  self.state.unwrap()
}

///|
pub fn Workbench::mounted(self : Workbench) -> Bool {
  self.state is Some(_)
}

///|
pub fn Workbench::primary_mod(self : Workbench) -> UInt32 {
  self.primary_mod
}

///|
pub fn Workbench::dark(self : Workbench) -> Bool {
  self.st().dark.peek()
}

///|
pub fn Workbench::palette(self : Workbench) -> @widgets.Palette {
  if self.dark() {
    @widgets.Palette::dark()
  } else {
    @widgets.Palette::light()
  }
}

///|
pub fn Workbench::streams_on(self : Workbench) -> Bool {
  self.st().streams_on.peek()
}

///|
pub fn Workbench::last_command(self : Workbench) -> UInt32 {
  self.st().last_command.peek()
}

///|
pub fn Workbench::total_rows(self : Workbench) -> Int32 {
  self.st().total_rows
}

///|
/// The 100k list's keyboard cursor.
pub fn Workbench::vl_active(self : Workbench) -> Int32 {
  let s = self.st()
  @signal.normalize_list_cursor(s.vl_active.peek(), s.total_rows)
}

///|
pub fn Workbench::vl_selected(self : Workbench) -> Int32 {
  self.st().vl_selected.peek()
}

///|
/// The row the last jump command scrolled the 100k list to.
pub fn Workbench::jump_row(self : Workbench) -> Int32 {
  self.st().jump_row.peek()
}

///|
pub fn Workbench::palette_open(self : Workbench) -> Bool {
  self.st().palette.peek().open
}

///|
pub fn Workbench::menu_open(self : Workbench) -> Bool {
  self.st().menu.peek().is_open()
}

///|
pub fn Workbench::palette_model(
  self : Workbench,
) -> @widgets.CommandPaletteModel {
  self.st().palette.peek()
}

///|
pub fn Workbench::menu_model(self : Workbench) -> @widgets.MenuModel {
  self.st().menu.peek()
}

///|
pub fn Workbench::editor(self : Workbench) -> @widgets.CodeEditor {
  self.st().editor
}

///|
pub fn Workbench::editor_text(self : Workbench) -> String {
  self.st().editor.buffer().display()
}

///|
pub fn Workbench::search_text(self : Workbench) -> String {
  self.st().search.display()
}

///|
pub fn Workbench::last_search(self : Workbench) -> String {
  self.st().last_search.peek()
}

///|
/// Whether keyboard focus is in the editor.
pub fn Workbench::editor_focused(self : Workbench) -> Bool {
  let scene = self.driver().scene()
  let fid = scene.focused_id()
  fid.is_present() && fid == self.editor_field_id()
}

///|
/// The `DiscardIme` requests this window has sent its host since the last call, driver- and
/// buffer-initiated alike. A host turn routes the driver's actions (`dispatch_pending`); this
/// runs that routing for a host that drives frames itself, and drops the other platform actions.
pub fn Workbench::take_ime_discards(self : Workbench) -> Int32 {
  self.host.dispatch_pending() |> ignore
  let mut n = 0
  for a in self.host.take_platform_actions() {
    if a is DiscardIme(_) {
      n = n + 1
    }
  }
  n
}

///|
/// The editor's focusable text node.
pub fn Workbench::editor_field_id(self : Workbench) -> @engine.StableId {
  self.st().editor_field.val
}

///|
fn Workbench::search_focused(self : Workbench) -> Bool {
  let scene = self.driver().scene()
  let id = scene.focused_id()
  id.is_present() && id == scene.find_by_key(wb_search_key)
}

///|
pub fn Workbench::can_undo(self : Workbench) -> Bool {
  if self.search_focused() {
    self.st().search.can_undo()
  } else {
    self.editor_focused() && self.st().editor.can_undo()
  }
}

///|
pub fn Workbench::can_redo(self : Workbench) -> Bool {
  if self.search_focused() {
    self.st().search.can_redo()
  } else {
    self.editor_focused() && self.st().editor.can_redo()
  }
}

///|
pub fn Workbench::replace_status(self : Workbench) -> String {
  self.st().replace_status.peek()
}

///|
pub fn Workbench::replace_count(self : Workbench) -> Int32 {
  self.st().replace_count.peek()
}

///|
pub fn Workbench::append_log(self : Workbench) -> String {
  self.st().append_log.peek()
}

///|
pub fn Workbench::append_saw_gap(self : Workbench) -> Bool {
  self.st().append_saw_gap.peek()
}

///|
pub fn Workbench::append_batches(self : Workbench) -> Int32 {
  self.st().append_batches.peek()
}

///|
pub fn Workbench::var_vl_mode(self : Workbench) -> Bool {
  self.st().var_vl_mode.peek()
}

///|
pub fn Workbench::var_vl_total(self : Workbench) -> Int32 {
  self.st().var_vl_total.peek()
}

///|
pub fn Workbench::var_vl_active(self : Workbench) -> Int32 {
  self.st().var_vl_active.peek()
}

///|
/// The mounted variable-height list, `None` outside its mode.
pub fn Workbench::var_list(self : Workbench) -> @signal.VarListHandle? {
  self.st().var_list.val
}

///|
pub fn Workbench::surface_demo_mode(self : Workbench) -> Bool {
  self.st().surface_demo_mode.peek()
}

///|
pub fn Workbench::surface_playing(self : Workbench) -> Bool {
  self.st().surface_playing.peek()
}

///|
/// The size the host should give the shared surface, and the counters of the demo's resize,
/// destroy and recreate requests: a host reacts to each change once.
pub fn Workbench::surface_requests(
  self : Workbench,
) -> ((Int32, Int32), Int32, Int32, Int32) {
  let s = self.st()
  (
    s.surface_shared_size.peek(),
    s.surface_resize_gen.peek(),
    s.surface_destroy_gen.peek(),
    s.surface_recreate_gen.peek(),
  )
}

///|
pub fn Workbench::surface_refs(
  self : Workbench,
) -> (@engine.SurfaceRef, @engine.SurfaceRef) {
  let s = self.st()
  (s.surface_shared_ref.peek(), s.surface_priv_ref.peek())
}

///|
/// Shows the host's surfaces in the GPU demo. Runs as app code at a turn boundary.
pub fn Workbench::set_surface_refs(
  self : Workbench,
  shared : @engine.SurfaceRef,
  private : @engine.SurfaceRef,
) -> Unit {
  let s = self.st()
  self
  .driver()
  .invoke_app(() => {
    s.surface_shared_ref.set(shared)
    s.surface_priv_ref.set(private)
  })
}

///|
/// Shows a host status line, such as a file dialog's result, in the Replace stream's slot.
pub fn Workbench::show_status(self : Workbench, status : String) -> Unit {
  guard self.state is Some(s) else { return }
  self.driver().invoke_app(() => s.replace_status.set(status))
}

///|
/// Adopts the fused titlebar a host reports: its height and the traffic-light inset. Before the
/// mount it sets the bar the workbench mounts with.
pub fn Workbench::set_titlebar(
  self : Workbench,
  height : Float,
  safe_left : Float,
) -> Unit {
  guard self.state is Some(s) else {
    self.initial_bar = (height, safe_left)
    return
  }
  self
  .driver()
  .invoke_app(() => s.bar.set_if_changed((height, safe_left)) |> ignore)
}

///|
/// Bumped by `Shift+Cmd+P` and the View menu: the host opens or closes the second peer.
pub fn Workbench::peer2_requests(self : Workbench) -> Int32 {
  self.st().peer2_gen.peek()
}

///|
/// Bumped by `Alt+Cmd+I`: the host opens or closes the Inspector panel.
pub fn Workbench::inspector_requests(self : Workbench) -> Int32 {
  self.st().inspector_gen.peek()
}

///|
/// The titlebar's height in points: the host's fused bar, at least 32 pt, or a plain 36 pt bar.
pub fn Workbench::titlebar_h(self : Workbench) -> Float {
  titlebar_h_of(self.unified_titlebar, self.st().bar.peek().0)
}

///|
fn titlebar_h_of(unified : Bool, h : Float) -> Float {
  if unified {
    wb_max_f(32.0, h)
  } else {
    36.0
  }
}

///|
/// Runs a command of the palette, the menus or a shortcut, as app code of this window.
pub fn Workbench::run_command(self : Workbench, cmd : UInt32) -> Unit {
  self.driver().invoke_app(() => self.execute(cmd))
}

///|
/// The native menu bar for revision `rev`, its checks and enabled states as they are now.
pub fn Workbench::menu_bar(
  self : Workbench,
  rev : UInt64,
  peer2_open~ : Bool = false,
) -> @menu_codec.MenuSnapshot {
  wb_native_menu_bar(
    rev,
    self.dark(),
    can_undo=self.can_undo(),
    can_redo=self.can_redo(),
    var_vl_mode=self.var_vl_mode(),
    surface_demo_mode=self.surface_demo_mode(),
    peer2_open~,
  )
}

///|
/// A native menu command of this window: edit commands go to the focused field, workbench
/// commands run here. `false` for one the host handles (files, windows).
pub fn Workbench::menu_command(self : Workbench, item : UInt32) -> Bool {
  let d = self.driver()
  let m = self.primary_mod
  let chord = (c : Char) => {
    d.push_key(@signal.KeyInput::chord(m, c)) |> ignore
    true
  }
  if item == wb_menu_cmd_undo {
    self.run_command(wb_cmd_undo)
    true
  } else if item == wb_menu_cmd_redo {
    self.run_command(wb_cmd_redo)
    true
  } else if item == wb_menu_cmd_cut {
    chord('x')
  } else if item == wb_menu_cmd_copy {
    chord('c')
  } else if item == wb_menu_cmd_paste {
    chord('v')
  } else if item == wb_menu_cmd_select_all {
    chord('a')
  } else if item == wb_menu_cmd_toggle_peer2 {
    self.driver().invoke_app(() => self.st().peer2_gen.update(n => n + 1))
    true
  } else if item >= wb_cmd_open_palette && item <= wb_cmd_toggle_surface_demo {
    self.run_command(item)
    true
  } else {
    false
  }
}

///|
fn Workbench::jump_to_row(self : Workbench, row : Int32) -> Unit {
  let s = self.st()
  let clamped = if s.total_rows <= 0 {
    0
  } else {
    row.clamp(min=0, max=s.total_rows - 1)
  }
  s.vl_active.set(clamped)
  s.vl_selected.set(clamped)
  s.jump_row.set(clamped)
  self.work.scroll_to(
    self.driver().root_scope(),
    wb_vl_key,
    clamped.to_double() * wb_row_h_pt,
    _ => (),
  )
  |> ignore
}

///|
fn Workbench::execute(self : Workbench, cmd : UInt32) -> Unit {
  let s = self.st()
  s.last_command.set(cmd)
  if cmd == wb_cmd_open_palette {
    s.menu.set(@widgets.MenuModel::closed())
    let (next, _) = @widgets.command_palette_update(
      s.palette.peek(),
      Open,
      wb_commands_with_shortcuts(self.shortcuts()),
      "",
    )
    s.palette.set(next)
  } else if cmd == wb_cmd_toggle_theme {
    s.dark.set(!s.dark.peek())
  } else if cmd == wb_cmd_toggle_menu {
    if s.menu.peek().is_open() {
      s.menu.set(@widgets.MenuModel::closed())
    } else {
      s.palette.set(@widgets.CommandPaletteModel::closed())
      let (next, _) = @widgets.menu_update(
        s.menu.peek(),
        Open(wb_menu_root_id),
        self.menu_items(),
      )
      s.menu.set(next)
    }
  } else if cmd == wb_cmd_toggle_streams {
    s.streams_on.set(!s.streams_on.peek())
    self.sim_next_ns = 0UL
  } else if cmd == wb_cmd_cancel_stream {
    if self.append_stream is Some(a) {
      a.cancel(self.sim_epoch)
    }
    if self.replace_stream is Some(r) {
      r.cancel(self.sim_epoch)
    }
    self.next_epoch()
  } else if cmd == wb_cmd_next_epoch {
    self.next_epoch()
  } else if cmd == wb_cmd_jump_top {
    self.jump_to_row(0)
  } else if cmd == wb_cmd_jump_mid {
    self.jump_to_row(50_000)
  } else if cmd == wb_cmd_jump_bot {
    self.jump_to_row(s.total_rows - 1)
  } else if cmd == wb_cmd_clear_search {
    self.driver().reload_text(s.search, "") |> ignore
    s.last_search.set("")
  } else if cmd == wb_cmd_undo {
    if self.search_focused() {
      s.search.undo() |> ignore
    } else {
      s.editor.undo() |> ignore
    }
  } else if cmd == wb_cmd_redo {
    if self.search_focused() {
      s.search.redo() |> ignore
    } else {
      s.editor.redo() |> ignore
    }
  } else if cmd == wb_cmd_toggle_var_vl {
    s.var_vl_mode.set(!s.var_vl_mode.peek())
  } else if cmd == wb_cmd_toggle_surface_demo {
    s.surface_demo_mode.set(!s.surface_demo_mode.peek())
  }
}

///|
fn Workbench::shortcuts(self : Workbench) -> Array[WbShortcut] {
  wb_shortcuts_for_mod(self.primary_mod)
}

///|
fn Workbench::menu_items(
  self : Workbench,
) -> (UInt64) -> Array[@widgets.MenuItem] {
  let shortcuts = self.shortcuts()
  id => wb_menu_with_shortcuts(id, shortcuts)
}

///|
/// Applies one Append batch to the stream card, the log keeping its last 480 code units.
fn State::append(self : State, batch : @signal_work.AppendBatch) -> Unit {
  let base = if batch.reset || self.append_batches.peek() == 0 {
    ""
  } else {
    self.append_log.peek()
  }
  self.append_log.set(wb_trim_log_tail(base + batch.text, 480))
  self.append_total_chars.set(
    if batch.reset {
      batch.text.length()
    } else {
      self.append_total_chars.peek() + batch.text.length()
    },
  )
  self.append_epoch.set(batch.epoch)
  self.append_batches.update(n => n + 1)
  if batch.missing_before {
    self.append_saw_gap.set(true)
  }
}

///|
/// Feeds the background streams while they run: every 16 ms (at most four batches behind) 50
/// Replace ticks, all but the newest dropped by the gate, and 4 Append tokens. A frame task runs
/// it on the host's stream clock, so it pauses while the window is hidden.
fn Workbench::pump_streams(self : Workbench, now_ns : UInt64) -> Unit {
  let interval : UInt64 = 16_000_000UL
  if self.sim_next_ns == 0UL {
    self.sim_next_ns = now_ns
  }
  guard now_ns >= self.sim_next_ns else { return }
  let behind = (now_ns - self.sim_next_ns) / interval + 1UL
  let batches = if behind > 4UL { 4UL } else { behind }
  self.sim_next_ns = now_ns + interval
  for _ in 0UL..<batches {
    for _ in 0..<50 {
      self.sim_replace_seq = self.sim_replace_seq + 1UL
      if self.replace_stream is Some(r) {
        // `post` is one-based: the gate sees `sim_replace_seq`, as Elm's did.
        r.post(
          self.sim_epoch,
          self.sim_replace_seq + 1UL,
          "e\{self.sim_epoch} seq=\{self.sim_replace_seq}",
        )
        |> ignore
      }
    }
    for _ in 0..<4 {
      if self.append_stream is Some(a) {
        a.post(
          self.sim_epoch,
          self.sim_append_seq + 1UL,
          "[\{self.sim_epoch}:\{self.sim_append_seq}] ",
        )
        |> ignore
      }
      self.sim_append_seq = self.sim_append_seq + 1UL
    }
  }
}

///|
fn Workbench::next_epoch(self : Workbench) -> Unit {
  self.sim_epoch = self.sim_epoch + 1UL
  self.sim_replace_seq = 0UL
  self.sim_append_seq = 0UL
}

///|
/// The persistence hooks: theme and the 100k list's cursor and selection, never live input
/// state or IME text. The payload is `dark;active;selected`.
pub fn Workbench::persist_hooks(
  self : Workbench,
) -> @signal_persist.PersistHooks {
  {
    version: 1,
    persist: () => {
      let s = self.st()
      let d = if s.dark.peek() { 1 } else { 0 }
      "\{d};\{s.vl_active.peek()};\{s.vl_selected.peek()}"
    },
    restore: payload => {
      let s = self.st()
      let parts = payload.split(";").map(v => v.to_owned()).to_array()
      guard parts.length() == 3 else { return false }
      match
        (
          wb_parse_i32_simple(parts[0]),
          wb_parse_i32_simple(parts[1]),
          wb_parse_i32_simple(parts[2]),
        ) {
        (Some(d), Some(act), Some(sel)) => {
          let hi = s.total_rows - 1
          s.dark.set(d != 0)
          s.vl_active.set(if hi < 0 { -1 } else { act.clamp(min=-1, max=hi) })
          s.vl_selected.set(if hi < 0 { -1 } else { sel.clamp(min=-1, max=hi) })
          true
        }
        _ => false
      }
    },
  }
}

///|
/// Safe drag rectangles in flipped points: the accepted drag spacer clipped by the traffic
/// lights (`safe_left`), the interactive titlebar buttons and 4 pt window edges, and none while
/// the palette or the menu is open, so AppKit never takes an overlay's press.
pub fn Workbench::drag_rects(self : Workbench) -> Array[@nb.Rect] {
  guard self.state is Some(s) else { return [] }
  let (bar_h0, safe_left) = s.bar.peek()
  if !self.unified_titlebar ||
    bar_h0 <= 0.0 ||
    s.palette.peek().open ||
    s.menu.peek().is_open() {
    return []
  }
  let scene = self.driver().scene()
  let spacer = scene.find_by_key(wb_drag_spacer_key)
  guard spacer.is_present() else { return [] }
  guard scene.abs_rect(spacer) is Some(r) else { return [] }
  let (win_w, _) = self.driver().viewport()
  let bar_h = titlebar_h_of(true, bar_h0)
  let x0 = wb_max_f(r.x, wb_max_f(4.0, safe_left))
  let y0 = wb_max_f(r.y, 4.0)
  let x1 = wb_min_f(r.x + r.w, win_w - 4.0)
  let y1 = wb_min_f(r.y + r.h, bar_h)
  if x1 > x0 && y1 > y0 {
    [@nb.Rect::new(x0, y0, x1 - x0, y1 - y0)]
  } else {
    []
  }
}

///|
impl @runtime_abi.BundlePort for Workbench with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Workbench with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  self.build(root.scope(), root)
  0
}

///|
impl @runtime_abi.BundlePort for Workbench with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Workbench with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for Workbench with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Workbench with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Workbench with fn close(_) {
  0
}
