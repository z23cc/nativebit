///|
fn p60_image_frame(
  view : () -> @element.Element[Unit],
  caps~ : UInt32 = @engine.host_cap_all,
) -> @element.Runtime[Unit, Unit] raise {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) { view() },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, (), 160.0, 100.0, 1.0)
  rt.set_host_caps(caps)
  assert_eq(
    rt.frame_with_host_ext(
      [],
      1_000UL,
      @engine.DeterministicMetricsShaper::new(),
      @engine.DeterministicIconPort::new(),
      @element.NoopHostOutbound::new(),
      @element.MemoryClipboard::new(),
      fn(_, _) { Accepted },
    ),
    Some(Accepted),
  )
  rt
}

///|
fn p60_image_under_pressure(
  image : @element.Element[Unit],
  row : Bool,
) -> @element.Element[Unit] {
  let parent = @element.div().w_pt(24.0).h_pt(16.0)
  let parent = if row { parent.row() } else { parent.col() }
  @element.div().child(parent.child(image))
}

///|
fn p60_decode_image_frame(
  rt : @element.Runtime[Unit, Unit],
  has_surface : Bool,
) -> (@engine.DecodedPacket, @engine.DecodedSidecar?) raise {
  let tree = rt.capture_inspector_snapshot().unwrap()
  assert_eq(tree.nodes.length(), 3)
  let parent = tree.nodes[1]
  let image = tree.nodes[2]
  assert_eq(image.parent_idx, 1)
  assert_eq((parent.layout_rect.w, parent.layout_rect.h), (24.0, 16.0))
  assert_eq((image.layout_rect.w, image.layout_rect.h), (40.0, 30.0))
  assert_eq(image.has_surface, has_surface)
  @engine.decode_sidecar_ext(
    rt.last_accepted_packet().unwrap(),
    rt.last_accepted_sidecar(),
    rt.effective_caps(),
  )
}

///|
test "image placeholders paint the theme input color and keep their size" {
  let theme = @base.Theme::light()
  let sources : Array[@base.ImageSource] = [
    Loading,
    Failed,
    Ready(@engine.SurfaceRef::invalid()),
    Ready({ id: 0U, gen: 9U, }),
    Ready({ id: 7U, gen: 0U, }),
  ]
  for source in sources {
    for row in [true, false] {
      let rt = p60_image_frame(fn() {
        p60_image_under_pressure(
          @base.image(source, 40.0, 30.0, theme, alt="Preview"),
          row,
        )
      })
      let (frame, sidecar) = p60_decode_image_frame(rt, false)
      assert_true(sidecar is None)
      assert_eq(frame.quads.length(), 1)
      let quad = frame.quads[0]
      assert_eq((quad.w, quad.h), (40.0, 30.0))
      assert_eq(quad.fill, theme.bg_input)
    }
  }
}

///|
test "ready image submits its surface, forwards fit and alpha, and keeps its fallback" {
  let theme = @base.Theme::dark()
  let surface = @engine.MockSurfacePort::new().create(12, 8)
  let default_view = fn() {
    p60_image_under_pressure(
      @base.image(Ready(surface), 40.0, 30.0, theme, alt="Preview"),
      true,
    )
  }
  let custom_view = fn() {
    p60_image_under_pressure(
      @base.image(
        Ready(surface),
        40.0,
        30.0,
        theme,
        alt="Preview",
        fit=TopLeft1to1,
        straight_alpha=true,
      ),
      false,
    )
  }
  for (view, expected_flags) in [(default_view, 0U), (custom_view, 0x101U)] {
    let (frame, ext) = p60_decode_image_frame(p60_image_frame(view), true)
    let sidecar = ext.unwrap()
    assert_eq(sidecar.header.required_caps, @engine.host_cap_offscreen_surface)
    assert_eq(sidecar.entries.length(), 1)
    guard! sidecar.entries[0] is SurfaceQuad(ordinal, id, gen, _, flags)
    assert_eq((id, gen, flags), (surface.id, surface.gen, expected_flags))
    guard! frame.cmds[ordinal.reinterpret_as_int()] is DrawQuadRange(first, 1U)
    assert_eq(frame.quads.length(), 1)
    let quad = frame.quads[first.reinterpret_as_int()]
    assert_eq((quad.w, quad.h), (40.0, 30.0))
    assert_eq(quad.fill, theme.bg_input)
  }
  let (fallback, ext) = p60_decode_image_frame(
    p60_image_frame(custom_view, caps=0U),
    true,
  )
  assert_true(ext is None)
  assert_eq(fallback.quads.length(), 1)
  let quad = fallback.quads[0]
  assert_eq((quad.w, quad.h), (40.0, 30.0))
  assert_eq(quad.fill, theme.bg_input)
}

///|
test "image alt exports as passive NBAX StaticText and decorative images are omitted" {
  let theme = @base.Theme::light()
  let surface = @engine.MockSurfacePort::new().create(16, 12)
  let sources : Array[(@base.ImageSource, String)] = [
    (Ready(surface), "Ready preview"),
    (Loading, "Loading preview"),
    (Failed, "Failed preview"),
    (Ready(@engine.SurfaceRef::invalid()), "Unavailable preview"),
  ]
  let rt = p60_image_frame(fn() {
    let root = @element.div().row().ax(role=Group, label="Image previews")
    for (source, alt) in sources {
      let _ = root
        .child(@base.image(source, 16.0, 12.0, theme, alt~))
        .child(
          @base.image(
            source,
            16.0,
            12.0,
            theme,
            alt="Decorative \{alt}",
            decorative=true,
          ),
        )
    }
    root
  })
  let frame = @engine.decode_packet(rt.last_accepted_packet().unwrap())
  assert_eq(frame.quads.length(), 2 * sources.length())
  rt.set_ax_capture(true)
  let snapshot = rt.capture_ax_snapshot().unwrap()
  let packet = rt.encode_next_ax_packet(snapshot)
  let wire = @element.decode_nbax_v1(packet.bytes).unwrap()
  assert_eq(wire.nodes[0].label, "Image previews")
  let images = wire.nodes[1:].to_owned()
  assert_eq(images.map(node => node.label), sources.map(pair => pair.1))
  let action_flags = @element.ax_node_flag_press |
    @element.ax_node_flag_focusable |
    @element.ax_node_flag_settable
  for node in images {
    assert_eq(node.parent_idx, 0)
    assert_true(node.role is StaticText)
    assert_eq(node.flags & action_flags, 0U)
    assert_false(rt.apply_ax_action(Press(node.packed_id)))
    assert_false(rt.apply_ax_action(Focus(node.packed_id)))
    assert_false(rt.apply_ax_action(SetValue(node.packed_id, "edited")))
  }
}
