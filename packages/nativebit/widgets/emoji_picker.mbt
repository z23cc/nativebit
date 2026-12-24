///|
/// The width and height of one emoji in the grid.
let emoji_cell_pt : Float = 36.0

///|
/// `Untoned` is the yellow every emoji has without one.
#derive(Eq, Debug)
pub(all) enum SkinTone {
  Untoned
  Light
  MediumLight
  Medium
  MediumDark
  Dark
}

///|
fn SkinTone::index(self : SkinTone) -> Int32 {
  match self {
    Untoned => 0
    Light => 1
    MediumLight => 2
    Medium => 3
    MediumDark => 4
    Dark => 5
  }
}

///|
let skin_tones : ReadOnlyArray[SkinTone] = [
  Untoned,
  Light,
  MediumLight,
  Medium,
  MediumDark,
  Dark,
]

///|
priv struct EmojiEntry {
  emoji : String
  name : String
  /// The name and the other words in lower case, for the search.
  title : String
  words : String
  toned : Bool
}

///|
/// The emoji a `Ui::emoji_picker` offers, with their names and search words.
struct EmojiSet {
  entries : Array[EmojiEntry]
  /// The name of each group and its first entry.
  groups : Array[(String, Int32)]
  tone_bases : Array[(Int32, Int32)]
  index : Map[String, Int32]
  /// Pairs in two tones that an application passed as recent, with the entry they belong to.
  mixed : Array[(Int32, String)]
}

///|
/// Reads a table in the format of `EmojiTable` in the emoji package, which this one does not
/// import: the application passes `english().groups` and `english().tone_bases`, or its own, so
/// that only applications that offer emoji carry the data.
///
/// `newest` leaves out what came after that Emoji version, major and minor: a system font that does
/// not have an emoji yet draws a box for it, so the newest ones are only offered when asked for.
/// An emoji whose skin tones came later than itself is then offered without them. Make one set and
/// keep it; the text is read once, here.
pub fn EmojiSet::new(
  groups : Array[Bytes],
  tone_bases : Array[(Int32, Int32)],
  newest~ : (Int32, Int32) = (16, 0),
) -> EmojiSet {
  let set = {
    entries: [],
    groups: [],
    tone_bases: tone_bases.copy(),
    index: {},
    mixed: [],
  }
  let version = (s : StringView, i : Int32) => {
    (s[i].to_int() - '0'.to_int(), s[i + 1].to_int() - '0'.to_int())
  }
  for group in groups {
    let mut first = true
    for line in @utf8.decode_lossy(group[:]).split("\n") {
      if first {
        first = false
        set.groups.push((line.to_owned(), set.entries.length()))
        continue
      }
      let parts = line.split("\t").to_array()
      guard parts is [head, name, words, .. pairs] && head.length() > 3 else {
        continue
      }
      let later = head[2] == '*'
      let start = if later { 5 } else { 3 }
      guard head.length() > start && version(head, 0) <= newest else {
        continue
      }
      let emoji = head[start:].to_owned()
      let name = name.to_owned()
      set.index[emoji_plain(emoji)] = set.entries.length()
      for pair in pairs {
        set.index[pair.to_owned()] = set.entries.length()
      }
      set.entries.push({
        emoji,
        name,
        title: name.to_lower(),
        words: words.to_owned().to_lower(),
        toned: if later {
          version(head, 3) <= newest
        } else {
          head[2] == '+'
        },
      })
    }
  }
  set
}

///|
fn is_skin_tone(c : Char) -> Bool {
  c >= '\u{1F3FB}' && c <= '\u{1F3FF}'
}

///|
/// Without skin tones and the marks that ask for the coloured glyph, so that all spellings of an
/// emoji are the same.
fn emoji_plain(emoji : String) -> String {
  let out = StringBuilder()
  for c in emoji {
    if !is_skin_tone(c) && c != '\u{FE0F}' {
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// An entry in a tone, as one number: what a cell shows and what a press on it means. Past the
/// entries come the mixed pairs.
fn EmojiSet::glyph(self : EmojiSet, code : Int32) -> String {
  if code / 8 >= self.entries.length() {
    return self.mixed[code / 8 - self.entries.length()].1
  }
  let entry = self.entries[code / 8]
  let tone = code % 8
  if tone == 0 || !entry.toned {
    return entry.emoji
  }
  let mark = Int32::unsafe_to_char(0x1F3FA + tone)
  let out = StringBuilder()
  let mut based = false
  let mut before = ' '
  for c in entry.emoji {
    // The tone stands where the mark for the coloured glyph would.
    if !(based && c == '\u{FE0F}') {
      out.write_char(c)
    }
    let n = c.to_int()
    // The hands that two people hold take the tones of the people.
    based = self.tone_bases.any(r => n >= r.0 && n <= r.1) &&
      !(c == '\u{1F91D}' && before == '\u{200D}')
    if based {
      out.write_char(mark)
    }
    before = c
  }
  out.to_string()
}

///|
/// The code of an emoji in any spelling, `None` when the set does not have it.
fn EmojiSet::code(self : EmojiSet, emoji : String) -> Int32? {
  guard self.index.get(emoji_plain(emoji)) is Some(entry) else { return None }
  let tones = emoji_tones(emoji)
  guard tones.get(0) is Some(tone) && self.entries[entry].toned else {
    return Some(entry * 8)
  }
  if tones.all(t => t == tone) {
    return Some(entry * 8 + tone)
  }
  // No single tone makes it, so it is kept as it was given.
  let at = match self.mixed.search_by(m => m.1 == emoji) {
    Some(at) => at
    None => {
      self.mixed.push((entry, emoji))
      self.mixed.length() - 1
    }
  }
  Some((self.entries.length() + at) * 8)
}

///|
/// The skin tones in `emoji`, in order, `1` for the lightest.
fn emoji_tones(emoji : String) -> Array[Int32] {
  let out = []
  for c in emoji {
    if is_skin_tone(c) {
      out.push(c.to_int() - 0x1F3FA)
    }
  }
  out
}

///|
/// Whether a word of `text` starts with `term`.
fn starts_word(text : String, term : String) -> Bool {
  text.has_prefix(term) ||
  text.contains(" \{term}") ||
  text.contains("-\{term}")
}

///|
/// The entries that match every word of `query`, the better ones first: a word of the name that
/// starts with it, one of the other words that does, and then any that has it inside.
fn EmojiSet::search(self : EmojiSet, query : String) -> Array[Int32] {
  let whole = query.trim().to_owned().to_lower()
  let exact = self.index.get(emoji_plain(whole))
  let terms = whole
    .split(" ")
    .map(t => t.to_owned())
    .filter(t => t != "")
    .to_array()
  let ranks : Array[Array[Int32]] = Array::makei(6, _ => [])
  for i, entry in self.entries {
    if Some(i) == exact || entry.title == whole {
      ranks[0].push(i)
      continue
    }
    let mut worst = 1
    for term in terms {
      let rank = if starts_word(entry.title, term) {
        1
      } else if starts_word(entry.words, term) {
        2
      } else if entry.title.contains(term) {
        3
      } else if entry.words.contains(term) {
        4
      } else {
        5
      }
      worst = worst.max(rank)
    }
    ranks[worst].push(i)
  }
  [..ranks[0], ..ranks[1], ..ranks[2], ..ranks[3], ..ranks[4]]
}

///|
/// How a `Ui::emoji_picker` looks and what it says.
///
/// `recents` are shown first, the newest first, at most two rows of them; the caller keeps them,
/// from what `on_pick` gave it. `tone` is the skin tone of the emoji that take one, and the picker
/// offers to change it when `on_tone` is given. `tone_names` has one name for each `SkinTone`.
pub struct EmojiPickerSpec {
  columns : Int32
  rows : Int32
  recents : () -> Array[String]
  tone : () -> SkinTone
  on_tone : ((SkinTone) -> Unit)?
  label : String
  search_label : String
  recents_label : String
  empty_text : String
  tone_label : String
  tone_names : Array[String]
}

///|
pub fn EmojiPickerSpec::new(
  columns~ : Int32 = 8,
  rows~ : Int32 = 7,
  recents~ : () -> Array[String] = () => [],
  tone~ : () -> SkinTone = () => Untoned,
  on_tone? : (SkinTone) -> Unit,
  label~ : String = "",
  search_label~ : String = "",
  recents_label~ : String = "",
  empty_text~ : String = "",
  tone_label~ : String = "",
  tone_names~ : Array[String] = [],
) -> EmojiPickerSpec {
  {
    columns: columns.max(1),
    rows: rows.max(1),
    recents,
    tone,
    on_tone,
    label,
    search_label,
    recents_label,
    empty_text,
    tone_label,
    tone_names: tone_names.copy(),
  }
}

///|
/// A row of the grid: the name of a section, or cells from the `from`-th of all on.
#derive(Eq)
priv enum EmojiRow {
  Title(String)
  Cells(from~ : Int32, count~ : Int32)
}

///|
/// What the grid shows: all its cells in one line, how they are laid out, and the row each group
/// begins at.
#derive(Eq)
priv struct EmojiGrid {
  cells : Array[Int32]
  rows : Array[EmojiRow]
  starts : Array[Int32]
}

///|
/// The row of cell `at` and its place there.
fn EmojiGrid::place(self : EmojiGrid, at : Int32) -> (Int32, Int32)? {
  for i, row in self.rows {
    if row is Cells(from~, count~) && at >= from && at < from + count {
      return Some((i, at - from))
    }
  }
  None
}

///|
/// The cell `by` rows below `at`, as near to its column as that row allows; the last row that way
/// when there are not so many.
fn EmojiGrid::below(self : EmojiGrid, at : Int32, by : Int32) -> Int32 {
  guard self.place(at) is Some((row, column)) else { return at }
  let way = if by < 0 { -1 } else { 1 }
  let mut left = by.abs()
  let mut best = at
  for i = row + way; left > 0 && i >= 0 && i < self.rows.length(); i = i + way {
    if self.rows[i] is Cells(from~, count~) {
      best = from + column.min(count - 1)
      left -= 1
    }
  }
  best
}

///|
/// Emoji in groups with a search field, for a panel of its own or inside a `Ui::popover`: its width
/// follows from its columns, so give the popover the width `0`. `on_pick` gets the emoji as text,
/// in the chosen skin tone; the caller closes the popover and remembers it for `recents`.
///
/// The field, the groups, the grid and the skin tones are one Tab stop each. Return in the field
/// picks the first match and Down goes from it into the grid, where the arrows, Page Up, Page Down,
/// Home and End move and Return and Space pick; Up from the first row goes back to the field. Escape
/// empties the field before it closes the popover.
///
/// AX reads the grid as a list box of options named by the emoji's name. Recent emoji change only
/// while neither the pointer nor focus is in the picker, so that no pick moves the others.
pub fn Ui::emoji_picker(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  set : EmojiSet,
  on_pick : (String) -> Unit,
  spec~ : EmojiPickerSpec = EmojiPickerSpec::new(),
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let graph = sc.graph()
  let columns = spec.columns
  let width = emoji_cell_pt * Float::from_int(columns)
  let root = self.add_box(sc, parent, key)
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width)),
    direction: Column,
    flex_shrink: 0.0,
    gap: self.metrics.get().space(Sm),
  })
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.bind_ax_label(sc, root, () => self.fallback(spec.label, Emoji, "Emoji"))
  let buffer = @signal.TextBuffer::new(sc)
  let query = sc.memo(() => {
    buffer.display() |> ignore
    buffer.text().trim().to_owned()
  })
  let recent : @signal.Signal[Array[Int32]] = sc.signal([])
  let over = self.driver.watch_hover(root)
  let inside = self.driver.watch_focus(root)
  let mut fresh = true
  sc.effect(() => {
    let codes = (spec.recents)().filter_map(emoji => set.code(emoji))
    let held = over() || inside()
    if fresh || !held {
      fresh = false
      recent.set_if_changed(codes[:codes.length().min(columns * 2)].to_owned())
      |> ignore
    }
  })
  let grid = sc.memo(() => {
    let out : EmojiGrid = { cells: [], rows: [], starts: [], }
    let add = (codes : Array[Int32]) => {
      let mut from = 0
      while from < codes.length() {
        let count = columns.min(codes.length() - from)
        out.rows.push(Cells(from=out.cells.length() + from, count~))
        from += count
      }
      out.cells.append(codes)
    }
    let tone = (spec.tone)().index()
    let code = (i : Int32) => {
      i * 8 + (if set.entries[i].toned { tone } else { 0 })
    }
    let words = query.get()
    if words != "" {
      add(set.search(words).map(code))
      return out
    }
    if !recent.get().is_empty() {
      out.rows.push(Title(self.fallback(spec.recents_label, Recent, "Recent")))
      add(recent.get())
    }
    for i, group in set.groups {
      let end = match set.groups.get(i + 1) {
        Some(next) => next.1
        None => set.entries.length()
      }
      out.starts.push(out.rows.length())
      if end > group.1 {
        out.rows.push(Title(group.0))
        add(Array::makei(end - group.1, k => code(group.1 + k)))
      }
    }
    out
  })
  let active = sc.signal(0)
  let at = () => {
    active.get().clamp(min=0, max=(grid.get().cells.length() - 1).max(0))
  }
  let pick = (code : Int32) => if enabled() { on_pick(set.glyph(code)) }
  let pick_active = () => {
    if graph.untrack(() => grid.get().cells.get(at())) is Some(code) {
      pick(code)
    }
  }
  let caption = () => {
    self.fallback(spec.search_label, SearchEmoji, "Search emoji")
  }
  let field = self.text_input_with(
    sc,
    root,
    part_key(key, 0x4649454CUL),
    buffer,
    caption(),
    true,
    no_error,
    enabled,
    None,
    true,
    width,
    34,
    l => l.with_w(Pct(100.0)),
    _ => (),
    caption~,
  )
  let row_h = emoji_cell_pt.to_double()
  // Where the caller of a jump wants the grid to be, once it has the rows for it.
  let mut goal = 0
  let list : Ref[@signal.Scroll?] = Ref(None)
  // The group that was asked for and where the grid stood then: one near the end is too short to
  // get to the top.
  let chosen : @signal.Signal[(Int32, Double)?] = sc.signal(None)
  let offset = () => {
    match list.val {
      Some(scroll) =>
        self.scene().scroll_offset_d(scroll.node.id()).unwrap_or((0.0, 0.0)).1
      None => 0.0
    }
  }
  let jump = self.driver.timer(sc, () => {
    if list.val is Some(scroll) {
      scroll.set_offset(0.0, goal.to_double() * row_h)
      if chosen.peek() is Some((group, _)) {
        chosen.set(Some((group, offset())))
      }
    }
  })
  let at_y = sc.signal(0.0)
  let top = sc.memo(() => (at_y.get() / row_h + 0.5).floor().to_int())
  self.emoji_groups(
    sc,
    root,
    part_key(key, 0x47525053UL),
    set,
    spec,
    enabled,
    () => {
      if chosen.get() is Some((group, y)) && at_y.get() == y {
        return group
      }
      let starts = grid.get().starts
      let mut now = 0
      for i, start in starts {
        if start <= top.get() {
          now = i
        }
      }
      now
    },
    group => {
      buffer.set_text("") |> ignore
      let now = graph.untrack(() => grid.get())
      goal = now.starts.get(group).unwrap_or(0)
      if now.rows.get(goal + 1) is Some(Cells(from~, ..)) {
        active.set(from)
      }
      chosen.set(Some((group, offset())))
      jump.start(0)
    },
  )
  // Holds focus for the list in it, whose own keys go by rows alone.
  let panel = self.add_box(sc, root, part_key(key, 0x50414E45UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  panel.bind_control_flags(() => {
    control_flags(enabled() && !grid.get().cells.is_empty(), 0U)
  })
  panel.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=2.0,
        ),
      },
    ]
  })
  self.driver.set_ax_role(panel, Some(ListBox)) |> ignore
  self.bind_ax_label(sc, panel, () => self.fallback(spec.label, Emoji, "Emoji"))
  let on_grid = self.driver.watch_focus(panel)
  // The cell Return would pick, `-1` while it would pick none.
  let lit = sc.memo(() => if on_grid() || query.get() != "" { at() } else { -1 })
  let hovered = sc.signal(-1)
  @signal.show_in(sc, panel, () => grid.get().cells.is_empty(), sc => {
    // In the place of the list, which has no rows then.
    let h = emoji_cell_pt * Float::from_int(spec.rows)
    let box = self.new_box(sc, part_key(key, 0x4E4F4E45UL), layout={
      ..@engine.LayoutStyle::default().with_h(Pt(h)),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      margin_b: -h,
    })
    self.driver.set_ax_role(box, Some(Status)) |> ignore
    self.bind_ax_label(sc, box, () => {
      self.fallback(spec.empty_text, NoEmoji, "No emoji found")
    })
    self.add_text(
      sc,
      box,
      0UL,
      () => self.fallback(spec.empty_text, NoEmoji, "No emoji found"),
      size=m => m.font_size_pt,
      color=p => p.text_muted,
    )
    |> ignore
    box
  })
  let rows = @signal.mount_virtual_list(
    sc,
    panel,
    part_key(key, 0x4C495354UL),
    row_h~,
    viewport_h=row_h * spec.rows.to_double(),
    () => grid.get().rows.length(),
    (sc, node, index) => {
      self.emoji_row(
        sc,
        node,
        part_key_at(key, 0x524F5753UL, index.to_uint64()),
        set,
        spec,
        () => grid.get().rows.get(index),
        i => grid.get().cells.get(i),
        () => grid.get().cells.length(),
        lit,
        hovered,
        enabled,
        pick,
      )
    },
    overscan=2,
    stride=1,
  )
  rows.keep_focus(self.driver)
  self.driver.track_virtual_list(rows)
  rows
  .node()
  .bind_control_flags(() => {
    control_flags(enabled(), @engine.ctrl_virtual_list, focusable=false)
  })
  let scroll = self.driver.watch_scroll(rows.node())
  list.val = Some(scroll)
  sc.on_cleanup(() => list.val = None)
  sc.effect(() => at_y.set_if_changed(scroll.offset().1) |> ignore)
  let mut asked = ""
  sc.effect(() => {
    let now = query.get()
    if now != asked {
      asked = now
      // A group that was asked for says itself where to go.
      if !jump.is_pending() {
        active.set(0)
        goal = 0
        jump.start(0)
      }
    }
  })
  // Back in the field, Return picks the first match again, so that is the one to show.
  let on_field = self.driver.watch_focus(field)
  sc.effect(() => {
    if on_field() && query.peek() != "" {
      active.set(0)
      goal = 0
      jump.start(0)
    }
  })
  let move_to = (cell : Int32) => {
    let now = graph.untrack(() => grid.get())
    active.set(cell)
    if now.place(cell) is Some((row, _)) {
      jump.stop()
      // The first row of a section brings its name along.
      if row > 0 && now.rows[row - 1] is Title(_) {
        rows.reveal_row(row - 1) |> ignore
      }
      rows.reveal_row(row) |> ignore
    }
  }
  // Focus shows the cell that Return picks, except where a press put it: that one picks for itself.
  let mut pressed = false
  self.driver.on_drag(panel, event => pressed = event.phase is (Down | Move))
  |> ignore
  sc.effect(() => if on_grid() && !pressed { move_to(graph.untrack(at)) })
  let last = () => graph.untrack(() => grid.get()).cells.length() - 1
  let step = (by : Int32) => {
    move_to((graph.untrack(at) + by).clamp(min=0, max=last().max(0)))
  }
  let step_rows = (by : Int32, out : Bool) => {
    let from = graph.untrack(at)
    let to = graph.untrack(() => grid.get()).below(from, by)
    if to == from && out {
      self.driver.focus_id(field.id()) |> ignore
    } else {
      move_to(to)
    }
  }
  // A row of the page before stays in view, where there is more than one.
  let step_page = (way : Int32) => {
    step_rows(way * (spec.rows - 1).max(1), false)
  }
  let chord = (code : UInt32) => @engine.chord_key(0U, code)
  self.driver.on_keys(
    panel,
    () => {
      [
        (chord(@engine.vk_left), () => step(-1)),
        (chord(@engine.vk_right), () => step(1)),
        (chord(@engine.vk_up), () => step_rows(-1, true)),
        (chord(@engine.vk_down), () => step_rows(1, false)),
        (chord(@engine.vk_page_up), () => step_page(-1)),
        (chord(@engine.vk_page_down), () => step_page(1)),
        (chord(@engine.vk_home), () => move_to(0)),
        (chord(@engine.vk_end), () => move_to(last().max(0))),
        (chord(@engine.vk_space), pick_active),
        (return_chord(), pick_active),
      ]
    },
    repeat=arrow_repeats,
  )
  |> ignore
  self.driver.on_keys(field, () => {
    [
      (
        chord(@engine.vk_down),
        () => {
          if last() >= 0 && self.driver.focus_id(panel.id()) {
            move_to(graph.untrack(at))
          }
        },
      ),
      (
        return_chord(),
        () => {
          if query.peek() != "" {
            active.set(0)
            pick_active()
          }
        },
      ),
    ]
  })
  |> ignore
  self.driver.on_keys(root, () => {
    if query.get() == "" {
      []
    } else {
      [
        (
          chord(@engine.vk_escape),
          () => {
            buffer.set_text("") |> ignore
            self.driver.focus_id(field.id()) |> ignore
          },
        ),
      ]
    }
  })
  |> ignore
  self.emoji_foot(
    sc,
    root,
    part_key(key, 0x464F4F54UL),
    set,
    spec,
    () => {
      if hovered.get() >= 0 {
        Some(hovered.get())
      } else {
        grid.get().cells.get(lit.get())
      }
    },
    enabled,
  )
  root
}

///|
/// The name of an entry, with the skin tone it is shown in.
fn EmojiSet::name(
  self : EmojiSet,
  code : Int32,
  spec : EmojiPickerSpec,
  ui : Ui,
) -> String {
  let past = code / 8 - self.entries.length()
  let (entry, tones) = if past >= 0 {
    let (entry, emoji) = self.mixed[past]
    (entry, emoji_tones(emoji))
  } else {
    (code / 8, if code % 8 > 0 { [code % 8] } else { [] })
  }
  [self.entries[entry].name, ..tones.map(tone => ui.tone_name(spec, tone))].join(
    ", ",
  )
}

///|
/// One row of the grid, whichever kind it is now.
fn Ui::emoji_row(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  key : UInt64,
  set : EmojiSet,
  spec : EmojiPickerSpec,
  row : () -> EmojiRow?,
  code_at : (Int32) -> Int32?,
  size : () -> Int32,
  lit : @signal.Memo[Int32],
  hovered : @signal.Signal[Int32],
  enabled : () -> Bool,
  pick : (Int32) -> Unit,
) -> Unit {
  let title = sc.memo(() => if row() is Some(Title(s)) { s } else { "" })
  @signal.show_in(sc, node, () => title.get() != "", sc => {
    let line = self.new_box(sc, part_key(key, 0x5449544CUL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: End,
      flex_grow: 1.0,
      pad_l: 4.0,
      pad_b: 6.0,
    })
    self.add_text(sc, line, 0UL, () => title.get(), size=m => m.label_size_pt, color=p => {
      p.text_muted
    })
    |> ignore
    line
  })
  let line = self.add_box(sc, node, part_key(key, 0x4C494E45UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_shrink: 0.0,
  })
  for column in 0..<spec.columns {
    let index = () => {
      if row() is Some(Cells(from~, count~)) && column < count {
        from + column
      } else {
        -1
      }
    }
    let code = sc.memo(() => code_at(index()).unwrap_or(-1))
    @signal.show_in(sc, line, () => code.get() >= 0, sc => {
      let cell = self.new_box(
        sc,
        part_key_at(key, 0x43454C4CUL, column.to_uint64()),
        layout={
          ..@engine.LayoutStyle::default()
          .with_w(Pt(emoji_cell_pt))
          .with_h(Pt(emoji_cell_pt)),
          direction: Row,
          align_items: Center,
          justify_content: Center,
          flex_shrink: 0.0,
        },
      )
      let is_lit = () => index() == lit.get()
      cell.bind_paint(() => {
        let p = self.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          bg: if is_lit() {
            p.bg_selected
          } else {
            @nb.Color::transparent()
          },
          radius: @nb.Corners::all(self.metrics.get().radius(Md)),
        })
      })
      cell.bind_style_deltas(() => {
        [
          {
            mask: @engine.StateMask::hover(),
            patch: @engine.patch().bg(self.palette.get().bg_hover),
          },
        ]
      })
      cell.bind_control_flags(() => {
        control_flags(enabled(), 0U, focusable=false)
      })
      let face = self.add_text(
        sc,
        cell,
        0UL,
        () => if code.get() >= 0 { set.glyph(code.get()) } else { "" },
        size=_ => 22.0,
        color=p => if enabled() { p.text_primary } else { p.text_disabled },
      )
      self.driver.set_ax_hidden(face, true) |> ignore
      // A press takes the emoji the user saw there (rule G).
      self.driver.bind_record_key(cell, () => {
        if code.get() >= 0 {
          Some(code.get().to_uint64())
        } else {
          None
        }
      })
      |> ignore
      self.driver.on_action(cell, () => {
        if self.driver.input_record() is Some(seen) {
          pick(seen.to_int())
        }
      })
      |> ignore
      let over = self.driver.watch_hover(cell)
      let mut mine = -1
      sc.effect(() => {
        let now = if over() { code.get() } else { -1 }
        if now >= 0 {
          mine = now
          hovered.set_if_changed(now) |> ignore
        } else if mine >= 0 {
          if hovered.peek() == mine {
            hovered.set(-1)
          }
          mine = -1
        }
      })
      sc.on_cleanup(() => {
        if mine >= 0 && hovered.peek() == mine {
          hovered.set(-1)
        }
      })
      sc.effect(() => {
        self.driver.set_ax_role(
          cell,
          @signal.AxPosition::new(index() + 1, size()).map(pos => {
            OptionItem(false, is_lit(), pos)
          }),
        )
        |> ignore
        if code.get() >= 0 {
          self.driver.set_ax_label(cell, set.name(code.get(), spec, self))
          |> ignore
        }
      })
      cell
    })
  }
}

///|
/// The groups as a strip of their first emoji; `now` is the one at the top of the grid.
fn Ui::emoji_groups(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  set : EmojiSet,
  spec : EmojiPickerSpec,
  enabled : () -> Bool,
  now : () -> Int32,
  go : (Int32) -> Unit,
) -> Unit {
  let strip = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_shrink: 0.0,
  })
  let choices = set.groups.mapi((i, group) => {
    Choice::new(part_key_at(key, 0x47525550UL, i.to_uint64()), group.0)
  })
  let index = (id : UInt64) => choices.search_by(c => c.key == id).unwrap_or(0)
  self.bind_choices(
    sc,
    strip,
    () => self.fallback(spec.label, Emoji, "Emoji"),
    choices,
    () => choices.get(now()).map(c => c.key).unwrap_or(0UL),
    id => go(index(id)),
    enabled,
    (choice, on, is_selected) => {
      let first = set.groups[index(choice.key)].1
      self.emoji_choice(
        sc,
        strip,
        choice.key,
        () => set.entries.get(first).map(e => e.emoji).unwrap_or(""),
        on,
        is_selected,
      )
    },
  )
  |> ignore
}

///|
/// An emoji in a strip of choices, which share its width.
fn Ui::emoji_choice(
  self : Ui,
  sc : @signal.Scope,
  strip : @signal.NodeHandle,
  key : UInt64,
  emoji : () -> String,
  on : () -> Bool,
  is_selected : () -> Bool,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, strip, key)
  node.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(0.0))
    .with_h(Pt(self.metrics.get().control_h())),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_grow: 1.0,
  })
  let style = () => {
    self.palette
    .get()
    .control_style(if is_selected() { Soft } else { Ghost }, disabled=!on())
  }
  node.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  node.bind_style_deltas(() => style().deltas(0.0))
  let face = self.add_text(sc, node, 0UL, emoji, size=_ => 15.0, color=p => {
    p.text_primary
  })
  self.driver.set_ax_hidden(face, true) |> ignore
  node
}

///|
/// The name of the emoji `shown()`, and the skin tones when the caller lets them be changed.
fn Ui::emoji_foot(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  set : EmojiSet,
  spec : EmojiPickerSpec,
  shown : () -> Int32?,
  enabled : () -> Bool,
) -> Unit {
  let foot = self.add_box(sc, parent, key)
  foot.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: m.space(Sm),
    }
  })
  let name = self.add_text(
    sc,
    foot,
    part_key(key, 0x4E414D45UL),
    () => {
      match shown() {
        Some(code) => set.name(code, spec, self)
        None => ""
      }
    },
    size=m => m.label_size_pt,
    color=p => p.text_muted,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
      flex_grow: 1.0,
      overflow: Clip,
    },
  )
  // The options say it themselves.
  self.driver.set_ax_hidden(name, true) |> ignore
  if spec.on_tone is Some(on_tone) {
    let strip = self.add_box(sc, foot, part_key(key, 0x544F4E45UL), layout={
      ..@engine.LayoutStyle::default().with_w(Pt(144.0)),
      direction: Row,
      flex_shrink: 0.0,
    })
    let choices = Array::makei(skin_tones.length(), i => {
      Choice::new(part_key_at(key, 0x544F4E53UL, i.to_uint64()), "")
    })
    let index = (id : UInt64) => {
      choices.search_by(c => c.key == id).unwrap_or(0)
    }
    self.bind_choices(
      sc,
      strip,
      () => self.fallback(spec.tone_label, SkinTone, "Skin tone"),
      choices,
      () => choices[(spec.tone)().index()].key,
      id => on_tone(skin_tones[index(id)]),
      enabled,
      name=c => self.tone_name(spec, index(c.key)),
      (choice, on, is_selected) => {
        let tone = index(choice.key)
        let hand = if tone == 0 {
          "\u{270B}"
        } else {
          "\u{270B}\{Int32::unsafe_to_char(0x1F3FA + tone)}"
        }
        self.emoji_choice(sc, strip, choice.key, () => hand, on, is_selected)
      },
    )
    |> ignore
  }
}

///|
fn Ui::tone_name(self : Ui, spec : EmojiPickerSpec, i : Int32) -> String {
  if !spec.tone_names.is_empty() {
    return spec.tone_names.get(i).unwrap_or("")
  }
  match i {
    0 => self.word(ToneDefault, "default")
    1 => self.word(ToneLight, "light")
    2 => self.word(ToneMediumLight, "medium-light")
    3 => self.word(ToneMedium, "medium")
    4 => self.word(ToneMediumDark, "medium-dark")
    5 => self.word(ToneDark, "dark")
    _ => ""
  }
}
