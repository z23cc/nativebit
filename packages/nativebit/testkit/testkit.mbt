///|
/// A role an app author looks for, matched against the accessibility role a screen reader sees,
/// without the state that role carries.
#derive(Debug)
pub(all) enum Role {
  Button
  TextField
  TextArea
  CheckBox
  Switch
  RadioButton
  Link
  List
  Row
  Cell
  TreeItem
  StaticText
  Dialog
  ModalDialog
  Tab
  TabList
  TabPanel
  Menu
  MenuItem
  Slider
  ComboBox
  ListBox
  ListOption
  Heading
  Image
  Status
  Toolbar
  ToggleButton
  Disclosure
  ProgressBar
  SpinButton
  Separator
}

///|
/// What a step or a read looks for: a test name, a text, a role with a label, or a match inside
/// another match. A `Role` with an empty label matches any label.
#derive(Debug)
pub(all) enum Selector {
  Name(String)
  Text(String)
  Role(Role, String)
  Within(Selector, Selector)
}

///|
/// Work the frames so far did, in counts that are the same on every machine, so a test can take the
/// difference of two readings and assert on it.
#derive(Eq, Debug)
pub(all) struct Work {
  frames : Int32
  layout_computed : UInt64
  layout_reused : UInt64
  nodes : Int32
  packets : Int32
}

///|
pub fn Work::diff(self : Work, earlier : Work) -> Work {
  {
    ..self,
    frames: self.frames - earlier.frames,
    layout_computed: self.layout_computed - earlier.layout_computed,
    layout_reused: self.layout_reused - earlier.layout_reused,
    packets: self.packets - earlier.packets,
  }
}

///|
struct DialogFake {
  mut next_id : UInt64
  requests : Array[String]
  mut pending : UInt64
}

///|
impl @host.DialogPort for DialogFake with fn begin_file_dialog(
  self,
  _window,
  kind,
  spec,
) {
  self.next_id = self.next_id + 1UL
  let id = self.next_id
  let _ = kind
  self.requests.push(spec.title)
  self.pending = id
  Ok(id)
}

///|
impl @host.DialogPort for DialogFake with fn cancel_file_dialog(self, id) {
  if self.pending == id {
    self.pending = 0UL
    true
  } else {
    false
  }
}

///|
/// One app opened in memory: it owns its driver, its manual clock and its fakes, and `close`
/// disposes the scopes it was built in.
pub struct App {
  driver : @signal.SceneDriver
  ui : @widgets.Ui
  root : @signal.NodeHandle
  scope : @signal.Scope
  ext : @signal.WorkbenchExt
  dialogs : DialogFake
  mut now_ms : UInt64
  mut width : Float
  mut height : Float
  scale : Float
  mut clip : String
  mut closed : Bool
  owned : Bool
}

///|
fn make_app(
  driver : @signal.SceneDriver,
  ui : @widgets.Ui,
  root : @signal.NodeHandle,
  scope : @signal.Scope,
  ext : @signal.WorkbenchExt,
  width : Float,
  height : Float,
  scale : Float,
  owned : Bool,
) -> App {
  driver.graph().on_fault(Some(fault => stop(driver, fault)))
  {
    driver,
    ui,
    root,
    scope,
    ext,
    dialogs: { next_id: 0UL, requests: [], pending: 0UL, },
    now_ms: 0UL,
    width,
    height,
    scale,
    clip: "",
    closed: false,
    owned,
  }
}

///|
/// Opens `build` in a window in memory at the given size and scale, on a layered root with the
/// deterministic shaper, a manual clock and the workbench extension, and runs the first frames
/// before returning. From here on a mistake of the app (`docs/faults.md`) stops the test at the call
/// that made it.
pub fn open(
  build : (@widgets.Ui, @signal.Scope, @signal.NodeHandle) -> Unit,
  width~ : Float = 480.0,
  height~ : Float = 640.0,
  scale~ : Float = 1.0,
  dark~ : Bool = false,
  reduced_motion~ : Bool = false,
) -> App raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=width,
    viewport_h=height,
  )
  guard driver.mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(height)),
    )
    is Some(root) else {
    fail("testkit: could not mount the layered root")
  }
  let scope = root.scope()
  let palette = if dark {
    @widgets.Palette::dark()
  } else {
    @widgets.Palette::light()
  }
  let ui = @widgets.Ui::new(driver, scope, palette~)
  let ext = @signal.WorkbenchExt::new(driver)
  ext.install() |> ignore
  ext.set_reduced_motion(reduced_motion)
  let app = make_app(driver, ui, root, scope, ext, width, height, scale, true)
  app.bind_fakes()
  build(ui, scope, root)
  app.settle()
  app
}

///|
/// Wraps an app a host already mounted, such as the counter or the image demo, at the driver's
/// viewport size unless a size is given, with the same clipboard and dialog fakes `open` installs.
pub fn App::from_driver(
  driver : @signal.SceneDriver,
  width? : Float,
  height? : Float,
) -> App raise {
  guard driver.root() is Some(root) else {
    fail("testkit: the app has no mounted root")
  }
  let scope = root.scope()
  let ui = @widgets.Ui::new(driver, scope)
  let ext = @signal.WorkbenchExt::new(driver)
  ext.install() |> ignore
  let (vw, vh) = driver.viewport()
  let app = make_app(
    driver,
    ui,
    root,
    scope,
    ext,
    width.unwrap_or(vw),
    height.unwrap_or(vh),
    1.0,
    false,
  )
  app.bind_fakes()
  app.settle()
  app
}

///|
/// Gives the app the kit's clipboard and file-dialog fakes, so reads and dialog answers work the
/// same however the app was opened.
fn App::bind_fakes(self : App) -> Unit {
  self.driver.bind_window(1U, dialogs=self.dialogs) |> ignore
  self.driver.set_clipboard_writer(
    Some((text, done) => {
      self.clip = text
      done(@signal.Done)
    }),
  )
}

///|
/// Disposes the scopes the app was built in; an app from `from_driver` keeps its host's scopes and
/// drops only the kit's state.
pub fn App::close(self : App) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if self.owned {
    self.scope.dispose()
  }
}

///|
pub fn App::driver(self : App) -> @signal.SceneDriver {
  self.driver
}

///|
fn App::frame_once(self : App) -> Bool raise {
  self.now_ms = self.now_ms + 16UL
  self.driver.set_frame_time(self.now_ms)
  let outcome = self.driver.frame_ext(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=self.width,
    viewport_h=self.height,
    scale=self.scale,
  )
  guard outcome is (Staged(_) | Unchanged) else {
    fail("testkit: a frame did not settle")
  }
  outcome is Unchanged
}

///|
/// Runs frames at 16 ms of clock each until the app is quiet, giving up after 100 frames only when
/// input or a frame is still owed, so an endless animation ends the step instead of failing it.
fn App::settle(self : App) -> Unit raise {
  for _ in 0..<100 {
    let unchanged = self.frame_once()
    if unchanged && self.driver.pending_input() == 0 {
      return
    }
  }
  if self.driver.pending_input() > 0 || self.driver.needs_frame() {
    fail("testkit: the app did not go quiet in 100 frames")
  }
}

///|
/// The accessibility tree of the last accepted frame, decoded from the packet; this is the only
/// thing finds and reads look at.
fn App::snapshot(self : App) -> Array[@host.DecodedNbaxNode] raise {
  for _ in 0..<10 {
    if self.driver.encode_ax_packet_v7(1U) is Some(bytes) {
      guard @host.decode_nbax_v7(bytes) is Ok(packet) else {
        fail("testkit: could not read the screen")
      }
      return packet.nodes
    }
    self.frame_once() |> ignore
  }
  fail("testkit: the app has no accepted frame to read")
}

///|
fn role_matches(kind : Role, role : @host.AxRole) -> Bool {
  match (kind, role) {
    (Button, Button | CurrentButton(_))
    | (TextField, TextField)
    | (TextArea, TextArea)
    | (CheckBox, CheckBox(_) | MixedCheckBox)
    | (Switch, Switch(_))
    | (RadioButton, RadioButton(_))
    | (Link, Link | CurrentLink(_))
    | (List, List)
    | (StaticText, StaticText | CurrentText(_))
    | (Dialog, Dialog)
    | (ModalDialog, ModalDialog)
    | (Tab, Tab(_) | CurrentTab(_, _))
    | (Menu, Menu)
    | (MenuItem, MenuItem)
    | (Slider, Slider)
    | (ComboBox, ComboBox(_))
    | (Heading, Heading)
    | (Image, Image)
    | (Status, Status)
    | (ToggleButton, ToggleButton(_))
    | (Disclosure, Disclosure(_))
    | (Row, Row)
    | (Cell, Cell(_))
    | (TreeItem, TreeItem(..))
    | (TabList, TabList)
    | (TabPanel, TabPanel)
    | (ListBox, ListBox)
    | (ListOption, ListOption(_, _) | CurrentOption(_, _, _))
    | (ProgressBar, ProgressBar)
    | (SpinButton, SpinButton)
    | (Toolbar, Toolbar)
    | (Separator, Separator) => true
    _ => false
  }
}

///|
fn App::is_descendant(
  self : App,
  nodes : Array[@host.DecodedNbaxNode],
  idx : Int32,
  ancestor : Int32,
) -> Bool {
  ignore(self)
  let mut cur = nodes[idx].parent_idx
  for _ in 0..<nodes.length() {
    if cur == ancestor {
      return true
    }
    if cur < 0 {
      return false
    }
    cur = nodes[cur].parent_idx
  }
  false
}

///|
fn index_of_packed(
  nodes : Array[@host.DecodedNbaxNode],
  packed : UInt64,
) -> Int32 {
  for i in 0..<nodes.length() {
    if nodes[i].packed_id == packed {
      return i
    }
  }
  -1
}

///|
fn App::matches(
  self : App,
  nodes : Array[@host.DecodedNbaxNode],
  sel : Selector,
) -> Array[@host.DecodedNbaxNode] {
  match sel {
    Name(name) =>
      nodes.filter(n => self.driver.test_name(n.packed_id) == Some(name))
    Text(text) => nodes.filter(n => n.label == text || n.inline_value == text)
    Role(kind, label) =>
      nodes.filter(n => {
        role_matches(kind, n.role) && (label.is_empty() || n.label == label)
      })
    Within(outer, inner) => {
      let outers = self.matches(nodes, outer)
      self
      .matches(nodes, inner)
      .filter(n => {
        let idx = index_of_packed(nodes, n.packed_id)
        outers.any(o => {
          self.is_descendant(nodes, idx, index_of_packed(nodes, o.packed_id))
        })
      })
    }
  }
}

///|
/// The texts on the screen, cut to about 2 KB, for failure messages.
fn App::screen_text(self : App) -> String {
  let nodes = self.snapshot() catch { _ => return "(unreadable screen)" }
  let sb = StringBuilder()
  for n in nodes {
    if !n.label.is_empty() && sb.to_string().length() < 2000 {
      sb.write_string("\"\{n.label}\", ")
    }
    if !n.inline_value.is_empty() && sb.to_string().length() < 2000 {
      sb.write_string("\"\{n.inline_value}\", ")
    }
  }
  sb.to_string()
}

///|
fn App::find(self : App, sel : Selector) -> @host.DecodedNbaxNode raise {
  let nodes = self.snapshot()
  let found = self.matches(nodes, sel)
  if found.length() == 1 {
    return found[0]
  }
  let what = match sel {
    Name(n) => "the name \"\{n}\""
    Text(t) => "the text \"\{t}\""
    Role(_, l) => "the labelled control \"\{l}\""
    Within(_, _) => "the nested match"
  }
  fail(
    "testkit: expected exactly one match for \{what}, found \{found.length()}. On screen: \{self.screen_text()}",
  )
}

///|
fn packed(id : @engine.StableId) -> UInt64 {
  (id.gen.to_uint64() << 32) | id.idx.to_uint64()
}

///|
/// Every node's parent in the scene, by packed id, from one walk of the accepted tree.
fn App::scene_parents(self : App) -> Map[UInt64, UInt64] {
  let scene = self.driver.scene()
  let parents : Map[UInt64, UInt64] = Map([])
  let stack = [scene.root_id()]
  while stack.length() > 0 {
    let id = stack.pop().unwrap()
    for child in scene.children_ids(id) {
      parents[packed(child)] = packed(id)
      stack.push(child)
    }
  }
  parents
}

///|
/// `start` and its ancestors in `parents`, nearest first.
fn chain(parents : Map[UInt64, UInt64], start : UInt64) -> Array[UInt64] {
  let out = [start]
  let mut cur = start
  while parents.get(cur) is Some(parent) {
    out.push(parent)
    cur = parent
  }
  out
}

///|
/// The point a pointer step acts on: the visible center of the match, after proving the accepted
/// frame's hit test there reaches the node, one of its descendants, or an ancestor that acts for
/// it.
fn App::point(self : App, sel : Selector) -> (Float, Float) raise {
  let node = self.find(sel)
  let r = node.rect
  let x1 = r.x.max(0.0)
  let y1 = r.y.max(0.0)
  let x2 = (r.x + r.w).min(self.width)
  let y2 = (r.y + r.h).min(self.height)
  guard x2 > x1 && y2 > y1 else {
    fail(
      "testkit: \"\{node.label}\" is outside the window. On screen: \{self.screen_text()}",
    )
  }
  let (x, y) = ((x1 + x2) / 2.0, (y1 + y2) / 2.0)
  let scene = self.driver.scene()
  let hit = scene.hit_test_accepted(x, y)
  guard hit.is_present() else {
    fail(
      "testkit: \"\{node.label}\" is scrolled out of view. On screen: \{self.screen_text()}",
    )
  }
  let hit_pk = packed(hit)
  let parents = self.scene_parents()
  let reached = chain(parents, hit_pk).contains(node.packed_id) ||
    chain(parents, node.packed_id).any(a => {
      a == hit_pk &&
      scene.action_ref({
        idx: (a & 0xFFFF_FFFFUL).to_uint().reinterpret_as_int(),
        gen: (a >> 32).to_uint(),
      })
      is Some(_)
    })
  guard reached else {
    let nodes = self.snapshot()
    let mut cover = ""
    for at in chain(parents, hit_pk) {
      for n in nodes {
        if n.packed_id == at && !n.label.is_empty() {
          cover = n.label
          break
        }
      }
      if !cover.is_empty() {
        break
      }
    }
    if cover.is_empty() {
      fail(
        "testkit: \"\{node.label}\" is covered by another control. On screen: \{self.screen_text()}",
      )
    } else {
      fail(
        "testkit: \"\{node.label}\" is covered by \"\{cover}\". On screen: \{self.screen_text()}",
      )
    }
  }
  (x, y)
}
