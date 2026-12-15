///|
test "p51b5 text_input_view publishes and clears errors for single-line and multiline fields" {
  let error_text = "Enter at least three characters"
  for multiline in [false, true] {
    let app : @element.App[String, String] = {
      update: (_, error) => error,
      view: error => {
        @base.text_input_view(
          @base.TextInputModel::new(text="ab"),
          _ => error,
          @base.Theme::dark(),
          55UL,
          label="Name",
          error~,
          multiline~,
        )
      },
      on_host: _ => None,
    }
    let harness = ControlsHarness::new(app, error_text)
    let rt = harness.rt
    let snap = rt.capture_ax_snapshot().unwrap()
    let input = snap.nodes
      .search_by(node => {
        if multiline {
          node.role is TextArea
        } else {
          node.role is TextField
        }
      })
      .unwrap()
    assert_eq(snap.nodes[input].label, "Name")
    assert_eq(rt.ax_invalid_ids(snap), [snap.nodes[input].packed_id])
    assert_eq(
      snap.nodes
      .filter(node => node.role is ErrorMessage)
      .map(node => (node.label, node.row_index)),
      [(error_text, input)],
    )

    let packet = rt.encode_next_ax_packet(snap, nbax_v5=true)
    let decoded = @element.decode_nbax_v5(packet.bytes).unwrap()
    let invalid = @element.ax_node_flag_invalid
    assert_eq(decoded.nodes[input].flags & invalid, invalid)
    assert_eq(
      decoded.nodes
      .filter(node => node.role is ErrorMessage)
      .map(node => (node.label, node.row_index, node.flags)),
      [(error_text, input, @element.ax_node_flag_enabled)],
    )

    let packet = rt.encode_next_ax_packet(snap, nbax_v4=true)
    let legacy = @element.decode_nbax_v4(packet.bytes).unwrap()
    assert_false(legacy.nodes.any(node => node.role is ErrorMessage))
    assert_false(legacy.nodes.any(node => (node.flags & invalid) != 0U))
    let messages = legacy.nodes.filter(node => node.label == error_text)
    assert_eq(messages.length(), 1)
    assert_true(messages[0].role is StaticText)
    assert_eq(messages[0].row_index, -1)

    rt.dispatch_msg("")
    harness.frame([])
    let cleared = rt.capture_ax_snapshot().unwrap()
    assert_true(
      cleared.nodes.any(node => node.packed_id == snap.nodes[input].packed_id),
    )
    assert_true(rt.ax_invalid_ids(cleared).is_empty())
    assert_false(cleared.nodes.any(node => node.role is ErrorMessage))
    let packet = rt.encode_next_ax_packet(cleared, nbax_v5=true)
    let decoded = @element.decode_nbax_v5(packet.bytes).unwrap()
    assert_false(decoded.nodes.any(node => (node.flags & invalid) != 0U))
    assert_false(decoded.nodes.any(node => node.role is ErrorMessage))
  }
}
