///|
test "ViewMemo uses custom equality and keeps cumulative counts across clear" {
  let builds = []
  let memo : @element.ViewMemo[(String, Int32), Unit] = @element.ViewMemo::by(
    input => {
      builds.push(input)
      @element.text(input.0)
    },
    (left, right) => left.0 == right.0,
  )
  let stats = fn() {
    let s = memo.stats()
    (s.builds, s.reuses, s.last)
  }

  assert_eq(stats(), (0UL, 0UL, None))
  ignore(memo.render(("first", 1)))
  assert_eq(stats(), (1UL, 0UL, Some(@element.Cold)))
  ignore(memo.render(("first", 2)))
  assert_eq(stats(), (1UL, 1UL, Some(@element.Reused)))
  ignore(memo.render(("second", 2)))
  assert_eq(stats(), (2UL, 1UL, Some(@element.InputsChanged)))

  memo.clear()
  assert_eq(stats(), (2UL, 1UL, None))
  ignore(memo.render(("second", 2)))
  assert_eq(stats(), (3UL, 1UL, Some(@element.Cold)))
  assert_eq(builds, [("first", 1), ("second", 2), ("second", 2)])
}

///|
priv enum ViewMemoTestMsg {
  SetView(String, Bool)
  Record(String)
}

///|
test "ViewMemo isolates frame-local children and keymaps and preserves runtime actions and AX" {
  let base_chord = @engine.chord_char(@engine.mod_meta, 's')
  let extra_chord = @engine.chord_char(@engine.mod_meta, 'k')
  let memo : @element.ViewMemo[String, ViewMemoTestMsg] = @element.ViewMemo::new(label => {
      @element.div()
      .col()
      .keymap([(base_chord, 1U)], _ => Record("base " + label))
      .child(
        @element.div()
        .key_str("memo-button")
        .w_pt(100.0)
        .h_pt(30.0)
        .ax(role=Button, label~)
        .on_click(Record("press " + label)),
      )
    },
  )
  let actions : Array[String] = []
  let app : @element.App[(String, Bool), ViewMemoTestMsg] = {
    update: fn(state, msg) {
      match msg {
        SetView(label, extra) => (label, extra)
        Record(action) => {
          actions.push(action)
          state
        }
      }
    },
    view: fn(state) {
      let root = memo.render(state.0)
      if state.1 {
        root
        .keymap([(extra_chord, 2U)], _ => Record("extra"))
        .child(
          @element.div()
          .w_pt(100.0)
          .h_pt(30.0)
          .ax(role=Button, label="Frame only"),
        )
      } else {
        root
      }
    },
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(app, ("First", true), 240.0, 120.0, 1.0)
  rt.set_ax_capture(true)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let accept = fn(_packet) { @engine.SubmitResult::Accepted }
  let mut now = 1000UL
  for
    (label, extra, decision, builds) in [
      ("First", true, @element.Cold, 1UL),
      ("First", true, @element.Reused, 1UL),
      ("First", false, @element.Reused, 1UL),
      ("Second", false, @element.InputsChanged, 2UL),
    ] {
    rt.dispatch_msg(SetView(label, extra))
    assert_eq(rt.frame([], now, shaper, accept), Some(Accepted))
    let stats = memo.stats()
    assert_eq((stats.last, stats.builds), (Some(decision), builds))

    let snapshot = rt.capture_ax_snapshot().unwrap()
    let buttons = snapshot.nodes.filter(node => node.role is Button)
    assert_eq(
      buttons.map(node => node.label),
      if extra {
        [label, "Frame only"]
      } else {
        [label]
      },
    )
    assert_true(buttons[0].pressable)
    assert_true(rt.apply_ax_action(Press(buttons[0].packed_id)))

    let mods = @engine.mod_meta
    ignore(
      rt.frame(
        [
          Key(1U, now + 10UL, 1U, mods, Down, false, false, 0U, 0UL, "s", []),
          Key(1U, now + 20UL, 40U, mods, Down, false, false, 0U, 0UL, "k", []),
        ],
        now + 20UL,
        shaper,
        accept,
      ),
    )
    assert_eq(actions, [
      "press " + label,
      if extra {
        "extra"
      } else {
        "base " + label
      },
    ])
    actions.clear()
    now += 1000UL
  }
}

///|
test "ViewMemo treats sibling openings with the same numeric ID as different inputs" {
  let parent = @element.ModuleSet::new("parent")
  let left = parent.open("child")
  let right = parent.open("child")
  let left_ref = left.active_ref()
  let left_updated_ref = left.replace(left_ref.id, "updated").active_ref()
  let right_ref = right.active_ref()
  assert_eq(left_ref.id, right_ref.id)
  assert_true(left_ref == left_updated_ref)
  assert_true(left_ref != right_ref)

  let memo : @element.ViewMemo[@element.ModuleRef, Unit] = @element.ViewMemo::new(_ => {
      @element.div()
    },
  )
  ignore(memo.render(left_ref))
  ignore(memo.render(left_updated_ref))
  assert_true(memo.stats().last is Some(Reused))
  ignore(memo.render(right_ref))
  assert_true(memo.stats().last is Some(InputsChanged))
}
