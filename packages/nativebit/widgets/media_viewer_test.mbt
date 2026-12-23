///|
/// A layered window with pictures, `asked` for by key when their files are.
priv struct MediaFx {
  f : Fx
  open : @signal.Signal[Bool]
  index : @signal.Signal[Int32]
  asked : Array[String]
  items : @signal.Signal[Array[@widgets.MediaItem]]
  dismissed : Array[@signal.DismissReason]
  opener : @signal.NodeHandle
  mut size : (Float, Float)
}

///|
fn media_fx(
  count : Int32,
  broken~ : Array[Int32] = [],
  make? : (Int32) -> @widgets.MediaItem,
  dismiss_on_outside~ : Bool = true,
) -> MediaFx {
  let f = layered_fx()
  f.driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        images=@engine.MockImagePort::new(),
      ),
    ),
  )
  let open = f.scope.signal(false)
  let index = f.scope.signal(0)
  let asked = []
  let opener = f.ui.button(f.scope, f.root, 5UL, () => "Open", () => {
    open.set(true)
  })
  let dismissed = []
  let items = f.scope.signal(
    Array::makei(count, i => {
      if make is Some(build) {
        return build(i)
      }
      @widgets.MediaItem::new(
        Load("p\{i}", done => {
          asked.push("p\{i}")
          done(if broken.contains(i) { Err("gone") } else { Ok(widget_png) })
        }),
        alt="Photo \{i + 1}",
        caption=if i == 1 { "The second" } else { "" },
      )
    }),
  )
  assert_true(
    f.ui.media_viewer(
      f.scope,
      70UL,
      () => open.get(),
      () => items.get(),
      () => index.get(),
      i => index.set(i),
      reason => {
        dismissed.push(reason)
        open.set(false)
      },
      dismiss_on_outside~,
    ),
  ) catch {
    _ => panic()
  }
  { f, open, index, asked, items, dismissed, opener, size: (480.0, 640.0), }
}

///|
fn MediaFx::frames(self : MediaFx) -> Unit raise {
  for _ in 0..<6 {
    let out = self.f.driver.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=self.size.0,
      viewport_h=self.size.1,
    )
    assert_true(out is (Staged(_) | Unchanged))
  }
}

///|
fn MediaFx::key(self : MediaFx, code : UInt32) -> Unit raise {
  self.f.press(code) |> ignore
  self.frames()
}

///|
fn MediaFx::ax(self : MediaFx) -> Array[AxView] {
  ax_view(self.f.driver.encode_ax_packet_v6(1U).unwrap())
}

///|
fn MediaFx::show(self : MediaFx, at : Int32) -> Unit raise {
  self.frames()
  self.index.set(at)
  assert_true(self.f.driver.focus_id(self.opener.id()))
  self.key(@engine.vk_return)
}

///|
test "the viewer loads the picture and its neighbours, keys move it, and Escape gives focus back" {
  let m = media_fx(12)
  m.show(4)
  assert_true(m.open.peek())
  m.asked.sort()
  assert_eq(m.asked, ["p3", "p4", "p5"])
  let ax = m.ax()
  // NBAX v6 modal dialog and status.
  assert_true(ax.any(r => r.role == 23U && r.label == "Photo 5"))
  assert_true(ax.any(r => r.role == 22U && r.label == "5 of 12"))
  m.key(@engine.vk_right)
  assert_eq(m.index.peek(), 5)
  m.asked.sort()
  assert_eq(m.asked, ["p3", "p4", "p5", "p6"])
  assert_true(m.ax().any(r => r.label == "6 of 12"))
  m.key(@engine.vk_end)
  assert_eq(m.index.peek(), 11)
  m.key(@engine.vk_right)
  assert_eq(m.index.peek(), 11)
  m.key(@engine.vk_home)
  assert_eq(m.index.peek(), 0)
  m.key(@engine.vk_left)
  assert_eq(m.index.peek(), 0)
  m.key(@engine.vk_escape)
  assert_false(m.open.peek())
  assert_eq(m.f.focused(), m.opener.id())
}

///|
test "a picture that fails shows its alt text and does not stop the way on" {
  let m = media_fx(3, broken=[1])
  m.show(0)
  m.key(@engine.vk_right)
  let scene = m.f.scene()
  let picture = scene.find_unique_by_key(part_key_of(70UL, 0x4D565043UL))
  let text = () => {
    scene.children_ids(picture).map(id => scene.text_of(id).unwrap().0)
  }
  assert_eq(text(), ["Photo 2"])
  m.key(@engine.vk_right)
  assert_eq(m.index.peek(), 2)
  assert_eq(text(), [])
}

///|
test "an arrow button that runs out hands focus to the other one" {
  let m = media_fx(2)
  m.show(0)
  let part = (salt : UInt64) => {
    m.f.scene().find_unique_by_key(part_key_of(70UL, salt))
  }
  let next = part(0x4D564E58UL)
  assert_true(m.f.driver.focus_id(next))
  m.frames()
  m.key(@engine.vk_return)
  assert_eq(m.index.peek(), 1)
  assert_eq(m.f.focused(), part(0x4D565052UL))
}

///|
test "the strip comes with a wide window, loads nothing and picks a picture" {
  let m = media_fx(40)
  m.size = (900.0, 640.0)
  m.show(20)
  assert_eq(m.asked.length(), 3)
  let thumbs = () => {
    m
    .ax()
    .filter(r => r.label.has_prefix("Picture ") && r.label.contains(", Photo"))
  }
  assert_eq(thumbs().length(), 13)
  assert_true(thumbs().any(r => r.label == "Picture 21, Photo 21, current"))
  m.f.click_key(part_key_of(70UL, 0x4D565448UL) + 22UL)
  m.frames()
  assert_eq(m.index.peek(), 22)
  m.size = (340.0, 640.0)
  m.frames()
  assert_eq(thumbs().length(), 0)
}
