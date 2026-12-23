///|
async test "reload retires document writes immediately but keeps the mounted editor until the next frame" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    let old = studio.documents[save_test_path]
    let text = old.text.peek().unwrap()
    let released = []
    old.text.resources().on_cleanup(() => released.push(old.key))
    update(studio, Reload(save_test_path)) |> ignore
    let current = studio.documents[save_test_path]
    assert_true(current.key != old.key)
    assert_true(old.text.scope().is_disposed())
    assert_false(old.text.set(text))
    assert_true(released.is_empty())
    replay.frame(require_accepted=true)
    assert_eq(released, [old.key])
    assert_eq(current.text.get().unwrap().committed, "original\n")
  })
}

///|
async test "closing the window tears down an active project scan and rejects late commands" {
  with_save_fixture(studio => {
    search_slots.acquire()
    defer search_slots.release()
    let studio = set_project_query(update(studio, OpenSearch), "original")
    studio.search.due = 1UL
    assert_true(studio.pump_search())
    assert_true(studio.search.active())
    studio.owner.dispose()
    assert_false(studio.search.active())
    assert_false(studio.search.open)
    assert_false(studio.pump_search())
    studio.send(OpenSearch)
    assert_false(studio.search.open)
  })
}

///|
async test "typing updates the active document and file marker without invalidating the whole window" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    replay.focus_editor() |> ignore
    let doc = studio.documents[save_test_path]
    let other = studio.documents[save_test_other]
    let reader = studio.owner.child()
    defer reader.dispose()
    let seen = []
    let unrelated = []
    reader.effect(() => seen.push(doc.text.get().unwrap().committed))
    reader.effect(() => unrelated.push(other.text.get().unwrap().committed))
    replay.frame()
    let rev = studio.rev.peek()
    replay.key(0U, chars="a", interps=[InsertText(-1, 0, "a")])
    assert_eq(seen, ["original\n", doc.buffer.text()])
    assert_eq(unrelated, ["unrelated\n"])
    assert_eq(studio.rev.peek(), rev)
    assert_true(doc.dirty())
    assert_true(studio.driver.scene().dump_tree().contains("● draft.mbt"))
  })
}
