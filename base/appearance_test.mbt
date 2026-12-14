///|
test "appearance palettes keep geometry and update text input colors" {
  for scheme in [@base.Light, @base.Dark] {
    let teal = @base.Theme::resolve(scheme)
    let indigo = @base.Theme::resolve(scheme, accent=Indigo)
    assert_true(teal.accent != indigo.accent)
    assert_eq(teal.space(Md), indigo.space(Md))
    assert_eq(teal.row_h_pt, indigo.row_h_pt)
    assert_eq(indigo.accent, indigo.focus_ring)
    assert_eq(indigo.accent, indigo.overlay_style.caret_color)
    assert_true(
      teal.overlay_style.selection_bg != indigo.overlay_style.selection_bg,
    )
    let compact = @base.Theme::resolve(scheme, density=Compact)
    assert_eq(teal.accent, compact.accent)
    assert_true(teal.row_h_pt > compact.row_h_pt)
    assert_eq(teal.space(Xl), 24.0F)
    assert_eq(compact.space(Xl), 18.0F)
    assert_true(compact.space(Xs) < compact.space(Sm))
    assert_true(compact.space(Md) < compact.space(Lg))
  }
}

///|
test "segmented controls share radio keyboard and disabled behavior" {
  for disabled in [false, true] {
    let h = p51b3_run(fn() {
      @base.segmented_control(
        "Method",
        [
          @base.RadioOption::new(11UL, "GET", 1),
          @base.RadioOption::new(12UL, "PUT", 2, disabled=true),
          @base.RadioOption::new(13UL, "POST", 3),
        ],
        13UL,
        @base.Theme::resolve(Dark),
        10UL,
        disabled~,
      )
    })
    h.frame([p51_key(@engine.vk_tab)])
    if disabled {
      assert_false(h.rt.scene().focused_id().is_present())
      h.click(11UL)
      assert_eq(h.rt.state(), [])
    } else {
      assert_eq(h.rt.scene().focused_id(), h.id(13UL))
      h.frame([p51_key(@engine.vk_left)])
      assert_eq(h.rt.scene().focused_id(), h.id(11UL))
      h.click(12UL)
      assert_eq(h.rt.state(), [1])
      h.click(13UL)
      assert_eq(h.rt.state(), [1, 3])
    }
  }
}

///|
test "hidden field captions keep the accessible name and badges expose one status" {
  let h = p51b3_run(fn() {
    let t = @base.Theme::resolve(Light)
    @base.column([
      @base.text_input_view(
        @base.TextInputModel::new(text="example"),
        _ => 1,
        t,
        21UL,
        label="Request URL",
        show_label=false,
      ),
      @base.status_badge("HTTP 404", Negative, t),
    ])
  })
  h.frame([])
  assert_true(h.ax_node("Request URL").role is TextField)
  assert_true(h.ax_node("HTTP 404").role is Status)
  let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
  assert_eq(nodes.filter(n => n.label == "Request URL").length(), 1)
  assert_eq(nodes.filter(n => n.label == "HTTP 404").length(), 1)
}
