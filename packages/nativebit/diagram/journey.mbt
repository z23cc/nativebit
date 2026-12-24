///|
priv struct JTask {
  name : String
  section : Int32
  score : Int32
  actors : Array[String]
}

///|
priv struct Journey {
  mut title : String
  sections : Array[String]
  tasks : Array[JTask]
}

///|
fn whole_number(text : String) -> Int32 raise Refused {
  let mut v = 0
  let chars = text.to_array()
  guard !chars.is_empty() && chars.length() <= 3 else { raise Refused }
  for c in chars {
    guard c.is_ascii_digit() else { raise Refused }
    v = v * 10 + c.to_int() - 48
  }
  v
}

///|
fn read_journey(r : Reader) -> Journey raise Refused {
  guard r.take("journey") else { raise Refused }
  guard r.is_done() else { raise Refused }
  let j : Journey = { title: "", sections: [], tasks: [], }
  let mut section = -1
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let ahead = r.at
    match r.word() {
      "title" => {
        r.blanks()
        j.title = bare(r.statement())
        guard j.title.length() <= max_label else { raise Refused }
      }
      "section" => {
        r.blanks()
        let name = bare(r.statement())
        guard !name.is_empty() &&
          name.length() <= max_label &&
          j.sections.length() < max_groups else {
          raise Refused
        }
        j.sections.push(name)
        section = j.sections.length() - 1
      }
      "acctitle" => {
        guard r.skip_told(brace=false) else { raise Refused }
      }
      "accdescr" => {
        guard r.skip_told(brace=true) else { raise Refused }
      }
      _ => {
        r.at = ahead
        guard j.tasks.length() < max_nodes else { raise Refused }
        let line = r.statement()
        let parts = line.split(":").map(s => s.trim().to_owned()).to_array()
        guard parts.length() is (2 | 3) else { raise Refused }
        let name = clean(parts[0])
        let score = whole_number(parts[1])
        guard !name.is_empty() && name.length() <= max_label && score <= 999 else {
          raise Refused
        }
        let actors : Array[String] = []
        if parts.length() == 3 && parts[2] != "" {
          for name in parts[2].split(",") {
            actors.push(clean(name))
          }
        }
        guard actors.length() <= 20 &&
          actors.all(a => a != "" && a.length() <= max_label) else {
          raise Refused
        }
        j.tasks.push({ name, section, score, actors, })
      }
    }
  }
  guard !j.tasks.is_empty() else { raise Refused }
  j
}

///|
fn Journey::diagram(self : Journey, say : (Said) -> String) -> Diagram {
  let texts : Array[Label] = []
  if self.title != "" {
    texts.push(chart_title(self.title))
  }
  // Every written part, in written order, also one without tasks of its own.
  let seen : Array[Int32] = self.sections.mapi((i, _) => i)
  seen.each(s => {
    let name = self.sections[s]
    texts.push(chart_label(name, size=12.0, muted=true, width=200, said=name))
  })
  let first_task = texts.length()
  for task in self.tasks {
    texts.push(
      chart_label(
        task.score.to_string(),
        size=13.0,
        width=30,
        said=say(Scored(task.name, task.score, task.actors)),
      ),
    )
    texts.push(chart_label(task.name, size=12.0, width=110))
    texts.push(
      chart_label(task.actors.join(", "), size=11.0, muted=true, width=110),
    )
  }
  let paints = bg_paints(seen.length(), 0, (_, p) => p.bg_hover)
  paints.append(
    bg_paints(self.tasks.length(), 17, (i, p) => {
      series_color(
        p,
        if self.tasks[i].section < 0 {
          0
        } else {
          self.tasks[i].section
        },
      )
    }),
  )
  let j = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let title_h = if j.title != "" { sizes[0].1 + 10 } else { 0.0 }
    let title_at = if j.title != "" { 1 } else { 0 }
    let band_h = if seen.is_empty() {
      0.0
    } else {
      sizes[title_at].1.max(16) + 8
    }
    let top = title_h + band_h + 22
    // The score stands on a scale of five steps, the happiest at the top.
    let step = 20.0
    let col_w = j.tasks.mapi((i, _) => {
      sizes[first_task + i * 3 + 1].0
      .max(sizes[first_task + i * 3 + 2].0)
      .max(40) +
      26
    })
    let centers = j.tasks.mapi((i, task) => {
      let x = col_w[:i].fold(init=8.0, (a, b) => a + b) + col_w[i] / 2
      // A score beyond the scale stands at its end.
      let score = task.score.min(5)
      (x, top + (5 - score).to_double() * step)
    })
    let height = j.tasks
      .mapi((i, _) => {
        centers[i].1 +
        24 +
        sizes[first_task + i * 3 + 1].1 +
        sizes[first_task + i * 3 + 2].1
      })
      .fold(init=top + 5 * step + 24, (a, v) => a.max(v))
    let boxes : Array[Box] = []
    for k, s in seen {
      let idx = j.tasks.mapi((i, t) => if t.section == s { i } else { -1 })
      let first = idx.fold(init=999, (a, v) => if v >= 0 { a.min(v) } else { a })
      let last = idx.fold(init=-1, (a, v) => a.max(v))
      if last >= 0 {
        let x = centers[first].0 - col_w[first] / 2
        boxes.push(
          box(x, title_h + 2, centers[last].0 + col_w[last] / 2 - x, band_h),
        )
      } else if boxes.is_empty() {
        boxes.push(box(8, title_h + 2, sizes[title_at + k].0 + 24, band_h))
      } else {
        let prev = boxes[k - 1]
        boxes.push(
          box(prev.x + prev.w, title_h + 2, sizes[title_at + k].0 + 24, band_h),
        )
      }
    }
    for i in 0..<j.tasks.length() {
      boxes.push(box(centers[i].0 - 17, centers[i].1 - 17, 34, 34))
    }
    let width = col_w
      .fold(init=8.0, (a, b) => a + b)
      .max(
        if seen.is_empty() {
          0.0
        } else {
          boxes[seen.length() - 1].x + boxes[seen.length() - 1].w + 8
        },
      )
    let middles = (if j.title != "" {
        [(width / 2, sizes[0].1 / 2 + 2)]
      } else {
        []
      }) +
      seen.mapi((k, _) => {
        (boxes[k].x + boxes[k].w / 2, title_h + 2 + band_h / 2)
      }) +
      j.tasks
      .mapi((i, _) => {
        let (_, nh) = sizes[first_task + i * 3 + 1]
        let (_, wh) = sizes[first_task + i * 3 + 2]
        [
          centers[i],
          (centers[i].0, centers[i].1 + 26 + nh / 2),
          (centers[i].0, centers[i].1 + 28 + nh + wh / 2),
        ]
      })
      .fold(init=[], (acc, xs) => acc + xs)
    let behind = (p : @widgets.Palette) => {
      Array::make((j.tasks.length() - 1).max(0), 0).mapi((i, _) => {
        seg(
          centers[i].0,
          centers[i].1,
          centers[i + 1].0,
          centers[i + 1].1,
          1.4,
          p.text_muted,
        )
      })
    }
    Placed::{ width, height, boxes, middles, strokes: _ => [], behind, }
  }
  let said = say(Journey(tasks=self.tasks.length()))
  { said, texts, groups: [], paints, place, }
}
