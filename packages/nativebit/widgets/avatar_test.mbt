///|
test "an avatar keeps its letters until the picture shows, and gets them back when that fails" {
  let (f, pixels) = picture_fx()
  let source = f.scope.signal(@signal.ImageSource::Load("ada", _ => ()))
  let disc = f.ui.avatar(f.scope, f.root, () => "Ada Lovelace", size_pt=40.0, image=() => {
    source.get()
  })
  let letters = () => {
    f.scene().text_of(f.scene().children_ids(disc.id())[0]).unwrap().0
  }
  let size = () => f.scene().abs_rect(disc.id()).unwrap()
  f.picture_frames()
  let before = size()
  assert_eq(letters(), "AL")
  assert_eq(pixels.live_count(), 0)
  source.set(Data("ada", widget_png))
  f.picture_frames()
  assert_eq(letters(), "")
  assert_eq(pixels.live_count(), 1)
  assert_eq(size(), before)
  // 40 by 20 pixels over a disc of 40 pt: 80 by 40, as much cut off on both sides.
  let picture = f
    .scene()
    .abs_rect(f.scene().children_ids(disc.id())[1])
    .unwrap()
  assert_eq((picture.x - before.x, picture.y - before.y), (-20.0, 0.0))
  assert_eq((picture.w, picture.h), (80.0, 40.0))
  assert_true(
    has(f.scene().control_flags_of(disc.id()), @engine.ctrl_clip_rounded),
  )
  assert_true(f.scene().overflow_of(disc.id()) is Some(Clip))
  source.set(Data("junk", b"junk"))
  f.picture_frames()
  assert_eq(letters(), "AL")
  assert_eq(size(), before)
}

///|
test "a group shows a picture for the people who have one" {
  let (f, pixels) = picture_fx()
  let images : @signal.Signal[Array[@signal.ImageSource?]] = f.scope.signal([])
  let row = f.ui.avatar_group(
    f.scope,
    f.root,
    "Team",
    () => ["Ada Lovelace", "Alan Turing", "Grace Hopper"],
    max=2,
    images=() => images.get(),
  )
  f.picture_frames()
  assert_eq(pixels.live_count(), 0)
  images.set([None, Some(Data("alan", widget_png))])
  f.picture_frames()
  assert_eq(pixels.live_count(), 1)
  assert_eq(f.scene().children_ids(row.id()).length(), 3)
  images.set([])
  f.picture_frames()
  let alan = f.scene().children_ids(row.id())[1]
  assert_eq(f.scene().text_of(f.scene().children_ids(alan)[0]).unwrap().0, "AT")
}
