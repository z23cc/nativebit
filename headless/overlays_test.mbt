///|
let overlay_opener_key : UInt64 = @element.hash_key_str(
  "headless-overlay-opener",
)

///|
let overlay_outside_key : UInt64 = @element.hash_key_str(
  "headless-overlay-outside",
)

///|
let overlay_panel_key : UInt64 = @element.hash_key_str("headless-overlay-panel")

///|
let overlay_action_key : UInt64 = @element.hash_key_str(
  "headless-overlay-action",
)

///|
fn overlay_main() -> @element.Element[String] {
  @element.div()
  .row()
  .padding(24.0)
  .gap(80.0)
  .children([
    @headless.button("Open", "open", overlay_opener_key, compact_skin),
    @headless.button("Outside", "outside", overlay_outside_key, compact_skin),
  ])
}

///|
fn overlay_action() -> @element.Element[String] {
  @headless.button("Apply", "apply", overlay_action_key, compact_skin)
}

///|
fn overlay_dismiss_message(reason : @element.DismissReason) -> String {
  match reason {
    Cancel => "cancel"
    OutsideClick => "outside-dismiss"
    AnchorLost => "anchor-lost"
  }
}

///|
fn open_test_overlay(
  entry : @element.OverlayEntry[String],
) -> ControlHarness raise {
  let app : @element.App[Array[String], String] = {
    update: (messages, msg) => messages + [msg],
    view: messages => {
      let layers = if messages is ["open", ..] &&
        !messages.contains("cancel") &&
        !messages.contains("outside-dismiss") {
        [entry]
      } else {
        []
      }
      @element.layer_stack(overlay_main(), layers)
    },
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(app, [], 320.0, 240.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  let h : ControlHarness = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    icons: @engine.DeterministicIconPort::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    time: 1000UL,
  }
  h.frame([])
  h.click(overlay_opener_key)
  assert_eq(h.rt.state(), ["open"])
  h
}

///|
test "headless tooltip follows anchor focus and toast stays passive" {
  let tooltip_key = @element.hash_key_str("headless-tooltip")
  let toast_key = @element.hash_key_str("headless-toast")
  let h = ControlHarness::new(() => {
    let tip = @headless.tooltip(
      "Opens settings",
      @element.text("Settings"),
      tooltip_key,
      overlay_opener_key,
    )
    let toast = @headless.toast(
      "Saved",
      @element.text("Changes saved"),
      toast_key,
    )
    @element.layer_stack(overlay_main(), [tip, toast])
  })
  let scene = h.rt.scene()
  assert_false(scene.find_unique_by_key(tooltip_key).is_present())
  h.key(@engine.vk_tab)
  h.assert_focus(overlay_opener_key)
  let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
  assert_true(
    nodes.any(node => node.label == "Opens settings" && node.role is Tooltip),
  )
  assert_true(nodes.any(node => node.label == "Saved" && node.role is Status))
  assert_false(
    nodes.any(node => node.label == "Settings" || node.label == "Changes saved"),
  )

  h.key(@engine.vk_tab)
  h.assert_focus(overlay_outside_key)
  assert_false(scene.find_unique_by_key(tooltip_key).is_present())
  h.click(toast_key)
  h.key(@engine.vk_escape)
  assert_true(scene.find_unique_by_key(toast_key).is_present())
  assert_eq(h.rt.state(), [])
}

///|
test "headless dialog exposes modal semantics and traps focus until dismissed" {
  let h = open_test_overlay(
    @headless.dialog(
      "Confirm changes",
      overlay_action(),
      overlay_dismiss_message,
      overlay_panel_key,
    ),
  )
  let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
  assert_true(
    nodes.any(node => {
      node.label == "Confirm changes" && node.role is ModalDialog
    }),
  )
  assert_false(nodes.any(node => node.label == "Outside"))
  h.assert_focus(overlay_action_key)
  h.key(@engine.vk_tab)
  h.assert_focus(overlay_action_key)

  h.click(overlay_outside_key)
  assert_eq(h.rt.state(), ["open", "outside-dismiss"])
  h.frame([])
  h.assert_focus(overlay_opener_key)
}

///|
test "headless popover is a nonmodal group below its anchor and Escape cancels" {
  let h = open_test_overlay(
    @headless.popover(
      "Settings",
      overlay_action(),
      overlay_dismiss_message,
      overlay_panel_key,
      overlay_opener_key,
    ),
  )
  let nodes = h.rt.capture_ax_snapshot().unwrap().nodes
  assert_true(nodes.any(node => node.label == "Settings" && node.role is Group))
  assert_true(nodes.any(node => node.label == "Outside" && node.role is Button))
  let scene = h.rt.scene()
  let anchor = scene
    .abs_rect(scene.find_unique_by_key(overlay_opener_key))
    .unwrap()
  let panel = scene
    .abs_rect(scene.find_unique_by_key(overlay_panel_key))
    .unwrap()
  assert_eq(panel.x, anchor.x)
  assert_true(panel.y >= anchor.y + anchor.h)
  h.assert_focus(overlay_action_key)

  h.key(@engine.vk_escape)
  assert_eq(h.rt.state(), ["open", "cancel"])
  h.frame([])
  assert_false(scene.find_unique_by_key(overlay_panel_key).is_present())
  h.assert_focus(overlay_opener_key)
}

///|
test "headless popover lets the app opt out of outside dismissal" {
  for dismiss_on_outside in [true, false] {
    let h = open_test_overlay(
      @headless.popover(
        "Settings",
        overlay_action(),
        overlay_dismiss_message,
        overlay_panel_key,
        overlay_opener_key,
        dismiss_on_outside~,
      ),
    )
    h.click(overlay_outside_key)
    h.frame([])
    let panel = h.rt.scene().find_unique_by_key(overlay_panel_key)
    if dismiss_on_outside {
      assert_eq(h.rt.state(), ["open", "outside-dismiss"])
      assert_false(panel.is_present())
    } else {
      assert_eq(h.rt.state(), ["open", "outside"])
      assert_true(panel.is_present())
      h.assert_focus(overlay_outside_key)
    }
  }
}

///|
test "headless popover configures autofocus and focus restoration independently" {
  for (autofocus, restore_focus) in [(false, true), (true, false)] {
    let h = open_test_overlay(
      @headless.popover(
        "Settings",
        overlay_action(),
        overlay_dismiss_message,
        overlay_panel_key,
        overlay_opener_key,
        autofocus~,
        restore_focus~,
      ),
    )
    h.assert_focus(
      if autofocus {
        overlay_action_key
      } else {
        overlay_opener_key
      },
    )
    h.click(overlay_action_key)
    assert_eq(h.rt.state(), ["open", "apply"])
    h.assert_focus(overlay_action_key)
    h.key(@engine.vk_escape)
    assert_eq(h.rt.state(), ["open", "apply", "cancel"])
    h.frame([])
    if restore_focus {
      h.assert_focus(overlay_opener_key)
    } else {
      assert_false(h.rt.scene().focused_id().is_present())
    }
  }
}
