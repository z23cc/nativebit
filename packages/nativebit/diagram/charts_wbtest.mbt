///|
fn pie_of(source : String) -> Pie raise Refused {
  read_pie(Reader::new(source))
}

///|
fn pie_refused(source : String) -> Bool {
  let _ = pie_of(source) catch { _ => return true }
  false
}

///|
fn pie_diagram(source : String) -> Diagram raise Refused {
  pie_of(source).diagram(_ => "")
}

///|
test "a pie keeps its title, its flag and its parts in order" {
  let pie = pie_of(
    "pie showData title Orders by region\n\"North\" : 1204\n\"South\" : 986.5\n\"East\" : 42",
  )
  assert_eq(pie.title, "Orders by region")
  assert_true(pie.show_data)
  assert_eq(pie.slices.length(), 3)
  assert_eq(pie.slices[0].label, "North")
  assert_eq(pie.slices[1].value, 986.5)
  let plain = pie_of("pie\n\"Only\" : 7")
  assert_eq(plain.title, "")
  assert_true(!plain.show_data)
}

///|
test "a pie is refused whole when a part is wrong" {
  for
    source in [
      "pie", "pie title X", "pie\nNorth : 3", "pie\n\"A\" : -3", "pie\n\"A\" : 0\n\"B\" : 0",
      "pie\n\"A\" : three", "pie\n\"A\" 3", "pie\n\"A\" : 3 extra", "pie\n\"A\" : 3\nbogus line",
      "pie showData showData\n\"A\" : 3", "pie\n\"\" : 3", "pies\n\"A\" : 3",
    ] {
    assert_true(pie_refused(source), msg=source)
  }
}

///|
test "a pie reads titles and told text, and lays its legend beside the wheel" {
  let d = pie_diagram("pie title T\n\"Alpha\" : 1\n\"Beta\" : 3")
  assert_eq(d.texts.length(), 3)
  assert_eq(d.texts[1].text, "Alpha (25%)")
  assert_eq(d.texts[1].said, "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), 2)
  assert_eq(placed.middles.length(), 3)
  assert_true(placed.width > 214 && placed.width < 600)
  assert_true(placed.height > 200 && placed.height < 400)
  // The legend stands to the right of the wheel.
  assert_true(placed.boxes[0].x > 200)
}

///|
fn gantt_of(source : String) -> Gantt raise Refused {
  read_gantt(Reader::new(source))
}

///|
fn gantt_refused(source : String) -> Bool {
  let _ = gantt_of(source) catch { _ => return true }
  false
}

///|
test "civil dates go both ways, and weekdays are the known ones" {
  // 1970-01-01 was a Thursday, 2000-01-01 a Saturday, 2024-02-29 a Thursday.
  assert_eq(weekday(0), 4)
  assert_eq(fmt_date(0), "1970-01-01")
  assert_eq(fmt_date(days_from_civil(2000, 1, 1).to_double()), "2000-01-01")
  assert_eq(weekday(days_from_civil(2000, 1, 1)), 6)
  assert_eq(fmt_date(days_from_civil(2024, 2, 29).to_double()), "2024-02-29")
  for (y, m, d) in [(1999, 12, 31), (2024, 1, 1), (2031, 6, 15), (1900, 3, 1)] {
    assert_eq(civil_from_days(days_from_civil(y, m, d)), (y, m, d))
  }
  assert_eq(fmt_axis("%m/%d", days_from_civil(2025, 3, 7).to_double()), "03/07")
  assert_eq(
    fmt_axis("%b %d", days_from_civil(2025, 3, 7).to_double()),
    "Mar 07",
  )
}

///|
test "a gantt keeps its parts, marks and times" {
  let g = gantt_of(
    "gantt\ntitle Plan\ndateFormat YYYY-MM-DD\nsection Build\n" +
    "Design :done, des, 2025-01-01, 2025-01-05\n" +
    "Code :active, after des, 3d\n" +
    "Ship :milestone, after des, 0d\n" +
    "section Later\n" +
    "Docs :crit, 2025-01-20, 2w",
  )
  assert_eq(g.title, "Plan")
  assert_eq(g.sections, ["Build", "Later"])
  assert_eq(g.tasks.length(), 4)
  assert_true(g.tasks[0].done_)
  assert_eq(fmt_date(g.tasks[0].start), "2025-01-01")
  assert_eq(fmt_date(g.tasks[0].end), "2025-01-05")
  assert_true(g.tasks[1].active)
  assert_eq(fmt_date(g.tasks[1].start), "2025-01-05")
  assert_eq(fmt_date(g.tasks[1].end), "2025-01-08")
  assert_true(g.tasks[2].milestone)
  assert_eq(g.tasks[2].end, g.tasks[2].start)
  assert_true(g.tasks[3].crit)
  assert_eq(fmt_date(g.tasks[3].end), "2025-02-03")
  assert_eq(g.tasks[3].section, 1)
}

///|
test "after may name a task that stands later, and a round of them is refused" {
  let g = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nB :after a, 2d\nA :a, 2025-03-01, 3d",
  )
  assert_eq(fmt_date(g.tasks[0].start), "2025-03-04")
  assert_true(
    gantt_refused(
      "gantt\ndateFormat YYYY-MM-DD\nA :a, after b, 1d\nB :b, after a, 1d",
    ),
  )
  assert_true(
    gantt_refused("gantt\ndateFormat YYYY-MM-DD\nA :after nobody, 1d"),
  )
}

///|
test "weekends are left out of a duration, but not of a fixed end" {
  // 2025-01-03 is a Friday: three working days from it end on the Wednesday.
  let g = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nexcludes weekends\n" +
    "A :2025-01-03, 3d\nB :2025-01-03, 2025-01-06",
  )
  assert_eq(fmt_date(g.tasks[0].end), "2025-01-08")
  assert_eq(fmt_date(g.tasks[1].end), "2025-01-06")
  let plain = gantt_of("gantt\ndateFormat YYYY-MM-DD\nA :2025-01-03, 3d")
  assert_eq(fmt_date(plain.tasks[0].end), "2025-01-06")
}

///|
test "other date forms, hours and an inclusive end" {
  let g = gantt_of("gantt\ndateFormat DD-MM-YYYY\nA :05-02-2025, 1d")
  assert_eq(fmt_date(g.tasks[0].start), "2025-02-05")
  let hours = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD HH:mm\nA :2025-01-01 09:00, 12h",
  )
  assert_eq(fmt_date(hours.tasks[0].end), "2025-01-01")
  assert_true(hours.tasks[0].end > hours.tasks[0].start)
  let incl = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\ninclusiveEndDates\nA :2025-01-01, 2025-01-03",
  )
  assert_eq(fmt_date(incl.tasks[0].end), "2025-01-04")
  // A task with only one day ends then, and begins where the one before it ended.
  let one_day = gantt_of("gantt\nA :2025-01-01, 2d\nB :2025-01-10")
  assert_eq(fmt_date(one_day.tasks[1].start), "2025-01-03")
  assert_eq(fmt_date(one_day.tasks[1].end), "2025-01-10")
  assert_true(gantt_refused("gantt\nA :2025-01-01"))
  let no_days = gantt_of("gantt\nA :2025-01-01, 0d")
  assert_eq(no_days.tasks[0].end, no_days.tasks[0].start)
}

///|
test "a gantt is refused whole when a part is wrong" {
  for
    source in [
      "gantt\nA :2025-13-01, 2d", "gantt\nA :2025-02-30, 2d", "gantt\nA :someday, 2d",
      "gantt\nA :2025-01-05, 2025-01-01", "gantt\nA :x, 2025-01-01, 2d\nB :x, 2025-01-02, 2d",
      "gantt\nweekday someday\nA :2025-01-01, 2d", "gantt\nA 2025-01-01, 2d", "gantt extra\nA :2025-01-01, 2d",
      "gantt\naxisFormat %Q\nA :2025-01-01, 2d", "gantt\ndateFormat YYYY-MM-DD\ndateFormat DD-MM-YYYY\nA :2025-01-01, 2d",
    ] {
    assert_true(gantt_refused(source), msg=source)
  }
}

///|
test "a gantt lays bars right of the names and ticks above them" {
  let g = gantt_of(
    "gantt\ntitle Plan\ndateFormat YYYY-MM-DD\nsection Build\n" +
    "Design :2025-01-01, 2025-01-05\nCode :2025-01-05, 3d",
  )
  let d = g.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), d.paints.length())
  assert_eq(placed.middles.length(), d.texts.length())
  assert_true(placed.width > 100 && placed.width < 2000)
  assert_true(placed.height > 60 && placed.height < 500)
  for box in placed.boxes {
    assert_true(box.x >= 0 && box.y >= 0)
    assert_true(box.x + box.w <= placed.width + 0.01)
    assert_true(box.y + box.h <= placed.height + 0.01)
  }
}

///|
test "hostile numbers and empty charts do not hang or grow without bound" {
  assert_true(pie_refused("pie\n\"A\" : 99999999999999999999"))
  assert_true(pie_refused("pie\n\"A\" : 1e5"))
  let many = StringBuilder()
  many.write_string("pie\n")
  for i in 0..<600 {
    many.write_string("\"S\{i}\" : 1\n")
  }
  assert_true(pie_refused(many.to_string()))
  let far = gantt_of("gantt\ndateFormat YYYY-MM-DD\nA :2025-01-01, 36500d")
  assert_true(fmt_date(far.tasks[0].end).has_prefix("21"))
  assert_true(
    gantt_refused("gantt\ndateFormat YYYY-MM-DD\nA :2025-01-01, 36501d"),
  )
  let empty = gantt_of("gantt\ntitle Nothing yet")
  let d = empty.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_true(placed.width > 0 && placed.height > 0)
}

///|
fn timeline_of(source : String) -> Timeline raise Refused {
  read_timeline(Reader::new(source))
}

///|
fn timeline_refused(source : String) -> Bool {
  let _ = timeline_of(source) catch { _ => return true }
  false
}

///|
test "a timeline keeps its parts, times and events in order" {
  let t = timeline_of(
    "timeline\ntitle History\nsection Early\n" +
    "1900 : First\n: Second\n1950 : Third\nsection Late\n2000 : Fourth",
  )
  assert_eq(t.title, "History")
  assert_eq(t.sections, ["Early", "Late"])
  assert_eq(t.periods.length(), 3)
  assert_eq(t.periods[0].events, ["First", "Second"])
  assert_eq(t.periods[1].section, 0)
  assert_eq(t.periods[2].section, 1)
  let d = t.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), d.paints.length())
  assert_eq(placed.middles.length(), d.texts.length())
  assert_true(placed.width > 100 && placed.height > 80)
}

///|
test "a timeline is refused whole when a part is wrong" {
  for
    source in [
      "timeline", "timeline\n: Orphan event", "timeline\nsection Empty", "timeline later\n1900 : X",
    ] {
    assert_true(timeline_refused(source), msg=source)
  }
}

///|
fn journey_of(source : String) -> Journey raise Refused {
  read_journey(Reader::new(source))
}

///|
fn journey_refused(source : String) -> Bool {
  let _ = journey_of(source) catch { _ => return true }
  false
}

///|
test "a journey keeps its parts, scores and who takes part" {
  let j = journey_of(
    "journey\ntitle My day\nsection Morning\n" +
    "Make tea: 5: Me\nGo upstairs: 3: Me, Cat\nsection Work\nSit down: 4: Me",
  )
  assert_eq(j.title, "My day")
  assert_eq(j.sections, ["Morning", "Work"])
  assert_eq(j.tasks.length(), 3)
  assert_eq(j.tasks[0].score, 5)
  assert_eq(j.tasks[1].actors, ["Me", "Cat"])
  assert_eq(j.tasks[2].section, 1)
  let d = j.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), d.paints.length())
  assert_eq(placed.middles.length(), d.texts.length())
  // The happier task stands higher.
  assert_true(placed.boxes[0].y < placed.boxes[1].y)
}

///|
test "a journey is refused whole when a part is wrong" {
  for
    source in [
      "journey", "journey\nNap: six: Me", "journey\nNap 5 Me", "journey\n: 5: Me",
      "journey now\nNap: 5: Me",
    ] {
    assert_true(journey_refused(source), msg=source)
  }
}

///|
fn mindmap_refused(source : String) -> Bool {
  let _ = read_mindmap(source) catch { _ => return true }
  false
}

///|
test "a mindmap keeps its tree, its shapes and its order" {
  let m = read_mindmap(
    "mindmap\n  root((Root))\n    A\n      B[Box]\n    C{{Hex}}\n    D)Cloud(\n",
  ) catch {
    _ => fail("read refused")
  }
  assert_eq(m.nodes.length(), 5)
  assert_eq(m.nodes[0].label, "Root")
  assert_eq(m.nodes[0].children, [1, 3, 4])
  assert_eq(m.nodes[1].children, [2])
  let d = m.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), 5)
  assert_eq(placed.middles.length(), 5)
  // Children stand right of their parent, and lower ones lower.
  assert_true(placed.boxes[1].x > placed.boxes[0].x)
  assert_true(placed.boxes[3].x > placed.boxes[0].x)
  assert_true(placed.boxes[4].y > placed.boxes[1].y)
  for i, box in placed.boxes {
    for j, other in placed.boxes {
      if i < j {
        assert_true(!Box::meets(box, other), msg="\{i} meets \{j}")
      }
    }
  }
}

///|
test "a mindmap is refused whole when a part is wrong" {
  for source in ["mindmap", "mindmap\n  a\n  b\nc d e((x))"] {
    assert_true(mindmap_refused(source), msg=source)
  }
  // A knot too deep, and too many knots.
  let deep = StringBuilder()
  deep.write_string("mindmap\nroot")
  for i in 0..<20 {
    deep.write_string("\n")
    for _ in 0..<(i + 1) {
      deep.write_string("  ")
    }
    deep.write_string("n\{i}")
  }
  assert_true(mindmap_refused(deep.to_string()))
}

///|
fn git_of(source : String) -> Git raise Refused {
  read_git(Reader::new(source))
}

///|
fn git_refused(source : String) -> Bool {
  let _ = git_of(source) catch { _ => return true }
  false
}

///|
test "a git graph keeps its branches, parents and marks" {
  let g = git_of(
    "gitGraph\ncommit id: \"a1\" tag: \"v1\"\nbranch dev\ncheckout dev\n" +
    "commit type: HIGHLIGHT\ncheckout main\nmerge dev\ncherry-pick id: \"a1\"",
  )
  assert_eq(g.branches, ["main", "dev"])
  assert_eq(g.commits.length(), 4)
  assert_eq(g.commits[0].tag, "v1")
  assert_eq(g.commits[1].branch, 1)
  assert_eq(g.commits[1].kind, 2)
  assert_eq(g.commits[2].parents, [0, 1])
  assert_eq(g.commits[3].pick, 0)
  let d = g.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), 4)
  assert_eq(placed.middles.length(), d.texts.length())
  assert_true(placed.boxes[1].x > placed.boxes[0].x)
  assert_true(placed.boxes[1].y > placed.boxes[0].y)
}

///|
test "a git graph is refused whole when a part is wrong" {
  for
    source in [
      "gitGraph", "gitGraph\ncheckout dev", "gitGraph\ncommit\nmerge main", "gitGraph\ncommit\nbranch dev\nbranch dev",
      "gitGraph\ncommit id: \"a\"\ncommit id: \"a\"", "gitGraph\ncherry-pick id: \"nope\"",
      "gitGraph\ncommit type: SIDEWAYS", "gitGraph DIAGONAL\ncommit",
    ] {
    assert_true(git_refused(source), msg=source)
  }
}

///|
fn quad_of(source : String) -> Quadrant raise Refused {
  read_quadrant(Reader::new(source))
}

///|
fn quad_refused(source : String) -> Bool {
  let _ = quad_of(source) catch { _ => return true }
  false
}

///|
test "a quadrant chart keeps its words and its points" {
  let q = quad_of(
    "quadrantChart\ntitle Reach\nx-axis Cheap --> Pricey\ny-axis Low --> High\n" +
    "quadrant-1 Stars\nquadrant-3 Dogs\nA: [0.8, 0.9]\nB: [0.2, 0.1] radius: 8",
  )
  assert_eq(q.title, "Reach")
  assert_eq(q.x_words, ["Cheap", "Pricey"])
  assert_eq(q.quarters[0], "Stars")
  assert_eq(q.quarters[2], "Dogs")
  assert_eq(q.points.length(), 2)
  let d = q.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), 2)
  assert_eq(placed.middles.length(), d.texts.length())
  // A stands in the top right quarter, B in the bottom left.
  assert_true(placed.boxes[0].x > placed.boxes[1].x)
  assert_true(placed.boxes[0].y < placed.boxes[1].y)
}

///|
test "a quadrant chart is refused whole when a part is wrong" {
  for
    source in [
      "quadrantChart\nA: [1.2, 0.5]", "quadrantChart\nA: [0.5]", "quadrantChart\nA: 0.5, 0.5",
      "quadrantChart\nquadrant-5 Nope", "quadrantChart now\nA: [0.5, 0.5]",
    ] {
    assert_true(quad_refused(source), msg=source)
  }
}

///|
fn xy_of(source : String) -> Xy raise Refused {
  read_xy(Reader::new(source))
}

///|
fn xy_refused(source : String) -> Bool {
  let _ = xy_of(source) catch { _ => return true }
  false
}

///|
test "an xy chart keeps its names, bounds and rows" {
  let xy = xy_of(
    "xychart-beta\ntitle \"Sales\"\nx-axis [jan, feb, mar]\n" +
    "y-axis \"Revenue\" 0 --> 100\nbar [10, 50, 90]\nline [5, 40, 60]",
  )
  assert_eq(xy.title, "Sales")
  assert_eq(xy.cats, ["jan", "feb", "mar"])
  assert_eq(xy.y_title, "Revenue")
  assert_true(xy.y_range is Some((0.0, 100.0)))
  assert_eq(xy.series.length(), 2)
  assert_true(xy.series[0].bar)
  let d = xy.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  assert_eq(placed.boxes.length(), 3)
  assert_eq(placed.middles.length(), d.texts.length())
  // The tallest bar is the highest.
  assert_true(placed.boxes[2].y < placed.boxes[0].y)
  assert_true(placed.boxes[2].x > placed.boxes[0].x)
}

///|
test "nice scales step by ones, twos and fives" {
  assert_eq(nice_scale(0, 90), (0.0, 20.0, 5))
  assert_eq(nice_scale(0, 8), (0.0, 2.0, 4))
  assert_eq(nice_scale(3, 3), (2.0, 0.5, 4))
}

///|
test "an xy chart is refused whole when a part is wrong" {
  for
    source in [
      "xychart-beta", "xychart-beta\nbar [1, two, 3]", "xychart-beta\nbar [1, 2]\nline [1, 2, 3]",
      "xychart-beta\nx-axis [a, b]\nbar [1, 2, 3]", "xychart-beta\ny-axis 100 --> 0\nbar [1]",
      "xychart-beta sideways\nbar [1]",
    ] {
    assert_true(xy_refused(source), msg=source)
  }
}

///|
test "gantt ends, beginnings and lengths follow Mermaid's own rules" {
  // Only a length: it begins where the task before ended (the documented first example).
  let seq = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nA :a1, 2014-01-01, 30d\nAnother :after a1, 20d\nTask in Another :2014-01-12, 12d\nanother task :24d",
  )
  assert_eq(fmt_date(seq.tasks[3].start), "2014-01-24")
  assert_eq(fmt_date(seq.tasks[3].end), "2014-02-17")
  // Until: it ends when the named task begins, even one written later.
  let until = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nA :2025-02-01, until b\nB :b, 2025-02-10, 3d",
  )
  assert_eq(fmt_date(until.tasks[0].end), "2025-02-10")
  // Fractional days round, hours keep their part of a day.
  let frac = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nA :2025-02-03, 1.5d\nB :2025-02-03, 36h",
  )
  assert_eq(fmt_date(frac.tasks[0].end), "2025-02-05")
  assert_eq(fmt_date(frac.tasks[1].end), "2025-02-04")
  assert_true(frac.tasks[1].end != frac.tasks[1].end.floor())
  // A weekend that begins on Friday leaves out Fridays and Saturdays.
  let fri = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nexcludes weekends\nweekend friday\nA :2025-02-06, 3d",
  )
  assert_eq(fmt_date(fri.tasks[0].end), "2025-02-11")
  let named = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nexcludes friday\nA :2025-02-06, 3d",
  )
  assert_eq(fmt_date(named.tasks[0].end), "2025-02-10")
  // A milestone stands at its end.
  let mile = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nA :2025-02-03, 2d\nM :milestone, 2025-02-10",
  )
  assert_eq(fmt_date(mile.tasks[1].start), "2025-02-05")
  assert_eq(fmt_date(mile.tasks[1].end), "2025-02-10")
}

///|
test "a branch is worked on at once, and order and TB stand in the data" {
  let g = git_of("gitGraph\ncommit\nbranch dev\ncommit")
  assert_eq(g.commits[1].branch, 1)
  let ordered = git_of(
    "gitGraph\nbranch test1 order: 3\nbranch test2 order: 2\nbranch test3 order: 1\ncommit",
  ) catch {
    _ => fail("read refused")
  }
  let d = ordered.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch {
    _ => fail("place refused")
  }
  // test3 (order 1) is the first lane after main: its name stands highest.
  let ys = placed.middles
  assert_true(ys[3].1 < ys[1].1 && ys[3].1 < ys[2].1)
  let down = git_of("gitGraph TB:\ncommit\nbranch dev\ncommit")
  assert_true(down.vertical)
  let placed2 = (down.diagram(_ => "").place)(
    down.diagram(_ => "").texts.map(guess_size),
  ) catch {
    _ => fail("place refused")
  }
  // Down instead of right: the second commit stands below the first, on its own lane.
  assert_true(placed2.boxes[1].y > placed2.boxes[0].y)
  assert_true(placed2.boxes[1].x > placed2.boxes[0].x)
}

///|
test "an xy chart takes a range axis, point words, and a side turn" {
  let xy = xy_of(
    "xychart\nx-axis \"t\" 0 --> 100\ny-axis 0 --> 10\nline [1 \"one\", 9]",
  )
  assert_true(xy.x_range is Some((0.0, 100.0)))
  let clipped = xy_of("xychart-beta\ny-axis 0 --> 10\nbar [50]")
  let placed = (clipped.diagram(_ => "").place)(
    clipped.diagram(_ => "").texts.map(guess_size),
  ) catch {
    _ => fail("place refused")
  }
  for box in placed.boxes {
    assert_true(box.y >= 0 && box.y + box.h <= placed.height)
  }
  let side = xy_of("xychart-beta horizontal\nx-axis [a, b]\nbar [1, 2]")
  assert_true(side.horizontal)
  let placed3 = (side.diagram(_ => "").place)(
    side.diagram(_ => "").texts.map(guess_size),
  ) catch {
    _ => fail("place refused")
  }
  assert_eq(placed3.boxes.length(), 2)
  assert_true(placed3.boxes[1].y > placed3.boxes[0].y)
}

///|
test "a mindmap label may run over lines in backticks" {
  let m = read_mindmap(
    "mindmap\n  root[\"`**Root** with\na second line`\"]\n    child[Plain]",
  ) catch {
    _ => fail("read refused")
  }
  assert_eq(m.nodes[0].label, "Root with\na second line")
  assert_eq(m.nodes[1].label, "Plain")
}
