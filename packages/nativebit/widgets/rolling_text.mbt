///|
/// How long a character that rolled out stays mounted, longer than its spring takes to leave.
let roll_keep_ms : Int32 = 700

///|
/// More changes than this within `roll_keep_ms` drop the character that left first.
let roll_glyphs_max : Int32 = 4

///|
fn roll_line(size : Float) -> Float {
  (size * 1.35).ceil()
}

///|
priv struct RollGlyph {
  id : UInt64
  text : String
  /// Where it comes in from: `1` below, `-1` above, `0` when it was there from the start.
  from : Int32
}

///|
priv struct RollText {
  /// Last character first, so that an index is a place.
  places : Array[String]
  way : Int32
}

///|
/// Which way a change rolls: `-1`, downwards, when the number in the text gets smaller. The digits
/// are compared alone, so both texts need the same count of decimals.
fn roll_way(old : String, new : String) -> Int32 {
  let digits = (s : String) => {
    let out : Array[Char] = []
    for c in s {
      if c is ('0'..<='9') && !(out.is_empty() && c == '0') {
        out.push(c)
      }
    }
    out
  }
  let negative = (s : String) => s.has_prefix("-") || s.has_prefix("−")
  let a = digits(old)
  let b = digits(new)
  let grows = match (negative(old), negative(new)) {
    (true, false) => true
    (false, true) => false
    (minus, _) => {
      let order = if a.length() != b.length() {
        b.length() - a.length()
      } else {
        b.compare(a)
      }
      if minus {
        order <= 0
      } else {
        order >= 0
      }
    }
  }
  if grows {
    1
  } else {
    -1
  }
}

///|
/// The characters of `text` as a reader counts them.
fn graphemes(text : String) -> Array[String] {
  let out : Array[String] = []
  let mut start = 0
  while start < text.length() {
    let end = @graphemes.next_boundary(text, start)
    out.push(text.unsafe_substring(start~, end~))
    start = end
  }
  out
}

///|
/// One line of text whose characters roll to a new value: up when the number in it grows, down when
/// it falls. Places are matched from the right, so in "99" turning into "100" the units stay the
/// units, and a character that stays the same stands still. An accented letter or an emoji built from
/// several code points is one place.
///
/// Pass the installed extension as `motion`. Without it, and under reduced motion, the new value
/// shows at once. AX reads the new value at once in either case, as one static text.
pub fn Ui::rolling_text(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  text : () -> String,
  size~ : (Metrics) -> Float = m => m.font_size_pt,
  color~ : (Palette) -> @nb.Color = p => p.text_primary,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let root = self.add_box(sc, parent, key)
  // As high without a character as with one.
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(
      Pt(roll_line(size(self.metrics.get()))),
    ),
    direction: Row,
    flex_shrink: 0.0,
  })
  self.driver.set_ax_role(root, Some(StaticText)) |> ignore
  self.bind_ax_label(sc, root, text)
  let shown : @signal.Signal[RollText] = sc.signal({ places: [], way: 0, })
  let trimmed = sc.signal(0)
  let trim = self.driver.timer(sc, () => trimmed.update(n => n + 1))
  let mut last : String? = None
  sc.effect(() => {
    let next = text()
    guard last != Some(next) else { return }
    let moves = motion is Some(ext) && !ext.reduced_motion()
    let way = match last {
      Some(old) if moves => roll_way(old, next)
      _ => 0
    }
    last = Some(next)
    let places = graphemes(next)
    places.rev_in_place()
    shown.set({ places, way, })
    if way != 0 {
      trim.start(roll_keep_ms)
    }
  })
  let slots = part_key(key, 0x524F4C4CUL)
  @signal.for_each_in(
    sc,
    root,
    () => {
      let n = shown.get().places.length()
      Array::makei(n, i => part_key(slots, (n - i).to_uint64()))
    },
    (s, k) => {
      let mut place = 0
      while part_key(slots, (place + 1).to_uint64()) != k {
        place = place + 1
      }
      self.roll_slot(s, k, place, shown, trimmed, size, color, motion)
    },
  )
  root
}

///|
fn Ui::roll_slot(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  place : Int32,
  shown : @signal.Signal[RollText],
  trimmed : @signal.Signal[Int32],
  size : (Metrics) -> Float,
  color : (Palette) -> @nb.Color,
  motion : @signal.WorkbenchExt?,
) -> @signal.NodeHandle {
  let line = () => roll_line(size(self.metrics.get()))
  let slot = self.new_box(sc, key)
  slot.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(line())),
    direction: Column,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  self.driver.set_ax_hidden(slot, true) |> ignore
  // The current character last.
  let glyphs : @signal.Signal[Array[RollGlyph]] = sc.signal([])
  let mut made = 0UL
  sc.effect(() => {
    let now = shown.get()
    guard now.places.get(place) is Some(text) else { return }
    let old = glyphs.peek()
    if old.last() is Some(top) && top.text == text {
      return
    }
    made = made + 1UL
    let next = { id: made, text, from: now.way, }
    glyphs.set(
      if now.way == 0 {
        [next]
      } else {
        let skip = (old.length() + 1 - roll_glyphs_max).max(0)
        [..old[skip:], next]
      },
    )
  })
  sc.effect(() => {
    trimmed.get() |> ignore
    let now = glyphs.peek()
    if now.length() > 1 {
      glyphs.set([now[now.length() - 1]])
    }
  })
  let keys = part_key(key, 0x474C5950UL)
  @signal.for_each_in(
    sc,
    slot,
    () => glyphs.get().map(g => part_key(keys, g.id)),
    (s, k) => {
      let g = glyphs
        .peek()
        .iter()
        .find_first(g => part_key(keys, g.id) == k)
        .unwrap()
      // The way it left, once another one took its place.
      let gone = s.memo(() => {
        let now = glyphs.get()
        match now.search_by(o => o.id == g.id) {
          Some(i) if i + 1 < now.length() => now[i + 1].from
          _ => 0
        }
      })
      let node = self.new_text(s, k, () => g.text, size~, color~)
      // All lie on the first line of the slot: a taller content would make it take the wheel from
      // the list around it. One that leaves keeps its width, so that the slot does not cut it.
      node.bind_layout(() => {
        let base = {
          ..@engine.LayoutStyle::default().with_h(Pt(line())),
          flex_shrink: 0.0,
        }
        if gone.get() == 0 {
          base
        } else {
          { ..base, margin_b: -line(), }
        }
      })
      if motion is Some(ext) {
        let h = sc.graph().untrack(line)
        self.transition(node, ext, [
          @engine.SpringSpec::new(
            TranslateY,
            @engine.SpringConfig::snappy(),
            initial=if g.from == 0 {
              None
            } else {
              Scalar((h * Float::from_int(g.from)).to_double())
            },
          ),
        ])
        |> ignore
        ext.bind_transform(node, () => {
          ..@engine.TransformStyle::default(),
          translate_y_pt: -(line() * Float::from_int(gone.get())),
        })
      }
      node
    },
  )
  slot
}
