///|
fn MediaFx::part(self : MediaFx, salt : UInt64) -> @engine.StableId {
  self.f.scene().find_unique_by_key(part_key_of(70UL, salt))
}

///|
fn MediaFx::position(
  self : MediaFx,
  at : String,
  name : String,
) -> UInt64 raise {
  let ax = self.ax()
  let dialogs = ax.filter(r => r.role == 23U)
  assert_eq(dialogs.map(r => r.label), [name])
  let statuses = ax.filter(r => r.role == 22U)
  assert_eq(statuses.map(r => r.label), [at])
  assert_false(ax.any(r => r.label == "Open"))
  statuses[0].packed
}

///|
test "out of range starts clamp, and changing the list while open updates the dialog and status" {
  let m = media_fx(4)
  m.show(99)
  let last = m.position("4 of 4", "Photo 4")
  m.asked.sort()
  assert_eq(m.asked, ["p2", "p3"])
  let all = m.items.peek()
  m.items.set([all[0], all[1]])
  m.frames()
  let second = m.position("2 of 2", "Photo 2")
  assert_true(second != last)
  m.key(@engine.vk_left)
  let first = m.position("1 of 2", "Photo 1")
  assert_true(first != second)
  m.items.set(all)
  m.frames()
  m.position("1 of 4", "Photo 1") |> ignore
  m.key(@engine.vk_end)
  assert_true(m.position("4 of 4", "Photo 4") != last)
  m.items.set([])
  m.frames()
  m.key(@engine.vk_right)
  m.key(@engine.vk_escape)
  assert_true(m.f.is_focused(m.opener))
  let low = media_fx(4)
  low.show(-3)
  low.position("1 of 4", "Photo 1") |> ignore
  low.asked.sort()
  assert_eq(low.asked, ["p0", "p1"])
}

///|
test "an empty viewer can open, navigate and close without a picture request" {
  let m = media_fx(0)
  m.show(0)
  for
    key in [@engine.vk_end, @engine.vk_left, @engine.vk_home, @engine.vk_right] {
    m.key(key)
  }
  assert_true(m.asked.is_empty())
  m.key(@engine.vk_escape)
  assert_false(m.open.peek())
  assert_true(m.f.is_focused(m.opener))
}

///|
test "after stepping through 30 pictures, late replies cannot replace the last one" {
  let requests : Array[(Int32, (Result[Bytes, String]) -> Unit)] = []
  let m = media_fx(30, make=i => {
    @widgets.MediaItem::new(
      Load("p\{i}", done => requests.push((i, done))),
      alt="Photo \{i + 1}",
    )
  })
  m.show(0)
  for i in 1..<30 {
    m.f.press(@engine.vk_right) |> ignore
    let out = m.f.driver.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=480.0,
      viewport_h=640.0,
    )
    assert_true(out is (Staged(Accepted) | Unchanged))
    assert_eq(m.index.peek(), i)
  }
  m.frames()
  let seen = requests.map(pair => pair.0)
  for i in 0..<30 {
    assert_true(seen.contains(i))
  }
  for (i, done) in requests {
    if i == 29 {
      done(Ok(picture_header(69, 20)))
    }
  }
  m.frames()
  let picture = m.part(0x4D565043UL)
  let scene = m.f.scene()
  let shown = scene.node_surface(picture).unwrap()
  assert_eq(scene.window_rect(picture).unwrap().w, 69.0)
  for (i, done) in requests {
    if i != 29 {
      done(Ok(picture_header(40 + i, 20)))
    }
  }
  m.frames()
  m.position("30 of 30", "Photo 30") |> ignore
  assert_eq(scene.node_surface(picture), Some(shown))
  assert_eq(scene.window_rect(picture).unwrap().w, 69.0)
}

///|
test "stepping once reuses outstanding loads for the stage and both neighbours" {
  let asked = []
  let m = media_fx(3, make=i => {
    @widgets.MediaItem::new(
      Load("p\{i}", _ => asked.push(i)),
      alt="Photo \{i + 1}",
    )
  })
  m.show(0)
  asked.sort()
  assert_eq(asked, [0, 1])
  m.key(@engine.vk_right)
  asked.sort()
  assert_eq(asked, [0, 1, 2])
}

///|
fn MediaFx::scale_label(self : MediaFx) -> String raise {
  for r in self.ax() {
    if r.label == "Picture" {
      return r.value
    }
  }
  fail("missing picture stage")
}

///|
test "zoom keys from the panel, stage and buttons, Shift pans and plain arrows reset to fit" {
  let m = media_fx(3, make=i => {
    @widgets.MediaItem::new(
      Data("p\{i}", picture_header(800, 400)),
      alt="Photo \{i + 1}",
    )
  })
  m.show(1)
  let fit = m.scale_label()
  assert_true(fit != "100%")
  let type_key = fn(c : Char) raise {
    m.f.driver.push_key(@signal.KeyInput::chord(0U, c)) |> ignore
    m.frames()
  }
  for salt in [0x4D564E4CUL, 0x4D565354UL, 0x4D564E58UL, 0x4D56434CUL] {
    assert_true(m.f.driver.focus_id(m.part(salt)))
    m.frames()
    type_key('1')
    assert_eq(m.scale_label(), "100%")
    type_key('+')
    assert_eq(m.scale_label(), "125%")
    type_key('-')
    assert_eq(m.scale_label(), "100%")
    type_key('0')
    assert_eq(m.scale_label(), fit)
    type_key('1')
    let left = () => m.f.scene().window_rect(m.part(0x4D565043UL)).unwrap().x
    let x = left()
    m.f.press(@engine.vk_right, mods=@engine.mod_shift) |> ignore
    m.frames()
    assert_eq(m.index.peek(), 1)
    assert_eq(left(), x - 48.0)
    m.key(@engine.vk_right)
    assert_eq(m.index.peek(), 2)
    assert_eq(m.scale_label(), fit)
    type_key('1')
    m.key(@engine.vk_left)
    assert_eq(m.index.peek(), 1)
    assert_eq(m.scale_label(), fit)
  }
}

///|
test "reload replaces a failed picture and enables its zoom controls" {
  let broken = [0]
  let m = media_fx(2, broken~)
  m.show(0)
  let controls = () => {
    m
    .ax()
    .filter(r => {
      r.role == 2U &&
      (r.label.has_prefix("Zoom ") || r.label == "Fit to window")
    })
  }
  assert_eq(controls().length(), 4)
  assert_false(controls().any(r => has(r.flags, ax_enabled)))
  let picture = m.part(0x4D565043UL)
  assert_true(m.f.scene().node_surface(picture) is None)
  broken.clear()
  m.f.driver.image_cache().reload("p0")
  m.frames()
  assert_eq(m.asked.filter(k => k == "p0").length(), 2)
  assert_true(m.f.scene().node_surface(picture) is Some(_))
  assert_true(m.f.scene().children_ids(picture).is_empty())
  assert_eq(controls().filter(r => has(r.flags, ax_enabled)).length(), 4)
}

///|
test "dismissal reports its reason once and restores focus, with optional outside dismissal" {
  for outside in [true, false] {
    let m = media_fx(2, dismiss_on_outside=outside)
    m.show(0)
    m.f.drag((3.0, 3.0), (3.0, 3.0))
    m.frames()
    if outside {
      assert_eq(m.dismissed, [OutsideClick])
    } else {
      assert_true(m.open.peek() && m.dismissed.is_empty())
      m.f.click_key(part_key_of(70UL, 0x4D56434CUL))
      m.frames()
      assert_eq(m.dismissed, [Cancel])
    }
    assert_false(m.open.peek())
    assert_true(m.f.is_focused(m.opener))
    m.dismissed.clear()
    m.show(1)
    m.key(@engine.vk_escape)
    assert_eq(m.dismissed, [Cancel])
    assert_true(m.f.is_focused(m.opener))
  }
}

///|
test "focus wraps inside the viewer and reaching the first picture hands focus back to Next" {
  let m = media_fx(2)
  m.show(1)
  assert_true(m.f.driver.focus_id(m.part(0x4D565052UL)))
  m.frames()
  m.key(@engine.vk_return)
  assert_eq(m.index.peek(), 0)
  assert_eq(m.f.focused(), m.part(0x4D564E58UL))
  for mods in [0U, @engine.mod_shift] {
    let start = m.f.focused()
    let mut moved = false
    for _ in 0..<16 {
      m.f.press(@engine.vk_tab, mods~) |> ignore
      m.frames()
      let id = m.f.focused()
      let packed = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
      assert_true(id != m.opener.id() && m.ax().any(r => r.packed == packed))
      if id == start {
        break
      }
      moved = true
    }
    assert_true(moved && m.f.focused() == start)
  }
}

///|
test "only a multi-picture viewer from 720 pt requests labelled thumbnails, separately from originals" {
  let full = []
  let thumbs = []
  let m = media_fx(6, make=i => {
    @widgets.MediaItem::new(
      Load("p\{i}", done => {
        full.push(i)
        done(Ok(widget_png))
      }),
      alt="Photo \{i + 1}",
      thumb=Load("t\{i}", done => {
        thumbs.push(i)
        done(Ok(widget_png))
      }),
    )
  })
  m.size = (719.0, 640.0)
  m.show(3)
  let strip = () => {
    m.ax().filter(r => r.role == 2U && r.label.has_prefix("Picture "))
  }
  assert_true(strip().is_empty() && thumbs.is_empty())
  m.size = (720.0, 640.0)
  m.frames()
  assert_eq(strip().map(r => r.label), [
    "Picture 1, Photo 1", "Picture 2, Photo 2", "Picture 3, Photo 3", "Picture 4, Photo 4, current",
    "Picture 5, Photo 5", "Picture 6, Photo 6",
  ])
  thumbs.sort()
  full.sort()
  assert_eq(thumbs, [0, 1, 2, 3, 4, 5])
  assert_eq(full, [2, 3, 4])
  m.items.set([m.items.peek()[3]])
  m.frames()
  assert_true(strip().is_empty())
}

///|
test "at 340 pt every button stays inside the panel in light and dark" {
  let m = media_fx(3)
  m.size = (340.0, 640.0)
  m.show(1)
  for palette in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    m.f.ui.set_palette(palette)
    m.frames()
    let panel = m.f.scene().window_rect(m.part(0x4D564E4CUL)).unwrap()
    let buttons = m.ax().filter(r => r.role == 2U)
    assert_eq(buttons.length(), 7)
    for b in buttons {
      let r = m.f.picture_bounds(b.label)
      assert_true(
        r.w > 0.0 &&
        r.h > 0.0 &&
        r.x >= panel.x &&
        r.y >= panel.y &&
        r.x + r.w <= panel.x + panel.w &&
        r.y + r.h <= panel.y + panel.h,
        msg=b.label,
      )
    }
  }
}

///|
test "focus stays in the viewer when an arrow has nowhere to go any more" {
  let m = media_fx(3)
  m.show(1)
  let next = m.f.scene().find_unique_by_key(part_key_of(70UL, 0x4D564E58UL))
  assert_true(m.f.driver.focus_id(next))
  m.frames()
  m.items.set(m.items.peek().iter().take(1).to_array())
  m.frames()
  assert_eq(
    m.f.focused(),
    m.f.scene().find_unique_by_key(part_key_of(70UL, 0x4D564E4CUL)),
  )
}

///|
test "focus stays in the viewer when the next picture fails or is still loading" {
  for part in ([0x4D565354UL, 0x5A43494EUL] : Array[UInt64]) {
    for broken in [true, false] {
      let source = (i : Int32) => {
        @signal.ImageSource::Load("f\{i}", done => {
          if i != 1 {
            done(Ok(widget_png))
          } else if broken {
            done(Err("gone"))
          }
        })
      }
      let m = media_fx(3, make=i => {
        @widgets.MediaItem::new(source(i), alt="Photo \{i + 1}")
      })
      m.show(0)
      let key = if part == 0x4D565354UL {
        part_key_of(70UL, part)
      } else {
        part_key_of(part_key_of(70UL, 0x4D565A43UL), part)
      }
      assert_true(m.f.driver.focus_id(m.f.scene().find_unique_by_key(key)))
      m.frames()
      m.key(@engine.vk_right)
      assert_eq(m.index.peek(), 1)
      assert_true(m.f.focused().is_present())
      m.key(@engine.vk_right)
      assert_eq(m.index.peek(), 2)
    }
  }
}
