///|
priv struct WebPreviewState {
  mut scene : @engine.Scene
  arena : @engine.FrameArena
  shaper : @engine.DeterministicMetricsShaper
  queued : Array[@engine.HostEvent]
  mut last_packet : FixedArray[Byte]
  mut dark : Bool
  mut active_card : Int32
  mut clicks : Int32
  mut vw_pt : Float
  mut vh_pt : Float
  mut scale : Float
  mut now_ns : UInt64
  mut dirty_scene : Bool
}

///|
let preview_state : WebPreviewState = {
  scene: @engine.Scene::new(),
  arena: @engine.FrameArena::new(),
  shaper: @engine.DeterministicMetricsShaper::plain(),
  queued: [],
  last_packet: FixedArray::make(0, b'\x00'),
  dark: true,
  active_card: 0,
  clicks: 0,
  vw_pt: 800.0,
  vh_pt: 520.0,
  scale: 2.0,
  now_ns: 1_000_000UL,
  dirty_scene: true,
}

///|
fn sanitize_pos(v : Float, fallback : Float) -> Float {
  let s = @nb.sanitize_float(v)
  if s > 0.0 {
    s
  } else {
    fallback
  }
}

///|
fn rebuild_preview_scene(st : WebPreviewState) -> Unit {
  let arena = st.arena
  arena.clear()
  let bg_root = if st.dark {
    @nb.Color::rgb(13, 17, 26)
  } else {
    @nb.Color::rgb(241, 245, 249)
  }
  let bg_bar = if st.dark {
    @nb.Color::rgb(22, 28, 42)
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
  let bg_card = if st.dark {
    @nb.Color::rgb(30, 38, 56)
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
  let bg_active = if st.dark {
    @nb.Color::rgb(37, 99, 235)
  } else {
    @nb.Color::rgb(59, 130, 246)
  }
  let bg_hover = if st.dark {
    @nb.Color::rgb(45, 58, 86)
  } else {
    @nb.Color::rgb(226, 232, 240)
  }
  let border_c = if st.dark {
    @nb.Color::rgb(56, 68, 96)
  } else {
    @nb.Color::rgb(203, 213, 225)
  }
  let focus_ring = @nb.Color::rgb(56, 189, 248)
  let shadow_c = @nb.Color::rgba(0, 0, 0, if st.dark { 110 } else { 36 })

  let btn_deltas : Array[@engine.StateDelta] = [
    { mask: @engine.state_hover, patch: @engine.patch().bg(bg_hover), },
    {
      mask: @engine.state_focus_visible,
      patch: @engine.patch().outline(2.0, focus_ring, offset_pt=2.0),
    },
  ]

  let root = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(st.vw_pt)).with_h(Pt(st.vh_pt)),
      overflow: Clip,
      pad_l: 16.0,
      pad_r: 16.0,
      pad_t: 16.0,
      pad_b: 16.0,
      gap: 12.0,
    },
    Some({ ..@engine.PaintStyle::default(), bg: bg_root, }),
    -1,
    -1,
  )

  // Header bar with interactive theme toggle button (action_slot = 1)
  let bar = arena.push_box(
    root,
    2UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(48.0)),
      direction: Row,
      align_items: Center,
      justify_content: SpaceBetween,
      flex_shrink: 0.0,
      pad_l: 14.0,
      pad_r: 14.0,
      border_width: 1.0,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: bg_bar,
      border_color: border_c,
      radius: @nb.Corners::all(10.0),
      shadows: [@engine.Shadow::new(shadow_c, blur_pt=8.0, offset_y_pt=2.0)],
    }),
    -1,
    -1,
  )

  // Left brand pill (asymmetric corners exercise NBFP v1 per-corner radii)
  let _ = arena.push_box(
    bar,
    3UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(140.0)).with_h(Pt(20.0)),
      flex_shrink: 0.0,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: bg_active,
      radius: { tl: 10.0, tr: 4.0, br: 10.0, bl: 4.0, },
    }),
    -1,
    -1,
  )

  // Theme toggle button (action_slot = 1)
  let _ = arena.push_box(
    bar,
    4UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(96.0)).with_h(Pt(30.0)),
      flex_shrink: 0.0,
      border_width: 1.0,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: if st.dark {
        @nb.Color::rgb(245, 158, 11)
      } else {
        @nb.Color::rgb(30, 41, 59)
      },
      border_color: border_c,
      radius: @nb.Corners::all(8.0),
    }),
    0,
    1,
    control_flags=@engine.ctrl_focusable,
    state_deltas=btn_deltas,
  )

  // Scrollable card list container
  let list_h = if st.vh_pt > 92.0 { st.vh_pt - 92.0 } else { 40.0 }
  let scroller = arena.push_box(
    root,
    5UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(list_h)),
      overflow: Clip,
      pad_l: 10.0,
      pad_r: 10.0,
      pad_t: 10.0,
      pad_b: 10.0,
      gap: 10.0,
      border_width: 1.0,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: bg_bar,
      border_color: border_c,
      radius: @nb.Corners::all(12.0),
    }),
    -1,
    -1,
  )

  for i = 0; i < 12; i = i + 1 {
    let is_sel = i == st.active_card
    let card_bg = if is_sel { bg_active } else { bg_card }
    let card = arena.push_box(
      scroller,
      100UL + i.to_uint64(),
      {
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(54.0)),
        direction: Row,
        align_items: Center,
        flex_shrink: 0.0,
        pad_l: 12.0,
        pad_r: 12.0,
        gap: 10.0,
        border_width: 1.0,
      },
      Some({
        ..@engine.PaintStyle::default(),
        bg: card_bg,
        border_color: if is_sel {
          focus_ring
        } else {
          border_c
        },
        radius: @nb.Corners::all(8.0),
        shadows: [
          @engine.Shadow::new(
            shadow_c,
            blur_pt=if is_sel { 10.0 } else { 4.0 },
            offset_y_pt=2.0,
          ),
        ],
      }),
      0,
      10 + i,
      control_flags=@engine.ctrl_focusable,
      state_deltas=btn_deltas,
    )
    let swatch = @nb.Color::rgb(
      (60 + i * 14) % 240,
      (130 + i * 9) % 240,
      (220 - i * 8) % 240,
    )
    let _ = arena.push_box(
      card,
      200UL + i.to_uint64(),
      {
        ..@engine.LayoutStyle::default().with_w(Pt(28.0)).with_h(Pt(28.0)),
        flex_shrink: 0.0,
      },
      Some({
        ..@engine.PaintStyle::default(),
        bg: swatch,
        radius: @nb.Corners::all(6.0),
      }),
      -1,
      -1,
    )
    let bar_w : Float = Float::from_int(80 + (i * 23 + st.clicks * 17) % 180)
    let _ = arena.push_box(
      card,
      300UL + i.to_uint64(),
      {
        ..@engine.LayoutStyle::default().with_w(Pt(bar_w)).with_h(Pt(14.0)),
        flex_shrink: 0.0,
      },
      Some({
        ..@engine.PaintStyle::default(),
        bg: if is_sel {
          @nb.Color::rgb(224, 242, 254)
        } else {
          border_c
        },
        radius: @nb.Corners::all(7.0),
      }),
      -1,
      -1,
    )
  }

  arena.set_root(root)
  st.scene.reconcile(arena)
  st.scene.clear_dirty(@engine.dirty_view)
  st.dirty_scene = false
}

///|
fn render_preview_packet(st : WebPreviewState) -> Int32 {
  if st.dirty_scene {
    rebuild_preview_scene(st)
  }
  if (st.scene.dirty_flags() & @engine.dirty_layout) != 0U {
    st.scene.layout(st.vw_pt, st.vh_pt, st.shaper)
    st.scene.clear_dirty(@engine.dirty_layout)
  }
  let clear_c = if st.dark {
    @nb.Color::rgb(13, 17, 26)
  } else {
    @nb.Color::rgb(241, 245, 249)
  }
  let pkt = st.scene.encode(st.vw_pt, st.vh_pt, st.scale, clear_c) catch {
    _ => FixedArray::make(0, b'\x00')
  }
  st.scene.on_submit_result(Accepted, st.vw_pt, st.vh_pt)
  st.last_packet = pkt
  pkt.length()
}

///|
/// Initialize (and fully reset) the pure-engine web preview scene and emit the first NBFP v1 packet.
#export_name("nb_web_init")
pub fn nb_web_init(vw_pt : Float, vh_pt : Float, scale : Float) -> Int32 {
  preview_state.scene = @engine.Scene::new()
  preview_state.arena.clear()
  preview_state.queued.clear()
  preview_state.last_packet = FixedArray::make(0, b'\x00')
  preview_state.dark = true
  preview_state.active_card = 0
  preview_state.clicks = 0
  preview_state.now_ns = 1_000_000UL
  preview_state.vw_pt = sanitize_pos(vw_pt, 800.0)
  preview_state.vh_pt = sanitize_pos(vh_pt, 520.0)
  preview_state.scale = sanitize_pos(scale, 1.0)
  preview_state.dirty_scene = true
  preview_state.scene.mark_dirty(
    @engine.dirty_view | @engine.dirty_layout | @engine.dirty_paint,
  )
  render_preview_packet(preview_state)
}

///|
/// Queue a pointer event from scalar browser coordinates (DOM button: 0=Primary, 1=Aux, 2=Secondary).
#export_name("nb_web_push_pointer")
pub fn nb_web_push_pointer(
  x_pt : Float,
  y_pt : Float,
  phase : Int32,
  btn : Int32,
  seq_id : Int32,
) -> Unit {
  let p : @engine.PointerPhase = match phase {
    0 => Down
    1 => Move
    2 => Up
    _ => Cancel
  }
  let b : @engine.PointerButton = match btn {
    0 => Primary
    2 => Secondary
    _ => Aux
  }
  preview_state.queued.push(
    Pointer(
      1U,
      preview_state.now_ns,
      seq_id.reinterpret_as_uint(),
      p,
      b,
      0U,
      @nb.sanitize_float(x_pt),
      @nb.sanitize_float(y_pt),
    ),
  )
}

///|
/// Queue a scroll event from scalar browser wheel deltas (`precise != 0` for pixel trackpad deltas,
/// `precise == 0` for discrete line/page wheel steps).
#export_name("nb_web_push_scroll")
pub fn nb_web_push_scroll(
  x_pt : Float,
  y_pt : Float,
  dx_pt : Float,
  dy_pt : Float,
  precise : Int32,
) -> Unit {
  preview_state.queued.push(
    Scroll(
      1U,
      preview_state.now_ns,
      None,
      None,
      precise != 0,
      0U,
      @nb.sanitize_float(x_pt),
      @nb.sanitize_float(y_pt),
      @nb.sanitize_float(dx_pt),
      @nb.sanitize_float(dy_pt),
    ),
  )
}

///|
/// Queue a key event from scalar browser keycode/modifiers.
#export_name("nb_web_push_key")
pub fn nb_web_push_key(keycode : Int32, mods : Int32, phase : Int32) -> Unit {
  let kp : @engine.KeyPhase = match phase {
    1 => Up
    2 => Repeat
    _ => Down
  }
  preview_state.queued.push(
    Key(
      1U,
      preview_state.now_ns,
      keycode.reinterpret_as_uint(),
      mods.reinterpret_as_uint() & 0xFFFFU,
      kp,
      false,
      false,
      0U,
      0UL,
      "",
      [],
    ),
  )
}

///|
/// Advance one frame: apply the queued scalar inputs to `Scene` and emit NBFP v1 packet bytes.
#export_name("nb_web_frame")
pub fn nb_web_frame(
  now_ms : Double,
  vw_pt : Float,
  vh_pt : Float,
  scale : Float,
) -> Int32 {
  let next_ns = if !now_ms.is_nan() && !now_ms.is_inf() && now_ms > 0.0 {
    let clamped_ms = if now_ms > 9_000_000_000_000.0 {
      9_000_000_000_000.0
    } else {
      now_ms
    }
    (clamped_ms * 1_000_000.0).to_uint64()
  } else {
    preview_state.now_ns + 16_000_000UL
  }
  if next_ns >= preview_state.now_ns {
    preview_state.now_ns = next_ns
  }
  let nw = sanitize_pos(vw_pt, preview_state.vw_pt)
  let nh = sanitize_pos(vh_pt, preview_state.vh_pt)
  let ns = sanitize_pos(scale, preview_state.scale)
  if nw != preview_state.vw_pt ||
    nh != preview_state.vh_pt ||
    ns != preview_state.scale {
    preview_state.vw_pt = nw
    preview_state.vh_pt = nh
    preview_state.scale = ns
    preview_state.dirty_scene = true
    preview_state.scene.mark_dirty(
      @engine.dirty_view | @engine.dirty_layout | @engine.dirty_paint,
    )
  }

  // Apply the queued inputs. `platform/web` only ever decodes a ring JS wrote, so there is
  // no encoder on a web host's path and none is linked here; `encode_event_ring` stays
  // covered by `engine`'s own tests on all four targets and by the 13 `--script` suites.
  // Every float is already sanitized where it is queued, which is all the ring did to one.
  if !preview_state.queued.is_empty() {
    let evs = preview_state.queued.copy()
    preview_state.queued.clear()
    for ev in evs {
      match ev {
        Pointer(_, _, seq_id, phase, btn, _, x, y) => {
          // Only primary button clicks drive focus/capture/click; moves always update hover.
          let allow = phase is Move || btn is Primary
          if allow {
            match preview_state.scene.apply_pointer(seq_id, phase, x, y) {
              ClickCompleted(_, _, slot) => {
                preview_state.clicks = preview_state.clicks + 1
                if slot == 1 {
                  preview_state.dark = !preview_state.dark
                  preview_state.dirty_scene = true
                  preview_state.scene.mark_dirty(
                    @engine.dirty_view | @engine.dirty_paint,
                  )
                } else if slot >= 10 && slot < 22 {
                  preview_state.active_card = slot - 10
                  preview_state.dirty_scene = true
                  preview_state.scene.mark_dirty(
                    @engine.dirty_view | @engine.dirty_paint,
                  )
                }
              }
              _ => ()
            }
          }
        }
        Scroll(_, ts, sp, mp, precise, _, x, y, dx, dy) => {
          let _ = preview_state.scene.apply_scroll(
            ts, sp, mp, precise, x, y, dx, dy,
          )
        }
        Key(_, _, kc, mods, phase, composing, _, _, _, unmod, _) => {
          let _ = preview_state.scene.apply_key(
            kc, mods, phase, composing, unmod,
          )
        }
        _ => ()
      }
    }
  }
  let _ = preview_state.scene.tick_scroll_inertia(preview_state.now_ns)
  render_preview_packet(preview_state)
}

///|
/// Returns 1 while scroll inertia, settle timers, queued events, or dirty flags require another RAF tick.
#export_name("nb_web_needs_frame")
pub fn nb_web_needs_frame() -> Int32 {
  let dirty = preview_state.scene.dirty_flags()
  if !preview_state.queued.is_empty() ||
    preview_state.dirty_scene ||
    preview_state.scene.has_active_scroll_inertia() ||
    preview_state.scene.has_pending_scroll_settle() ||
    (
      dirty &
      (
        @engine.dirty_view |
        @engine.dirty_layout |
        @engine.dirty_paint |
        @engine.dirty_scroll
      )
    ) !=
    0U {
    1
  } else {
    0
  }
}

///|
#export_name("nb_web_packet_len")
pub fn nb_web_packet_len() -> Int32 {
  preview_state.last_packet.length()
}

///|
#export_name("nb_web_packet_byte")
pub fn nb_web_packet_byte(idx : Int32) -> Int32 {
  if idx < 0 || idx >= preview_state.last_packet.length() {
    -1
  } else {
    preview_state.last_packet[idx].to_int()
  }
}

///|
/// Read little-endian 32-bit word `word_idx` (4 bytes at `word_idx * 4`) from the latest NBFP v1 packet.
#export_name("nb_web_packet_u32")
pub fn nb_web_packet_u32(word_idx : Int32) -> Int32 {
  let word_count = preview_state.last_packet.length() / 4
  if word_idx < 0 || word_idx >= word_count {
    0
  } else {
    let off = word_idx * 4
    let b0 = preview_state.last_packet[off].to_uint()
    let b1 = preview_state.last_packet[off + 1].to_uint()
    let b2 = preview_state.last_packet[off + 2].to_uint()
    let b3 = preview_state.last_packet[off + 3].to_uint()
    (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)).reinterpret_as_int()
  }
}
