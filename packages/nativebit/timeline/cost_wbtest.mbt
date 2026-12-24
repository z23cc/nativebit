///|
fn ms(run : () -> Unit) -> UInt64 {
  let a = @env.now()
  run()
  @env.now() - a
}

///|
fn dense(n : Int32) -> Document raise {
  Document::new(
    [Track::new(1UL, "V"), Track::new(2UL, "W")],
    Array::makei(n, i => {
      Clip::new(i.to_uint64(), 1UL, "c", i.to_int64() * 12L, 10L)
    }),
    length=n.to_int64() * 12L + 1000L,
  )
}

///|
test "F: everything selected and zoomed out" {
  for n in [1000, 4000] {
    let d = dense(n)
    let r = rig(d)
    let t = ms(() => r.char('0'))
    let a = r.driver.scene().live_node_count()
    let t2 = ms(() => {
      r.picks.set(d.clips().map(c => c.key))
      r.go()
    })
    assert_true(r.driver.scene().live_node_count() < 5000)
    println(
      "F \{n} clips fitted: \{t} ms, nodes \{a}; all selected: \{t2} ms, nodes \{r.driver.scene().live_node_count()}",
    )
  }
  let n = 4000
  let d = Document::new(
    [Track::new(1UL, "V", overlap=true)],
    Array::makei(n, i => {
      Clip::new(i.to_uint64(), 1UL, "c", i.to_int64() * 12L, 10L)
    }),
  )
  let r = rig(d)
  let t = ms(() => r.char('0'))
  println(
    "F an overlap lane of \{n} fitted: \{t} ms, nodes \{r.driver.scene().live_node_count()}",
  )
}

///|
test "F2: markers and overlap lanes fitted" {
  for n in [1000, 4000, 10000] {
    let d = Document::new(
      [Track::new(1UL, "V")],
      [],
      length=n.to_int64() * 12L,
      markers=Array::makei(n, i => {
        key: i.to_uint64(),
        name: "m",
        frame: i.to_int64() * 12L,
      }),
    )
    let r = rig(d)
    let t = ms(() => r.char('0'))
    assert_true(r.driver.scene().live_node_count() < 5000)
    println(
      "F2 \{n} markers fitted: \{t} ms, nodes \{r.driver.scene().live_node_count()}",
    )
    let d = Document::new(
      [Track::new(1UL, "V", overlap=true)],
      Array::makei(n, i => {
        Clip::new(i.to_uint64(), 1UL, "c", i.to_int64() * 12L, 10L)
      }),
    )
    let r = rig(d)
    let t = ms(() => r.char('0'))
    assert_true(r.driver.scene().live_node_count() < 5000)
    println(
      "F2 \{n} clips on an overlap lane fitted: \{t} ms, nodes \{r.driver.scene().live_node_count()}",
    )
  }
}

///|
test "E3: snapping on, moved past the 6 points" {
  for n in [1000, 4000, 10000] {
    let d = dense(n)
    let r = rig(d)
    r.picks.set(d.clips().map(c => c.key))
    r.snap.set(true)
    r.head.set(1L)
    r.go()
    let before = r.driver.scene().live_node_count()
    r.ptr(116 + 10, 60, Down)
    let t = ms(() => r.ptr(116 + 60, 60, Move))
    let t2 = ms(() => r.ptr(116 + 61, 60, Move))
    assert_true(r.driver.scene().live_node_count() < 5000)
    println(
      "E3 \{n} clips, group, snapping true, 50 points: first step \{t} ms, next \{t2} ms, nodes \{r.driver.scene().live_node_count()}",
    )
    assert_true(r.texts().iter().any(t => t.contains("frames")))
    r.ptr(176, 60, Cancel)
    assert_true(r.driver.scene().live_node_count() <= before + 4)
  }
}
