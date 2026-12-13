///|
let p51b_focusable_flag : UInt32 = 0x200U

///|
// Bit 9 lies in the second byte of the first record's flags field.
let p51b_flags_high_offset : Int32 = @element.nbax_header_bytes + 56 + 1

///|
fn p51b_focus_packet(
  view : (Unit) -> @element.Element[Unit],
  nbax_v2~ : Bool,
) -> FixedArray[Byte] raise {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view,
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, (), 160.0, 100.0, 1.0)
  rt.set_ax_capture(true)
  if nbax_v2 {
    rt.set_shell_caps(@element.shell_cap_nbax_v2)
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(rt.frame([], 1UL, shaper, fn(_) { Accepted }), Some(Accepted))
  let snap = rt.capture_ax_snapshot().unwrap()
  rt.encode_next_ax_packet(snap, nbax_v2~).bytes
}

///|
test "p51b Runtime encodes NBAX v2 focusability independently of press" {
  let enabled = @element.ax_node_flag_enabled
  let press = @element.ax_node_flag_press
  let focusable = p51b_focusable_flag
  let cases : Array[(String, @element.Element[Unit], UInt32)] = [
    ("role only", @element.div().ax(role=CheckBox(false)), enabled),
    (
      "disabled focusable",
      @element.div().ax(role=CheckBox(false)).focusable().disabled(),
      0U,
    ),
    (
      "focusable without click",
      @element.div().ax(role=CheckBox(false)).focusable(),
      enabled | focusable,
    ),
    (
      "click without focusable",
      @element.div().ax(role=CheckBox(false)).on_click(()),
      enabled | press,
    ),
    (
      "focusable with click",
      @element.div().ax(role=CheckBox(false)).focusable().on_click(()),
      enabled | focusable | press,
    ),
    (
      "focusable radio group",
      @element.div().ax(role=RadioGroup).focusable(),
      enabled | focusable,
    ),
    (
      "focusable radio button",
      @element.div().ax(role=RadioButton(false)).focusable(),
      enabled | focusable,
    ),
    (
      "focusable switch",
      @element.div().ax(role=Switch(false)).focusable(),
      enabled | focusable,
    ),
  ]
  for entry in cases {
    let (label, control, expected) = entry
    let bytes = p51b_focus_packet(fn(_) { control }, nbax_v2=true)
    let wire_focusable = (bytes[p51b_flags_high_offset].to_uint() << 8) &
      focusable
    assert_eq(wire_focusable, expected & focusable, msg=label)
    let nodes = @element.decode_nbax_v2(bytes).unwrap().nodes
    assert_eq(nodes.length(), 1, msg=label)
    assert_eq(
      nodes[0].flags & (enabled | press | focusable),
      expected,
      msg=label,
    )
  }
}

///|
fn p51b_inject_focusable_flag(bytes : FixedArray[Byte]) -> Unit {
  let offset = p51b_flags_high_offset
  bytes[offset] = (bytes[offset].to_uint() | (p51b_focusable_flag >> 8)).to_byte()
}

///|
test "p51b NBAX decoders reject focusable on legacy and disabled records" {
  let legacy = fn(_) { @element.div().ax(role=Button).focusable() }
  let disabled = fn(_) {
    @element.div().ax(role=Switch(false)).focusable().disabled()
  }
  let legacy_v2 = p51b_focus_packet(legacy, nbax_v2=true)
  let disabled_v2 = p51b_focus_packet(disabled, nbax_v2=true)
  let v1 = p51b_focus_packet(legacy, nbax_v2=false)

  for
    entry in [("legacy v2 role", legacy_v2), ("disabled v2 role", disabled_v2)] {
    let (label, bytes) = entry
    let decoded = @element.decode_nbax_v2(bytes).unwrap()
    assert_eq(decoded.nodes[0].flags & p51b_focusable_flag, 0U, msg=label)
    p51b_inject_focusable_flag(bytes)
    assert_true(@element.decode_nbax_v2(bytes) is Err(_), msg=label)
  }
  assert_true(@element.decode_nbax_v1(v1) is Ok(_))
  p51b_inject_focusable_flag(v1)
  assert_true(@element.decode_nbax_v1(v1) is Err(_))
}
