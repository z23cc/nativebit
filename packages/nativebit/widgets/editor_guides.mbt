///|
#derive(Eq, Debug)
pub(all) enum VisibleBlanks {
  Hidden
  Selection
  All
}

///|
#derive(Eq, Debug)
pub(all) enum LineChangeKind {
  Added
  Modified
  Removed
}

///|
#derive(Eq, Debug)
pub(all) struct EditorChange {
  kind : LineChangeKind
  start_line : Int32
  end_line : Int32
}

///|
#derive(Eq, Debug)
pub(all) enum EditorChanges {
  NoChanges
  BaseText(String)
  LineRanges(Array[EditorChange])
}

///|
priv struct EditorGuides {
  assist : EditorAssist
  cfg : (() -> VisibleBlanks, () -> Bool, () -> Int32, () -> Array[Int32])
  fmap : () -> (FoldMap, Bool)
  guides : @signal.Memo[Array[(Int32, Int32)]]
  changes : () -> Array[EditorChange]
  pitch : @signal.Signal[FixedArray[Float]]
}

///|
fn FoldMap::indent_guides(
  self : FoldMap,
  caret : Int32,
  tab_stops : Int32,
) -> Array[(Int32, Int32)] {
  let tab = tab_stops.clamp(min=1, max=16)
  let (n, vn) = (self.starts.length(), self.rows.length())
  guard n > 0 && vn > 0 else { return [] }
  let (lvls, kind) = (FixedArray::make(n, 0), FixedArray::make(n, -1))
  let prev = FixedArray::make(n, 0)
  let mut cur = 0
  let mut ck = 0
  for i in 0..<n {
    let mut col = 0
    for c in self.line_text(i) {
      if c != ' ' && c != '\t' {
        kind[i] = if c is ('}' | ')' | ']') { 1 } else { 0 }
        break
      }
      col = if c == '\t' { (col / tab + 1) * tab } else { col + 1 }
    }
    lvls[i] = (col + tab - 1) / tab
    cur = if kind[i] >= 0 { lvls[i] } else { cur }
    prev[i] = cur
  }
  cur = 0
  for i = n - 1; i >= 0; i = i - 1 {
    if kind[i] >= 0 {
      cur = lvls[i]
      ck = kind[i]
    } else {
      let step = (cur + 1).min(prev[i])
      lvls[i] = lvls[i].max(if cur >= prev[i] || ck == 0 { cur } else { step })
    }
  }
  let cs = self.line_of(caret.clamp(min=0, max=self.source.length()))
  let cr = last_before(vn, r => self.rows[r] <= cs).max(0)
  let v = (r : Int32) => lvls[self.rows[r]]
  let (src, h) = (self.rows[cr], v(cr))
  let open = kind[src] >= 0 && cr + 1 < vn && v(cr + 1) > h
  let shut = kind[src] == 1 && cr > 0 && v(cr - 1) > h
  let d = if open { 1 } else if shut { -1 } else { 0 }
  let act = if d != 0 { h } else { h - 1 }
  let mut lo = cr + d
  let mut hi = lo
  while act >= 0 && lo > 0 && v(lo - 1) > act {
    lo -= 1
  }
  while act >= 0 && hi + 1 < vn && v(hi + 1) > act {
    hi += 1
  }
  let at = (r : Int32) => if act >= 0 && r >= lo && r <= hi { act } else { -1 }
  Array::makei(vn, r => (v(r), at(r)))
}

///|
pub fn EditorAssist::guides(
  self : EditorAssist,
  blanks~ : () -> VisibleBlanks = () => Hidden,
  indent_guides~ : () -> Bool = () => false,
  tab_stops~ : () -> Int32 = () => 4,
  rulers~ : () -> Array[Int32] = () => [],
  changes~ : () -> EditorChanges = () => NoChanges,
) -> Unit {
  let (sc, ed) = (self.scope, self.editor)
  let mut cached_map = ("", FoldMap::new(""), false)
  let fmap = () => {
    let s = ed.source.get()
    if s != cached_map.0 {
      cached_map = (s, FoldMap::new(s), s.contains("\t\t"))
    }
    (cached_map.1, cached_map.2)
  }
  let guides = sc.memo(() => {
    ed.doc.display() |> ignore
    guard indent_guides() && !ed.doc.is_composing() else { return [] }
    fmap().0.indent_guides(ed.doc.state().focus, tab_stops())
  })
  let clamp = (xs : Array[EditorChange], n : Int32) => {
    xs.filter_map(c => {
      let r = c.kind is Removed
      let a = c.start_line.clamp(min=0, max=if r { n } else { n - 1 })
      let b = if r { a } else { c.end_line.clamp(min=0, max=n) }
      guard r || a < b else { return None }
      Some({ kind: c.kind, start_line: a, end_line: b, })
    })
  }
  let diff_of = (base : String, text : String) => {
    let out : Array[EditorChange] = []
    for h in @diff.compare(base, text).hunks {
      let (oa, ob, na, nb) = (h.old_start, h.old_end, h.new_start, h.new_end)
      let k0 : LineChangeKind = if nb == na { Removed } else { Modified }
      let kind : LineChangeKind = if ob == oa { Added } else { k0 }
      out.push({ kind, start_line: na, end_line: nb, })
    }
    out
  }
  let live = sc.signal(([] : Array[EditorChange]))
  let mut job = ("", "")
  let mut prev : String? = None
  let run_d = () => if !sc.is_disposed() { live.set(diff_of(job.0, job.1)) }
  let timer = ed.driver.timer(sc, run_d)
  sc.effect(() => {
    let (text, n) = (ed.source.get(), fmap().0.starts.length().max(1))
    let mode = changes()
    guard mode is BaseText(base) else {
      timer.stop()
      prev = None
      live.set(if mode is LineRanges(xs) { clamp(xs, n) } else { [] })
      return
    }
    let len = base.length() + text.length()
    if (prev != Some(base) && len <= 32768) || len <= 4096 {
      timer.stop()
      live.set(diff_of(base, text))
    } else {
      live.set(if prev != Some(base) { [] } else { clamp(live.peek(), n) })
      job = (base, text)
      timer.start(140)
    }
    prev = Some(base)
  })
  let cfg = (blanks, indent_guides, tab_stops, rulers)
  let chg = () => live.get()
  let pitch : @signal.Signal[FixedArray[Float]] = sc.signal([])
  self.guides = Some({ assist: self, cfg, fmap, guides, changes: chg, pitch, })
}

///|
fn EditorGuides::bind_fold(
  self : EditorGuides,
  ctx : (Ui, @signal.Scope, FoldMap, @signal.Signal[Int32]),
) -> (@signal.NodeHandle, Int32) -> Unit {
  let (ui, sc, map, rev) = ctx
  let rows = sc.memo(() => {
    rev.get() |> ignore
    guard (self.cfg.1)() else { return [] }
    map.indent_guides(self.assist.editor.doc.state().focus, (self.cfg.2)())
  })
  (row, i) => {
    let _ = ui.driver.bind_strokes(row, () => {
      guard rows.get().get(i) is Some((n, act)) && n > 0 else { return [] }
      let (p, h) = (ui.palette.get(), ui.metrics.get().row_h_pt)
      let ac = readable(mix_code(p.border, p.text_primary, 65), p.bg_elevated)
      Array::makei(n, l => {
        let x = 52.0 + l.to_double() * 24.0
        let (w, c) = if l == act { (1.4, ac) } else { (1.0, p.border) }
        @engine.Stroke::line(x, 0.0, x, h, width=w, color=c)
      })
    })
  }
}

///|
fn EditorGuides::spacing(
  self : EditorGuides,
  runs : Array[@engine.TextRun],
) -> Array[@engine.TextRun] {
  let (ed, pt) = (self.assist.editor, self.pitch.get())
  guard !ed.doc.is_composing() && pt.length() == 5 && pt[0] > 0.0 else {
    return runs
  }
  let (text, tab) = (ed.source.get(), (self.cfg.2)().clamp(min=1, max=16))
  let out : Array[@engine.TextRun] = []
  let mut col = 0
  let mut i = 0
  let mut ci = 0
  for c in text {
    let n = c.to_int()
    let s = if n > 0xffff { 2 } else { 1 }
    if n == 10 {
      col = 0
    } else if n == 9 || n == 32 || n >= 0x2e80 {
      let w = if n == 9 { tab - col % tab } else if n == 32 { 1 } else { 2 }
      let bi = if n == 9 { 4 } else if n == 32 { 1 } else { 1 + s }
      let d = Float::from_int(w) * pt[0] - pt[bi]
      let ok = n < 128 || @graphemes.next_boundary(text, i) <= i + s
      if d.abs() > 0.01 && col < 8192 && ok {
        while ci < runs.length() && runs[ci].end <= i {
          ci += 1
        }
        let r = runs.get(ci).filter(r => r.start <= i && i + s <= r.end)
        let ink = r.bind(x => x.color())
        out.push(@engine.TextRun::new(i, i + s, color?=ink, letter_spacing=d))
      }
      col += w
    } else if n != 13 {
      col += 1
    }
    i += s
  }
  overlay_spans(runs, out)
}

///|
fn EditorGuides::paint(
  self : EditorGuides,
  ui : Ui,
  ids : (@engine.StableId, @engine.StableId, Float, Double),
  shaper : &@engine.TextLayoutPort,
) -> Unit {
  let (outer, field_id, font_size, measured_mono) = ids
  let (editor, scene) = (self.assist.editor, ui.scene())
  guard scene.shaped_of(field_id) is Some(shaped) &&
    scene.layout_rect(outer) is Some(rect) else {
    return
  }
  let (palette, (fold_map, nested_tabs)) = (ui.palette.get(), (self.fmap)())
  let (guides, changes) = (self.guides.get(), (self.changes)())
  let (blank_mode, rulers) = ((self.cfg.0)(), (self.cfg.3)())
  let tab_stops = (self.cfg.2)().clamp(min=1, max=16)
  let (text, line_total) = (editor.text(), fold_map.starts.length())
  let digits = Float::from_int(line_total.to_string().length())
  let pad_left = (font_size * digits + 12.0).to_double()
  let fallback_mono = (font_size * 0.6 * 1.0625).to_double()
  let mono_pt = if measured_mono > 0.0 { measured_mono } else { fallback_mono }
  let (scroll_x, scroll_y) = scene.scroll_offset_d(outer).unwrap_or((0.0, 0.0))
  let lines = @engine.editable_visual_lines(text, shaped, font_size)
  let (line_count, rect_h) = (lines.length(), rect.h.to_double())
  let (font_pt, shape_id) = (font_size.to_double(), shaped.shape_id)
  let band = (i : Int32) => @engine.visual_line_band(lines, i)
  let end_y = lines.last().map_or(0.0, _ => band(line_count - 1).1.to_double())
  let max_sy = (end_y - rect_h + 16.0).max(0.0)
  let clamped_y = if rect_h > 0.0 { scroll_y.min(max_sy) } else { scroll_y }
  let view_top = (clamped_y - 8.0).max(0.0)
  let view_h = if rect_h > 0.0 { rect_h + 16.0 } else { end_y }
  let view_bottom = view_top + view_h
  let is_above = (i : Int32) => band(i).1.to_double() < view_top
  let first_line = last_before(line_count, is_above) + 1
  let (margin_x, pitch) = (mono_pt * 4.0, self.pitch.peek())
  let view_x0 = (scroll_x - margin_x).max(0.0)
  let view_x1 = scroll_x + rect.w.to_double() + margin_x
  let space_tab = tab_stops.to_double() * mono_pt
  let raw_tab = if pitch.length() == 5 { pitch[4].to_double() } else { 0.0 }
  let shaped_tab = if raw_tab > mono_pt * 1.5 { raw_tab } else { space_tab }
  let strokes : Array[@engine.Stroke] = []
  let stroke = (a, b, x, y, width, color) => {
    @engine.Stroke::line(a, b, x, y, width~, color~)
  }
  let add_line = (a, b, x, y, w, c) => strokes.push(stroke(a, b, x, y, w, c))
  let on_input = (c : @nb.Color) => readable(c, palette.bg_input)
  let active_c = on_input(mix_code(palette.border, palette.text_primary, 65))
  let blank_color = mix_code(palette.bg_input, palette.text_muted, 72)
  let (add_c, mod_c) = (on_input(palette.success), on_input(palette.info))
  let del_c = on_input(palette.text_error)
  let sels = if blank_mode is Selection { editor.selections() } else { [] }
  let has_sel = !(blank_mode is Selection) || sels.any(r => r.0 != r.1)
  let show_blanks = !(blank_mode is Hidden) && !editor.is_composing() && has_sel
  let mut blank_budget = if show_blanks { 4096 } else { 0 }
  let paint_guides = (source_line : Int32, y0 : Double, y1 : Double) => {
    guard guides.get(source_line) is Some((levels, active)) else { return }
    let s = fold_map.line_text(source_line)
    let tabbed = s.has_prefix("\t") || (s.is_empty() && nested_tabs)
    let step = if tabbed { shaped_tab } else { space_tab }
    for level in 0..<levels {
      let guide_x = pad_left + level.to_double() * step + 0.5
      let width = if level == active { 1.4 } else { 1.0 }
      let color = if level == active { active_c } else { palette.border }
      add_line(guide_x, y0, guide_x, y1, width, color)
    }
  }
  let in_sel = i => sels.any(r => i >= r.0.min(r.1) && i < r.0.max(r.1))
  let selected = (i : Int32) => !(blank_mode is Selection) || in_sel(i)
  let paint_blanks = (li : Int32, line : @engine.ShapedLine) => {
    guard blank_budget > 0 else { return }
    let mid_y = line.baseline_y_pt.to_double() - font_pt * 0.28
    let line_end = (line.utf16_start + line.utf16_len).min(text.length())
    let caret_x = (k : Int32) => shaper.caret_x_for_utf16(shape_id, li, k)
    let dot_w = (font_pt * 0.15).max(1.6)
    let mark = (a, b) => stroke(a, mid_y, b, mid_y, dot_w, blank_color)
    let mut i = line.utf16_start
    while i < line_end && blank_budget > 0 {
      let ch = text[i].to_int()
      if ch == 0x20 && selected(i) {
        let start = i
        while i < line_end && text[i].to_int() == 0x20 && selected(i) {
          i += 1
        }
        if caret_x(start) is Some(a) && caret_x(i) is Some(b) {
          let (x0, x1, count) = (a.to_double(), b.to_double(), i - start)
          if x1 > x0 && x1 >= view_x0 && x0 <= view_x1 {
            let step = (x1 - x0) / count.to_double()
            let slot = (x : Double) => ((x - x0) / step).floor().to_int()
            let k0 = slot(view_x0).clamp(min=0, max=count - 1)
            let k1 = (slot(view_x1) + 1).clamp(min=k0 + 1, max=count)
            let vx0 = x0 + k0.to_double() * step
            let vx1 = x0 + k1.to_double() * step
            blank_budget -= 1
            if k1 - k0 >= 2 && step > dot_w + 0.4 {
              let half = (step - dot_w) * 0.5
              let run = mark(pad_left + vx0 + half, pad_left + vx1 - half)
              strokes.push(run.dashed(dot_w, step - dot_w))
            } else {
              let cx = pad_left + (vx0 + vx1) * 0.5
              strokes.push(mark(cx - 0.35, cx + 0.35).round_ends())
            }
          }
        }
      } else {
        let is_tab = ch == 0x09 && selected(i)
        if is_tab && caret_x(i) is Some(a) && caret_x(i + 1) is Some(b) {
          let (x0, x1) = (a.to_double(), b.to_double())
          if x1 - x0 > 3.4 && x1 >= view_x0 && x0 <= view_x1 {
            blank_budget -= 1
            let (tail, tip) = (pad_left + x0 + 1.2, pad_left + x1 - 1.2)
            let arrow_w = (font_pt * 0.085).max(1.1)
            let head = ((tip - tail) * 0.35).min(font_pt * 0.24).max(1.5)
            let (neck, wing) = (tip - head, head * 0.85)
            add_line(tail, mid_y, tip, mid_y, arrow_w, blank_color)
            add_line(neck, mid_y - wing, tip, mid_y, arrow_w, blank_color)
            add_line(tip, mid_y, neck, mid_y + wing, arrow_w, blank_color)
          }
        }
        i += 1
      }
    }
  }
  let bar_x = pad_left - 5.5
  let paint_changes = (source_line, first_row, last_row, y0 : Double, y1) => {
    for change in changes {
      if change.kind is Removed {
        let on_line = first_row && change.start_line == source_line
        if on_line || (last_row && change.start_line >= line_total) {
          let stem = bar_x - 1.5
          let mark_y = if on_line { y0.max(3.5) } else { y1 }
          add_line(stem, mark_y - 3.0, stem, mark_y + 3.0, 2.0, del_c)
          add_line(stem, mark_y, bar_x + 4.0, mark_y, 2.0, del_c)
        }
      } else if source_line >= change.start_line &&
        source_line < change.end_line {
        let color = if change.kind is Added { add_c } else { mod_c }
        let bar = stroke(bar_x, y0, bar_x, y1, 3.0, color)
        let dashed = change.kind is Modified
        strokes.push(if dashed { bar.dashed(3.0, 2.0) } else { bar })
      }
    }
  }
  let segments : Array[(Double, Double)] = []
  let prev_y = i => band(i).1.to_double() + lines[i].gap_after_pt.to_double()
  let prev_top = if first_line > 0 { prev_y(first_line - 1) } else { 0.0 }
  let mut seg_top = view_top.max(prev_top)
  for li in first_line..<line_count {
    let (bt, bb) = band(li)
    let (y0, y1) = (bt.to_double(), bb.to_double())
    guard y0 <= view_bottom else { break }
    let line = lines[li]
    let source_line = fold_map.line_of(line.utf16_start)
    if line.gap_after_pt > 0.0 {
      segments.push((seg_top, y1.min(view_bottom)))
      seg_top = seg_top.max(y1 + line.gap_after_pt.to_double())
    }
    paint_guides(source_line, y0, y1)
    paint_blanks(li, line)
    let first_row = li == 0 || !@engine.is_soft_wrap_boundary(lines, li - 1)
    paint_changes(source_line, first_row, li == line_count - 1, y0, y1)
  }
  segments.push((seg_top, view_bottom))
  let paint_rulers = () => {
    let border = palette.border
    for column in rulers {
      guard column is (1..<=10000) && mono_pt > 0.0 else { continue }
      let rx = pad_left + column.to_double() * mono_pt
      segments.each(s => {
        if s.1 > s.0 {
          add_line(rx, s.0, rx, s.1, 1.0, border)
        }
      })
    }
  }
  paint_rulers()
  scene.set_strokes(field_id, strokes) |> ignore
}

///|
fn EditorGuides::mount(
  self : EditorGuides,
  ui : Ui,
  sc : @signal.Scope,
  nodes : (@signal.NodeHandle, @signal.NodeHandle, @signal.NodeHandle),
  key : UInt64,
  style : () -> @engine.TextStyle,
) -> Unit {
  let (root, outer, field) = nodes
  let (ed, scene, fid) = (self.assist.editor, ui.scene(), field.id())
  let def = @engine.LayoutStyle::default()
  let obox = ui.driver.watch_layout(outer)
  if scene.children_ids(outer.id()).get(0) is Some(g) {
    sc.effect(() => {
      let st = { ..style(), color: ui.palette.get().text_muted, wrap: false, }
      let dg = (self.fmap)().0.starts.length().to_string().length()
      let gw = st.font_size_pt * Float::from_int(dg) + 12.0
      let gl = { ..def.with_w(Pt(gw)).with_h(Pt(0.0)), flex_shrink: 0.0, }
      scene.set_text_style(g, st) |> ignore
      scene.set_layout(g, gl) |> ignore
      scene.set_layout(fid, { ..def, flex_shrink: 0.0, pad_l: gw, }) |> ignore
    })
  }
  let ov = ui.surface(sc, root, key=part_key(key, 0x4F565257UL))
  let off = () => {
    let q = !ed.query().is_empty() && ed.match_count() > 0
    !q && (self.changes)().is_empty() && self.assist.issues().is_empty()
  }
  sc.effect(() => ui.driver.set_hidden(ov, off()) |> ignore)
  let abs = def.with_w(Pt(14.0)).with_absolute(right=Pt(0.0), top=Pt(0.0), z=2)
  ov.bind_layout(() => abs.with_h(Pt(obox().h)))
  let ranges = () => {
    let tf = Float::from_int((self.fmap)().0.starts.length().max(1))
    let f = (n : Int32) => Float::from_int(n) / tf
    (self.changes)().map(c => (f(c.start_line), f(c.end_line)))
  }
  let _ = ui.bind_overview_slider(sc, ov, ranges, i => {
    if !ed.is_composing() && (self.changes)().get(i) is Some(c) {
      let st = sc.graph().untrack(() => (self.fmap)().0.starts)
      let at = st[c.start_line.clamp(min=0, max=st.length() - 1)]
      ignore(
        ed.select_range(at, at) &&
        scene.is_valid(fid) &&
        ui.driver.focus_id(fid),
      )
    }
  })
  let _ = ui.driver.bind_strokes(ov, () => {
    let h = obox().h.to_double()
    guard h > 0.0 && !off() else { return [] }
    let (p, fm) = (ui.palette.get(), (self.fmap)().0)
    let (bg, tot) = (p.bg_surface, fm.starts.length().max(1).to_double())
    let sln = (a, b, x, y, w, c) => {
      @engine.Stroke::line(a, b, x, y, width=w, color=c)
    }
    let rd = (c : @nb.Color) => readable(c, bg)
    let (ac, mc, dc) = (rd(p.success), rd(p.info), rd(p.text_error))
    let out = [sln(0.5, 0.0, 0.5, h, 1.0, p.border)]
    let bar = (x : Double, a : Int32, b : Int32, c : @nb.Color, d : Double) => {
      let y0 = (a.to_double() / tot * h).clamp(min=0.0, max=(h - 4.0).max(0.0))
      let y1 = (b.to_double() / tot * h).max(y0 + 4.0).min(h)
      let s = sln(x, y0, x, y1, 3.0, c)
      out.push(if d > 0.0 { s.dashed(d, 1.5) } else { s })
    }
    for c in (self.changes)() {
      if c.kind is Removed {
        let y = (c.start_line.to_double() / tot * h).min(h - 2.0).max(0.0) + 1.0
        out.push(sln(1.5, y, 7.5, y, 2.0, dc))
      } else {
        let (col, d) = if c.kind is Added { (ac, 0.0) } else { (mc, 2.5) }
        bar(3.0, c.start_line, c.end_line, col, d)
      }
    }
    let (qc, wc) = (rd(p.warning), rd(p.accent))
    (if ed.query().is_empty() { [] } else { ed.results().get().0 }).each(h => {
      let l = fm.line_of(h.start)
      bar(7.2, l, l + 1, qc, 0.0)
    })
    self.assist
    .issues()
    .each(d => {
      let (l, cl) = (
        fm.line_of(d.start),
        if d.severity is Error {
          dc
        } else {
          wc
        },
      )
      bar(11.2, l, l + 1, cl, if d.severity is Error { 0.0 } else { 2.0 })
    })
    out
  })
  let (ug, fbox) = (sc.graph(), ui.driver.watch_layout(field))
  let mut cached : (UInt32, Float, Float)? = None
  let mut live_sh : &@engine.TextLayoutPort? = None
  let mut lsc = (0.0, 0.0)
  let sc_of = () => scene.scroll_offset_d(outer.id()).unwrap_or((0.0, 0.0))
  let draw = (sh : &@engine.TextLayoutPort) => {
    lsc = sc_of()
    let m = cached.map_or(0.0, c => c.2.to_double())
    let sz = ug.untrack(style).font_size_pt
    ug.untrack(() => self.paint(ui, (outer.id(), fid, sz, m), sh))
    false
  }
  sc.effect(() => {
    ignore((obox(), fbox()))
    ignore(live_sh.map(draw))
  })
  let clr = () => live_sh = None
  let before = (shaper : &@engine.TextLayoutPort) => {
    live_sh = Some(shaper)
    let st = ug.untrack(style)
    let (sz, ep) = (st.font_size_pt, shaper.font_epoch())
    let hit = cached is Some((a, b, _)) && a == ep && b == sz
    guard scene.is_valid(fid) && !hit else { return }
    let req = @engine.StyledText::new("0\n \n中\n🚀\n\t", st, -1.0)
    let sp = shaper.shape_styled(req)
    let w = (i : Int32) => sp.lines.get(i).map_or(0.0F, l => l.width_pt)
    let next : FixedArray[Float] = [w(0), w(1), w(2), w(3), w(4)]
    shaper.release_shape(sp.shape_id)
    cached = Some((ep, sz, next[0]))
    ignore(self.pitch.set_if_changed(next) && ug.flush() >= 0)
  }
  let need = () => scene.is_valid(fid) && sc_of() != lsc
  let fin = (sh : &@engine.TextLayoutPort) => ignore(draw(sh))
  let ext = @signal.ExtPart::new(
    before_layout=before,
    after_layout=draw,
    finish_layout=fin,
    needs_frame=need,
    on_submit=_ => clr(),
    teardown=clr,
  )
  ui.driver.surface_ext().attach(ext, owner=sc)
}
