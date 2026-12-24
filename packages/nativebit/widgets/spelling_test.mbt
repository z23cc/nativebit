///|
let spell_shaper : @engine.DeterministicMetricsShaper = @engine.DeterministicMetricsShaper::new()

///|
fn Fx::after(self : Fx, ms : UInt64) -> Unit raise {
  self.driver.set_frame_time(self.driver.frame_ms() + ms)
  self.frame_with(spell_shaper)
}

///|
fn Fx::check_words(self : Fx) -> Unit raise {
  self.frame_with(spell_shaper)
  self.frame_with(spell_shaper)
  self.after(270)
  self.after(18)
}

///|
fn Fx::typo_menu(self : Fx, node : @signal.NodeHandle) -> Array[String] raise {
  let r = self.driver.text_range_rects(node, 0, 3)[0]
  self.driver.push_pointer(r.x + 4, r.y + r.h / 2, Down, button=Secondary)
  self.frame_with(spell_shaper)
  self.frame_with(spell_shaper)
  self.ax().filter(r => r.role == 9U).map(r => r.label)
}

///|
test "spelling: suggestions replace via the field, ignore and learn need explicit picks" {
  for pick in 0..<3 {
    let f = layered_fx()
    let buf = @signal.TextBuffer::new(f.scope, initial="teh cat")
    let node = f.ui.text_input(f.scope, f.root, 22UL, buf)
    let learned = []
    let port : @widgets.SpellPort = {
      check: (_, _, _, done) => done([(-1, 2), (0, 999), (0, 3)]),
      suggest: (_, word, _, done) => {
        done([if word == "teh" { "the" } else { "!" }])
      },
      learn: (word, _) => learned.push(word),
    }
    assert_true(f.ui.spellcheck(node, port))
    let secret = f.driver
      .mount_secret_field(
        f.scope,
        f.root,
        23UL,
        @signal.SecretBuffer::new(f.scope),
      )
      .unwrap()
    assert_false(f.ui.spellcheck(secret, port))
    f.check_words()
    assert_eq(f.typo_menu(node), ["the", "Ignore", "Learn"])
    assert_true(learned.is_empty())
    for _ in 0..<pick {
      f.press(@engine.vk_down) |> ignore
      f.frame_with(spell_shaper)
    }
    f.press(@engine.vk_return) |> ignore
    f.frame_with(spell_shaper)
    assert_eq(learned, if pick == 2 { ["teh"] } else { [] })
    if pick == 0 {
      assert_eq(buf.text(), "the cat")
      assert_true(buf.undo())
      assert_eq(buf.text(), "teh cat")
    } else {
      assert_eq(buf.text(), "teh cat")
      assert_true(f.typo_menu(node).is_empty())
    }
  }
}

///|
test "spelling: one changed paragraph per tick, stale answers discarded, active spelling language" {
  let f = layered_fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="teh\ncat", multiline=true)
  let tag = f.scope.signal("de-DE")
  let ui = f.ui.with_words(@widgets.words_for_language(() => tag.get()))
  let node = ui.text_input(f.scope, f.root, 22UL, buf, input_h=80)
  let asks = []
  let replies : Array[(Array[(Int32, Int32)]) -> Unit] = []
  assert_true(
    ui.spellcheck(node, {
      check: (_, s, l, k) => {
        asks.push((s, l))
        replies.push(k)
      },
      suggest: (_, _, _, k) => k([]),
      learn: (_, _) => (),
    }),
  )
  f.frame_with(spell_shaper)
  f.after(80)
  assert_true(asks.is_empty())
  f.after(270)
  f.after(18)
  assert_eq(asks, [("teh", "de-DE")])
  f.after(18)
  replies[1]([])
  buf.set_text("and\ncat") |> ignore
  replies[0]([(0, 3)])
  f.check_words()
  f.after(18)
  assert_eq(asks, [("teh", "de-DE"), ("cat", "de-DE"), ("and", "de-DE")])
  assert_true(f.typo_menu(node).is_empty())
  tag.set("en-GB")
  f.check_words()
  f.after(18)
  assert_eq(asks[4], ("cat", "en-GB"))
}

///|
test "spelling: a focused caret suppresses the current word and late suggestions precede actions" {
  let f = layered_fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="teh cat")
  let enabled = f.scope.signal(true)
  let node = f.ui.text_input(f.scope, f.root, 22UL, buf, enabled=() => {
    enabled.get()
  })
  let mut reply : (Array[String]) -> Unit = _ => ()
  assert_true(
    f.ui.spellcheck(node, {
      check: (_, _, _, done) => done([(0, 3)]),
      suggest: (_, _, _, done) => reply = done,
      learn: (_, _) => (),
    }),
  )
  f.check_words()
  f.driver.focus_id(node.id()) |> ignore
  buf.apply_selector(@engine.sel_move_to_beginning_of_line) |> ignore
  f.frame_with(spell_shaper)
  assert_eq(buf.selection(), (0, 0))
  assert_true(f.typo_menu(node).is_empty())
  buf.apply_selector(@engine.sel_move_to_end_of_line) |> ignore
  f.frame_with(spell_shaper)
  assert_eq(f.typo_menu(node), ["Ignore", "Learn"])
  reply(["the", "ten"])
  f.frame_with(spell_shaper)
  f.frame_with(spell_shaper)
  assert_eq(f.ax().filter(r => r.role == 9U).map(r => r.label), [
    "the", "ten", "Ignore", "Learn",
  ])
  f.press(@engine.vk_escape) |> ignore
  enabled.set(false)
  f.frame_with(spell_shaper)
  assert_true(f.typo_menu(node).is_empty())
}

///|
test "packet check: red waves only on requested words" {
  for multiline in [false, true] {
    let f = layered_fx()
    let buf = @signal.TextBuffer::new(
      f.scope,
      initial=if multiline { "teh\nword" } else { "teh word" },
      multiline~,
    )
    let field = f.ui.text_input(f.scope, f.root, 33UL, buf, input_h=80)
    assert_true(
      f.ui.spellcheck(field, {
        check: (_, p, _, k) => {
          k(if p.has_prefix("teh") { [(0, 3)] } else { [] })
        },
        suggest: (_, _, _, k) => k([]),
        learn: (_, _) => (),
      }),
    )
    f.check_words()
    let red = @nb.Color::rgb(220, 40, 40)
    let packet = @engine.decode_packet(f.driver.staged_packet().unwrap())
    let wave = packet.quads.filter(q => q.fill == red)
    assert_true(wave.length() > 3)
    assert_true(wave.any(q => q.y != wave[0].y))
    assert_true(wave.all(q => q.w <= 2 && q.h == 1))
    f.driver.focus_id(field.id()) |> ignore
    buf.apply_selector(@engine.sel_move_to_beginning_of_line) |> ignore
    f.frame_with(spell_shaper)
    if !multiline {
      let packet = @engine.decode_packet(f.driver.staged_packet().unwrap())
      assert_false(packet.quads.any(q => q.fill == red))
    }
  }
}
