///|
fn parse_number(text : StringView) -> Double raise Refused {
  let t = text.trim()
  let (sign, rest) = if t.has_prefix("-") {
    (-1.0, t[1:])
  } else if t.has_prefix("+") {
    (1.0, t[1:])
  } else {
    (1.0, t)
  }
  let r : Reader = { text: rest.to_array(), at: 0, }
  let v = r.number()
  guard r.at >= r.text.length() else { raise Refused }
  sign * v
}

///|
fn nice_scale(min : Double, max : Double) -> (Double, Double, Int32) {
  let (min, max) = if min == max { (min - 1, max + 1) } else { (min, max) }
  let mut mag = 1.0
  while (max - min) / mag > 40 {
    mag *= 10
  }
  while (max - min) / mag < 4 {
    mag /= 10
  }
  let raw = (max - min) / 4 / mag
  let step = (if raw <= 1.41 {
      1.0
    } else if raw <= 3.16 {
      2.0
    } else if raw <= 7.07 {
      5.0
    } else {
      10.0
    }) *
    mag
  let lo = (min / step).floor() * step
  let count = ((max - lo) / step).ceil().to_int().max(1)
  (lo, step, count)
}

///|
priv struct Series {
  bar : Bool
  title : String
  values : Array[Double]
}

///|
priv struct Xy {
  mut title : String
  mut x_title : String
  mut y_title : String
  cats : Array[String]
  mut x_range : (Double, Double)?
  mut y_range : (Double, Double)?
  series : Array[Series]
  mut horizontal : Bool
}

///|
/// The ticks of a numeric axis: a 1, 2 or 5 step inside the asked range, never widened.
fn x_ticks(min : Double, max : Double) -> Array[Double] {
  guard max > min else { return [min] }
  let (_, step, _) = nice_scale(min, max)
  let out = []
  let mut v = (min / step).ceil() * step
  while v <= max + step * 0.001 {
    out.push(v)
    v += step
  }
  out
}

///|
fn bracket_list(text : StringView) -> Array[String] raise Refused {
  let t = text.trim()
  guard t.has_prefix("[") && t.has_suffix("]") else { raise Refused }
  let inner = t[1:t.length() - 1]
  let parts = []
  let mut quoted = false
  let mut from = 0
  let chars = inner.to_array()
  for i, c in chars {
    if c == '"' {
      quoted = !quoted
    } else if c == ',' && !quoted {
      parts.push(String::from_array(chars[from:i]).trim().to_owned())
      from = i + 1
    }
  }
  guard !quoted else { raise Refused }
  let last = String::from_array(chars[from:]).trim().to_owned()
  if last != "" || !parts.is_empty() {
    parts.push(last)
  }
  parts
}

///|
fn xy_value(text : String) -> (Double, String) raise Refused {
  let t = text.trim()
  let at = t.find(" ")
  match at {
    None => (parse_number(t), "")
    Some(i) => {
      let label = bare(t[i + 1:])
      guard label.length() <= max_label else { raise Refused }
      (parse_number(t[:i]), label)
    }
  }
}

///|
fn read_xy(r : Reader) -> Xy raise Refused {
  guard r.take("xychart-beta") || r.take("xychart") else { raise Refused }
  let xy : Xy = {
    title: "",
    x_title: "",
    y_title: "",
    cats: [],
    x_range: None,
    y_range: None,
    series: [],
    horizontal: false,
  }
  // `horizontal` turns the chart on its side.
  if !r.is_done() {
    r.blanks()
    guard r.word() == "horizontal" && r.is_done() else { raise Refused }
    xy.horizontal = true
  }
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let word = r.word()
    match word {
      "title" => {
        r.blanks()
        xy.title = bare(r.statement())
        guard xy.title.length() <= max_label else { raise Refused }
      }
      "x" | "y" => {
        let is_x = word == "x"
        guard r.take("-axis") else { raise Refused }
        r.blanks()
        let text = r.statement()
        if text.find("-->") is Some(at) {
          // An axis with its two ends: the word before them is its title.
          let left = text[:at].trim()
          let hi = parse_number(text[at + 3:])
          let words = left.split(" ").filter(w => w != "").to_array()
          guard !words.is_empty() else { raise Refused }
          let lo = parse_number(words[words.length() - 1])
          let title = bare(
            left[:left.length() - words[words.length() - 1].length()],
          )
          guard title.length() <= max_label && lo < hi else { raise Refused }
          if is_x {
            xy.x_title = title
            xy.x_range = Some((lo, hi))
          } else {
            xy.y_title = title
            xy.y_range = Some((lo, hi))
          }
        } else if is_x && text.find("[") is Some(open) {
          let head = text[:open].trim()
          if head != "" {
            xy.x_title = bare(head)
            guard xy.x_title.length() <= max_label else { raise Refused }
          }
          let cats = bracket_list(text[open:])
          guard cats.length() <= 100 &&
            cats.all(c => c != "" && c.length() <= max_label) else {
            raise Refused
          }
          xy.cats.clear()
          for c in cats {
            xy.cats.push(bare(c))
          }
        } else {
          // An axis with only its title.
          let title = bare(text)
          guard title.length() <= max_label else { raise Refused }
          if is_x {
            xy.x_title = title
          } else {
            xy.y_title = title
          }
        }
      }
      "bar" | "line" => {
        let is_bar = word == "bar"
        r.blanks()
        let text = r.statement()
        // A row may carry its name in quotes before its numbers.
        let (title, list) = if text.has_prefix("\"") {
          guard text[1:].find("\"") is Some(close) else { raise Refused }
          (bare(text[:close + 2]), text[close + 2:].trim().to_owned())
        } else {
          ("", text)
        }
        let values : Array[Double] = []
        for item in bracket_list(list) {
          // A word after a value is read (and measured) but not drawn.
          let (v, _) = xy_value(item)
          values.push(v)
        }
        guard values.length() <= 500 &&
          title.length() <= max_label &&
          xy.series.length() < 20 else {
          raise Refused
        }
        xy.series.push({ bar: is_bar, title, values, })
      }
      "acctitle" => {
        guard r.skip_told(brace=false) else { raise Refused }
      }
      "accdescr" => {
        guard r.skip_told(brace=true) else { raise Refused }
      }
      _ => raise Refused
    }
  }
  guard !xy.series.is_empty() else { raise Refused }
  let n = xy.series[0].values.length()
  guard n > 0 && xy.series.all(s => s.values.length() == n) else {
    raise Refused
  }
  guard xy.cats.is_empty() || xy.cats.length() == n else { raise Refused }
  guard !(xy.x_range is Some(_) && !xy.cats.is_empty()) else { raise Refused }
  xy
}

///|
fn Xy::diagram(self : Xy, say : (Said) -> String) -> Diagram {
  let n = self.series[0].values.length()
  let texts : Array[Label] = []
  let push = (
    text : String,
    size : Float,
    width : Double,
    muted : Bool,
    said : String,
  ) => texts.push(chart_label(text, size~, width~, muted~, said~))
  if self.title != "" {
    texts.push(chart_title(self.title))
  }
  if self.y_title != "" {
    push(self.y_title, 12.0, 300, true, "")
  }
  if self.x_title != "" {
    push(self.x_title, 12.0, 300, true, "")
  }
  let first_cat = texts.length()
  // What stands under the points: their names, numbers of a range, or their count.
  if !self.cats.is_empty() {
    self.cats.each(c => push(c, 11.0, 90, true, ""))
  } else if self.x_range is Some((a, b)) {
    x_ticks(a, b).each(v => push(show_number(v), 10.0, 70, true, ""))
  } else {
    Array::make(n, 0)
    .mapi((i, _) => (i + 1).to_string())
    .each(t => push(t, 11.0, 90, true, ""))
  }
  let cat_count = texts.length() - first_cat
  self.series.mapi((i, s) => {
    push(
      if self.series.length() >= 2 {
        s.title
      } else {
        ""
      },
      11.0,
      90,
      true,
      say(Row(s.bar, i + 1, s.title, s.values.map(v => show_number(v)))),
    )
  })
  |> ignore
  // The scale of the values, and its ticks.
  let flat = self.series.fold(init=[], (acc, s) => acc + s.values)
  let lo = if flat.is_empty() {
    0.0
  } else {
    flat.fold(init=flat[0], (a, v) => a.min(v))
  }
  let hi = if flat.is_empty() {
    0.0
  } else {
    flat.fold(init=flat[0], (a, v) => a.max(v))
  }
  let has_bar = self.series.any(s => s.bar)
  let (lo, step, count) = match self.y_range {
    Some((a, b)) => (a, (b - a) / 4, 4)
    None => nice_scale(if has_bar { lo.min(0) } else { lo }, hi)
  }
  let hi = lo + step * count.to_double()
  let tick_at = texts.length()
  Array::make(count + 1, 0)
  .mapi((k, _) => lo + step * k.to_double())
  .each(v => push(show_number(v), 10.0, 70, true, ""))
  // The bar rows, by their place among all rows: each takes its own color.
  let bar_rows = self.series
    .mapi((i, s) => if s.bar { i } else { -1 })
    .filter(i => i >= 0)
  let bars = bar_rows.length()
  let named = self.series
    .mapi((i, s) => if s.title != "" { i } else { -1 })
    .filter(i => i >= 0)
  let paints = bg_paints(
    n * bars + (if named.length() >= 2 { named.length() } else { 0 }),
    0,
    (i, p) => {
      if i < n * bars {
        series_color(p, bar_rows[i % bars])
      } else {
        series_color(p, named[i - n * bars])
      }
    },
  )
  let title_at = if self.title != "" { 1 } else { 0 }
  let xy = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    // One geometry for both ways: `a` goes along the names, `v` along the values, and the
    // two are turned into x and y at the end (turned around when the chart is on its side).
    let title_h = if title_at > 0 { sizes[0].1 + 8 } else { 0.0 }
    let horiz = xy.horizontal
    let cat_w = sizes[first_cat:first_cat + cat_count].fold(init=40.0, (a, s) => {
      a.max(s.0)
    })
    let tick_w = sizes[tick_at:tick_at + count + 1].fold(init=30.0, (a, s) => {
      a.max(s.0)
    })
    let plot_a = if horiz { cat_w + 16 } else { tick_w + 14 }
    let len_a = if horiz {
      n.to_double() * 40
    } else {
      (n.to_double() * 64).max(160)
    }
    let len_v = if horiz { 340.0 } else { 220.0 }
    let legend = xy.series.any(s => s.title != "") &&
      xy.series.filter(s => s.title != "").length() >= 2
    let top_a = title_h +
      (if horiz { 20.0 } else { 22.0 }) +
      (if legend { 16.0 } else { 0.0 })
    let at_value = (v : Double) => (v.clamp(min=lo, max=hi) - lo) / (hi - lo)
    let frac = (i : Int32) => {
      if !xy.cats.is_empty() || xy.x_range is None || n == 1 {
        (i.to_double() + 0.5) / n.to_double()
      } else {
        i.to_double() / (n - 1).to_double()
      }
    }
    let pt = (a : Double, v : Double) => {
      if horiz {
        (plot_a + at_value(v) * len_v, top_a + a * len_a)
      } else {
        (plot_a + a * len_a, top_a + (1 - at_value(v)) * len_v)
      }
    }
    let band = 0.72 / n.to_double() / bar_rows.length().max(1).to_double()
    let boxes : Array[Box] = []
    Array::make(n, 0).mapi((ci, _) => {
      bar_rows.mapi((k, row) => {
        let a0 = frac(ci) - 0.36 / n.to_double() + k.to_double() * band
        let (x0, y0) = pt(a0, 0)
        let (x1, y1) = pt(a0 + band, xy.series[row].values[ci])
        let (w, h) = ((x1 - x0).abs(), (y1 - y0).abs())
        boxes.push(
          box(
            x0.min(x1),
            y0.min(y1),
            if horiz {
              w.max(1)
            } else {
              (w - 3).max(1)
            },
            if horiz {
              (h - 2).max(1)
            } else {
              h.max(1)
            },
          ),
        )
      })
    })
    |> ignore
    let middles : Array[(Double, Double)] = []
    if title_at > 0 {
      middles.push(((plot_a + len_a) / 2, sizes[0].1 / 2 + 2))
    }
    let mut ti = title_at
    if xy.y_title != "" {
      middles.push(
        if horiz {
          (plot_a + len_v / 2, top_a + len_a + 34)
        } else {
          (plot_a + sizes[ti].0 / 2, title_h + 8)
        },
      )
      ti += 1
    }
    if xy.x_title != "" {
      middles.push(
        if horiz {
          (sizes[ti].0 / 2 + 4, title_h + 8)
        } else {
          (plot_a + len_a / 2, top_a + len_v + 32)
        },
      )
      ti += 1
    }
    Array::make(cat_count, 0)
    .mapi((ci, _) => {
      // A numeric axis places its ticks by their value in the asked range.
      let f = if xy.x_range is Some((a, b)) && xy.cats.is_empty() && b > a {
        (x_ticks(a, b)[ci] - a) / (b - a)
      } else {
        frac(ci)
      }
      let (x, y) = pt(f, 0)
      if horiz {
        (plot_a - 8 - sizes[first_cat + ci].0 / 2, y)
      } else {
        (x, top_a + len_v + 12)
      }
    })
    .each(m => middles.push(m))
    let mut lx = plot_a +
      (if xy.y_title != "" { sizes[title_at].0 + 16 } else { 0.0 })
    xy.series
    .mapi((si, s) => {
      if legend && s.title != "" {
        let w = sizes[first_cat + cat_count + si].0
        boxes.push(box(lx, title_h + 5, 10, 10))
        let m = (lx + 16 + w / 2, title_h + 10)
        lx += 16 + w + 18
        m
      } else {
        pt(0, 0)
      }
    })
    .each(m => middles.push(m))
    Array::make(count + 1, 0)
    .mapi((k, _) => {
      let (x, y) = pt(0, lo + step * k.to_double())
      if horiz {
        (x, top_a + len_a + 14)
      } else {
        (plot_a - 6 - sizes[tick_at + k].0 / 2, y)
      }
    })
    .each(m => middles.push(m))
    let (width, height) = if horiz {
      (plot_a + len_v + 16, top_a + len_a + 48)
    } else {
      (plot_a + len_a + 14, top_a + len_v + 48)
    }
    // Series are drawn in the order of the source: a line stands over the bars before
    // it and under the bars after it; grid lines and the zero line stay behind.
    let bar_at = xy.series
      .mapi((i, s) => if s.bar { i } else { 999 })
      .fold(init=999, (a, v) => a.min(v))
    let line_of = (si : Int32, s : Series, p : @widgets.Palette) => {
      let color = series_color(p, si)
      let pts = s.values.mapi((ci, v) => pt(frac(ci), v))
      pts[1:].mapi((i, q) => seg(pts[i].0, pts[i].1, q.0, q.1, 1.8, color)) +
      pts.map(q => seg(q.0, q.1, q.0, q.1, 7, color).round_ends())
    }
    let behind = (p : @widgets.Palette) => {
      let out : Array[@engine.Stroke] = []
      Array::make(count + 1, 0)
      .mapi((k, _) => {
        let (x0, y0) = pt(0, lo + step * k.to_double())
        let (x1, y1) = pt(1, lo + step * k.to_double())
        seg(x0, y0, x1, y1, 0.7, p.border)
      })
      .each(g => out.push(g))
      let (zx0, zy0) = pt(0, 0)
      let (zx1, zy1) = pt(1, 0)
      out.push(seg(zx0, zy0, zx1, zy1, 1.1, p.text_muted))
      xy.series.mapi((si, s) => {
        if !s.bar && si < bar_at {
          line_of(si, s, p).each(line => out.push(line))
        }
      })
      |> ignore
      out
    }
    let strokes = (p : @widgets.Palette) => {
      let out : Array[@engine.Stroke] = []
      xy.series.mapi((si, s) => {
        if !s.bar && si >= bar_at {
          line_of(si, s, p).each(line => out.push(line))
        }
      })
      |> ignore
      out
    }
    Placed::{ width, height, boxes, middles, strokes, behind, }
  }
  let said = say(Xy(series=self.series.length(), points=n))
  { said, texts, groups: [], paints, place, }
}
