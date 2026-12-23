///|
fn catalog_frame(app : Catalog, width : Float) -> Unit raise {
  let host = app.host()
  host.dispatch_pending() |> ignore
  let out = host.flush(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=width,
    viewport_h=900.0,
  )
  assert_true(
    out is (Frame(Staged(_), Some(Accepted)) | Frame(Unchanged, None)),
  )
  assert_eq(host.driver().scene().duplicate_key_count(), 0)
}

///|
test "all catalog pages render with unique nonzero keys in both layouts and themes" {
  for slug in page_slugs() {
    for width in ([960.0, 340.0] : Array[Float]) {
      for dark in [false, true] {
        let app = Catalog::load(
          platform="test",
          width~,
          height=900.0,
          page=slug,
          dark~,
        )
        assert_eq(app.host().mount(), 0)
        catalog_frame(app, width)
        let scene = app.host().driver().scene()
        let nav = if width < breakpoint { key_picker } else { key_nav }
        assert_true(scene.find_unique_by_key(nav).is_present())
        let marker = match slug {
          "buttons" => 1001UL
          "labels" => 1101UL
          "disclosure" => 1200UL
          "feedback" => 1301UL
          _ => fail("missing catalog page marker for \{slug}")
        }
        assert_true(scene.find_unique_by_key(marker).is_present(), msg=slug)
        app.host().close() |> ignore
      }
    }
  }
}

///|
test "keyboard switches from buttons to labels through the sidebar and the compact picker" {
  for width in ([960.0, 340.0] : Array[Float]) {
    let app = Catalog::load(
      platform="test",
      width~,
      height=900.0,
      page="buttons",
    )
    assert_eq(app.host().mount(), 0)
    catalog_frame(app, width)
    let driver = app.host().driver()
    let scene = driver.scene()
    assert_true(scene.find_unique_by_key(1001UL).is_present())
    let keys = if width < breakpoint {
      [@engine.vk_tab, @engine.vk_down, @engine.vk_down, @engine.vk_return]
    } else {
      [@engine.vk_tab, @engine.vk_down]
    }
    for key in keys {
      assert_false(driver.push_key(@signal.KeyInput::key(key)) is Unhandled)
      catalog_frame(app, width)
    }
    assert_false(scene.find_by_key(1001UL).is_present())
    assert_true(scene.find_unique_by_key(1101UL).is_present())
    app.host().close() |> ignore
  }
}
