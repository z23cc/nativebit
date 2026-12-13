///|
priv struct Document {
  name : String
  lines : Array[String]
}

///|
priv enum CopyStatus {
  Idle
  Writing(UInt64)
  Finished(@element.CommandResult)
}

///|
fn CopyStatus::clear_result(self : CopyStatus) -> CopyStatus {
  if self is Finished(_) {
    Idle
  } else {
    self
  }
}

///|
#derive(Eq)
pub enum Page {
  File
  Matches
  Settings
  Recent
}

///|
pub struct State {
  priv desktop : Desktop?
  priv docs : Array[Document]
  priv workspace_key : UInt64
  priv current : Int32
  priv ticket : Int32
  priv batch : ImportBatch?
  priv tree : @base.TreeModel
  priv expanded : Bool
  priv split : @base.SplitPaneModel
  priv font : @base.SliderModel
  priv page : Page
  priv input : @base.TextInputModel
  priv query : String
  priv search : SearchJob?
  priv sort : SortJob?
  priv table_generation : UInt64
  priv grid : @base.DataGridModel
  priv rows : Array[Int32]
  priv cursor : Int32
  priv menu : @base.MenuModel
  priv at : (Float, Float)
  priv dark : Bool
  priv width : Float
  priv height : Float
  priv pending : Array[@element.AppCommand]
  priv last_id : UInt64
  priv copy_status : CopyStatus
  priv notice : String
}

///|
pub enum Msg {
  RequestFiles(DesktopRequest)
  RecentFiles(Array[(UInt64, String)])
  LocalBegin(Int32, Int32)
  LocalFailure(Int32, String)
  Begin(Int32, Int32)
  Loaded(Int32, String, String)
  Failed(Int32, String)
  Prefs(Bool, Float)
  Resize(Float, Float)
  Theme
  Split(@base.SplitPaneEvent)
  Font(@base.SliderEvent)
  Tree(@base.TreeEvent)
  Navigate(Page)
  NextFile
  Input(@base.TextInputEvent)
  Search
  CancelTask
  AdvanceSearch
  CancelSearch
  AdvanceSort
  CancelSort
  AdvanceImport
  CancelImport
  Clear
  Table(@base.DataGridEvent)
  Edge(Bool)
  Context(Int32, Float, Float)
  Menu(@base.MenuEvent)
  Copy
  Ack(UInt64, @element.CommandResult)
}

///|
pub fn begin_import(ticket : Int32, count : Int32) -> Msg {
  Begin(ticket, count)
}

///|
pub fn import_file(ticket : Int32, name : String, content : String) -> Msg {
  Loaded(ticket, name, content)
}

///|
pub fn import_error(ticket : Int32, reason : String) -> Msg {
  Failed(ticket, reason)
}

///|
pub fn preferences(dark : Bool, width : Float) -> Msg {
  Prefs(dark, width)
}

///|
pub fn is_dark(s : State) -> Bool {
  s.dark
}

///|
pub fn sidebar_width(s : State) -> Float {
  s.split.size_pt
}

///|
fn viewport(w : Int32, h : Int32, scale : Float) -> Msg {
  let ratio = if scale > 0.0 { scale } else { 1.0 }
  Resize(Float::from_int(w) / ratio, Float::from_int(h) / ratio)
}

///|
pub fn resize(state : State, w : Int32, h : Int32, scale : Float) -> Msg? {
  let event = viewport(w, h, scale)
  if event is Resize(x, y) && x == state.width && y == state.height {
    None
  } else {
    Some(event)
  }
}

///|
fn document(name : String, text : String) -> Document {
  let lines = text
    .split("\n")
    .map(line => line.trim_end(chars="\r").to_owned())
    .to_array()
  { name, lines, }
}

///|
/// An imported file has at most 120,000 lines. Source positions survive sorting,
/// duplicates and filtering, independently of names and display indices.
let stride : Int32 = 120001

///|
fn source(s : State, id : Int32) -> String {
  s.docs[id / stride].lines[id % stride]
}

///|
fn row_key(s : State, row : Int32) -> UInt64 {
  (s.rows[row] + 1).to_uint64()
}

///|
let table_key : UInt64 = 301UL

///|
let line_pitch : Double = 34.0

///|
/// A queued jump is resolved after layout. A later cursor move in the same batch
/// already requests its own reveal, so only keep the last scroll intent.
fn without_jump(s : State) -> Array[@element.AppCommand] {
  s.pending.filter(c => !(c.effect is ScrollTo(_, _)))
}

///|
fn reveal(s : State) -> State {
  let pending = without_jump(s)
  if s.rows.is_empty() {
    return { ..s, pending, }
  }
  let id = s.last_id + 1UL
  pending.push({
    id,
    effect: ScrollTo(
      @base.data_grid_list_key(table_key),
      s.cursor.to_double() * line_pitch,
    ),
  })
  { ..s, pending, last_id: id, }
}

///|
fn show(s : State, page : Page, current : Int32) -> State {
  let rows = match page {
    File =>
      Array::makei(s.docs[current].lines.length(), i => current * stride + i)
    Matches => return start_search(s, s.query)
    Settings | Recent => []
  }
  commit_rows(s, page, current, rows)
}

///|
fn commit_rows(
  s : State,
  page : Page,
  current : Int32,
  rows : Array[Int32],
) -> State {
  let key = if rows.is_empty() { None } else { Some((rows[0] + 1).to_uint64()) }
  let next = {
    ..s,
    current,
    page,
    rows,
    search: None,
    sort: None,
    copy_status: if s.search is Some(_) {
      s.copy_status
    } else {
      s.copy_status.clear_result()
    },
    table_generation: s.table_generation + 1UL,
    cursor: 0,
    grid: @base.DataGridModel::new(active_key=key, selected_key=key),
    menu: @base.MenuModel::closed(),
    notice: "",
  }
  if s.rows.is_empty() {
    next
  } else {
    reveal(next)
  }
}

///|
pub fn initial_state(width~ : Float = 1100.0, height~ : Float = 740.0) -> State {
  let sample = [
    "INFO    Connected to the local workspace", "INFO    Indexed 14 documents", "WARN    Background refresh delayed",
    "INFO    Snapshot saved", "ERROR   Sync timed out · retry scheduled", "INFO    Connection restored",
  ]
  let docs : Array[Document] = [
    {
      name: "session.log",
      lines: Array::makei(100000, i => sample[i % sample.length()]),
    },
    document(
      "build.log", "INFO    Reading cache\nWARN    Cache expired\nINFO    Build completed",
    ),
    document(
      "notes.txt", "Local workspace\nSearch across all open files.\nSettings changes apply to every file.",
    ),
  ]
  show(
    {
      docs,
      desktop: None,
      workspace_key: 0x4558504C00000000UL,
      current: 0,
      ticket: 0,
      batch: None,
      tree: @base.TreeModel::new(),
      expanded: true,
      split: @base.SplitPaneModel::new(232.0),
      font: @base.SliderModel::new(14.0),
      page: File,
      input: @base.TextInputModel::new(),
      query: "",
      search: None,
      sort: None,
      table_generation: 0x54424C0000000000UL,
      grid: @base.DataGridModel::new(),
      rows: [],
      cursor: 0,
      menu: @base.MenuModel::closed(),
      at: (0.0, 0.0),
      dark: false,
      width,
      height,
      pending: [],
      last_id: 0UL,
      copy_status: Idle,
      notice: "",
    },
    File,
    0,
  )
}

///|
pub fn with_error(s : State, reason : String) -> State {
  { ..s, batch: None, notice: reason, }
}

///|
fn replace_docs(s : State, docs : Array[Document]) -> State {
  show(
    {
      ..s,
      docs,
      desktop: match (s.desktop, s.batch) {
        (Some(d), Some(b)) if b.desktop => Some({ ..d, committed: s.ticket, })
        _ => s.desktop
      },
      // Row numbers and button keys recur across imports. Remount only when
      // committing a complete batch so a held press cannot cross workspaces.
      workspace_key: s.workspace_key + 1UL,
      batch: None,
      tree: @base.TreeModel::new(),
      expanded: true,
      input: @base.TextInputModel::new(),
      query: "",
      copy_status: Idle,
    },
    File,
    0,
  )
}

///|
/// Startup callers can queue splitting for the first frames. The synchronous
/// helper uses the same parser for callers that need a ready state.
pub fn with_files(
  s : State,
  files : Array[(String, String)],
  incremental~ : Bool = false,
) -> State {
  if files.is_empty() || files.length() > 8 {
    return with_error(s, "Choose 1 to 8 files")
  }
  let mut next = {
    ..s,
    batch: Some(import_batch(files.length(), [], files.copy())),
    search: None,
    sort: None,
    notice: "",
  }
  if incremental && files.fold(init=0, (n, f) => n + f.1.length()) >= 16384 {
    return next
  }
  while next.batch is Some(_) {
    next = advance_import(next)
  }
  next
}

///|
fn file_key(i : Int32) -> UInt64 {
  (i + 201).to_uint64()
}

///|
fn items(s : State) -> Array[@base.TreeItem] {
  let result = [
    @base.TreeItem::new(
      200UL,
      "Workspace",
      branch=if s.expanded { Expanded } else { Collapsed },
    ),
  ]
  for i, doc in s.docs {
    result.push(@base.TreeItem::new(file_key(i), doc.name, depth=1))
  }
  result
}

///|
fn menu_items(_id : UInt64) -> Array[@base.MenuItem] {
  [
    @base.menu_action(401UL, "Copy line", 1U),
    @base.menu_action(402UL, "Settings", 2U),
  ]
}

///|
fn compare_rows(
  s : State,
  order : @base.DataGridSort,
  a : Int32,
  b : Int32,
) -> Int32 {
  let cmp = match order.column {
    1UL => a % stride - b % stride
    2UL => s.docs[a / stride].name.lexical_compare(s.docs[b / stride].name)
    _ => source(s, a).lexical_compare(source(s, b))
  }
  if cmp == 0 {
    a - b
  } else if order.dir is Ascending {
    cmp
  } else {
    -cmp
  }
}

///|
fn update(s : State, msg : Msg) -> State {
  match msg {
    RequestFiles(action) => {
      guard s.desktop is Some(d) else { return s }
      let last = if d.request is Some((n, _)) {
        n.max(d.cleared)
      } else {
        d.cleared
      }
      let desktop = match action {
        Forget => { ..d, recent: [], cleared: last + 1, }
        _ => { ..d, request: Some((last + 1, action)), }
      }
      { ..s, desktop: Some(desktop), }
    }
    RecentFiles(recent) => {
      guard s.desktop is Some(d) else { return s }
      { ..s, desktop: Some({ ..d, recent, }), }
    }
    LocalBegin(ticket, count) => begin_local_import(s, ticket, count)
    LocalFailure(ticket, reason) => {
      guard ticket > s.ticket else { return s }
      with_error({ ..s, ticket, search: None, sort: None, }, reason)
    }
    Begin(ticket, count) => start_import(s, ticket, count, desktop=false)
    Loaded(ticket, name, text) => receive_file(s, ticket, name, text)
    AdvanceImport => advance_import(s)
    CancelImport =>
      if s.batch is Some(_) {
        with_error(s, "Import cancelled.")
      } else {
        s
      }
    Failed(ticket, reason) =>
      if accepts_import(s, ticket) {
        with_error(s, reason)
      } else {
        s
      }
    Prefs(dark, w) =>
      if w >= 164.0 && w <= 360.0 {
        { ..s, dark, split: @base.SplitPaneModel::new(w), }
      } else {
        s
      }
    Resize(width, height) => { ..s, width, height, }
    Theme => { ..s, dark: !s.dark, }
    Split(event) => {
      let (split, _) = @base.split_pane_update(
        s.split,
        event,
        min_pt=164.0,
        max_pt=360.0,
      )
      { ..s, split, }
    }
    Font(event) => {
      let (font, _) = @base.slider_update(
        s.font,
        event,
        min=12.0,
        max=18.0,
        step=1.0,
      )
      { ..s, font, }
    }
    Tree(event) => {
      let (tree, outcome) = @base.tree_update(
        s.tree,
        event,
        items(s),
        file_key(s.current),
      )
      let next = { ..s, tree, }
      match outcome {
        Expand(_) => { ..next, expanded: true, }
        Collapse(_) => { ..next, expanded: false, }
        Selected(k) if k == 200UL => { ..next, expanded: !s.expanded, }
        Selected(k) => show(next, File, k.to_int() - 201)
        Idle => next
      }
    }
    NextFile =>
      show(
        { ..s, tree: @base.TreeModel::new(), },
        File,
        (s.current + 1) % s.docs.length(),
      )
    // The committed query still belongs to the old table during a scan.
    Navigate(Matches) if s.search is Some(_) => s
    Navigate(page) =>
      if s.page == page {
        { ..s, search: None, }
      } else {
        show(s, page, s.current)
      }
    Input(event) => {
      let (input, outcome) = @base.text_input_update(s.input, event)
      let next = { ..s, input, }
      if outcome is Submitted(_) {
        update(next, Search)
      } else {
        next
      }
    }
    Search =>
      if s.input.edit.has_marked() {
        s
      } else {
        start_search(s, s.input.edit.committed_text())
      }
    // The keymap belongs to the displayed frame. An earlier input in this
    // batch may already have replaced the task that Escape should cancel.
    CancelTask =>
      match (s.batch, s.search, s.sort) {
        (Some(batch), _, _) if batch.can_cancel() => update(s, CancelImport)
        (_, Some(_), _) => update(s, CancelSearch)
        (_, _, Some(_)) => update(s, CancelSort)
        _ => s
      }
    AdvanceSort => advance_sort(s)
    CancelSort =>
      if s.sort is Some(_) {
        { ..s, sort: None, notice: "Sort cancelled", }
      } else {
        s
      }
    AdvanceSearch => advance_search(s)
    CancelSearch =>
      if s.search is Some(_) {
        { ..s, search: None, notice: "Search cancelled", }
      } else {
        s
      }
    Clear =>
      if s.input.edit.has_marked() {
        s
      } else {
        show(
          { ..s, input: @base.TextInputModel::new(), query: "", },
          File,
          s.current,
        )
      }
    Edge(last) => {
      guard !s.rows.is_empty() else { return s }
      let pos = if last { s.rows.length() - 1 } else { 0 }
      reveal(update(s, Table(Activate(pos))))
    }
    Table(event) => {
      // Repeated header clicks reverse the pending order. All other input
      // acts on the committed table until the new order is ready.
      let current = if event is ToggleSort(_) && s.sort is Some(job) {
        { ..s.grid, sort: Some(job.order), }
      } else {
        s.grid
      }
      let (grid, outcome) = @base.data_grid_update(
        current,
        event,
        s.rows.length(),
        i => row_key(s, i),
      )
      match outcome {
        SortChanged(order) => start_sort(s, order)
        Activated(_, i) =>
          {
            ..s,
            grid,
            cursor: i,
            copy_status: s.copy_status.clear_result(),
            notice: "",
          }
        Idle =>
          match event {
            SetActive(i) if i >= 0 && i < s.rows.length() =>
              {
                ..s,
                grid: { ..grid, selected_key: grid.active_key, },
                cursor: i,
                pending: without_jump(s),
                copy_status: s.copy_status.clear_result(),
                notice: "",
              }
            _ => { ..s, grid, }
          }
      }
    }
    Context(row, x, y) => {
      guard row >= 0 && row < s.rows.length() else { return s }
      let next = update(s, Table(Activate(row)))
      update({ ..next, at: (x, y), }, Menu(Open(400UL)))
    }
    Menu(event) => {
      let (menu, outcome) = @base.menu_update(s.menu, event, menu_items)
      let next = { ..s, menu, }
      match outcome {
        Picked(1U) => update(next, Copy)
        Picked(2U) => update(next, Navigate(Settings))
        _ => next
      }
    }
    Copy => {
      guard s.grid.selected_key is Some(k) else { return s }
      let id = s.last_id + 1UL
      let pending = s.pending.copy()
      pending.push({ id, effect: Copy(source(s, k.to_int() - 1)), })
      { ..s, pending, last_id: id, copy_status: Writing(id), notice: "", }
    }
    Ack(id, result) => {
      let pending = s.pending.filter(c => c.id != id)
      if s.copy_status is Writing(active) && active == id {
        { ..s, pending, copy_status: Finished(result), }
      } else {
        { ..s, pending, }
      }
    }
  }
}

///|
pub fn commands() -> @element.CommandBindings[State, Msg] {
  {
    pending: s => s.pending,
    on_result: (id, result) => Ack(id, result),
    append: None,
  }
}

///|
/// Without a monotonic clock each task message processes one fixed unit.
pub fn explorer_app(now_ms? : () -> Double) -> @element.App[State, Msg] {
  let step = match now_ms {
    None => update
    Some(clock) => (s, msg) => timed_update(s, msg, clock)
  }
  {
    update: step,
    view,
    on_host: signal => {
      match signal {
        ViewportChanged(w, h, scale) => Some(viewport(w, h, scale))
        _ => None
      }
    },
  }
}
