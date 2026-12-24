///|
fn days_from_civil(y : Int32, m : Int32, d : Int32) -> Int32 {
  let y = if m <= 2 { y - 1 } else { y }
  let era = (if y >= 0 { y } else { y - 399 }) / 400
  let yoe = y - era * 400
  let mp = if m > 2 { m - 3 } else { m + 9 }
  let doy = (153 * mp + 2) / 5 + d - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468
}

///|
fn civil_from_days(z : Int32) -> (Int32, Int32, Int32) {
  let z = z + 719468
  let era = (if z >= 0 { z } else { z - 146096 }) / 146097
  let doe = z - era * 146097
  let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let y = yoe + era * 400
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let d = doy - (153 * mp + 2) / 5 + 1
  let m = if mp < 10 { mp + 3 } else { mp - 9 }
  (if m <= 2 { y + 1 } else { y }, m, d)
}

///|
fn is_leap(y : Int32) -> Bool {
  y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
}

///|
fn days_in_month(y : Int32, m : Int32) -> Int32 {
  match m {
    2 => if is_leap(y) { 29 } else { 28 }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
fn weekday(days : Int32) -> Int32 {
  ((days + 4) % 7 + 7) % 7
}

///|
fn pad(n : Int32, width : Int32) -> String {
  let mut s = n.to_string()
  while s.length() < width {
    s = "0" + s
  }
  s
}

///|
fn fmt_date(days : Double) -> String {
  let (y, m, d) = civil_from_days(days.floor().to_int())
  "\{pad(y, 4)}-\{pad(m, 2)}-\{pad(d, 2)}"
}

///|
let month_short : Array[String] = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
]

///|
let day_short : Array[String] = [
  "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat",
]

///|
fn fmt_axis(format : String, days : Double) -> String {
  let whole = days.floor().to_int()
  let (y, m, d) = civil_from_days(whole)
  let mins = ((days - whole.to_double()) * 1440).round().to_int()
  let out = StringBuilder()
  let chars = format.to_array()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '%' && i + 1 < chars.length() {
      i += 2
      match chars[i - 1] {
        'Y' => out.write_string(pad(y, 4))
        'm' => out.write_string(pad(m, 2))
        'd' => out.write_string(pad(d, 2))
        'H' => out.write_string(pad(mins / 60, 2))
        'M' => out.write_string(pad(mins % 60, 2))
        's' => out.write_string((days * 86400).round().to_int64().to_string())
        'y' => out.write_string(pad(y % 100, 2))
        'b' => out.write_string(month_short[m - 1])
        'a' => out.write_string(day_short[weekday(whole)])
        '%' => out.write_char('%')
        c => {
          out.write_char('%')
          out.write_char(c)
        }
      }
    } else {
      out.write_char(chars[i])
      i += 1
    }
  }
  out.to_string()
}

///|
fn parse_date(format : String, text : StringView) -> Double raise Refused {
  if format == "X" || format == "x" {
    // Seconds (or milliseconds) since 1970-01-01, as a count of days.
    let t = text.trim()
    let (sign, rest) = if t.has_prefix("-") { (-1.0, t[1:]) } else { (1.0, t) }
    let r : Reader = { text: rest.to_array(), at: 0, }
    let v = r.number()
    guard r.at >= r.text.length() && v < 9.0e15 else { raise Refused }
    let days = sign * v / (if format == "X" { 86400.0 } else { 86400000.0 })
    guard days >= -719162.0 && days <= 3652059.0 else { raise Refused }
    return days
  }
  let f = format.to_array()
  let t = text.to_array()
  let mut fi = 0
  let mut ti = 0
  let mut y = 1970
  let mut mo = 1
  let mut d = 1
  let mut mins = 0
  let field = (width : Int32) => {
    let mut v = 0
    let mut n = 0
    while ti < t.length() && t[ti].is_ascii_digit() && n < width {
      v = v * 10 + t[ti].to_int() - 48
      ti += 1
      n += 1
    }
    guard n > 0 else { raise Refused }
    v
  }
  while fi < f.length() {
    if fi + 4 <= f.length() && String::from_array(f[fi:fi + 4]) == "YYYY" {
      fi += 4
      y = field(4)
    } else if fi + 2 <= f.length() &&
      String::from_array(f[fi:fi + 2]) is ("MM" | "DD" | "HH" | "mm" | "ss") {
      let token = String::from_array(f[fi:fi + 2])
      fi += 2
      let v = field(2)
      match token {
        "MM" => mo = v
        "DD" => d = v
        "HH" => mins += v * 60
        "mm" => mins += v
        _ => ()
      }
    } else {
      guard ti < t.length() && t[ti] == f[fi] else { raise Refused }
      fi += 1
      ti += 1
    }
  }
  guard ti == t.length() &&
    y >= 1 &&
    y <= 9999 &&
    mo >= 1 &&
    mo <= 12 &&
    d >= 1 &&
    d <= days_in_month(y, mo) &&
    mins < 1440 else {
    raise Refused
  }
  days_from_civil(y, mo, d).to_double() + mins.to_double() / 1440
}

///|
priv struct RawTask {
  name : String
  section : Int32
  tokens : Array[String]
}

///|
priv struct GTask {
  name : String
  section : Int32
  done_ : Bool
  active : Bool
  crit : Bool
  milestone : Bool
  vert : Bool
  start : Double
  end : Double
  render : Double
}

///|
priv struct Gantt {
  mut title : String
  mut axis : String
  mut tick_days : Int32
  sections : Array[String]
  tasks : Array[GTask]
  mut first : Double
  mut last : Double
}

///|
fn duration_of(token : String) -> GSpec? {
  let chars = token.to_array()
  guard chars.length() >= 2 else { return None }
  let (num_end, unit) = if token.has_suffix("ms") {
    (chars.length() - 2, "ms")
  } else {
    (chars.length() - 1, String::from_array(chars[chars.length() - 1:]))
  }
  guard unit is ("ms" | "s" | "m" | "h" | "d" | "w" | "M" | "y") else {
    return None
  }
  let text = String::from_array(chars[:num_end])
  let r : Reader = { text: text.to_array(), at: 0, }
  let value = Some(r.number()) catch { _ => None }
  guard value is Some(v) && r.at >= r.text.length() else { return None }
  if unit == "M" || unit == "y" {
    let months = (v * (if unit == "y" { 12.0 } else { 1.0 }) + 0.5).floor()
    guard months <= 12000 else { return None }
    return Some(GCal(months.to_int()))
  }
  let days = match unit {
    "ms" => v / 86400000
    "s" => v / 86400
    "m" => v / 1440
    "h" => v / 24
    "w" => v * 7
    _ => v
  }
  guard days <= 36500 else { return None }
  Some(GDur(days))
}

///|
fn duration_shape(token : String) -> Bool {
  if duration_of(token) is Some(_) {
    return true
  }
  // The shape alone: a number and a unit, so a wrong number is not a day or a name.
  let chars = token.to_array()
  guard chars.length() >= 2 else { return false }
  guard chars[chars.length() - 1] is ('s' | 'm' | 'h' | 'd' | 'w' | 'M' | 'y') else {
    return false
  }
  let head = chars[:chars.length() - 1]
  head.all(c => c.is_ascii_digit() || c == '.') &&
  head.filter(c => c == '.').length() <= 1 &&
  chars[0].is_ascii_digit()
}

///|
fn read_gantt(r : Reader) -> Gantt raise Refused {
  guard r.take("gantt") else { raise Refused }
  guard r.is_done() else { raise Refused }
  let g : Gantt = {
    title: "",
    axis: "%Y-%m-%d",
    tick_days: 0,
    sections: [],
    tasks: [],
    first: 0,
    last: 0,
  }
  let raw : Array[RawTask] = []
  let mut format = "YYYY-MM-DD"
  let mut format_set = false
  let mut inclusive = false
  let mut excl_weekends = false
  let excl_dates : Set[Int32] = Set([])
  let excl_days : Set[Int32] = Set([])
  let mut weekend_start = 6
  let mut section = -1
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let ahead = r.at
    let word = r.word()
    match word {
      "title" => {
        r.blanks()
        g.title = bare(r.statement())
        guard g.title.length() <= max_label else { raise Refused }
      }
      "dateformat" => {
        r.blanks()
        let next = r.statement()
        guard next.length() <= 40 && (!format_set || next == format) else {
          raise Refused
        }
        format = next
        format_set = true
      }
      "axisformat" => {
        r.blanks()
        g.axis = r.statement()
        guard g.axis.length() <= 60 else { raise Refused }
        // Only the forms that `fmt_axis` writes are taken.
        let chars = g.axis.to_array()
        for i in 0..<chars.length() {
          if chars[i] == '%' {
            guard i + 1 < chars.length() &&
              "YmdHMbas%y".contains_char(chars[i + 1]) else {
              raise Refused
            }
          }
        }
      }
      "tickinterval" => {
        r.blanks()
        let token = r.statement()
        let nr : Reader = { text: token.to_array(), at: 0, }
        let value : Double? = Some(nr.number()) catch { _ => None }
        if value is Some(v) {
          guard v <= 1000 else { raise Refused }
          let unit = token[nr.at:].trim().to_owned()
          // A unit that is not one of these is read over, as in Mermaid.
          if unit is ("day" | "week" | "month" | "year") && v > 0 {
            g.tick_days = v.to_int() *
              (match unit {
                "week" => 7
                "month" => 30
                "year" => 365
                _ => 1
              })
          }
        }
      }
      "section" => {
        r.blanks()
        let name = bare(r.statement())
        guard !name.is_empty() &&
          name.length() <= max_label &&
          g.sections.length() < max_groups else {
          raise Refused
        }
        g.sections.push(name)
        section = g.sections.length() - 1
      }
      "todaymarker" | "click" | "link" => r.statement() |> ignore
      "inclusiveenddates" => {
        guard r.is_done() else { raise Refused }
        inclusive = true
      }
      "weekday" => {
        r.blanks()
        guard weekday_number(r.statement()) is Some(_) else { raise Refused }
      }
      "weekend" => {
        // When the weekend begins: the days that `excludes weekends` leaves out.
        r.blanks()
        match r.statement() {
          "friday" => weekend_start = 5
          "saturday" => weekend_start = 6
          _ => raise Refused
        }
      }
      "excludes" => {
        r.blanks()
        let (days, dates) = (excl_days, excl_dates)
        for part in r.statement().split(",") {
          for token in part.split(" ") {
            let token = token.trim().to_lower()
            if token == "" {
              continue
            } else if token == "weekends" {
              excl_weekends = true
            } else if weekday_number(token) is Some(day) {
              days.insert(day)
            } else {
              // An ISO day is an ISO day in any dateFormat; else the format decides.
              let mut date : Double? = Some(parse_date("YYYY-MM-DD", token)) catch {
                _ => None
              }
              if date is None {
                date = Some(parse_date(format, token)) catch { _ => None }
              }
              guard date is Some(d) else { raise Refused }
              dates.insert(d.floor().to_int())
            }
          }
        }
      }
      "acctitle" | "accdescr" => {
        guard r.skip_told(brace=word == "accdescr") else { raise Refused }
      }
      _ => {
        // A task: its name stands before the colon of its line.
        r.at = ahead
        guard raw.length() < max_nodes else { raise Refused }
        let line = r.statement()
        let colon = line.find(":")
        guard colon is Some(at) && at > 0 else { raise Refused }
        let name = clean(line[:at])
        guard !name.is_empty() && name.length() <= max_label else {
          raise Refused
        }
        // A %% comment ends the statement, as everywhere in Mermaid.
        let rest = line[at + 1:].split("%%").to_array()[0]
        let tokens = rest.split(",").map(t => t.trim().to_owned()).to_array()
        guard tokens.length() <= 12 else { raise Refused }
        raw.push({ name, section, tokens, })
      }
    }
  }
  // The tasks themselves. What a task means stands in the order of its parts, as in
  // Mermaid: marks first, then maybe a name it can be called by, then its start, then its
  // end. A task with only an end begins where the one before it ended.
  let n = raw.length()
  let solve : GSolve = {
    starts: Array::make(n, GPrev),
    ends: Array::make(n, GPrev),
    flags: Array::make(n, (false, false, false, false)),
    verts: Array::make(n, false),
    index: Map([]),
    state: Array::make(n, 0),
    done_start: Array::make(n, 0.0),
    done_end: Array::make(n, 0.0),
    done_render: Array::make(n, 0.0),
    excl: (excl_weekends, excl_days, excl_dates),
    weekend_start,
    inclusive,
  }
  for i, task in raw {
    let tokens = task.tokens
    let mut at = 0
    while at < tokens.length() &&
          tokens[at] is ("done" | "active" | "crit" | "milestone" | "vert") {
      let tag = tokens[at]
      let (d, a, c, m) = solve.flags[i]
      solve.flags[i] = (
        d || tag == "done",
        a || tag == "active",
        c || tag == "crit",
        m || tag == "milestone",
      )
      if tag == "vert" {
        solve.verts[i] = true
      }
      at += 1
    }
    let items = tokens[at:]
    let (start_at, end_at) = match items.length() {
      1 => (-1, 0)
      2 => (0, 1)
      3 => (1, 2)
      _ => raise Refused
    }
    if items.length() == 3 {
      let id = items[0]
      guard !id.has_prefix("after ") &&
        !id.has_prefix("until ") &&
        !duration_shape(id) &&
        (Some(parse_date(format, id)) catch { _ => None }) is None &&
        solve.index.get(id) is None else {
        raise Refused
      }
      solve.index[id] = i
    }
    if start_at >= 0 {
      solve.starts[i] = spec_of(format, items[start_at], start=true)
    }
    solve.ends[i] = spec_of(format, items[end_at], start=false)
  }
  for i, task in raw {
    let (start, end) = solve.resolve(i)
    let (done_, active, crit, milestone) = solve.flags[i]
    g.tasks.push({
      name: task.name,
      section: task.section,
      done_,
      active,
      crit,
      milestone,
      vert: solve.verts[i],
      start,
      end,
      render: solve.done_render[i],
    })
  }
  if !g.tasks.is_empty() {
    g.first = g.tasks.fold(init=g.tasks[0].start, (a, t) => a.min(t.start))
    g.last = g.tasks.fold(init=g.tasks[0].end, (a, t) => a.max(t.end))
    guard g.last > g.first else { g.last = g.first + 1 }
  }
  g
}

///|
priv enum GSpec {
  GDate(Double)
  GAfter(Array[String])
  GDur(Double)
  GCal(Int32)
  GUntil(Array[String])
  GPrev
}

///|
priv struct GSolve {
  starts : Array[GSpec]
  ends : Array[GSpec]
  flags : Array[(Bool, Bool, Bool, Bool)]
  verts : Array[Bool]
  index : Map[String, Int32]
  state : Array[Int32]
  done_start : Array[Double]
  done_end : Array[Double]
  done_render : Array[Double]
  excl : (Bool, Set[Int32], Set[Int32])
  weekend_start : Int32
  inclusive : Bool
}

///|
fn weekday_number(name : StringView) -> Int32? {
  match name {
    "sunday" => Some(0)
    "monday" => Some(1)
    "tuesday" => Some(2)
    "wednesday" => Some(3)
    "thursday" => Some(4)
    "friday" => Some(5)
    "saturday" => Some(6)
    _ => None
  }
}

///|
fn spec_ids(token : String) -> Array[String] raise Refused {
  let ids = token[6:]
    .split(" ")
    .filter(w => w != "")
    .map(w => w.to_owned())
    .to_array()
  guard !ids.is_empty() && ids.length() <= 10 else { raise Refused }
  ids
}

///|
fn spec_of(
  format : String,
  token : String,
  start~ : Bool,
) -> GSpec raise Refused {
  if start && token.has_prefix("after ") {
    GAfter(spec_ids(token))
  } else if !start && token.has_prefix("until ") {
    GUntil(spec_ids(token))
  } else if !start && duration_shape(token) {
    guard duration_of(token) is Some(spec) else { raise Refused }
    spec
  } else if start {
    GDate(parse_date(format, token))
  } else {
    // An end that is no date and no length cannot be drawn as Mermaid draws it.
    GDate(parse_date(format, token))
  }
}

///|
fn GSolve::excluded(self : GSolve, day : Double) -> Bool {
  let whole = day.floor().to_int()
  let wd = weekday(whole)
  let weekend = wd == self.weekend_start || wd == (self.weekend_start + 1) % 7
  let (weekends, days, dates) = self.excl
  (weekends && weekend) || days.contains(wd) || dates.contains(whole)
}

///|
fn GSolve::extreme(
  self : GSolve,
  ids : Array[String],
  first~ : Bool,
) -> Double raise Refused {
  let mut best : Double? = None
  for id in ids {
    guard self.index.get(id) is Some(k) else { raise Refused }
    let span = self.resolve(k)
    let value = if first { span.0 } else { span.1 }
    best = Some(
      match best {
        Some(v) => if first { v.min(value) } else { v.max(value) }
        None => value
      },
    )
  }
  guard best is Some(v) else { raise Refused }
  v
}

///|
/// Mermaid's `fixTaskDates`: from the day after the start, each excluded day pushes the
/// end one day out (at most 10,000 times). The drawn end is the end before the last push.
fn GSolve::fix_end(
  self : GSolve,
  start : Double,
  end : Double,
) -> (Double, Double) raise Refused {
  let mut fixed = end
  let mut render = end
  let mut invalid = false
  let mut day = start + 1
  while day <= fixed {
    if !invalid {
      render = fixed
    }
    invalid = self.excluded(day)
    if invalid {
      fixed += 1
      guard fixed - end <= 10000 else { raise Refused }
    }
    day += 1
  }
  (fixed, render)
}

///|
fn GSolve::resolve(self : GSolve, i : Int32) -> (Double, Double) raise Refused {
  if self.state[i] == 2 {
    return (self.done_start[i], self.done_end[i])
  }
  guard self.state[i] == 0 else { raise Refused }
  self.state[i] = 1
  let start = match self.starts[i] {
    GDate(v) => v
    GAfter(ids) => self.extreme(ids, first=false)
    GPrev => {
      guard i > 0 else { raise Refused }
      self.resolve(i - 1).1
    }
    _ => raise Refused
  }
  let (end, render) = match self.ends[i] {
    GDate(v) => {
      let end = if self.inclusive { v + 1 } else { v }
      (end, end)
    }
    GCal(months) => {
      let (y, m, d) = civil_from_days(start.floor().to_int())
      let total = y * 12 + m - 1 + months
      let (ny, nm) = (total / 12, total % 12 + 1)
      let day = d.min(days_in_month(ny, nm))
      let nominal = days_from_civil(ny, nm, day).to_double() +
        (start - start.floor())
      self.fix_end(start, nominal)
    }
    GDur(days) => self.fix_end(start, start + days)
    GUntil(ids) => {
      let mut end = self.extreme(ids, first=true)
      // It ends when the other task begins, or on the next day that is not left out.
      let mut guard_count = 0
      while self.excluded(end) {
        end += 1
        guard_count += 1
        guard guard_count <= 370 else { raise Refused }
      }
      (end, end)
    }
    _ => raise Refused
  }
  guard end >= start else { raise Refused }
  self.done_render[i] = render
  self.state[i] = 2
  self.done_start[i] = start
  self.done_end[i] = end
  (start, end)
}

///|
fn Gantt::diagram(self : Gantt, say : (Said) -> String) -> Diagram {
  let texts : Array[Label] = []
  if self.title != "" {
    texts.push(chart_title(self.title))
  }
  // Reading order: each part with its tasks, in the order of the source.
  let rows : Array[Int32] = [] // a section heading is below -1, a task its index
  let seen : Array[Int32] = []
  for i, task in self.tasks {
    if task.section >= 0 && !seen.contains(task.section) {
      seen.push(task.section)
      rows.push(-2 - task.section)
      let name = self.sections[task.section]
      texts.push(chart_label(name, size=12.0, muted=true, width=240, said=name))
    }
    rows.push(i)
    let said = if task.milestone || task.end == task.start {
      say(Dated(task.name, fmt_date(task.end), ""))
    } else {
      say(Dated(task.name, fmt_date(task.start), fmt_date(task.end)))
    }
    texts.push(chart_label(task.name, size=12.0, width=240, said~))
  }
  let span = if self.tasks.is_empty() { 1.0 } else { self.last - self.first }
  let day_hits = [
    (14, 26.0),
    (31, 20.0),
    (62, 12.0),
    (186, 6.0),
    (400, 3.0),
    (800, 1.5),
  ].filter(p => span <= p.0.to_double())
  let day_w = if day_hits.is_empty() { 0.8 } else { day_hits[0].1 }
  // The ticks of the axis, far enough apart for their words.
  let auto = (56.0 / day_w).ceil().to_int().max(1)
  let step = if self.tick_days > 0 {
    self.tick_days.max(auto)
  } else {
    let hits = [1, 2, 7, 14, 30, 61, 91, 182, 365, 730].filter(v => v >= auto)
    if hits.is_empty() {
      730
    } else {
      hits[0]
    }
  }
  let step = step.max((span / 199.0).ceil().to_int().max(1))
  let first_tick = self.first.floor()
  let tick_count = if self.tasks.is_empty() {
    0
  } else {
    ((self.last - first_tick) / step.to_double()).ceil().to_int() + 1
  }
  let tick_at = texts.length()
  Array::make(tick_count, 0)
  .mapi((k, _) => first_tick + k.to_double() * step.to_double())
  .each(day => {
    texts.push(
      chart_label(fmt_axis(self.axis, day), size=10.0, muted=true, width=90),
    )
  })
  let paints = bg_paints(self.tasks.length(), 3, (i, p) => {
    let task = self.tasks[i]
    if task.milestone {
      @nb.Color::rgba(0, 0, 0, 0)
    } else if task.vert {
      p.warning
    } else if task.crit {
      p.border_error
    } else if task.active {
      p.success
    } else if task.done_ {
      p.bg_active
    } else {
      p.accent
    }
  })
  let g = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let title_h = if g.title != "" { sizes[0].1 + 10 } else { 0.0 }
    let text_at = if g.title != "" { 1 } else { 0 }
    let label_w = sizes[text_at:text_at + rows.length()].fold(init=60.0, (a, s) => {
      a.max(s.0)
    })
    let x0 = label_w + 30
    let axis_y = title_h + 2
    let axis_max = sizes[tick_at:tick_at + tick_count].fold(init=0.0, (a, s) => {
      a.max(s.1)
    })
    let axis_h = if tick_count > 0 { axis_max + 6 } else { 0.0 }
    let top = axis_y + axis_h
    let row_h = rows.mapi((k, row) => {
      sizes[text_at + k].1.max(16) + (if row < 0 { 6 } else { 8 })
    })
    let row_y : Array[Double] = []
    let mut y = top
    row_h.each(h => {
      row_y.push(y)
      y += h
    })
    let height = y + 4
    let width = x0 + span * day_w + 12
    let box_of = (k : Int32, task : GTask) => {
      let cy = row_y[k] + row_h[k] / 2
      if task.vert {
        box(x0 + (task.start - g.first) * day_w - 1, top, 2, height - top - 2)
      } else if task.milestone {
        // A milestone stands in the middle of its span, as in Mermaid.
        let middle = x0 + ((task.start + task.end) / 2 - g.first) * day_w
        box(middle - 6, cy - 6, 12, 12)
      } else {
        box(
          x0 + (task.start - g.first) * day_w,
          cy - 7,
          ((task.render - task.start) * day_w).max(3),
          14,
        )
      }
    }
    let boxes : Array[Box] = []
    rows.mapi((k, row) => if row >= 0 { boxes.push(box_of(k, g.tasks[row])) })
    |> ignore
    let middles = (if g.title != "" {
        [(width / 2, sizes[0].1 / 2 + 2)]
      } else {
        []
      }) +
      rows.mapi((k, _) => {
        (10 + sizes[text_at + k].0 / 2, row_y[k] + row_h[k] / 2)
      }) +
      Array::make(tick_count, 0).mapi((k, _) => {
        let (w, _) = sizes[tick_at + k]
        let cx = x0 +
          (first_tick + k.to_double() * step.to_double() - g.first) * day_w
        (cx.max(w / 2 + 2), axis_y + axis_h / 2)
      })
    let behind = (p : @widgets.Palette) => {
      Array::make(tick_count, 0).mapi((k, _) => {
        let x = x0 +
          (first_tick + k.to_double() * step.to_double() - g.first) * day_w
        seg(x, top, x, height - 2, 0.7, p.border)
      })
    }
    let strokes = (p : @widgets.Palette) => {
      // A milestone is a diamond: two halves, each tapering out from its middle.
      let out : Array[@engine.Stroke] = []
      rows.mapi((k, row) => {
        if row >= 0 && g.tasks[row].milestone {
          let task = g.tasks[row]
          let cx = x0 + ((task.start + task.end) / 2 - g.first) * day_w
          let cy = row_y[k] + row_h[k] / 2
          out.push(seg(cx, cy, cx - 7, cy, 13, p.accent).tapered(0))
          out.push(seg(cx, cy, cx + 7, cy, 13, p.accent).tapered(0))
        }
      })
      |> ignore
      out
    }
    Placed::{ width, height, boxes, middles, strokes, behind, }
  }
  let said = say(
    Gantt(sections=self.sections.length(), tasks=self.tasks.length()),
  )
  { said, texts, groups: [], paints, place, }
}
