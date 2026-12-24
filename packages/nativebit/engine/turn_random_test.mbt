///|
/// Random trees of turns, scrollers, round clips and fields against a slow walk through matrices, and
/// a scene that went through many kinds of frames against a new one. The helpers are in
/// `turn_test.mbt`.
priv struct Dice {
  mut state : UInt32
}

///|
fn Dice::below(self : Dice, n : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 12) % n.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn Dice::from(self : Dice, low : Int32, high : Int32) -> Float {
  Float::from_int(low + self.below(high - low + 1))
}

///|
fn Dice::xform(self : Dice, may_turn : Bool) -> @engine.TransformStyle {
  let xf = if self.below(3) == 0 {
    turned_by(0.0, scale=self.from(8, 13) / 10.0, pivot=self.from(0, 4) / 4.0)
  } else {
    @engine.TransformStyle::default()
  }
  guard may_turn && self.below(2) == 0 else { return xf }
  let rotate : Float = match self.below(3) {
    0 => self.from(-3, 5) * 90.0
    1 => self.from(-1800, 1800) / 7.0
    _ => 0.0
  }
  let skew : Float = if self.below(3) == 0 { self.from(-40, 40) } else { 0.0 }
  { ..xf, rotate, skew, translate_x_pt: self.from(-9, 9), }
}

///|
fn Dice::xforms(
  self : Dice,
  boxes : Array[TurnBox],
) -> Array[@engine.TransformStyle] {
  let depths = []
  let xforms = []
  for b in boxes {
    let depth = if b.parent < 0 { 0 } else { depths[b.parent] }
    let xf = if b.parent < 0 {
      b.xf
    } else {
      self.xform(depth < @engine.max_turn_depth)
    }
    depths.push(
      if xf.rotate != 0.0 || xf.skew != 0.0 {
        depth + 1
      } else {
        depth
      },
    )
    xforms.push(xf)
  }
  xforms
}

///|
/// One tree. Which boxes scroll and which are fields goes by their number.
fn Dice::tree(self : Dice) -> Array[TurnBox] {
  let boxes = [turn_box(-1, 400.0, 300.0)]
  for i in 1..<12 {
    let clip = self.below(2) == 0
    // In the box before or in one around it, so that the boxes are in the order they are painted.
    let mut parent = i - 1
    while parent > 0 && self.below(2) == 0 {
      parent = boxes[parent].parent
    }
    boxes.push(
      turn_box(
        parent,
        self.from(60, 260),
        self.from(50, 220),
        top=self.from(-20, 40),
        left=self.from(-20, 90),
        clip~,
        radius=if clip && self.below(2) == 0 { self.from(5, 25) } else { 0.0 },
      ),
    )
  }
  let xforms = self.xforms(boxes)
  boxes.mapi((i, b) => { ..b, xf: xforms[i], })
}

///|
#derive(Debug)
priv enum FrameKind {
  Turning(Float)
  Upright(Float)
  Presented
  Plain
}

///|
priv struct RandomScene {
  scene : @engine.Scene
  ids : Array[@engine.StableId]
}

///|
fn RandomScene::new(
  boxes : Array[TurnBox],
  scrolled : Array[Double],
) -> RandomScene {
  let scene = turn_scene(boxes)
  let ids = Array::makei(boxes.length(), i => {
    scene.find_unique_by_key((i + 1).to_uint64())
  })
  for i, id in ids {
    if i % 4 == 3 {
      scene.set_control_flags(
        id,
        scene.control_flags_of(id) | @engine.ctrl_text_input,
      )
      |> ignore
    }
  }
  let made = { scene, ids, }
  made.scroll(scrolled)
  made
}

///|
fn RandomScene::scroll(self : RandomScene, to : Array[Double]) -> Unit {
  for i, id in self.ids {
    self.scene.apply_scroll_request(id, 0.0, to[i]) |> ignore
  }
}

///|
/// Draws a frame and gives the answer of the host. What the packet draws.
fn RandomScene::frame(
  self : RandomScene,
  kind : FrameKind,
  answer : @engine.SubmitResult,
) -> (
  Array[@engine.DecodedCmd],
  Array[@engine.NbQuad],
  Array[@engine.SidecarEntry],
) raise {
  let scene = self.scene
  scene.sync_spring_targets(0UL)
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let ext = (caps, scale) => {
    let (base, sidecar, _) = scene.encode_ext(
      400.0,
      300.0,
      scale,
      clear(),
      caps,
    )
    let (base, sidecar) = @engine.decode_sidecar_ext(base, sidecar, caps)
    let entries = match sidecar {
      Some(s) => s.entries
      None => []
    }
    (base.cmds, base.quads, entries)
  }
  let plain = bytes => {
    let base = @engine.decode_packet(bytes)
    (base.cmds, base.quads, [])
  }
  let drawn = match kind {
    Turning(scale) => ext(turn_caps, scale)
    Upright(scale) => ext(@engine.host_cap_all ^ @engine.host_cap_turn, scale)
    Presented => plain(scene.encode_presented(400.0, 300.0, 1.0, clear()))
    Plain => plain(scene.encode(400.0, 300.0, 1.0, clear()))
  }
  if kind is Plain {
    scene.on_submit_result(answer, 400.0, 300.0)
  } else {
    scene.on_submit_result_presented(answer, 400.0, 300.0)
  }
  drawn
}

///|
/// All that the accepted frame says of where the nodes and their texts are.
fn RandomScene::accepted(
  self : RandomScene,
) -> Array[(@engine.ShownNode?, @engine.NodeMap?)] {
  self.ids.map(id => {
    (self.scene.accepted_node(id), self.scene.accepted_text(id))
  })
}

///|
/// The boxes as a frame of `kind` shows them.
fn shown_by(boxes : Array[TurnBox], kind : FrameKind) -> Array[TurnBox] {
  match kind {
    Turning(_) => boxes
    Upright(_) => upright(boxes)
    Presented | Plain =>
      boxes.map(b => {
        ..b,
        radius: 0.0,
        xf: if kind is Plain {
          @engine.TransformStyle::default()
        } else {
          { ..b.xf, rotate: 0.0, skew: 0.0, }
        },
      })
  }
}

///|
/// Compares hits and texts with the matrices. How many points were clear of every edge.
fn RandomScene::check(
  self : RandomScene,
  boxes : Array[TurnBox],
  name : String,
) -> Int32 raise {
  let scene = self.scene
  let rects = self.ids.map(id => scene.abs_rect(id).unwrap())
  let shown = shown_matrices(boxes, scene)
  let back = shown.map(m => m.inverse())
  let mut clear = 0
  for iy in 0..<30 {
    for ix in 0..<40 {
      let (x, y) = (ix.to_double() * 10.0 + 1.3, iy.to_double() * 10.0 + 1.7)
      guard expected_hit(boxes, rects, back, x, y, near=3.0) is Some(want) else {
        continue
      }
      clear += 1
      let got = scene.hit_test_accepted_ext(
        Float::from_double(x),
        Float::from_double(y),
      )
      let got = self.ids.search(got).unwrap_or(-1)
      assert_true(
        got == want,
        msg="\{name}: (\{x}, \{y}) hits box \{got} and not \{want}",
      )
    }
  }
  for i, id in self.ids {
    guard scene.accepted_text(id) is Some(text) else { continue }
    let r = rects[i]
    let (left, top) = scene.scroll_offset_d(id).unwrap()
    let (x, y) = shown[i].point(
      r.x.to_double() + 5.0 - left,
      r.y.to_double() + 7.0 - top,
    )
    let (x, y) = text.unmap_point(Float::from_double(x), Float::from_double(y))
    // Glyphs keep their size in a scaled box that does not zoom its text.
    let (sx, sy) = scene.accepted_node(id).unwrap().map.scale()
    let off_x = (x.to_double() - 5.0 * sx).abs()
    let off_y = (y.to_double() - 7.0 * sy).abs()
    // A quarter turn moves by whole pixels.
    assert_true(
      off_x < 1.5 && off_y < 1.5,
      msg="\{name}: text \{i} is off by \{off_x}, \{off_y}",
    )
  }
  clear
}

///|
test "random turned trees hit as matrices say, and no frame leaves anything to the next" {
  let mut clear = 0
  let mut turned = 0
  for seed in 0..<60 {
    let dice : Dice = { state: seed.reinterpret_as_uint() * 7919U + 5U, }
    let mut boxes = dice.tree()
    let mut scrolled = boxes.map(_ => 0.0)
    let used = RandomScene::new(boxes, scrolled)
    for step in 0..<10 {
      let kind = match dice.below(6) {
        0 => FrameKind::Plain
        1 => Presented
        2 => Upright(dice.from(1, 2))
        n => Turning(Float::from_int(n) / 2.0)
      }
      let name = "seed \{seed} step \{step} \{Repr(kind)}"
      if dice.below(2) == 0 {
        let xforms = dice.xforms(boxes)
        boxes = boxes.mapi((i, b) => { ..b, xf: xforms[i], })
        for i, id in used.ids {
          used.scene.set_node_transform(id, xforms[i], []) |> ignore
        }
      }
      if dice.below(3) == 0 && step > 0 {
        let before = used.accepted()
        let answer : @engine.SubmitResult = if dice.below(2) == 0 {
          Retry
        } else {
          UnsupportedFeature
        }
        used.frame(kind, answer) |> ignore
        assert_true(used.accepted() == before, msg="\{name}: refused")
        continue
      }
      scrolled = scrolled.map(_ => dice.from(0, 50).to_double())
      used.scroll(scrolled)
      let drawn = used.frame(kind, Accepted)
      let fresh = RandomScene::new(boxes, scrolled)
      assert_true(fresh.frame(kind, Accepted) == drawn, msg="\{name}: packet")
      for i, at in fresh.accepted() {
        assert_true(used.accepted()[i] == at, msg="\{name}: box \{i}")
      }
      clear += used.check(shown_by(boxes, kind), name)
      turned += drawn.2.filter(e => e is Turn(_, _)).length()
    }
  }
  assert_true(clear > 200000, msg="\{clear}")
  assert_true(turned > 500, msg="\{turned}")
}
