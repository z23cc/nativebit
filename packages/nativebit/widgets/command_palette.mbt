///|
/// One command a palette offers. Use a unique, stable `id` even when the items reorder.
#derive(Eq, Debug)
pub(all) struct CommandItem {
  id : UInt32
  title : String
  subtitle : String
  shortcut_label : String
}

///|
pub fn CommandItem::new(
  id : UInt32,
  title : String,
  subtitle~ : String = "",
  shortcut_label~ : String = "",
) -> CommandItem {
  { id, title, subtitle, shortcut_label, }
}

///|
/// A command that matched a query: its position in the items, its id and its rank.
#derive(Eq, Debug)
pub(all) struct CommandMatch {
  index : Int32
  id : UInt32
  score : Int32
}

///|
fn fold_ascii_cp(cp : Int32) -> Int32 {
  if cp >= 65 && cp <= 90 {
    cp + 32
  } else {
    cp
  }
}

///|
fn is_word_sep_cp(cp : Int32) -> Bool {
  cp == 32 || cp == 45 || cp == 95 || cp == 47 || cp == 46 || cp == 58
}

///|
fn string_to_codepoints(s : String) -> Array[Int32] {
  let out : Array[Int32] = Array(capacity=s.length())
  for ch in s {
    out.push(ch.to_int())
  }
  out
}

///|
/// Scores `target` against a query decoded once, without allocating per item.
fn fuzzy_match_codepoints(
  q_raw : Array[Int32],
  q_folded : Array[Int32],
  target : String,
) -> Int32? {
  let q_len = q_raw.length()
  if q_len == 0 {
    return Some(0)
  }
  // A target has no more code points than UTF-16 code units.
  if target.length() < q_len {
    return None
  }
  let mut qi = 0
  let mut ti = 0
  let mut prev_cp = 0
  let mut score = 0
  let mut prev_match = -2
  let mut consecutive = 0
  for ch in target {
    let cp = ch.to_int()
    if qi < q_len && fold_ascii_cp(cp) == q_folded[qi] {
      let mut pts = 10
      if ti == 0 {
        pts = pts + 24
      } else if is_word_sep_cp(prev_cp) {
        pts = pts + 16
      }
      if ti == prev_match + 1 {
        consecutive = consecutive + 1
        pts = pts + 12 + consecutive * 4
      } else {
        consecutive = 0
      }
      if cp == q_raw[qi] {
        pts = pts + 1
      }
      score = score + pts
      prev_match = ti
      qi = qi + 1
    }
    prev_cp = cp
    ti = ti + 1
  }
  if qi < q_len {
    None
  } else {
    // Tighter matches rank ahead of longer ones.
    Some(score - ti)
  }
}

///|
/// A deterministic subsequence match over code points, ASCII case-folded: `Some(score)` when every
/// character of `query` appears in order in `target`, else `None`.
pub fn fuzzy_match_score(query : String, target : String) -> Int32? {
  let q_raw = string_to_codepoints(query)
  if q_raw.is_empty() {
    return Some(0)
  }
  fuzzy_match_codepoints(q_raw, q_raw.map(fold_ascii_cp), target)
}

///|
fn trim_spaces(s : String) -> String {
  s.trim(chars=" ").to_owned()
}

///|
/// The items matching `query`, best first: higher score, then shorter title, then the earlier
/// item. A title match ranks 20 above the same subtitle match. A blank query keeps every item in
/// order.
pub fn filter_commands(
  items : Array[CommandItem],
  query : String,
) -> Array[CommandMatch] {
  rank_commands(items, trim_spaces(query), None)
}

///|
fn rank_commands(
  items : Array[CommandItem],
  q : String,
  candidates : Array[CommandMatch]?,
  keywords? : Array[Array[String]],
) -> Array[CommandMatch] {
  if q.is_empty() {
    return items.mapi((i, it) => { index: i, id: it.id, score: 0, })
  }
  let q_raw = string_to_codepoints(q)
  let q_folded = q_raw.map(fold_ascii_cp)
  let out : Array[CommandMatch] = []
  let aliases : Array[CommandMatch] = []
  let count = match candidates {
    Some(ms) => ms.length()
    None => items.length()
  }
  for pos in 0..<count {
    let i = match candidates {
      Some(ms) => ms[pos].index
      None => pos
    }
    let it = items[i]
    let title_score = fuzzy_match_codepoints(q_raw, q_folded, it.title).map(s => {
      s + 20
    })
    let sub_score = if it.subtitle.is_empty() {
      None
    } else {
      fuzzy_match_codepoints(q_raw, q_folded, it.subtitle)
    }
    let best = match (title_score, sub_score) {
      (Some(t), Some(s)) => Some(if t >= s { t } else { s })
      (Some(t), None) => Some(t)
      (None, s) => s
    }
    if best is Some(score) {
      out.push({ index: i, id: it.id, score, })
    } else if keywords is Some(words) &&
      words[i].any(k => fuzzy_match_codepoints(q_raw, q_folded, k) is Some(_)) {
      aliases.push({ index: i, id: it.id, score: 0, })
    }
  }
  out.sort_by((a, b) => {
    if a.score != b.score {
      b.score.compare(a.score)
    } else {
      let la = items[a.index].title.length()
      let lb = items[b.index].title.length()
      if la != lb {
        la.compare(lb)
      } else {
        a.index.compare(b.index)
      }
    }
  })
  if keywords is Some(_) && !aliases.is_empty() {
    aliases.sort_by((a, b) => a.index.compare(b.index))
    out.append(aliases)
  }
  out
}

///|
/// What a command palette shows besides its query text: whether it is open, the active result and
/// the first result in view. `query` is the committed query `active` and `top` were chosen for;
/// a different query starts again from the first result (`CommandPaletteModel::at`).
#derive(Eq, Debug)
pub(all) struct CommandPaletteModel {
  open : Bool
  query : String
  active : Int32
  top : Int32
}

///|
pub fn CommandPaletteModel::closed() -> CommandPaletteModel {
  { open: false, query: "", active: -1, top: 0, }
}

///|
/// The model for `query` over `total` results showing `rows` of them: a new query starts at the
/// first result, and the active result is clamped into the results and kept in view.
pub fn CommandPaletteModel::at(
  self : CommandPaletteModel,
  query : String,
  total : Int32,
  rows : Int32,
) -> CommandPaletteModel {
  let rows = rows.max(1)
  let active = if total == 0 {
    -1
  } else if self.query != query || self.active < 0 {
    0
  } else {
    self.active.min(total - 1)
  }
  let top = if self.query != query { 0 } else { self.top }
  {
    open: self.open,
    query,
    active,
    top: select_window_top(top, active, total, rows),
  }
}

///|
#derive(Eq, Debug)
pub(all) enum CommandPaletteEvent {
  /// Opens with an empty query.
  Open
  Close
  /// Moves the active result by this many results, clamped.
  Step(Int32)
  /// Moves the active result by this many pages of visible results, clamped.
  Page(Int32)
  /// Jumps to the first (`false`) or the last (`true`) result.
  Edge(Bool)
  /// Runs the active result.
  Activate
  /// Runs the command with this id if the query still matches it.
  Pick(UInt32)
  Dismiss(@signal.DismissReason)
}

///|
#derive(Eq, Debug)
pub(all) enum CommandPaletteOutcome {
  Idle
  /// The palette closed to run the command with this id.
  Run(UInt32)
  Closed
}

///|
/// The palette's state machine. `query` is the committed query text now; `visible_rows` how many
/// results the palette shows at once. A closed palette only opens.
pub fn command_palette_update(
  model : CommandPaletteModel,
  ev : CommandPaletteEvent,
  items : Array[CommandItem],
  query : String,
  visible_rows~ : Int32 = 8,
) -> (CommandPaletteModel, CommandPaletteOutcome) {
  let rows = visible_rows.max(1)
  if ev is Open {
    let opened : CommandPaletteModel = {
      open: true,
      query: "",
      active: -1,
      top: 0,
    }
    return (opened.at("", items.length(), rows), Idle)
  }
  if !model.open {
    return (model, Idle)
  }
  palette_transition(model, ev, filter_commands(items, query), query, rows)
}

///|
fn palette_transition(
  model : CommandPaletteModel,
  ev : CommandPaletteEvent,
  matches : Array[CommandMatch],
  query : String,
  rows : Int32,
) -> (CommandPaletteModel, CommandPaletteOutcome) {
  let total = matches.length()
  let m = model.at(query, total, rows)
  let moved = fn(
    target : Int32,
  ) -> (CommandPaletteModel, CommandPaletteOutcome) {
    let next = { ..m, active: if total == 0 { -1 } else { target }, }
    (next.at(query, total, rows), Idle)
  }
  match ev {
    Open => (m, Idle)
    Close | Dismiss(_) => ({ ..m, open: false, }, Closed)
    Step(d) => moved((m.active + d).clamp(min=0, max=(total - 1).max(0)))
    Page(d) => moved((m.active + d * rows).clamp(min=0, max=(total - 1).max(0)))
    Edge(last) => moved(if last { total - 1 } else { 0 })
    Activate =>
      if m.active >= 0 && m.active < total {
        ({ ..m, open: false, }, Run(matches[m.active].id))
      } else {
        (m, Idle)
      }
    Pick(id) =>
      if matches.iter().any(x => x.id == id) {
        ({ ..m, open: false, }, Run(id))
      } else {
        (m, Idle)
      }
  }
}

///|
/// With a longer prefix every subsequence match was also a match before.
/// Re-score the survivors using their original indices for deterministic ties.
fn palette_search(
  scope : @signal.Scope,
  source : @signal.Memo[Array[CommandItem]],
  committed : @signal.Memo[String],
  details? : (UInt32) -> CommandDetails,
) -> @signal.Memo[Array[CommandMatch]] {
  let mut last_source : Array[CommandItem] = []
  let words = details.map(read => {
    scope.memo(() => source.get().map(it => read(it.id).keywords))
  })
  let mut previous_words : Array[Array[String]]? = None
  let mut last_query = ""
  let mut last_matches : Array[CommandMatch] = []
  scope.memo(() => {
    let items = source.get()
    let q = trim_spaces(committed.get())
    let keywords = if words is None || q.is_empty() {
      None
    } else {
      words.map(m => m.get())
    }
    let unchanged = match (previous_words, keywords) {
      (Some(a), Some(b)) => physical_equal(a, b)
      (None, None) => true
      _ => false
    }
    previous_words = keywords
    let narrowed = unchanged &&
      physical_equal(items, last_source) &&
      !last_query.is_empty() &&
      q.has_prefix(last_query[:])
    let result = rank_commands(
      items,
      q,
      if narrowed {
        Some(last_matches)
      } else {
        None
      },
      keywords?,
    )
    last_source = items
    last_query = q
    last_matches = result
    result
  })
}

///|
/// The palette layer's margin inside the window.
let palette_margin_pt : Float = 12.0

///|
let palette_field_h : Float = 34.0

///|
fn palette_header_h(m : Metrics) -> Float {
  m.label_size_pt + 6.0
}

///|
fn palette_chords() -> Array[(UInt32, CommandPaletteEvent)] {
  [
    (@engine.chord_key(0U, @engine.vk_up), Step(-1)),
    (@engine.chord_key(0U, @engine.vk_down), Step(1)),
    (@engine.chord_char(@engine.mod_ctrl, 'p'), Step(-1)),
    (@engine.chord_char(@engine.mod_ctrl, 'n'), Step(1)),
    (@engine.chord_key(0U, @engine.vk_page_up), Page(-1)),
    (@engine.chord_key(0U, @engine.vk_page_down), Page(1)),
    (return_chord(), Activate),
  ]
}

///|
/// A themed command palette keyed `key`: a modal panel named `title`, a tracked read, open while
/// `model` says so.
/// The caller opens it by dispatching `Open` through `command_palette_update` (or writing an open
/// model) and owns `items`, a reactive read. Keep ids unique and stable. While the query
/// stays the same, reordering items preserves the active id if it is still present.
///
/// Each opening starts a fresh query field that takes focus; focus returns to the opener when
/// the palette closes. Typing filters the results (`filter_commands` over the committed text, so
/// a live composition keeps the results where they are). Up/Down and Ctrl+P/N step the active
/// result, PageUp/PageDown page, Return or a click runs one: the palette closes, then `on_run`
/// gets the command id. Escape and a press outside close it. `visible_rows` results show at once,
/// following the active one. AX: a modal dialog named `title` with the field and a list box of
/// options the field owns.
pub fn Ui::command_palette(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  model : @signal.Signal[CommandPaletteModel],
  items : () -> Array[CommandItem],
  on_run : (UInt32) -> Unit,
  title? : () -> String,
  placeholder? : String,
  empty_text? : () -> String,
  options? : CommandOptions,
  width~ : Float = 460.0,
  visible_rows~ : Int32 = 8,
) -> Bool {
  let title = title.unwrap_or(() => self.word(CommandTitle, "Command Palette"))
  let empty_text = empty_text.unwrap_or(() => {
    self.word(NoCommands, "No matching commands")
  })
  let height = options.bind(o => o.row_height)
  let details = options.map(o => o.details)
  let external = options.bind(o => o.searching)
  let busy = () => external is Some(read) && read()
  let rows = visible_rows.max(1)
  // The results that fit the window now, at most `rows`: the window less the layer margins, the
  // panel's padding and border, the header, the field and the gaps between them.
  let fit = sc.signal(rows)
  let refit = () => {
    let m = self.metrics.peek()
    let (_, vh) = self.driver.viewport()
    let chrome : Float = 2.0 * palette_margin_pt +
      2.0 * (m.padding_pt * 1.5) +
      2.0 +
      palette_header_h(m) +
      palette_field_h +
      2.0 * m.padding_pt
    let row_h = option_height(height, m.row_h_pt) +
      (if details is Some(_) { 22.0 } else { 0.0 })
    let n = if row_h > 0.0 { ((vh - chrome) / row_h).to_int() } else { rows }
    let n = n.clamp(min=1, max=rows)
    fit.set_if_changed(n) |> ignore
    n
  }
  let spec = @signal.LayerSpec::new(
    key,
    modal=true,
    topmost=true,
    autofocus=true,
    restore_focus=true,
    dismiss_on_outside=true,
    margin_pt=palette_margin_pt,
  )
  self.driver.show_layer(
    sc,
    () => model.get().open,
    spec,
    (s, mount) => {
      mount.write_layout({ ..@engine.LayoutStyle::default(), direction: Row, })
      |> ignore
      refit() |> ignore
      let buffer = @signal.TextBuffer::new(s)
      let committed = s.memo(() => {
        buffer.display() |> ignore
        buffer.text()
      })
      let source = match external {
        None => s.memo(() => items().copy())
        Some(searching) => retained_commands(s, items, searching)
      }
      let matches = if external is Some(_) {
        s.memo(() => rank_commands(source.get(), "", None))
      } else {
        palette_search(s, source, committed, details?)
      }
      let total = () => matches.get().length()
      // Synchronize on input too: a source can change before the next effect flush.
      let mut previous : Array[CommandMatch] = []
      let reconcile = (ms : Array[CommandMatch], q : String, count : Int32) => {
        let m = model.peek()
        let mut next = m.at(q, ms.length(), count)
        if (external is Some(_) || m.query == q) &&
          (!physical_equal(previous, ms) || m.query != q) {
          if previous.get(m.active) is Some(old) {
            if ms.search_by(hit => hit.id == old.id) is Some(index) {
              next = { ..m, query: q, active: index, }.at(q, ms.length(), count)
            }
          }
        }
        previous = ms
        if details is Some(read) {
          command_cursor(next, ms, read, 1, count)
        } else {
          next
        }
      }
      s.effect(() => {
        let q = committed.get()
        let ms = matches.get()
        if details is Some(_) {
          model.get() |> ignore
        }
        if model.peek().open {
          model.set_if_changed(reconcile(ms, q, refit())) |> ignore
        }
      })
      let dispatch = (ev : CommandPaletteEvent) => {
        guard model.peek().open else { return }
        let q = committed.peek()
        let ms = matches.peek()
        let count = refit()
        let before = model.peek()
        let old = previous
        let current = reconcile(ms, q, count)
        if details is Some(read) &&
          ev is Activate &&
          (
            current.active < 0 ||
            (
              before.query == q &&
              old.get(before.active) is Some(hit) &&
              !read(hit.id).enabled
            )
          ) {
          return
        }
        let (next, outcome) = palette_transition(current, ev, ms, q, count)
        let next = if details is Some(read) && next.open {
          let dir = match ev {
            Step(d) | Page(d) if d < 0 => -1
            _ => 1
          }
          command_cursor(next, ms, read, dir, count)
        } else {
          next
        }
        if outcome is Run(id) && details is Some(read) && !read(id).enabled {
          return
        }
        model.set_if_changed(next) |> ignore
        if outcome is Run(id) {
          // Restore focus before letting the command move it again.
          self.driver.push_app_input(sc, () => on_run(id)) |> ignore
        }
      }
      let view = () => model.get().at(committed.get(), total(), fit.get())
      let panel = self.add_box(s, mount, part_key(key, 0x50414C5F424F4459UL))
      panel.bind_layout(() => {
        let m = self.metrics.get()
        let pad = m.padding_pt * 1.5
        {
          ..@engine.LayoutStyle::default().with_w(Pt(width)),
          direction: Column,
          gap: m.padding_pt,
          flex_shrink: 1.0,
          border_width: 1.0,
          pad_l: pad,
          pad_r: pad,
          pad_t: pad,
          pad_b: pad,
        }
      })
      panel.bind_paint(() => Some(self.overlay_paint(96, 16.0, 6.0)))
      self.driver.set_ax_role(panel, Some(ModalDialog)) |> ignore
      s.effect(() => self.driver.set_ax_label(panel, title()) |> ignore)
      let header = self.add_text(
        s,
        panel,
        part_key(key, 0x50414C5F48454144UL),
        () => {
          if busy() {
            self.word(Searching, "Searching…")
          } else {
            let name = title()
            let count = total()
            self.word(Results(name, count), "\{name} · \{count} results")
          }
        },
        size=m => m.label_size_pt,
        color=p => p.text_muted,
        layout={
          ..@engine.LayoutStyle::default().with_h(
            Pt(palette_header_h(self.metrics.peek())),
          ),
          flex_shrink: 0.0,
          overflow: Clip,
        },
      )
      if external is None {
        self.driver.set_ax_hidden(header, true) |> ignore
      }
      let field = self.text_input(
        s,
        panel,
        part_key(key, 0x50414C5F494E5055UL),
        buffer,
        show_label=false,
        width~,
        input_h=palette_field_h,
        layout=l => l.with_w(Pct(100.0)),
      )
      self.bind_ax_label(s, field, () => {
        placeholder.unwrap_or_else(() => {
          self.word(SearchPrompt, "Type a command")
        })
      })
      self.driver.on_keys(
        field,
        () => {
          palette_chords().map(entry => {
            let ev = entry.1
            (entry.0, () => dispatch(ev))
          })
        },
        repeat=chord => {
          palette_chords().any(entry => {
            entry.0 == chord && entry.1 is (Step(_) | Page(_))
          })
        },
      )
      |> ignore
      let list = self.add_box(s, panel, part_key(key, 0x50414C5F4C495354UL), layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_shrink: 0.0,
      })
      self.driver.set_ax_role(list, Some(ListBox)) |> ignore
      s.effect(() => self.driver.set_ax_label(list, title()) |> ignore)
      self.driver.set_ax_owner(list, Some(field)) |> ignore
      @signal.show_in(s, list, () => total() == 0, empty_scope => {
        self.new_text(
          empty_scope,
          part_key(key, 0x50414C5F4E4F4E45UL),
          empty_text,
          size=m => m.font_size_pt,
          color=p => p.text_muted,
          layout={
            ..@engine.LayoutStyle::default(),
            flex_shrink: 0.0,
            pad_t: 4.0,
            pad_b: 4.0,
          },
        )
      })
      for slot in 0..<rows {
        let row = () => view().top + slot
        @signal.show_in(s, list, () => slot < fit.get() && row() < total(), row_scope => {
          let item = self.new_box(
            row_scope,
            part_key(key, 0x50414C5F524F5700UL + slot.to_uint64()),
          )
          let entry = () => {
            let ms = matches.get()
            let r = row()
            if r >= 0 && r < ms.length() {
              Some(source.get()[ms[r].index])
            } else {
              None
            }
          }
          let info = () => {
            match (details, entry()) {
              (Some(read), Some(it)) => read(it.id)
              _ => CommandDetails::new()
            }
          }
          let is_active = () => view().active == row() && info().enabled
          if details is Some(_) {
            item.bind_control_flags(() => {
              if info().enabled {
                0U
              } else {
                @engine.ctrl_disabled
              }
            })
          }
          item.bind_layout(() => {
            let m = self.metrics.get()
            {
              ..@engine.LayoutStyle::default().with_h(
                Pt(option_height(height, m.row_h_pt)),
              ),
              direction: Row,
              align_items: Center,
              flex_shrink: 0.0,
              gap: m.padding_pt,
              pad_l: m.padding_pt,
              pad_r: m.padding_pt,
            }
          })
          item.bind_paint(() => {
            let p = self.palette.get()
            Some({
              ..@engine.PaintStyle::default(),
              bg: if is_active() {
                p.bg_selected
              } else {
                @nb.Color::transparent()
              },
              radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
            })
          })
          item.bind_style_deltas(() => {
            if is_active() || !info().enabled {
              []
            } else {
              [
                {
                  mask: @engine.StateMask::hover(),
                  patch: @engine.patch().bg(self.palette.get().bg_hover),
                },
              ]
            }
          })
          // A click runs the command the row showed in the accepted frame (rule G).
          self.driver.bind_record_key(item, () => {
            entry().map(it => it.id.to_uint64())
          })
          |> ignore
          self.driver.on_action(item, () => {
            if self.driver.input_record() is Some(id) {
              dispatch(Pick(id.to_uint()))
            }
          })
          |> ignore
          if options.bind(o => o.row) is Some(draw) {
            self.option_drawing(
              row_scope,
              item,
              () => entry().map(o => o.id.to_uint64()),
              (s, p, k) => {
                draw(s, p, k.to_uint(), is_active, () => {
                  info().checked is (Some(Check(On)) | Some(Radio(true)))
                })
              },
            )
          } else {
            let label = self.add_text(
              row_scope,
              item,
              0UL,
              () => {
                match entry() {
                  Some(it) =>
                    if details is None {
                      it.title
                    } else {
                      command_mark(info().checked) + it.title
                    }
                  None => ""
                }
              },
              size=m => m.font_size_pt,
              color=p => {
                if !info().enabled {
                  p.text_disabled
                } else if is_active() {
                  p.text_selected(under=p.bg_elevated)
                } else {
                  p.text_primary
                }
              },
              layout={
                ..@engine.LayoutStyle::default(),
                flex_grow: 1.0,
                flex_shrink: 1.0,
                overflow: Clip,
              },
            )
            let detail = self.add_text(
              row_scope,
              item,
              0UL,
              () => {
                match entry() {
                  Some(it) =>
                    if it.shortcut_label.is_empty() {
                      it.subtitle
                    } else if self.driver.direction(row_scope) is Rtl {
                      ltr_literal(it.shortcut_label)
                    } else {
                      it.shortcut_label
                    }
                  None => ""
                }
              },
              size=m => m.label_size_pt,
              color=p => {
                if !info().enabled {
                  p.text_disabled
                } else if is_active() {
                  p.text_selected(under=p.bg_elevated)
                } else {
                  p.text_muted
                }
              },
              layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
            )
            self.driver.set_ax_hidden(label, true) |> ignore
            self.driver.set_ax_hidden(detail, true) |> ignore
          }
          row_scope.effect(() => {
            let name = match entry() {
              Some(it) =>
                match info().checked {
                  Some(Check(On)) | Some(Radio(true)) =>
                    self.word(Checked(it.title), it.title + ", checked")
                  Some(Check(Mixed)) =>
                    self.word(Mixed(it.title), it.title + ", mixed")
                  Some(_) =>
                    self.word(Unchecked(it.title), it.title + ", unchecked")
                  None => it.title
                }
              None => ""
            }
            self.driver.set_ax_label(
              item,
              if details is None {
                name
              } else {
                grouped_name(info().group, name)
              },
            )
            |> ignore
            self.driver.set_ax_role(
              item,
              @signal.AxPosition::new(row() + 1, total()).map(pos => {
                OptionItem(false, is_active(), pos)
              }),
            )
            |> ignore
          })
          match details {
            None => item
            Some(read) =>
              self.group_row(row_scope, item, options.bind(o => o.header), () => {
                guard (
                    external is Some(_) ||
                    trim_spaces(committed.get()).is_empty()
                  ) &&
                  entry() is Some(it) else {
                  return ""
                }
                let group = read(it.id).group
                if slot > 0 && read(matches.get()[row() - 1].id).group == group {
                  ""
                } else {
                  group
                }
              })
          }
        })
      }
    },
    on_dismiss=_ => {
      model.set_if_changed({ ..model.peek(), open: false, }) |> ignore
    },
  )
}

///|
fn retained_commands(
  s : @signal.Scope,
  items : () -> Array[CommandItem],
  searching : () -> Bool,
) -> @signal.Memo[Array[CommandItem]] {
  let mut retained : Array[CommandItem]? = None
  s.memo(() => {
    if searching() && retained is Some(previous) {
      return previous
    }
    let next = items().copy()
    retained = Some(next)
    next
  })
}
