///|
fn edit_both_for_close_test(studio : Studio) -> Studio {
  let studio = edit_save_draft(studio, "local draft\n")
  let studio = update(studio, NextBuffer)
  update(
    studio,
    Edit(
      save_test_other,
      Edit(@engine.TextEditState::new(text="other draft\n")),
    ),
  )
}

///|
async test "Studio closes a clean buffer after switching and assigns a fresh key on reopen" {
  with_save_fixture(studio => {
    let draft_path = "\{studio.root}/\{save_test_path}"
    let other_path = "\{studio.root}/\{save_test_other}"
    let studio = edit_save_draft(studio, "local draft\n")
    let clean_key = studio.documents[save_test_other].key
    let studio = update(studio, NextBuffer)
    assert_eq(studio.path, save_test_other)
    assert_eq(@fs.read_text(draft_path), "original\n")

    let studio = update(studio, CloseBuffer(save_test_other))
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)
    assert_true(studio.documents.get(save_test_other) is None)
    assert_eq(studio.path, save_test_path)
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")

    studio.activate(save_test_other)
    assert_eq(studio.path, save_test_other)
    assert_true(studio.documents[save_test_other].key != clean_key)
    assert_eq(studio.documents[save_test_other].buffer.text(), "unrelated\n")
    assert_eq(@fs.read_text(other_path), "unrelated\n")
    assert_eq(@fs.read_text(draft_path), "original\n")
  })
}

///|
async test "Studio requires a new close confirmation after an edit" {
  with_save_fixture(studio => {
    let path = "\{studio.root}/\{save_test_path}"
    let studio = edit_save_draft(studio, "first draft\n")
    let studio = update(studio, CloseBuffer(save_test_path))
    assert_eq(studio.pending_close, Some(save_test_path))
    assert_eq(studio.documents[save_test_path].buffer.text(), "first draft\n")
    assert_eq(@fs.read_text(path), "original\n")

    let studio = edit_save_draft(studio, "newer draft\n")
    assert_true(studio.pending_close is None)
    let studio = update(studio, SaveAndClose(save_test_path))
    let studio = update(studio, DiscardAndClose(save_test_path))
    assert_eq(studio.documents[save_test_path].buffer.text(), "newer draft\n")
    assert_true(studio.documents[save_test_path].dirty())
    assert_eq(@fs.read_text(path), "original\n")

    let studio = update(studio, CloseBuffer(save_test_path))
    assert_eq(studio.pending_close, Some(save_test_path))
    let studio = update(studio, DiscardAndClose(save_test_path))
    assert_true(studio.documents.get(save_test_path) is None)
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)
    assert_eq(studio.path, save_test_other)
    assert_eq(@fs.read_text(path), "original\n")
  })
}

///|
async test "Studio saves and discards separate drafts before approving window close" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let studio = update(studio, CloseWindow)
    guard studio.pending_close is Some(first) else {
      fail("expected the first dirty buffer to be reviewed")
    }
    assert_true(first == save_test_path || first == save_test_other)
    let second = if first == save_test_path {
      save_test_other
    } else {
      save_test_path
    }
    let first_file = "\{studio.root}/\{first}"
    let second_file = "\{studio.root}/\{second}"
    let first_draft = studio.documents[first].buffer.text()
    let second_draft = studio.documents[second].buffer.text()
    let second_disk = @fs.read_text(second_file)

    let studio = update(studio, DiscardAndClose(second))
    assert_eq(studio.pending_close, Some(first))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[second].dirty())
    assert_eq(studio.documents[second].buffer.text(), second_draft)

    let studio = update(studio, SaveAndClose(first))
    assert_true(studio.documents.get(first) is None)
    assert_eq(@fs.read_text(first_file), first_draft)
    assert_eq(studio.pending_close, Some(second))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[second].dirty())
    assert_eq(studio.documents[second].buffer.text(), second_draft)
    assert_eq(@fs.read_text(second_file), second_disk)

    let studio = update(studio, DiscardAndClose(second))
    assert_eq(studio.pending_close, Some(second))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[second].dirty())
    assert_eq(studio.documents[second].buffer.text(), second_draft)
    assert_eq(@fs.read_text(second_file), second_disk)

    let studio = update(studio, ReviewNext(second))
    let studio = update(studio, DiscardAndClose(second))
    assert_true(studio.documents.get(second) is None)
    assert_true(studio.pending_close is None)
    assert_true(studio.exit_ready)
    assert_eq(@fs.read_text(first_file), first_draft)
    assert_eq(@fs.read_text(second_file), second_disk)
  })
}

///|
async test "Studio cancels the remaining window close review and ignores its old confirmation" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let studio = update(studio, CloseWindow)
    guard studio.pending_close is Some(first) else {
      fail("expected a dirty buffer review")
    }
    let studio = update(studio, CancelClose(first))
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)

    let studio = update(studio, DiscardAndClose(first))
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)
    assert_true(studio.documents[save_test_path].dirty())
    assert_true(studio.documents[save_test_other].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_eq(studio.documents[save_test_other].buffer.text(), "other draft\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio keeps the window close review and both drafts after a save conflict" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let studio = update(studio, CloseWindow)
    guard studio.pending_close is Some(first) else {
      fail("expected a dirty buffer review")
    }
    let path = "\{studio.root}/\{first}"
    @fs.write_text(path, "external change\n")
    let studio = update(studio, SaveAndClose(first))

    assert_eq(studio.pending_close, Some(first))
    assert_false(studio.exit_ready)
    assert_true(studio.documents[first].conflict)
    assert_true(studio.documents[save_test_path].dirty())
    assert_true(studio.documents[save_test_other].dirty())
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_eq(studio.documents[save_test_other].buffer.text(), "other draft\n")
    assert_eq(@fs.read_text(path), "external change\n")
  })
}

///|
/// The Studio mounted in a host, driven frame by frame with a deterministic shaper. Its AX tree is
/// published after every frame, so AX actions name nodes as a screen reader would.
priv struct LifecycleReplay {
  studio : Studio
  app : StudioApp
  shaper : @engine.DeterministicMetricsShaper
  mut now : UInt64
  mut rev : UInt32
}

///|
fn LifecycleReplay::new(
  studio : Studio,
  background? : (() -> Bool, () -> Unit),
) -> LifecycleReplay raise {
  studio.driver.set_primary_mod(@engine.mod_meta)
  let app = StudioApp::load(studio, background?)
  assert_eq(app.host.mount(), 0)
  let replay = {
    studio,
    app,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 0UL,
    rev: 0U,
  }
  replay.frame(require_accepted=true)
  replay
}

///|
/// Renders until the scene settles, then publishes its AX tree.
fn LifecycleReplay::frame(
  self : LifecycleReplay,
  require_accepted~ : Bool = false,
) -> Unit raise {
  let driver = self.studio.driver
  for i in 0..<9 {
    self.now += 16_000_000UL
    driver.set_frame_time_ns(self.now)
    self.app.host.dispatch_pending() |> ignore
    let outcome = self.app.host.flush(
      self.shaper,
      viewport_w=Float::from_int(self.studio.width),
      viewport_h=Float::from_int(self.studio.height),
      scale=1.0,
    )
    if require_accepted && i == 0 {
      assert_true(outcome is Frame(Staged(_), Some(Accepted)))
    } else {
      assert_true(outcome is Frame(Staged(_) | Unchanged, _))
    }
    if !driver.needs_frame() {
      break
    }
  }
  self.rev += 1U
  assert_true(driver.encode_ax_publish_packet_v7(self.rev) is Some(_))
  driver.ax_published()
}

///|
fn LifecycleReplay::key(
  self : LifecycleReplay,
  code : UInt32,
  modifiers~ : UInt32 = 0U,
  chars~ : String = "",
  interps~ : Array[@engine.KeyInterp] = [],
) -> Unit raise {
  let driver = self.studio.driver
  driver.push_host_key(
    Window,
    code,
    modifiers,
    chars~,
    interps~,
    session=driver.ime_session(),
    // Like the window: a key that arrives while it holds marked text is composing.
    ime=code == @engine.key_code_synthetic_ime ||
      (driver.ime_model() is Some(model) && model.marked_len > 0),
  )
  self.frame()
}

///|
/// A primary click at `(x, y)`, pressed and released in one frame.
fn LifecycleReplay::click_at(
  self : LifecycleReplay,
  x : Float,
  y : Float,
  seq : UInt32,
  require_accepted~ : Bool = false,
) -> Unit raise {
  let driver = self.studio.driver
  driver.push_pointer(x, y, Down, now_ns=self.now + 1UL, seq_id=seq)
  driver.push_pointer(x, y, Up, now_ns=self.now + 2UL, seq_id=seq)
  self.frame(require_accepted~)
}

///|
/// Runs an AX action: 1 presses, 2 focuses.
fn LifecycleReplay::ax(
  self : LifecycleReplay,
  kind : Int32,
  node : AxNode,
) -> Bool {
  self.studio.driver.push_ax_action_packed(kind, node.packed_id)
}

///|
fn LifecycleReplay::press(self : LifecycleReplay, node : AxNode) -> Bool {
  self.ax(1, node)
}

///|
fn LifecycleReplay::focus(self : LifecycleReplay, node : AxNode) -> Bool {
  self.ax(2, node)
}

///|
priv struct AxNode {
  packed_id : UInt64
  role : @signal.AxRole
  focused : Bool
  rect : @nb.Rect
  label : String
  value : String
}

///|
fn ax_u32(b : FixedArray[Byte], off : Int32) -> UInt32 {
  b[off].to_uint() |
  (b[off + 1].to_uint() << 8) |
  (b[off + 2].to_uint() << 16) |
  (b[off + 3].to_uint() << 24)
}

///|
fn ax_text(b : FixedArray[Byte], off : Int32, count : Int32) -> String {
  let sb = StringBuilder()
  let unit = i => b[off + 2 * i].to_int() | (b[off + 2 * i + 1].to_int() << 8)
  let mut i = 0
  while i < count {
    let hi = unit(i)
    i += 1
    let cp = if hi >= 0xd800 && hi < 0xdc00 {
      let lo = unit(i)
      i += 1
      0x10000 + ((hi - 0xd800) << 10) + lo - 0xdc00
    } else {
      hi
    }
    sb.write_char(Int32::unsafe_to_char(cp))
  }
  sb.to_string()
}

///|
/// The published AX tree and the index of its focused node, `-1` for none.
fn LifecycleReplay::snapshot(
  self : LifecycleReplay,
) -> (Array[AxNode], Int32) raise {
  let b = self.studio.driver.encode_ax_packet_v7(self.rev).unwrap()
  assert_eq(ax_u32(b, 28) & 0x80000000U, 0U, msg="truncated AX tree")
  let pool = ax_u32(b, 20).reinterpret_as_int()
  let nodes = []
  for i in 0..<ax_u32(b, 16).reinterpret_as_int() {
    let base = 32 + 72 * i
    let word = off => ax_u32(b, base + off)
    let int = off => word(off).reinterpret_as_int()
    let float = off => Float::reinterpret_from_uint(word(off))
    let flags = word(56)
    let role : @signal.AxRole = match word(12) {
      1U => Group
      2U => Button
      3U => TextField
      4U => TextArea
      5U => StaticText
      6U => List
      7U => Row
      8U => Menu
      9U => MenuItem
      10U => Dialog
      11U => CheckBox((flags & 64U) != 0U)
      14U => Switch((flags & 64U) != 0U)
      15U => TabList
      16U => Tab((flags & 128U) != 0U)
      17U => TabPanel
      19U => ListBox
      20U => ListOption((flags & 128U) != 0U, (flags & 1024U) != 0U)
      21U => Tooltip
      22U => Status
      23U => ModalDialog
      24U => ErrorMessage
      25U => Link
      26U => ToggleButton((flags & 64U) != 0U)
      27U => Disclosure((flags & 256U) != 0U)
      28U => Slider(Float::from_int(int(60)) / 10000.0)
      29U =>
        ProgressBar(
          if int(60) < 0 {
            None
          } else {
            Some(Float::from_int(int(60)) / 10000.0)
          },
        )
      30U => Separator
      31U => Toolbar
      32U => MenuBar
      33U => Image
      34U => Heading(int(60))
      35U => Tree
      36U =>
        TreeItem({
          position: None,
          level: int(60),
          selected: (flags & 128U) != 0U,
          active: (flags & 1024U) != 0U,
          expanded: if (flags & 4096U) != 0U {
            Some((flags & 256U) != 0U)
          } else {
            None
          },
        })
      code => fail("unexpected Studio AX role \{code}")
    }
    nodes.push(AxNode::{
      packed_id: word(0).to_uint64() | (word(4).to_uint64() << 32),
      role,
      focused: (flags & 2U) != 0U,
      rect: @nb.Rect::new(float(16), float(20), float(24), float(28)),
      label: ax_text(b, pool + int(32), int(36)),
      value: ax_text(b, pool + int(40), int(44)),
    })
  }
  (nodes, ax_u32(b, 12).reinterpret_as_int())
}

///|
fn LifecycleReplay::nodes(self : LifecycleReplay) -> Array[AxNode] raise {
  self.snapshot().0
}

///|
fn LifecycleReplay::node(
  self : LifecycleReplay,
  label : String,
) -> AxNode raise {
  let nodes = self.nodes()
  guard nodes.search_by(node => node.label == label) is Some(index) else {
    fail("missing accessibility node \{label}")
  }
  nodes[index]
}

///|
async test "Studio close dialog traps focus and supports Escape and Cancel" {
  with_save_fixture(studio => {
    let studio = edit_save_draft(studio, "local draft\n")
    let replay = LifecycleReplay::new(studio)
    let editor = replay.node("Code editor")
    assert_true(replay.focus(editor))
    replay.key(13U, modifiers=@engine.mod_meta, chars="w")
    assert_eq(studio.pending_close, Some(save_test_path))

    assert_false(replay.focus(editor))
    let visited = []
    for _ in 0..<4 {
      replay.key(48U, chars="\t", interps=[Selector(@engine.sel_insert_tab)])
      let (nodes, focused_idx) = replay.snapshot()
      guard nodes.get(focused_idx) is Some(focused) else {
        fail("expected focus inside the close dialog")
      }
      assert_true(["Cancel", "Discard", "Save & close"].contains(focused.label))
      if !visited.contains(focused.label) {
        visited.push(focused.label)
      }
    }
    assert_eq(visited.length(), 3)

    replay.key(1U, modifiers=@engine.mod_meta, chars="s")
    replay.key(35U, modifiers=@engine.mod_meta, chars="p")
    replay.key(@engine.key_code_synthetic_ime, interps=[
      InsertText(-1, 0, "stray input"),
    ])
    assert_eq(studio.pending_close, Some(save_test_path))
    assert_false(studio.picker.peek().open)
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")

    replay.key(53U, interps=[Selector(@engine.sel_cancel_operation)])
    assert_true(studio.pending_close is None)
    assert_true(replay.node("Code editor").focused)

    replay.key(13U, modifiers=@engine.mod_meta, chars="w")
    assert_eq(studio.pending_close, Some(save_test_path))
    assert_true(replay.press(replay.node("Cancel")))
    replay.frame()
    assert_true(studio.pending_close is None)
    assert_false(studio.exit_ready)
    assert_true(studio.documents[save_test_path].dirty())
  })
}

///|
async test "Studio picker navigates by keyboard and a reopened buffer rejects old editor events" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    assert_true(replay.focus(replay.node("Code editor")))
    replay.key(35U, modifiers=@engine.mod_meta, chars="p")
    assert_true(studio.picker.peek().open)
    assert_eq(studio.picker.peek().active, 0)
    replay.key(125U, interps=[Selector(@engine.sel_move_down)])
    assert_eq(studio.picker.peek().active, 1)
    replay.key(36U, chars="\r", interps=[Selector(@engine.sel_insert_newline)])
    assert_false(studio.picker.peek().open)
    assert_eq(studio.path, save_test_other)

    replay.key(@engine.vk_f6)
    assert_eq(studio.path, save_test_path)
    replay.key(@engine.vk_f6)
    assert_eq(studio.path, save_test_other)

    let retired_key = studio.documents[save_test_other].key
    replay.key(13U, modifiers=@engine.mod_meta, chars="w")
    assert_true(studio.documents.get(save_test_other) is None)
    assert_eq(studio.path, save_test_path)

    guard studio.rows.search_by(row => row.path == save_test_other)
      is Some(index) else {
      fail("expected closed buffer to remain in the file tree")
    }
    studio.send(Files(Activate(index), Some(save_test_other)))
    replay.frame()
    assert_eq(studio.path, save_test_other)
    assert_true(studio.documents[save_test_other].key != retired_key)
    studio.send(
      FromEditor(
        retired_key,
        Edit(
          save_test_other,
          Edit(@engine.TextEditState::new(text="stale edit")),
        ),
      ),
    )
    assert_eq(studio.documents[save_test_other].buffer.text(), "unrelated\n")
    assert_false(studio.documents[save_test_other].dirty())
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio double-clicking Review next leaves the second draft open" {
  with_save_fixture(studio => {
    let studio = edit_both_for_close_test(studio)
    let replay = LifecycleReplay::new(studio)
    studio.send(CloseWindow)
    replay.frame()
    guard studio.pending_close is Some(first) else {
      fail("expected the first dirty buffer to be reviewed")
    }
    assert_true(replay.press(replay.node("Discard")))
    replay.frame()
    assert_true(studio.documents.get(first) is None)
    guard studio.pending_close is Some(second) else {
      fail("expected the second dirty buffer to be reviewed")
    }
    let draft = studio.documents[second].buffer.text()
    let path = "\{studio.root}/\{second}"
    let disk = @fs.read_text(path)
    let { x, y, w, h, } = replay.node("Review next").rect
    assert_true(w > 0.0 && h > 0.0)
    let (px, py) = (x + w / 2.0, y + h / 2.0)
    for seq in [1U, 2U] {
      replay.click_at(px, py, seq)
      assert_false(studio.review_next)
      assert_false(studio.exit_ready)
      assert_eq(studio.pending_close, Some(second))
      assert_true(studio.documents[second].dirty())
      assert_eq(studio.documents[second].buffer.text(), draft)
      assert_eq(@fs.read_text(path), disk)
    }
  })
}

///|
fn LifecycleReplay::focus_editor(self : LifecycleReplay) -> AxNode raise {
  assert_true(self.focus(self.node("Code editor")))
  self.frame()
  let editor = self.node("Code editor")
  assert_true(editor.focused)
  editor
}

///|
fn LifecycleReplay::assert_editor_focus(
  self : LifecycleReplay,
  original : AxNode,
) -> Unit raise {
  let editor = self.node("Code editor")
  assert_eq(editor.packed_id, original.packed_id)
  assert_true(editor.focused)
}

///|
async test "Studio window resize preserves editor focus, composition and manual scroll" {
  with_save_fixture(studio => {
    let studio = edit_save_draft(studio, "line\n".repeat(160))
    let replay = LifecycleReplay::new(studio)
    let editor = replay.focus_editor()
    let doc = studio.documents[save_test_path]
    replay.key(0U, chars="あ", interps=[SetMarkedText(-1, 0, 1, 0, "あ", [])])
    assert_true(doc.buffer.is_composing())
    // The code field's outer box owns the scroll position.
    let scene = studio.driver.scene()
    let box = scene.find_unique_by_key(@widgets.part_key(doc.key, 0x434F4445UL))
    assert_true(scene.apply_scroll_request(box, 0, 180))
    replay.frame()
    let offset = scene.scroll_offset_d(box).unwrap()
    assert_eq(offset.1, 180.0)
    let before = scene.abs_rect(box).unwrap()
    studio.width -= 140
    studio.height -= 100
    studio.touch()
    replay.frame()
    replay.assert_editor_focus(editor)
    let after = scene.abs_rect(box).unwrap()
    assert_true(after.w < before.w && after.h < before.h)
    assert_true(doc.buffer.is_composing())
    assert_eq(doc.buffer.buffer().marked(), "あ")
    assert_eq(scene.scroll_offset_d(box), Some(offset))
  })
}

///|
async test "Studio splitter resize retains the focused editor" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    let editor = replay.focus_editor()
    studio.dock.set(studio.dock.peek().update(Resize("columns", 0.4)))
    replay.frame()
    replay.assert_editor_focus(editor)
    assert_true(replay.node("Code editor").rect.w < editor.rect.w)
  })
}

///|
test "Studio AX file tree exposes depth, folder actions and folder selection" {
  let tree = @filetree.Tree::new()
  complete_listing(tree, "", [{ name: "src", kind: Directory, }])
  let shell = Shell::new()
  defer shell.stream.dispose()
  let studio = studio_for_test(tree, shell)
  let replay = LifecycleReplay::new(studio)
  assert_true(replay.nodes().any(n => n.label == "Files" && n.role is Tree))
  let folder = replay.node("src")
  assert_true(folder.role is TreeItem({ level: 2, expanded: Some(false), .. }))
  assert_true(replay.ax(4, folder))
  replay.frame()
  assert_true(
    replay.node("src").role
    is TreeItem({ expanded: Some(true), selected: true, .. }),
  )
  complete_listing(tree, "src", [{ name: "main.mbt", kind: File, }])
  studio.send(FilesChanged)
  replay.frame()
  let file = replay.node("main.mbt")
  assert_true(file.role is TreeItem({ level: 3, expanded: None, .. }))
  assert_false(replay.ax(4, file))
  assert_true(replay.ax(5, replay.node("src")))
  replay.frame()
  assert_true(
    replay.node("src").role is TreeItem({ expanded: Some(false), .. }),
  )
  assert_false(replay.nodes().any(n => n.label == "main.mbt"))
}

///|
async test "Studio dock bars leave space for tabs and both actions" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    for group in ["sidebar", "document", "console"] {
      let strip = replay.node(group).rect
      let zoom = replay.node("Zoom " + group).rect
      let more = replay.node("More " + group).rect
      assert_true(strip.w > 0 && strip.x + strip.w <= zoom.x)
      assert_true(zoom.w == 28 && more.w == 28 && zoom.x + zoom.w <= more.x)
      assert_true(more.x + more.w <= Float::from_int(studio.width))
    }
    let nodes = replay.nodes()
    let tabs = nodes.filter(n => n.role is Tab(_))
    assert_true(tabs.length() >= 4)
    for t in tabs {
      assert_true(
        nodes.any(n => {
          n.role is TabList &&
          n.rect.y == t.rect.y &&
          t.rect.w > 0 &&
          t.rect.x >= n.rect.x &&
          t.rect.x + t.rect.w <= n.rect.x + n.rect.w
        }),
      )
    }
  })
}
