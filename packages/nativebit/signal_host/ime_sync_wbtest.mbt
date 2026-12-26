///|
/// A window that keeps every IME model it was sent, as TSF and Cocoa mirror it.
priv struct ImeWindow {
  during : Ref[() -> Unit]
  models : Array[(Bool, UInt32, UInt64, String, Int32)]
  mut answer : @engine.SubmitResult
  mut clipboard : String
}

///|
impl SignalWindowPort for ImeWindow with fn submit(self, _) {
  (self.during.val)()
  self.answer
}

///|
impl SignalWindowPort for ImeWindow with fn sync_ime_model(
  self,
  active,
  session,
  seq,
  text,
  sel_start,
  _,
  _,
  _,
) {
  self.models.push((active, session, seq, text, sel_start))
}

///|
impl SignalWindowPort for ImeWindow with fn sync_ime_geometry(_, _, _, _) {
  ()
}

///|
impl SignalWindowPort for ImeWindow with fn discard_ime(_, _) {
  ()
}

///|
impl SignalWindowPort for ImeWindow with fn write_clipboard(self, text) {
  self.clipboard = text
}

///|
impl SignalWindowPort for ImeWindow with fn read_clipboard(self) {
  self.clipboard
}

///|
impl SignalWindowPort for ImeWindow with fn ax_active(_) {
  false
}

///|
impl SignalWindowPort for ImeWindow with fn ax_expire(_, _) {
  false
}

///|
impl SignalWindowPort for ImeWindow with fn now_ns(_) {
  0UL
}

///|
impl SignalWindowPort for ImeWindow with fn publish_ax(_, _, _) {
  true
}

///|
/// A field and, after it, a focusable button, with the field focused and its model synced.
fn ime_fixture(
  filter~ : @signal.InputFilterSpec = @signal.InputFilterSpec::default(),
) -> (
  SignalHost,
  ImeWindow,
  @signal.TextBuffer,
  @signal.NodeHandle,
  @engine.DeterministicMetricsShaper,
) raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="windows"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  assert_eq(host.mount(), 0)
  let owner = driver.root().unwrap()
  let scope = owner.scope()
  let buffer = @signal.TextBuffer::new(scope, filter~)
  let layout = @engine.LayoutStyle::default().with_h(Pt(24.0))
  let field = driver
    .mount_text_field(scope, owner, 21UL, buffer, layout~)
    .unwrap()
  let button = @signal.NodeHandle::text(
    scope,
    driver.scene(),
    30UL,
    "Go",
    layout~,
  )
  assert_true(owner.append(button))
  assert_true(driver.register_action(button, 8))
  driver.scene().set_control_flags(button.id(), @engine.ctrl_focusable)
  |> ignore
  let win : ImeWindow = {
    during: Ref(() => ()),
    models: [],
    answer: Accepted,
    clipboard: "",
  }
  let sig = SignalHost::new(host, win, width_pt=300.0, height_pt=500.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(sig.step(shaper), 0)
  ime_click(sig, field)
  assert_eq(sig.step(shaper), 0)
  (sig, win, buffer, button, shaper)
}

///|
fn ime_click(sig : SignalHost, node : @signal.NodeHandle) -> Unit {
  let r = sig.host().driver().scene().abs_rect(node.id()).unwrap()
  sig.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
    Pointer(1U, 0UL, 1U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
  ])
}

///|
/// A key the window turned into text, as TSF reports it: the host edit it made is `seq`.
fn typed(
  session : UInt32,
  seq : UInt64,
  text : String,
  mods~ : UInt32 = 0U,
  composing~ : Bool = false,
  start~ : Int32 = -1,
  len~ : Int32 = 0,
) -> @engine.HostEvent {
  Key(1U, 0UL, 0U, mods, Down, composing, false, session, seq, text, [
    InsertText(start, len, text),
  ])
}

///|
fn settle_ime(
  sig : SignalHost,
  shaper : @engine.DeterministicMetricsShaper,
) -> Unit {
  for i = 0; i < 8 && sig.needs_frame(); i = i + 1 {
    sig.step(shaper) |> ignore
  }
}

///|
test "SignalHost confirms the host edits it applied, so the window's mirror follows the caret" {
  let (sig, win, buffer, _, shaper) = ime_fixture()
  let (active, session, seq, _, _) = win.models.last().unwrap()
  assert_true(active)
  assert_eq(seq, 0UL)
  // Three keys in one poll, then Left: the window has made edits 1..3 and must hear 3.
  sig.handle_events([
    typed(session, 1UL, "h"),
    typed(session, 2UL, "i"),
    typed(session, 3UL, "l"),
  ])
  settle_ime(sig, shaper)
  assert_eq(win.models.last().unwrap(), (true, session, 3UL, "hil", 3))
  sig.handle_events([
    Key(1U, 0UL, 0U, 0U, Down, false, false, session, 0UL, "", [
      Selector(@engine.sel_move_left),
    ]),
  ])
  settle_ime(sig, shaper)
  assert_eq(win.models.last().unwrap(), (true, session, 3UL, "hil", 2))
  assert_eq(buffer.text(), "hil")
}

///|
test "SignalHost confirms a host edit received during submit only once applied" {
  let (sig, win, buffer, _, shaper) = ime_fixture()
  let session = win.models.last().unwrap().1
  sig.handle_events([typed(session, 1UL, "h")])
  settle_ime(sig, shaper)
  assert_eq(win.models.last().unwrap().2, 1UL)
  win.answer = Retry
  sig.handle_events([typed(session, 2UL, "i")])
  retry_with_input(sig, win.during, shaper, () => {
    sig.handle_events([typed(session, 3UL, "!")])
    assert_true(sig.host().driver().pending_input() > 0)
    assert_eq(buffer.text(), "hi")
  })
  assert_eq(buffer.text(), "hi!")
  for m in win.models {
    // Never ahead of what the driver has applied: the window keeps its own mirror meanwhile.
    assert_true(m.2 <= 2UL || m.3 == "hi!")
  }
  win.answer = Accepted
  settle_ime(sig, shaper)
  assert_eq(buffer.text(), "hi!")
  assert_eq(win.models.last().unwrap(), (true, session, 3UL, "hi!", 3))
}

///|
test "SignalHost deactivates the window's IME with the driver's current session" {
  let (sig, win, _, button, shaper) = ime_fixture()
  let session = win.models.last().unwrap().1
  sig.handle_events([typed(session, 1UL, "h")])
  settle_ime(sig, shaper)
  ime_click(sig, button)
  settle_ime(sig, shaper)
  let (active, last_session, seq, text, _) = win.models.last().unwrap()
  assert_false(active)
  // Sessions only grow; quoting 0 would be ignored as older than the active one.
  assert_true(last_session > session)
  assert_eq(last_session, sig.host().driver().ime_session())
  assert_eq(seq, 0UL)
  assert_eq(text, "")
}

///|
test "SignalHost keeps the range of a TSF replacement" {
  let (sig, win, buffer, _, shaper) = ime_fixture()
  let session = win.models.last().unwrap().1
  sig.handle_events([
    typed(session, 1UL, "h"),
    typed(session, 2UL, "i"),
    typed(session, 3UL, "l"),
  ])
  settle_ime(sig, shaper)
  // The IME rewrites the first letter while the caret is elsewhere.
  sig.handle_events([typed(session, 4UL, "H", composing=true, start=0, len=1)])
  settle_ime(sig, shaper)
  assert_eq(buffer.text(), "Hil")
  // A composition over an explicit range replaces that range too.
  sig.handle_events([
    Key(1U, 0UL, 0U, 0U, Down, true, false, session, 5UL, "", [
      SetMarkedText(1, 2, 1, 0, "e", []),
    ]),
  ])
  settle_ime(sig, shaper)
  assert_eq(buffer.marked(), "e")
  sig.handle_events([
    Key(1U, 0UL, 0U, 0U, Down, true, false, session, 6UL, "", [
      InsertText(-1, 0, "ey"),
    ]),
  ])
  settle_ime(sig, shaper)
  assert_eq(buffer.text(), "Hey")
  // An empty replacement deletes the range.
  sig.handle_events([typed(session, 7UL, "", composing=true, start=0, len=1)])
  settle_ime(sig, shaper)
  assert_eq(buffer.text(), "ey")
  assert_eq(buffer.marked(), "")
}

///|
test "SignalHost inserts AltGr text but keeps chords without text as chords" {
  let (sig, win, buffer, _, shaper) = ime_fixture()
  let session = win.models.last().unwrap().1
  let altgr = @engine.mod_ctrl | @engine.mod_alt
  sig.handle_events([typed(session, 1UL, "@", mods=altgr)])
  settle_ime(sig, shaper)
  assert_eq(buffer.text(), "@")
  // Ctrl+Q with no InsertText from the platform types nothing.
  sig.handle_events([
    Key(1U, 0UL, 0U, @engine.mod_ctrl, Down, false, false, session, 0UL, "q", []),
  ])
  settle_ime(sig, shaper)
  assert_eq(buffer.text(), "@")
  // Ctrl+V, the primary chord on Windows, still pastes.
  sig.host().driver().set_primary_mod(@engine.mod_ctrl)
  win.clipboard = "x"
  sig.handle_events([
    Key(1U, 0UL, 9U, @engine.mod_ctrl, Down, false, false, session, 0UL, "v", []),
  ])
  settle_ime(sig, shaper)
  assert_eq(buffer.text(), "@x")
}

///|
/// Composes `abcdefghijklm` into an integer field (digits and `-`, 12 units), after `2`
/// when `after_two`, then applies `op` with the window's session.
fn integer_composition(
  op : Array[@engine.KeyInterp],
  after_two~ : Bool = false,
) -> @signal.TextBuffer raise {
  let (sig, win, buffer, _, shaper) = ime_fixture(filter={
    max_utf16_len: 12,
    allow: AsciiInteger,
    drop_rejected: true,
  })
  let session = win.models.last().unwrap().1
  if after_two {
    sig.handle_events([typed(session, 1UL, "2", composing=true)])
    settle_ime(sig, shaper)
  }
  sig.handle_events([
    Key(1U, 0UL, 0U, 0U, Down, true, false, session, 2UL, "", [
      SetMarkedText(0, 0, 13, 0, "abcdefghijklm", []),
    ]),
  ])
  settle_ime(sig, shaper)
  assert_eq(buffer.marked(), "abcdefghijklm")
  sig.handle_events([
    Key(1U, 0UL, 0U, 0U, Down, true, false, session, 3UL, "", op),
  ])
  settle_ime(sig, shaper)
  buffer
}

///|
test "text a replacement cuts out of a composition passes the field's policy" {
  let outcome = (b : @signal.TextBuffer) => (b.text(), b.marked(), b.rejected())
  // The default range and a range over the whole composition commit just the new text.
  assert_eq(
    outcome(integer_composition([InsertText(-1, 0, "1")])),
    ("1", "", 0),
  )
  assert_eq(
    outcome(integer_composition([InsertText(0, 13, "1")])),
    ("1", "", 0),
  )
  // A range over part of it leaves the rest of the composition, which the policy refuses.
  assert_eq(
    outcome(integer_composition([InsertText(0, 1, "1")])),
    ("1", "", 12),
  )
  assert_eq(
    outcome(integer_composition([SetMarkedText(0, 1, 1, 0, "1", [])])),
    ("", "1", 12),
  )
  // A TSF commit that also rewrites the committed `2` after the composition.
  assert_eq(
    outcome(
      integer_composition([InsertText(12, 2, "1"), UnmarkText], after_two=true),
    ),
    ("1", "", 12),
  )
}

///|
/// The field after one explicit TSF replacement: committed text, composition,
/// refusals, dirty bit and whether the driver reported the edit.
fn explicit_replacement(
  filter : @signal.InputFilterSpec,
  initial~ : String = "",
  marked~ : String = "",
  marked_at~ : Int32 = 0,
  op : Array[@engine.KeyInterp],
) -> (String, String, Int32, Bool, Bool) raise {
  let (sig, win, buffer, _, shaper) = ime_fixture(filter~)
  let session = win.models.last().unwrap().1
  if initial != "" {
    buffer.set_text(initial) |> ignore
  }
  if marked != "" {
    sig.handle_events([
      Key(1U, 0UL, 0U, 0U, Down, false, true, session, 1UL, "", [
        SetMarkedText(marked_at, 0, marked.length(), 0, marked, []),
      ]),
    ])
  }
  settle_ime(sig, shaper)
  sig.host().driver().take_actions() |> ignore
  sig.handle_events([
    Key(1U, 0UL, 0U, 0U, Down, true, true, session, 2UL, "", op),
  ])
  let edited = sig.host().driver().has_pending_action(a => a is TextEdited(_))
  settle_ime(sig, shaper)
  (buffer.text(), buffer.marked(), buffer.rejected(), buffer.is_dirty(), edited)
}

///|
test "an explicit replacement the policy refuses leaves committed text alone" {
  let digits : @signal.InputFilterSpec = {
    max_utf16_len: 4,
    allow: AsciiDigits,
    drop_rejected: true,
  }
  assert_eq(
    explicit_replacement(digits, initial="12", [InsertText(0, 1, "x")]),
    ("12", "", 1, false, false),
  )
  // An oversized source value may still be rewritten one for one.
  assert_eq(
    explicit_replacement({ ..digits, max_utf16_len: 3, }, initial="12345", [
      InsertText(0, 1, "6"),
    ]),
    ("62345", "", 0, true, true),
  )
  // A composition elsewhere ends, but the refused text deletes no committed text.
  assert_eq(
    explicit_replacement(digits, initial="12", marked="34", marked_at=2, [
      InsertText(0, 1, "x"),
    ]),
    ("1234", "", 1, true, true),
  )
  // Over the composition's tail and committed text, only the composition's part goes.
  assert_eq(
    explicit_replacement(digits, initial="2", marked="1234", [
      InsertText(3, 2, "x"),
    ]),
    ("1232", "", 1, true, true),
  )
}

///|
test "an explicit replacement filters in shown order and stops where the policy stops" {
  let integer = (limit, drop) => @signal.InputFilterSpec::{
    max_utf16_len: limit,
    allow: AsciiInteger,
    drop_rejected: drop,
  }
  // The new text comes before the rest of the composition after it.
  assert_eq(
    explicit_replacement(
      integer(3, true),
      initial="1",
      marked="1234",
      marked_at=1,
      [InsertText(0, 2, "9"), UnmarkText],
    ).0,
    "923",
  )
  assert_eq(
    explicit_replacement(
      integer(12, true),
      initial="1",
      marked="1234567890123",
      marked_at=1,
      [InsertText(0, 2, "9"), UnmarkText],
    ).0,
    "923456789012",
  )
  // A stop in the composition before the range also stops the new text.
  assert_eq(
    explicit_replacement(integer(5, false), initial="2", marked="1a34", [
      InsertText(2, 3, "9"),
      UnmarkText,
    ]).0,
    "1",
  )
  // And the composition after a new, shorter one.
  assert_eq(
    explicit_replacement(integer(5, false), marked="1a34", [
      SetMarkedText(2, 1, 1, 0, "9", []),
    ]),
    ("1", "9", 1, true, true),
  )
  // With only a composition, one replacement keeps what one pass over the result keeps.
  for
    case in [
      ("1234", "9", 1, 1, 3, true, @signal.CharClass::AsciiDigits),
      ("1a34", "9", 2, 1, 5, false, @signal.CharClass::AsciiDigits),
      ("1234", "a", 1, 1, 5, false, @signal.CharClass::AsciiDigits),
      ("1234", "a", 1, 1, 5, true, @signal.CharClass::AsciiDigits),
      ("1234", "9", 1, 1, 5, true, @signal.CharClass::AsciiDigits),
      ("1a34", "", 2, 1, 5, false, @signal.CharClass::AsciiDigits),
      ("1a34", "9", 2, 1, 5, true, @signal.CharClass::AsciiDigits),
      ("1😀34", "9", 3, 1, 2, true, @signal.CharClass::Any),
    ] {
    let (marked, text, start, len, limit, drop, allow) = case
    let filter : @signal.InputFilterSpec = {
      max_utf16_len: limit,
      allow,
      drop_rejected: drop,
    }
    let result = explicit_replacement(filter, marked~, [
        InsertText(start, len, text),
      ]).0
    let target = marked.unsafe_substring(start=0, end=start) +
      text +
      marked.unsafe_substring(start=start + len, end=marked.length())
    assert_eq(result, filter.apply(target).0, msg=target)
  }
}

///|
test "an explicit TSF replacement reaches the bound form" {
  for
    case in [
      ("", "login", true),
      ("Try ", "Try login", true),
      ("Fix ", "Fix login", false),
    ] {
    let (replacement, expected, edited) = case
    let forms : AxForms = {
      errors: [],
      needs_review: "true",
      title: "Fix login",
    }
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let host = @runtime_abi.RuntimeHost::new(
      driver,
      @runtime_abi.HostConfig::new(contract_version="c@1", platform="windows", write_only_fields=[
        "audit_note",
      ]),
      forms~,
    )
    host.register_style(0, @runtime_abi.StyleSpec::default()) |> ignore
    let bundle : AxFormBundle = {
      host: Some(host),
      save: 0,
      dispatched: [],
      flush_rc: 0,
    }
    let templates =
      #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
    assert_eq(host.load(bundle, templates), 0)
    let win : ImeWindow = {
      during: Ref(() => ()),
      models: [],
      answer: Accepted,
      clipboard: "",
    }
    let sig = SignalHost::new(host, win, width_pt=300.0, height_pt=500.0)
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_eq(sig.step(shaper), 0)
    let packet = decode_signal_ax(driver)
    let title = packet.nodes[ax_node_by(packet, n => {
        n.inline_value == "Fix login"
      })]
    assert_true(driver.push_ax_action_packed(2, title.packed_id))
    sig.step(shaper) |> ignore
    let session = driver.ime_model().unwrap().session
    // TSF deletes or rewrites `Fix ` in one SetText.
    sig.handle_events([
      typed(session, 1UL, replacement, composing=true, start=0, len=4),
    ])
    assert_eq(
      driver.has_pending_action(a => a is TextEdited(_)),
      edited,
      msg=replacement,
    )
    settle_ime(sig, shaper)
    host.sync_forms()
    assert_eq(forms.title, expected, msg=replacement)
    assert_eq(driver.ime_model().unwrap().text, expected, msg=replacement)
  }
}
