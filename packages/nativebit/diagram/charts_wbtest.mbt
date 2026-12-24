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
test "thousands of excluded dates change nothing before the start" {
  let mut many = "2024-06-15"
  for i in 0..<3000 {
    let y = 2010 + i / 336
    let m = 1 + i / 28 % 12
    let d = 1 + i % 28
    many = many +
      "," +
      y.to_string() +
      "-" +
      m.to_string() +
      "-" +
      d.to_string()
  }
  let tail = "A :a, 2025-01-03, 36500d\nB :after a, 30d"
  let few = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nexcludes 2024-06-15\n" + tail,
  )
  let lots = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nexcludes " + many + "\n" + tail,
  )
  assert_eq(lots.tasks.length(), few.tasks.length())
  for i in 0..<few.tasks.length() {
    assert_eq(lots.tasks[i].end, few.tasks[i].end)
    assert_eq(lots.tasks[i].render, few.tasks[i].render)
  }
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
  assert_eq(t.periods[2].events, ["Fourth"])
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
  assert_true(placed.boxes[2].y < placed.boxes[3].y)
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
    "commit id: \"d1\" type: HIGHLIGHT\ncheckout main\ncommit id: \"m2\"\ncherry-pick id: \"d1\"",
  )
  assert_eq(g.branches, ["main", "dev"])
  assert_eq(g.commits.length(), 4)
  assert_eq(g.commits[0].tag, "v1")
  assert_eq(g.commits[1].branch, 1)
  assert_eq(g.commits[1].kind, 2)
  assert_eq(g.commits[2].parents, [0])
  assert_eq(g.commits[3].pick, 1)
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
  // Fractional days keep their part of a day, as in Mermaid.
  let frac = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nA :2025-02-03, 1.5d\nB :2025-02-03, 36h",
  )
  assert_eq(fmt_date(frac.tasks[0].end), "2025-02-04")
  assert_true(frac.tasks[0].end != frac.tasks[0].end.floor())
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

///|
fn lum(c : @nb.Color) -> Double {
  let f = (v : Int32) => {
    let s = v.to_double() / 255
    if s <= 0.03928 {
      s / 12.92
    } else {
      @math.pow((s + 0.055) / 1.055, 2.4)
    }
  }
  0.2126 * f(c.r()) + 0.7152 * f(c.g()) + 0.0722 * f(c.b())
}

///|
fn contrast(a : @nb.Color, b : @nb.Color) -> Double {
  let (hi, lo) = if lum(a) > lum(b) {
    (lum(a), lum(b))
  } else {
    (lum(b), lum(a))
  }
  (hi + 0.05) / (lo + 0.05)
}

///|
fn solid_fill(p : @widgets.Palette, bg : @nb.Color) -> Bool {
  [
    p.accent,
    p.success,
    p.info,
    p.warning,
    p.text_error,
    p.border_error,
    p.text_muted,
    p.bg_selected,
  ].contains(bg)
}

///|
test "charts draw lines first and keep words on fills readable" {
  let light = @widgets.Palette::light()
  let dark = @widgets.Palette::dark()
  let demos : Array[(String, Diagram)] = [
    ("pie", pie_of("pie title T\n  \"A\" : 40\n  \"B\" : 60").diagram(_ => "")),
    (
      "gantt",
      gantt_of(
        "gantt\ndateFormat YYYY-MM-DD\nA :2025-01-01, 5d\nM :milestone, 2025-01-10, 0d",
      ).diagram(_ => ""),
    ),
    (
      "timeline",
      timeline_of("timeline\nsection S\n2020 : One\n2021 : Two").diagram(_ => ""),
    ),
    (
      "journey",
      journey_of(
        "journey\nsection Morning\nMake tea: 5: Me\nGo upstairs: 3: Me, Cat\nsection Work\nSit down: 4: Me",
      ).diagram(_ => ""),
    ),
    (
      "mindmap",
      (read_mindmap(
        "mindmap\n  root((Shop))\n    Goods\n      Fresh\n    People\n      Staff",
      ) catch {
        _ => fail("mindmap")
      }).diagram(_ => ""),
    ),
    (
      "git",
      git_of(
        "gitGraph\ncommit\nbranch shop\ncheckout shop\ncommit\ncheckout main\nmerge shop",
      ).diagram(_ => ""),
    ),
    (
      "quadrant",
      quad_of(
        "quadrantChart\nx-axis Cheap --> Pricey\ny-axis Rarely asked --> Often asked\nFresh bread: [0.25, 0.85]",
      ).diagram(_ => ""),
    ),
    (
      "xy",
      xy_of("xychart-beta\nx-axis [Jan, Feb]\nbar [40, 70]\nline [30, 55]").diagram(_ => {
          ""
        },
      ),
    ),
  ]
  for (name, d) in demos {
    let sizes = d.texts.map(guess_size)
    let placed = (d.place)(sizes) catch { _ => fail("place " + name) }
    // Rule 1: grid lines and connecting lines lie below the filled shapes.
    match name {
      "pie" => assert_true((placed.behind)(light).is_empty())
      "gantt" => {
        assert_true(!(placed.behind)(light).is_empty())
        assert_true((placed.behind)(light).all(s => s.x0 == s.x3))
        assert_eq((placed.strokes)(light).length(), 2)
      }
      "timeline" => {
        assert_eq((placed.behind)(light).length(), 1)
        assert_true((placed.strokes)(light).is_empty())
      }
      "journey" => {
        assert_eq((placed.behind)(light).length(), 2)
        assert_true((placed.strokes)(light).is_empty())
      }
      "mindmap" => {
        assert_eq((placed.behind)(light).length(), 4)
        assert_true((placed.strokes)(light).is_empty())
      }
      "git" => {
        assert_true(!(placed.behind)(light).is_empty())
        assert_true((placed.strokes)(light).is_empty())
      }
      "quadrant" => {
        assert_eq((placed.behind)(light).length(), 6)
        assert_true((placed.strokes)(light).is_empty())
      }
      "xy" => {
        // The grid lies behind the bars; the data line lies over them.
        assert_true(!(placed.behind)(light).is_empty())
        assert_true(!(placed.strokes)(light).is_empty())
      }
      _ => {
        assert_true(!(placed.behind)(light).is_empty())
        assert_true((placed.strokes)(light).is_empty())
      }
    }
    // No line over the shapes joins two shape middles.
    for s in (placed.strokes)(light) {
      let ends = placed.boxes.filter(b => {
        (s.x0 == b.x + b.w / 2 && s.y0 == b.y + b.h / 2) ||
        (s.x3 == b.x + b.w / 2 && s.y3 == b.y + b.h / 2)
      })
      assert_true(ends.length() < 2)
    }
    // Rule 2: a word on a solid fill keeps a contrast of 4.5 in both themes.
    for p in [light, dark] {
      for i, label in d.texts {
        let (mx, my) = placed.middles[i]
        for j, b in placed.boxes {
          if mx > b.x && mx < b.x + b.w && my > b.y && my < b.y + b.h {
            let fill = d.paints[j](p, b).bg
            if solid_fill(p, fill) {
              let ink = if label.muted { p.text_muted } else { ink_on(p, fill) }
              assert_true(contrast(ink, fill) >= 4.5)
            }
          }
        }
      }
    }
  }
  // Rule 3, journey: no score circle covers its part's band.
  let jd = journey_of(
    "journey\nsection Morning\nMake tea: 5: Me\nGo upstairs: 3: Me, Cat\nsection Work\nSit down: 4: Me",
  ).diagram(_ => "")
  let jp = (jd.place)(jd.texts.map(guess_size)) catch {
    _ => fail("journey place")
  }
  for band in jp.boxes[:2] {
    for circle in jp.boxes[2:] {
      assert_true(circle.y >= band.y + band.h || band.y >= circle.y + circle.h)
    }
  }
  // Rule 3, quadrant: the y words end before the frame, with a gap.
  let qd = quad_of(
    "quadrantChart\nx-axis Cheap --> Pricey\ny-axis Rarely asked --> Often asked\nFresh bread: [0.25, 0.85]",
  ).diagram(_ => "")
  let qsizes = qd.texts.map(guess_size)
  let qp = (qd.place)(qsizes) catch { _ => fail("quadrant place") }
  let frame = (qp.behind)(light)
    .filter(s => s.x0 == s.x3)
    .map(s => s.x0)
    .fold(init=1.0e9, (a, v) => a.min(v))
  for k in [2, 3] {
    assert_true(qp.middles[k].0 + qsizes[k].0 / 2 <= frame - 8)
  }
  // Rule 3, gantt: a milestone is one diamond of two tapered halves.
  let gd = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nM :milestone, 2025-01-10, 0d",
  ).diagram(_ => "")
  let gp = (gd.place)(gd.texts.map(guess_size)) catch {
    _ => fail("gantt place")
  }
  let marks = (gp.strokes)(light)
  assert_eq(marks.length(), 2)
  assert_true(marks.all(s => s.end_width == 0 && s.width >= 10))
  assert_eq(marks[0].x0, marks[1].x0)
  assert_true(marks[0].x3 < marks[0].x0 && marks[1].x3 > marks[1].x0)
}

///|
test "words on any palette colour keep a contrast of 4.5 in both themes" {
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    // Every colour a shape can be filled with (text_disabled only ever colours words).
    let fills = [
      p.bg_surface,
      p.bg_elevated,
      p.bg_input,
      p.bg_hover,
      p.bg_active,
      p.bg_selected,
      p.border,
      p.border_error,
      p.focus_ring,
      p.text_primary,
      p.text_muted,
      p.text_error,
      p.accent,
      p.success,
      p.warning,
      p.info,
    ]
    for fill in fills {
      assert_true(ink_contrast(ink_on(p, fill), fill) >= 4.5)
    }
  }
}

///|
test "a named xy pair gets a legend and a quadrant label can go left" {
  let d = xy_of(
    "xychart-beta\nx-axis [A, B]\nbar \"One\" [1, 2]\nline \"Two\" [2, 1]",
  ).diagram(_ => "")
  let p = (d.place)(d.texts.map(guess_size)) catch { _ => fail("xy place") }
  // Two bars and two legend swatches.
  assert_eq(p.boxes.length(), 4)
  assert_true(d.texts.any(t => t.text == "One"))
  let q = quad_of(
    "quadrantChart\nx-axis Cheap --> Pricey\ny-axis Rarely asked --> Often asked\nFar point: [0.97, 0.5]",
  ).diagram(_ => "")
  let qp = (q.place)(q.texts.map(guess_size)) catch { _ => fail("quad place") }
  // The label of the point at the right border stands left of its point.
  assert_true(qp.middles[qp.middles.length() - 1].0 < qp.boxes[0].x)
  // A line written before the bars is covered by them; after them it stands over.
  let early = xy_of("xychart-beta\nx-axis [A, B]\nline [2, 1]\nbar [1, 2]").diagram(_ => {
      ""
    },
  )
  let ep = (early.place)(early.texts.map(guess_size)) catch {
    _ => fail("xy early")
  }
  assert_true((ep.strokes)(@widgets.Palette::light()).is_empty())
  let late = xy_of("xychart-beta\nx-axis [A, B]\nbar [1, 2]\nline [2, 1]").diagram(_ => {
      ""
    },
  )
  let lp = (late.place)(late.texts.map(guess_size)) catch {
    _ => fail("xy late")
  }
  assert_true(!(lp.strokes)(@widgets.Palette::light()).is_empty())
}

///|
fn review_end(source : String) -> String raise Refused {
  fmt_date(gantt_of(source).tasks[0].end)
}

///|
test "the reviewed cases match Mermaid" {
  // 1: a timeline period without events is its own row.
  let t = timeline_of("timeline\n2024")
  let td = t.diagram(_ => "")
  let tp = (td.place)(td.texts.map(guess_size)) catch {
    _ => fail("place 2024")
  }
  assert_eq(tp.middles.length(), 1)
  let t2 = timeline_of("timeline\n2024\n2025 : Launch")
  let td2 = t2.diagram(_ => "")
  let tp2 = (td2.place)(td2.texts.map(guess_size)) catch {
    _ => fail("place 2025")
  }
  assert_true(tp2.middles[1].1 > tp2.middles[0].1 + 10)
  // 2: tick counts stay bounded and huge X dates refuse.
  assert_true(
    gantt_refused(
      "gantt\ndateFormat X\nA : -999999999999999, -999999999999998\nB : 999999999999998, 999999999999999",
    ),
  )
  let wide = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\ntickInterval 1day\nA : 0001-01-01, 1d\nB : 9999-12-30, 1d",
  )
  assert_true(wide.diagram(_ => "").texts.length() < 230)
  // 3: excludes and durations walk the excluded days as Mermaid does.
  assert_eq(
    review_end(
      "gantt\ndateFormat YYYY-MM-DD\nexcludes Friday, Weekends\nT : 2025-01-02, 2d",
    ),
    "2025-01-07",
  )
  assert_eq(
    review_end(
      "gantt\ndateFormat DD-MM-YYYY\nexcludes 2025-01-02\nT : 01-01-2025, 2d",
    ),
    "2025-01-04",
  )
  assert_eq(
    review_end(
      "gantt\ndateFormat YYYY-MM-DD\nexcludes weekends\nMonthTask : a, 2025-01-03, 1M",
    ),
    "2025-02-17",
  )
  assert_eq(
    review_end(
      "gantt\ndateFormat YYYY-MM-DD HH:mm\nexcludes weekends\nHours : a, 2025-01-03 12:00, 36h",
    ),
    "2025-01-07",
  )
  assert_eq(
    review_end(
      "gantt\ndateFormat YYYY-MM-DD\nexcludes weekends\nSatTask : a, 2025-01-04, 2d",
    ),
    "2025-01-07",
  )
  assert_eq(
    review_end(
      "gantt\ndateFormat YYYY-MM-DD\nexcludes weekends\nFriTask : a, 2025-01-03, 1d",
    ),
    "2025-01-06",
  )
  // The bar is drawn to the render end; the next task starts from the fixed end.
  assert_eq(
    fmt_date(
      gantt_of(
        "gantt\ndateFormat YYYY-MM-DD\nexcludes weekends\nFriTask : a, 2025-01-03, 1d",
      ).tasks[0].render,
    ),
    "2025-01-04",
  )
  assert_eq(
    fmt_date(
      gantt_of(
        "gantt\ndateFormat YYYY-MM-DD\nexcludes weekends\nMonthTask : a, 2025-01-03, 1M",
      ).tasks[0].render,
    ),
    "2025-02-15",
  )
  assert_true(
    gantt_refused(
      "gantt\ndateFormat YYYY-MM-DD\nexcludes someday\nT : 2025-01-02, 2d",
    ),
  )
  assert_true(
    gantt_refused("gantt\ndateFormat YYYY-MM-DD\nT : a, 2025-01-10, 2025-02-30"),
  )
  // 4: a repeated pie label keeps only its first slice.
  assert_eq(
    pie_of("pie showData\n\"Dogs\" : 10\n\"Cats\" : 20\n\"Dogs\" : 30").slices.length(),
    2,
  )
  // 5: big numbers print whole.
  let big = pie_of("pie showData\n\"Asia\" : 4700000000\n\"Rest\" : 3300000000").diagram(_ => {
      ""
    },
  )
  assert_true(big.texts.any(t => t.text.contains("4700000000")))
  let dec = pie_of(
    "pie showData\n\"RevA\" : 25000000.55\n\"RevB\" : 25000000.45",
  ).diagram(_ => "")
  assert_true(dec.texts.any(t => t.text.contains("25000000.55")))
  let future = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\naxisFormat %s\nFuture : 2040-01-01, 2d",
  ).diagram(_ => "")
  assert_true(future.texts.any(t => t.text == "2208988800"))
  // 6: numeric x ticks stay inside the plot.
  let xy = xy_of("xychart-beta\nx-axis 0 --> 100\nline [10, 20]")
  let xd = xy.diagram(_ => "")
  let xp = (xd.place)(xd.texts.map(guess_size)) catch { _ => fail("xy place") }
  assert_true(xp.middles.all(m => m.0 >= 0 && m.0 <= xp.width))
  // 7: mindmap tabs count one, and quoted labels may hold brackets.
  let mm = read_mindmap("mindmap\nroot\n\toneTab\n  twoSpaces") catch {
    _ => fail("tab map")
  }
  assert_eq(mm.nodes[0].children, [1])
  assert_eq(mm.nodes[1].children, [2])
  let mq = read_mindmap("mindmap\n  root[\"Plan (2025)\"]\n    a(\"Item [1]\")") catch {
    _ => fail("quoted map")
  }
  assert_eq(mq.nodes[0].label, "Plan (2025)")
  assert_eq(mq.nodes[1].label, "Item [1]")
  // 8: a quoted quadrant label may hold brackets and a colon.
  let qp = quad_of("quadrantChart\n\"Item: [0.1, 0.2]\": [0.8, 0.9]")
  assert_eq(qp.points[0].name, "Item: [0.1, 0.2]")
  assert_eq(qp.points[0].x, 0.8)
  // 9: init keys that change data refuse; cherry-pick rules refuse.
  assert_true(
    git_refused(
      "%%{init: {'gitGraph': {'mainBranchName': 'trunk'}}}%%\ngitGraph\ncommit",
    ),
  )
  assert_true(!git_refused("%%{init: {'theme': 'dark'}}%%\ngitGraph\ncommit"))
  assert_true(
    git_refused(
      "gitGraph\ncommit id: \"c1\"\nbranch dev\ncommit id: \"c2\"\ncheckout main\ncommit id: \"c3\"\nmerge dev id: \"m1\"\nbranch rel\ncherry-pick id: \"m1\"",
    ),
  )
  assert_true(
    git_refused(
      "gitGraph\ncommit id: \"a\"\ncommit id: \"b\"\ncherry-pick id: \"a\"",
    ),
  )
  assert_true(
    git_refused("gitGraph\ncommit\nbranch dev\ncommit\ncherry-pick id: \"c1\""),
  )
  assert_true(!git_refused("gitGraph\ncommit\ncommit id: \"c1\""))
  // Keys that Mermaid does not draw differently, or does not know, are read over.
  for
    front in [
      "%%{init: {'securityLevel': 'loose', 'layout': 'elk'}}%%\n", "---\nid: 7\n---\n",
    ] {
    assert_true(!git_refused("\{front}gitGraph\ncommit"))
  }
  // Front matter: a theme does not change data; a branch key under config does.
  assert_true(
    !pie_refused("---\nconfig:\n  theme: dark\n---\npie\n\"Dogs\" : 10"),
  )
  assert_true(
    git_refused(
      "---\nconfig:\n  gitGraph:\n    mainBranchName: trunk\n---\ngitGraph\ncommit",
    ),
  )
}

///|
test "odd but valid inputs match Mermaid" {
  // Pie: one slice, a colon in a quoted label, a zero beside a big value.
  assert_eq(pie_of("pie\n\"Only\" : 5").slices.length(), 1)
  assert_eq(
    pie_of("pie showData\n\"A: B\" : 3\n\"C\" : 1").slices[0].label,
    "A: B",
  )
  assert_eq(
    pie_of("pie showData\n\"Zero\" : 0\n\"Big\" : 123456789012").slices[1].value,
    123456789012.0,
  )
  // Gantt: an empty section, a lone milestone, a fractional length.
  let ge = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nsection Empty\nsection Work\nT : 2025-01-01, 2d",
  )
  assert_eq(ge.sections, ["Empty", "Work"])
  assert_eq(ge.tasks.length(), 1)
  let gm = gantt_of(
    "gantt\ndateFormat YYYY-MM-DD\nShip : milestone, 2025-01-05, 0d",
  )
  assert_true(gm.tasks[0].milestone && gm.tasks[0].start == gm.tasks[0].end)
  let gf = gantt_of("gantt\ndateFormat YYYY-MM-DD\nT : 2025-01-06, 1.5d")
  assert_eq(gf.tasks[0].end - gf.tasks[0].start, 1.5)
  // Timeline: an empty section, one event, two events on one line.
  let te = timeline_of("timeline\nsection S1\nsection S2\n2024 : Start")
  assert_eq(te.periods.length(), 1)
  assert_true(te.diagram(_ => "").texts.any(t => t.text == "S1"))
  let je = journey_of("journey\nsection Empty\nsection Work\nTask: 4: Me")
  assert_true(je.diagram(_ => "").texts.any(t => t.text == "Empty"))
  assert_eq(
    timeline_of("timeline\n2024 : Only event").periods[0].events.length(),
    1,
  )
  assert_eq(timeline_of("timeline\n2024 : First : Second").periods[0].events, [
    "First", "Second",
  ])
  // Journey: score 0, an actor with a space, two sections.
  assert_eq(journey_of("journey\nsection A\nIdle: 0: Me").tasks[0].score, 0)
  assert_eq(
    journey_of("journey\nsection A\nTop: 5: Me, My Cat").tasks[0].actors,
    ["Me", "My Cat"],
  )
  assert_eq(
    journey_of("journey\nsection A\nMid: 3: Me\nsection B\nLow: 1: Cat").tasks.length(),
    2,
  )
  // Mindmap: a lone root, brackets in a quoted label, tabs from an unindented root.
  assert_eq(read_mindmap("mindmap\n  root").nodes.length(), 1)
  assert_eq(
    read_mindmap("mindmap\n  a[\"x [y]\"]\n    b((C))").nodes[0].label,
    "x [y]",
  )
  let mt = read_mindmap("mindmap\nroot\n\tchild\n\t\tgrand")
  assert_eq(mt.nodes[0].children, [1])
  assert_eq(mt.nodes[1].children, [2])
  // Git: one commit, branch order kept, a cherry-pick with its parent named.
  assert_eq(git_of("gitGraph\ncommit").commits.length(), 1)
  let go = git_of(
    "gitGraph\ncommit\nbranch b order: 2\ncommit\nbranch a\ncommit",
  )
  assert_eq(go.branches, ["main", "b", "a"])
  assert_eq(go.commits[2].branch, 2)
  let gp = git_of(
    "gitGraph\ncommit id: \"c1\"\nbranch dev\ncommit id: \"c2\"\ncheckout main\ncommit id: \"c3\"\nmerge dev id: \"m1\"\nbranch rel\ncherry-pick id: \"m1\" parent: \"c3\"",
  )
  assert_eq(gp.commits[4].pick, 2)
  // Quadrant: a point at the origin, quoted axis words, a comma in a quoted label.
  assert_eq(
    quad_of("quadrantChart\nx-axis L --> R\ny-axis B --> T\nZero: [0, 0]").points[0].x,
    0.0,
  )
  let qq = quad_of(
    "quadrantChart\nx-axis \"Cheap: low\" --> Dear\ny-axis B --> T\nP: [0.5, 0.5]",
  )
  assert_true(qq.diagram(_ => "").texts.any(t => t.text == "Cheap: low"))
  assert_eq(
    quad_of("quadrantChart\n\"A, B\": [0.5, 0.5]").points[0].name,
    "A, B",
  )
  // Xy: one bar, a numeric axis with one point, a horizontal named pair.
  assert_eq(xy_of("xychart-beta\nbar [7]").series[0].values, [7.0])
  let xn = xy_of("xychart-beta\nx-axis 5 --> 9\nline [7]")
  assert_true(xn.diagram(_ => "").texts.any(t => t.text == "9"))
  assert_true(
    xy_of(
      "xychart-beta horizontal\nx-axis [A, B]\nbar \"One\" [1, 2]\nline \"Two\" [2, 1]",
    ).horizontal,
  )
}
