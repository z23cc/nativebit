///|
priv struct Commit {
  id : String
  named : Bool
  branch : Int32
  tag : String
  kind : Int32
  pick : Int32
  parents : Array[Int32]
}

///|
priv struct Git {
  branches : Array[String]
  orders : Array[Int32]
  heads : Array[Int32]
  mut at : Int32
  commits : Array[Commit]
  vertical : Bool
  against : Bool
}

///|
fn git_options(text : String) -> (String, String, Int32, String) raise Refused {
  let r : Reader = { text: text.to_array(), at: 0, }
  let mut id = ""
  let mut tag = ""
  let mut kind = 0
  let mut parent = ""
  for ;; {
    r.blanks()
    guard r.at < r.text.length() else { break }
    let word = r.word()
    guard r.take(":") else { raise Refused }
    r.blanks()
    let value = if r.take("\"") {
      let v = r.run(c => c != '"')
      guard r.take("\"") else { raise Refused }
      v
    } else {
      r.run(c => !is_blank(c))
    }
    match word {
      "id" => id = clean(value)
      "tag" => tag = clean(value)
      "parent" => parent = clean(value)
      "type" =>
        kind = match value.to_upper() {
          "NORMAL" => 0
          "REVERSE" => 1
          "HIGHLIGHT" => 2
          _ => raise Refused
        }
      _ => raise Refused
    }
  }
  guard id.length() <= max_label &&
    tag.length() <= max_label &&
    parent.length() <= max_label else {
    raise Refused
  }
  (id, tag, kind, parent)
}

///|
fn Git::commit(
  self : Git,
  id~ : String = "",
  tag~ : String = "",
  kind~ : Int32 = 0,
  pick~ : Int32 = -1,
) -> Unit raise Refused {
  guard self.commits.length() < max_nodes else { raise Refused }
  let head = self.heads[self.at]
  let parents = if head < 0 { [] } else { [head] }
  let named = id != ""
  // An unnamed commit gets a name no source can write, so a later `id: "c1"` is free.
  let id = if named { id } else { "#\{self.commits.length() + 1}" }
  guard !named || !self.commits.any(c => c.named && c.id == id) else {
    raise Refused
  }
  self.commits.push({ id, named, branch: self.at, tag, kind, pick, parents, })
  self.heads[self.at] = self.commits.length() - 1
}

///|
fn Git::branch_at(self : Git, name : String) -> Int32 raise Refused {
  for i, branch in self.branches {
    if branch == name {
      return i
    }
  }
  raise Refused
}

///|
fn name_rest(text : String) -> (String, String) raise Refused {
  if text.has_prefix("\"") {
    guard text[1:].find("\"") is Some(close) else { raise Refused }
    (text[1:close + 1].to_owned(), text[close + 2:].trim().to_owned())
  } else {
    let name = text.split(" ").to_array()[0].trim().to_owned()
    (name, text[name.length():].trim().to_owned())
  }
}

///|
fn read_git(r : Reader) -> Git raise Refused {
  guard r.take("gitGraph") else { raise Refused }
  let rest = r.statement()
  guard rest
    is ("" | ":" | "LR" | "RL" | "TB" | "BT" | "LR:" | "RL:" | "TB:" | "BT:") else {
    raise Refused
  }
  let g : Git = {
    branches: ["main"],
    orders: [0],
    heads: [-1],
    at: 0,
    commits: [],
    vertical: rest.has_prefix("TB") || rest.has_prefix("BT"),
    against: rest.has_prefix("RL") || rest.has_prefix("BT"),
  }
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let word = r.word()
    let word = if word == "cherry" && r.take("-pick") {
      "cherry-pick"
    } else {
      word
    }
    match word {
      "commit" => {
        let (id, tag, kind, _) = git_options(r.statement())
        g.commit(id~, tag~, kind~)
      }
      "branch" => {
        r.blanks()
        // A name, quoted or not, and maybe where it stands (`order: 2`).
        let (name, rest) = name_rest(r.statement())
        let mut order = g.branches.length()
        if rest != "" {
          guard rest.has_prefix("order:") else { raise Refused }
          order = whole_number(rest[6:].trim().to_owned())
        }
        guard !name.is_empty() &&
          name.length() <= max_label &&
          g.branches.length() < max_groups &&
          !g.branches.contains(name) else {
          raise Refused
        }
        g.branches.push(name)
        g.orders.push(order)
        g.heads.push(g.heads[g.at])
        // A new branch is the one that is worked on, as in Mermaid.
        g.at = g.branches.length() - 1
      }
      "checkout" | "switch" => {
        r.blanks()
        g.at = g.branch_at(bare(r.statement()))
      }
      "merge" => {
        r.blanks()
        let (name, rest) = name_rest(r.statement())
        let i = g.branch_at(name)
        guard i != g.at && g.heads[i] >= 0 && g.heads[g.at] >= 0 else {
          raise Refused
        }
        let (id, tag, kind, _) = git_options(rest)
        g.commit(id~, tag~, kind~)
        let last = g.commits[g.commits.length() - 1]
        if !last.parents.contains(g.heads[i]) {
          last.parents.push(g.heads[i])
        }
      }
      "cherry-pick" => {
        let (id, tag, _, parent) = git_options(r.statement())
        guard id != "" else { raise Refused }
        // Only a name the source wrote can be picked; a merge needs its parent named.
        let from = g.commits
          .mapi((i, c) => if c.named && c.id == id { i } else { -1 })
          .fold(init=-1, (a, v) => a.max(v))
        guard from >= 0 &&
          g.commits[from].branch != g.at &&
          (parent != "" || g.commits[from].parents.length() <= 1) else {
          raise Refused
        }
        // With a parent, the parent commit is the one that is picked.
        let mut pick = from
        if parent != "" {
          pick = g.commits[from].parents.fold(init=-1, (a, at) => {
            if g.commits[at].named && g.commits[at].id == parent {
              at
            } else {
              a
            }
          })
          guard pick >= 0 else { raise Refused }
        }
        g.commit(tag~, kind=4, pick~)
        // The picked commit stands behind the new one, as in Mermaid.
        g.commits[g.commits.length() - 1].parents.push(from)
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
  guard !g.commits.is_empty() else { raise Refused }
  g
}

///|
fn Git::diagram(self : Git, say : (Said) -> String) -> Diagram {
  // The lanes in their order: by `order:` where it was given, else by making.
  let lanes = self.branches.mapi((i, _) => i)
  lanes.sort_by_key(i => (self.orders[i], i))
  let lane_of = Array::make(self.branches.length(), 0)
  for rank, branch in lanes {
    lane_of[branch] = rank
  }
  let texts : Array[Label] = []
  self.branches.each(branch => {
    texts.push(
      chart_label(branch, size=12.0, muted=true, width=120, said=branch),
    )
  })
  self.commits.each(commit => {
    let label = if commit.tag != "" {
      commit.tag
    } else if commit.named {
      commit.id
    } else {
      ""
    }
    let said = if commit.pick >= 0 {
      say(
        Picked(
          commit.id,
          self.commits[commit.pick].id,
          self.branches[commit.branch],
        ),
      )
    } else {
      say(Commit(commit.id, self.branches[commit.branch]))
    }
    texts.push(
      chart_label(label, size=11.0, muted=commit.tag == "", width=400, said~),
    )
  })
  let paints = bg_paints(self.commits.length(), 8, (i, p) => {
    if self.commits[i].kind == 2 {
      p.warning
    } else {
      series_color(p, lane_of[self.commits[i].branch])
    }
  })
  let g = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let lane_gap = 44.0
    let wide = sizes[g.branches.length():].fold(init=52.0, (a, sz) => {
      a.max(sz.0 + 14)
    })
    let step = if g.vertical { 52.0 } else { wide }
    let head = if g.vertical { 30.0 } else { 22.0 }
    let label_w = sizes[:g.branches.length()].fold(init=50.0, (a, s) => {
      a.max(s.0)
    })
    let side = if g.vertical { 14.0 } else { label_w + 26 }
    let at = (i : Int32) => {
      let lane = lane_of[g.commits[i].branch].to_double()
      let seq = if g.against {
        (g.commits.length() - 1 - i).to_double()
      } else {
        i.to_double()
      }
      if g.vertical {
        (side + lane * lane_gap, head + seq * step)
      } else {
        (side + seq * step, head + lane * lane_gap)
      }
    }
    let boxes = g.commits.mapi((i, _) => {
      let (x, y) = at(i)
      let d = if g.commits[i].kind == 2 { 20.0 } else { 15.0 }
      box(x - d / 2, y - d / 2, d, d)
    })
    let middles = g.branches.mapi((i, _) => {
      let lane = lane_of[i].to_double()
      if g.vertical {
        (side + lane * lane_gap, 12.0)
      } else {
        (sizes[i].0 / 2 + 6, head + lane * lane_gap)
      }
    })
    g.commits
    .mapi((i, _) => {
      let (x, y) = at(i)
      if g.vertical {
        (x + sizes[g.branches.length() + i].0 / 2 + 16, y)
      } else {
        (x, y - 18)
      }
    })
    .each(m => middles.push(m))
    let along = g.commits.length().to_double() * step
    let across = g.branches.length().to_double() * lane_gap
    let (width, height) = if g.vertical {
      (side + across + 60, head + along + 16)
    } else {
      (side + along + 20, head + across + 16)
    }
    let behind = (p : @widgets.Palette) => {
      let out = []
      for i, commit in g.commits {
        let (x, y) = at(i)
        for parent in commit.parents {
          let (px, py) = at(parent)
          let color = series_color(p, lane_of[g.commits[parent].branch])
          if py == y || px == x {
            out.push(seg(px, py, x, y, 1.6, color))
          } else {
            let (b, c) = if g.vertical {
              ((px, py + (y - py) / 2), (x, py + (y - py) / 2))
            } else {
              ((px + (x - px) / 2, py), (px + (x - px) / 2, y))
            }
            out.push(curve((px, py), b, c, (x, y), 1.6, color))
          }
        }
      }
      out
    }
    let strokes = (p : @widgets.Palette) => {
      let out = []
      for i, commit in g.commits {
        if commit.kind == 1 {
          let (x, y) = at(i)
          out.push(seg(x - 4, y - 4, x + 4, y + 4, 1.6, p.bg_surface))
          out.push(seg(x - 4, y + 4, x + 4, y - 4, 1.6, p.bg_surface))
        }
      }
      out
    }
    Placed::{ width, height, boxes, middles, strokes, behind, }
  }
  let said = say(
    Git(commits=self.commits.length(), branches=self.branches.length()),
  )
  { said, texts, groups: [], paints, place, }
}
