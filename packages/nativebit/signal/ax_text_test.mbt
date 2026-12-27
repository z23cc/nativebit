///|
test "a field hint has its own bounded UTF16 range after the label" {
  let (driver, _, field) = field_fixture(initial="")
  driver.set_ax_label(field, "Title") |> ignore
  assert_true(
    driver.on_keys(field, () => {
      [(@engine.chord_char(@engine.mod_ctrl, 's'), () => ())]
    }),
  )
  assert_true(driver.expose_shortcuts(field, _ => "Control+S"))
  let long = "a".repeat(255) + "😀"
  assert_eq(driver.field_hint(field, long), long)
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  let packet = driver.encode_ax_packet_v7(1U).unwrap()
  guard @host.decode_nbax_v7(packet) is Ok(tree) else { fail("bad packet") }
  assert_true(tree.str_truncated)
  let node = tree.nodes.last().unwrap()
  assert_eq(node.placeholder, "a".repeat(255))
  assert_eq(node.label, "Title")
  assert_eq(node.shortcut, "Control+S")
  let bad_key = packet.copy()
  bad_key[32 + tree.nodes.length() * 72 + 8] = b'\x01'
  assert_true(@host.decode_nbax_v7(bad_key) is Err(_))
  assert_eq(node.value_total_cu, 0U)
  packet[32 + tree.nodes.length() * 72] = b'\x01'
  assert_true(@host.decode_nbax_v7(packet) is Err(_))
}

///|
test "page motion targets a whole cluster" {
  let fx = code_fx("ab\n" + "é̂z\n".repeat(10))
  fx.frame()
  assert_true(fx.driver.focus_id(fx.field.id()))
  fx.driver.set_edit_state(fx.buffer, {
    ..fx.buffer.state(),
    anchor: 1,
    focus: 1,
  })
  |> ignore
  fx.driver.push_key(@signal.KeyInput::key(@engine.vk_page_down)) |> ignore
  let p = fx.buffer.state().focus
  assert_true(p >= 3 && (p - 3) % 5 == 0)
}

///|
test "each visible hard break owns a nonempty frame" {
  for text in ["hello\n\nworld", "a\n\r\nb", "éx\n"] {
    let fx = code_fx(text)
    fx.frame()
    let docs = []
    fx.driver.encode_ax_text_v1(1U, true, (_, doc) => {
      docs.push(doc)
      true
    })
    |> ignore
    let boxes = docs[0].boxes
    for i in 0..<text.length() {
      if text[i] == 10 {
        let mut found = false
        for j in 0..<(boxes.length() / 7) {
          if boxes[j * 7] <= i && boxes[j * 7 + 1] == i + 1 {
            found = true
          }
        }
        assert_true(found)
      }
    }
  }
}

///|
test "AX reveal includes the far end of a fitting range" {
  let (d, _, _) = field_fixture(initial="0123456789".repeat(12))
  let shaper = @engine.DeterministicMetricsShaper::new()
  d.frame(shaper) |> ignore
  let docs = []
  let send = (_, doc) => {
    docs.push(doc)
    true
  }
  d.encode_ax_text_v1(1U, true, send) |> ignore
  d.ax_published()
  let top = docs[0].boxes
  let edge = top[top.length() - 6]
  assert_true(edge < 110)
  assert_true(
    d.push_ax_action_packed(10, docs[0].id, rev=1U, span=(edge - 3, edge + 6)),
  )
  d.frame(shaper) |> ignore
  d.encode_ax_text_v1(2U, false, send) |> ignore
  let boxes = docs[1].boxes
  assert_true(boxes[0] <= edge - 3 && boxes[boxes.length() - 6] >= edge + 6)
}

///|
test "desktop text uses only acknowledged edits and never sends a secret" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let s = root.scope()
  let b = @signal.TextBuffer::new(s, initial="é家👨‍👩‍👧‍👦")
  let f = d.mount_text_field(s, root, 2UL, b, layout=ax_row()).unwrap()
  let secret = @signal.SecretBuffer::new(s)
  d.mount_secret_field(s, root, 3UL, secret, layout=ax_row()).unwrap() |> ignore
  assert_true(secret.insert_text("hidden😀"))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(_))
  let docs : Array[@signal.AxText] = []
  let send = (_, t) => {
    docs.push(t)
    true
  }
  let packet = d.encode_ax_text_v1(1U, true, send).unwrap()
  assert_false(ax_bytes_contain(packet, "hidden😀"))
  assert_eq(docs.length(), 2)
  let t = docs[0]
  assert_eq(docs[1].value, "")
  assert_eq(docs[1].focus, -1)
  assert_eq(docs[1].marks.length(), 0)
  assert_eq(t.marks[1], b'\x00')
  assert_eq(t.marks[2], b'\x03')
  assert_eq(t.marks[4], b'\x00')
  assert_true(t.boxes.length() > 0)
  let (nodes, _) = ax_view(packet)
  let base = 32 + 72 * ax_find(nodes, f.id())
  assert_eq(ax_u32(packet, base + 56) & 48U, 48U)
  d.ax_published()
  let same = d.encode_ax_text_v1(2U, false, send).unwrap()
  assert_eq(ax_u32(same, base + 56) & 48U, 32U)
  assert_true(d.reload_text(b, "é新家👨‍👩‍👧‍👦"))
  assert_true(d.frame(shaper) is Staged(_))
  assert_true(d.encode_ax_text_v1(3U, false, (_, _) => false) is None)
  docs.clear()
  d.encode_ax_text_v1(4U, false, send).unwrap() |> ignore
  assert_eq(docs[0].splice, (2, 0, 1))
  d.ax_published()
  let pk = docs[0].id
  let select = (a, b) => d.push_ax_action_packed(9, pk, rev=4U, span=(a, b))
  assert_false(select(1, 2))
  assert_false(select(0, 100))
  assert_false(d.push_ax_action_packed(9, pk, rev=1U, span=(0, 2)))
  assert_true(select(0, 2))
  assert_eq(b.selected_text(), "é")
  assert_true(d.push_ax_action_packed(10, pk, rev=4U, span=(2, 3)))
  assert_eq(b.selected_text(), "é")
  d.scene().set_control_flags(f.id(), @engine.ctrl_disabled) |> ignore
  assert_false(select(0, 0))
  assert_false(d.push_ax_action_packed(10, pk, rev=4U, span=(2, 3)))
  d.ax_expired()
  assert_false(select(0, 2))
}

///|
test "code field arrows and deletion keep family emoji intact in history" {
  let family = "👨‍👩‍👧‍👦"
  let fx = code_fx("é" + family)
  fx.frame()
  let d = fx.driver
  assert_eq(d.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(d.push_key(@signal.KeyInput::selector(@engine.sel_move_left)), L1)
  assert_eq(fx.buffer.state().focus, 2)
  assert_eq(
    d.push_key(@signal.KeyInput::selector(@engine.sel_delete_forward)),
    L1,
  )
  assert_eq(fx.buffer.text(), "é")
  assert_eq(fx.ops[0].removed, family)
  assert_eq(
    d.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward)),
    L1,
  )
  assert_eq(fx.buffer.text(), "")
  assert_eq(fx.ops[1].removed, "é")
}

///|
test "desktop AX reveals a line without moving selection" {
  let fx = code_fx("one\ntwo\nthree\n".repeat(20))
  let d = fx.driver
  assert_true(d.frame(fx.shaper) is Staged(_))
  let docs : Array[@signal.AxText] = []
  let send = (_, t) => {
    docs.push(t)
    true
  }
  d.encode_ax_text_v1(1U, true, send).unwrap() |> ignore
  d.ax_published()
  let top = docs[0]
  let target = 200
  let sel = fx.buffer.selection()
  assert_true(
    d.push_ax_action_packed(10, top.id, rev=1U, span=(target, target)),
  )
  assert_true(d.frame(fx.shaper) is Staged(_))
  d.encode_ax_text_v1(2U, false, send).unwrap() |> ignore
  assert_true(docs[1].boxes[0] > 0)
  assert_eq(fx.buffer.selection(), sel)
}

///|
test "inline AX guards stale text and validates graphemes before editing" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let s = root.scope()
  let b = @signal.TextBuffer::new(s, initial="中文")
  let f = d.mount_text_field(s, root, 2UL, b, layout=ax_row()).unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let pk = (f.id().gen.to_uint64() << 32) |
    f.id().idx.reinterpret_as_uint().to_uint64()
  let select = (a, b) => {
    d.push_ax_action_packed(9, pk, rev=7U, span=(a, b), immediate=true)
  }
  let write = v => {
    d.push_ax_action_packed(3, pk, rev=7U, value=v, immediate=true)
  }
  assert_true(b.set_marked("新"))
  assert_true(d.frame(shaper) is Staged(_))
  d.encode_ax_publish_packet_v7(7U, inline_edits=true).unwrap() |> ignore
  d.ax_published()
  assert_false(d.push_ax_action_packed(3, pk, rev=6U, value="old"))
  assert_true(write("é🙂中"))
  assert_false(b.is_composing())
  assert_false(write("过期"))
  assert_false(select(0, 1))
  assert_false(select(2, 3))
  assert_false(select(2, 6))
  assert_true(select(2, 4))
  assert_eq(b.selected_text(), "🙂")
  assert_true(b.commit("家"))
  assert_false(select(0, 2))
  assert_false(write("stale"))
  assert_eq(b.state().text, "é家中")
}

///|
test "a refused AX selection cannot commit a partially admitted composition" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let s = root.scope()
  let b = @signal.TextBuffer::new(s, initial="12", filter={
    ..@signal.InputFilterSpec::default(),
    max_utf16_len: 3,
  })
  let f = d.mount_text_field(s, root, 2UL, b, layout=ax_row()).unwrap()
  let pk = (f.id().gen.to_uint64() << 32) |
    f.id().idx.reinterpret_as_uint().to_uint64()
  assert_true(b.set_marked("中文"))
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  d.encode_ax_publish_packet_v7(1U, inline_edits=true).unwrap() |> ignore
  d.ax_published()
  let before = b.state()
  assert_false(
    d.push_ax_action_packed(9, pk, rev=1U, span=(0, 1), immediate=true),
  )
  assert_eq(b.commits(), 0)
  assert_eq(b.state(), before)
}
