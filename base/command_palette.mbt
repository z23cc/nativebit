///|
/// Thin controlled Command Palette primitive (`docs/phase2-batch2-spec.md` §2.5).
/// - Zero `Runtime` / `request_scroll` dependency.
/// - Pure integer subsequence fuzzy matcher reading ONLY `query.committed_text()` (H3).
/// - Scroll reset on committed-query change via `list_key = hash(palette_id, committed_query)` (H4).
/// - Unified `element::virtual_list` path with `overscan = n` for `n <= 200` and `overscan = 8`
///   for `n > 200` (D1: zero remount across the 200/201 threshold).
/// - Single AD owner on the focused search `text_input`; list is non-focusable (H5).
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct CommandItem {
  id : UInt32
  title : String
  subtitle : String
  shortcut_label : String
}

///|
pub fn command_item(
  id : UInt32,
  title : String,
  subtitle~ : String = "",
  shortcut_label~ : String = "",
) -> CommandItem {
  { id, title, subtitle, shortcut_label, }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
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
/// Stream-score `target` against pre-decoded query codepoints with zero heap allocation per item.
fn fuzzy_match_codepoints(
  q_raw : Array[Int32],
  q_folded : Array[Int32],
  target : String,
) -> Int32? {
  let q_len = q_raw.length()
  if q_len == 0 {
    return Some(0)
  }
  // Quick UTF-16 lower-bound reject: target cannot have more codepoints than UTF-16 code units.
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
      // Small exact-case bonus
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
    // Mild length penalty so tighter matches rank ahead of verbose ones
    Some(score - ti)
  }
}

///|
/// Deterministic pure-integer subsequence fuzzy matcher (Unicode codepoint safe; ASCII case-folded).
/// Returns `Some(score)` when every character of `query` appears in order in `target`, else `None`.
pub fn fuzzy_match_score(query : String, target : String) -> Int32? {
  let q_raw = string_to_codepoints(query)
  if q_raw.is_empty() {
    return Some(0)
  }
  let q_folded : Array[Int32] = Array(capacity=q_raw.length())
  for cp in q_raw {
    q_folded.push(fold_ascii_cp(cp))
  }
  fuzzy_match_codepoints(q_raw, q_folded, target)
}

///|
/// Filter and deterministically rank `items` against `committed_query`
/// (tie-break: higher score -> shorter title -> lower original index).
pub fn filter_commands(
  items : Array[CommandItem],
  committed_query : String,
) -> Array[CommandMatch] {
  let q_trim = trim_ascii_spaces(committed_query)
  if q_trim.length() == 0 {
    let out : Array[CommandMatch] = Array(capacity=items.length())
    for i = 0; i < items.length(); i = i + 1 {
      out.push({ index: i, id: items[i].id, score: 0, })
    }
    return out
  }
  let q_raw = string_to_codepoints(q_trim)
  let q_folded : Array[Int32] = Array(capacity=q_raw.length())
  for cp in q_raw {
    q_folded.push(fold_ascii_cp(cp))
  }
  let out : Array[CommandMatch] = []
  for i = 0; i < items.length(); i = i + 1 {
    let it = items[i]
    let title_score = fuzzy_match_codepoints(q_raw, q_folded, it.title)
    let sub_score = if it.subtitle.length() > 0 {
      fuzzy_match_codepoints(q_raw, q_folded, it.subtitle)
    } else {
      None
    }
    let best : Int32? = match (title_score, sub_score) {
      (Some(ts), Some(ss)) => {
        let boosted_t = ts + 20
        Some(if boosted_t >= ss { boosted_t } else { ss })
      }
      (Some(ts), None) => Some(ts + 20)
      (None, Some(ss)) => Some(ss)
      (None, None) => None
    }
    if best is Some(sc) {
      out.push({ index: i, id: it.id, score: sc, })
    }
  }
  out.sort_by(fn(a, b) {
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
  out
}

///|
/// Deterministic virtual-list key scoped to `(palette_id, committed_query)` so changing the
/// committed query resets scroll to 0 via clean remount without calling `request_scroll` (H4).
pub fn palette_list_key(
  palette_id : UInt64,
  committed_query : String,
) -> UInt64 {
  let qh = @element.hash_key_str(committed_query)
  let mixed = ((palette_id ^ 0x50414C5F4C495354UL) * 0x100000001b3UL) ^ qh
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
/// Pure-value Command Palette model (`#derive(Eq, Debug, ToJson, FromJson)`, zero closures).
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct CommandPaletteModel {
  open : Bool
  query : EditField
  active : Int32
  bucket : Int32
}

///|
pub fn CommandPaletteModel::closed() -> CommandPaletteModel {
  { open: false, query: EditField::new(), active: -1, bucket: 0, }
}

///|
pub fn CommandPaletteModel::normalize_for_persist(
  self : CommandPaletteModel,
) -> CommandPaletteModel {
  { ..self, query: self.query.normalize_for_persist(), }
}

///|
#derive(Eq, Debug)
pub(all) enum CommandPaletteEvent {
  Open
  Close
  Edit(@engine.TextEditState)
  SetActive(Int32)
  Activate(Int32)
  ActivateId(UInt32)
  SetBucket(Int32)
  Dismiss(@element.DismissReason)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum CommandPaletteOutcome {
  Idle
  Run(UInt32)
  Closed
}

///|
pub fn command_palette_update(
  model : CommandPaletteModel,
  ev : CommandPaletteEvent,
  items : Array[CommandItem],
) -> (CommandPaletteModel, CommandPaletteOutcome) {
  match ev {
    Open => {
      let active = if items.is_empty() { -1 } else { 0 }
      ({ open: true, query: EditField::new(), active, bucket: 0, }, Idle)
    }
    Close | Dismiss(_) =>
      if model.open {
        ({ ..model, open: false, }, Closed)
      } else {
        (model, Idle)
      }
    Edit(next_state) => {
      if !model.open {
        return (model, Idle)
      }
      let next_field = EditField::from_state(next_state)
      let prev_q = model.query.committed_text()
      let next_q = next_field.committed_text()
      if next_q == prev_q {
        // Active IME composition or caret-only move: keep results, active row, and bucket stable!
        ({ ..model, query: next_field, }, Idle)
      } else {
        let matches = filter_commands(items, next_q)
        let next_active = if matches.is_empty() { -1 } else { 0 }
        (
          {
            open: model.open,
            query: next_field,
            active: next_active,
            bucket: 0,
          },
          Idle,
        )
      }
    }
    SetActive(row) => {
      if !model.open {
        return (model, Idle)
      }
      let matches = filter_commands(items, model.query.committed_text())
      let next_active = if matches.is_empty() {
        -1
      } else {
        row.clamp(min=0, max=matches.length() - 1)
      }
      ({ ..model, active: next_active, }, Idle)
    }
    SetBucket(b) => {
      if !model.open {
        return (model, Idle)
      }
      ({ ..model, bucket: if b > 0 { b } else { 0 }, }, Idle)
    }
    Activate(row) => {
      if !model.open {
        return (model, Idle)
      }
      let matches = filter_commands(items, model.query.committed_text())
      if row >= 0 && row < matches.length() {
        ({ ..model, open: false, }, Run(matches[row].id))
      } else {
        (model, Idle)
      }
    }
    ActivateId(cmd_id) => {
      if !model.open {
        return (model, Idle)
      }
      let matches = filter_commands(items, model.query.committed_text())
      for m in matches {
        if m.id == cmd_id {
          return ({ ..model, open: false, }, Run(cmd_id))
        }
      }
      (model, Idle)
    }
  }
}

///|
/// Render the Command Palette as an optional modal `OverlayEntry` for `element::layer_stack`.
/// - Search input is the first focusable node inside the modal (auto-focused on Open) and owns
///   L1a `active_descendant` (`Up/Down/Ctrl+N/P/PageUp/PageDown/Return`).
/// - Results always use `@element.virtual_list` with `overscan = n` when `n <= 200` (eager)
///   and `overscan = 8` when `n > 200` (virtualized), avoiding remounts across 200/201 (D1).
pub fn[Msg] command_palette_view(
  model : CommandPaletteModel,
  lift : (CommandPaletteEvent) -> Msg,
  theme : Theme,
  palette_id : UInt64,
  items : Array[CommandItem],
  width_pt~ : Float = 460.0,
  list_h_pt~ : Double = 240.0,
  placeholder_header~ : String = "Command Palette",
) -> @element.OverlayEntry[Msg]? {
  if !model.open {
    return None
  }
  let committed_q = model.query.committed_text()
  let matches = filter_commands(items, committed_q)
  let total = matches.length()
  let eff_active = if total == 0 {
    -1
  } else if model.active < 0 {
    -1
  } else if model.active >= total {
    total - 1
  } else {
    model.active
  }
  let list_key = palette_list_key(palette_id, committed_q)
  let overscan = if total <= 200 { total } else { 8 }
  let inner_w = if width_pt > 26.0 { width_pt - 26.0 } else { 100.0 }
  let row_h_f = Float::from_double(theme.row_h_pt)

  let search_input = @element.text_input(
      model.query.edit,
      fn(es) { lift(Edit(es)) },
      size_pt=theme.font_size_pt,
      color=theme.text_primary,
      multiline=false,
      overlay_style=theme.overlay_style,
    )
    .key(palette_id ^ 0x50414C5F494E5055UL)
    .w_pt(inner_w)
    .h_pt(36.0)
    .flex_shrink(0.0)
    .padding(theme.padding_pt)
    .radius(theme.radius_pt)
    .bg(theme.bg_input)
    .border(1.0, theme.border)
    .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
    .active_descendant(
      list_key,
      total,
      eff_active,
      theme.row_h_pt,
      fn(r) { lift(SetActive(r)) },
      on_activate=fn(r) { lift(Activate(r)) },
    )

  let vl = @element.virtual_list(
      list_key,
      total,
      theme.row_h_pt,
      list_h_pt,
      model.bucket,
      fn(b) { lift(SetBucket(b)) },
      fn(row) {
        let m = matches[row]
        let it = items[m.index]
        let is_active = row == eff_active
        let row_bg = if is_active {
          theme.bg_selected
        } else {
          theme.bg_elevated
        }
        let sub_fg = if is_active {
          theme.text_primary
        } else {
          theme.text_muted
        }
        let row_kids : Array[@element.Element[Msg]] = [
          @element.text(
            it.title,
            size_pt=theme.font_size_pt,
            color=theme.text_primary,
            wrap=false,
          )
          .flex_grow(1.0)
          .overflow(Clip),
        ]
        if it.shortcut_label.length() > 0 {
          row_kids.push(
            @element.text(
              it.shortcut_label,
              size_pt=theme.label_size_pt,
              color=sub_fg,
              wrap=false,
            ).flex_shrink(0.0),
          )
        }
        let mut r = @element.div()
          .row()
          .w_pt(inner_w)
          .h_pt(row_h_f)
          .padding(6.0)
          .gap(8.0)
          .align_items(Center)
          .radius(4.0)
          .bg(row_bg)
          .on_click(lift(ActivateId(it.id)))
          .children(row_kids)
        if !is_active {
          r = r.hover_bg(theme.bg_hover)
        }
        r
      },
      overscan~,
      active_row=eff_active,
    )
    .w_pt(inner_w)
    .focusable(enabled=false)

  let header_text = if total == 0 {
    "\{placeholder_header} · 0 results"
  } else {
    "\{placeholder_header} · \{total} results"
  }
  let body_h : Float = (18.0 : Float) +
    36.0 +
    Float::from_double(list_h_pt) +
    16.0 +
    26.0
  let panel = @element.div()
    .key(palette_id ^ 0x50414C5F424F4459UL)
    .ax(role=Dialog, label=placeholder_header)
    .col()
    .w_pt(width_pt)
    .h_pt(body_h)
    .padding(12.0)
    .gap(8.0)
    .radius(theme.radius_pt)
    .bg(theme.bg_elevated)
    .border(1.0, theme.border)
    .overflow(Clip)
    .child(
      @element.text(
        header_text,
        size_pt=theme.label_size_pt,
        color=theme.text_muted,
        wrap=false,
      )
      .h_pt(18.0)
      .flex_shrink(0.0)
      .overflow(Clip),
    )
    .child(search_input)
    .child(vl)

  Some(
    @element.overlay_entry(
      palette_id,
      panel,
      modal=true,
      topmost=true,
      dismiss_on_outside=true,
      autofocus=true,
      restore_focus=true,
      placement=Center,
      margin_pt=12.0,
      on_dismiss=fn(r) { lift(Dismiss(r)) },
    ),
  )
}
