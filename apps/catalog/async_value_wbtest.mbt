///|
test "the catalog load takes one second and can fail and recover" {
  let app = Catalog::load(platform="test", width=960, height=900, page="data")
  assert_eq(app.host().mount(), 0)
  let driver = app.host().driver()
  let scene = driver.scene()
  let frame = (ms : UInt64) => {
    for _ in 0..<3 {
      driver.set_frame_time(ms)
      catalog_frame(app, 960)
    }
  }
  let visible = (text : String) => {
    let stack = [scene.find_unique_by_key(1408UL)]
    while stack.pop() is Some(id) {
      if scene.text_of(id) is Some((t, _)) && t == text {
        return true
      }
      stack.append(scene.children_ids(id))
    }
    false
  }
  let click = (key : UInt64) => {
    let r = scene.abs_rect(scene.find_unique_by_key(key)).unwrap()
    driver.push_pointer(r.x + 5, r.y + 5, Down)
    driver.push_pointer(r.x + 5, r.y + 5, Up)
  }
  frame(100UL)
  frame(1099UL)
  let first = "Build #1 · 3 targets passed"
  assert_false(visible(first))
  frame(1100UL)
  assert_true(visible(first))
  click(1407UL)
  frame(1200UL)
  frame(2200UL)
  assert_true(visible(first))
  assert_true(visible("Build service offline."))
  click(1406UL)
  frame(2300UL)
  frame(3300UL)
  assert_false(visible("Build service offline."))
  assert_true(visible("Build #3 · 3 targets passed"))
  app.host().close() |> ignore
}
