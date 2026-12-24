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
  fmap : () -> FoldMap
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
  let mut cfm = ("", FoldMap::new(""))
  let fmap = () => {
    let s = ed.source.get()
    if s != cfm.0 {
      cfm = (s, FoldMap::new(s))
    }
    cfm.1
  }
  let guides = sc.memo(() => {
    ed.doc.display() |> ignore
    guard indent_guides() && !ed.doc.is_composing() else { return [] }
    fmap().indent_guides(ed.doc.state().focus, tab_stops())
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
    let (text, n) = (ed.source.get(), fmap().starts.length().max(1))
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
  let (ed, scene, (outer, fid, sz, m0)) = (self.assist.editor, ui.scene(), ids)
  guard scene.shaped_of(fid) is Some(sp) &&
    scene.layout_rect(outer) is Some(rect) else {
    return
  }
  let (p, fm, guides) = (ui.palette.get(), (self.fmap)(), self.guides.get())
  let (bmode, tab) = ((self.cfg.0)(), (self.cfg.2)().clamp(min=1, max=16))
  let (rulers, chgs) = ((self.cfg.3)(), (self.changes)())
  let (comp, text) = (ed.is_composing(), ed.text())
  let dg = fm.starts.length().to_string().length()
  let pad_l = (sz * Float::from_int(dg) + 12.0).to_double()
  let mono = if m0 > 0.0 { m0 } else { (sz * 0.6 * 1.0625).to_double() }
  let (sx, sy) = scene.scroll_offset_d(outer).unwrap_or((0.0, 0.0))
  let lines = @engine.editable_visual_lines(text, sp, sz)
  let band = (i : Int32) => @engine.visual_line_band(lines, i)
  let (szd, ln_n, rh) = (sz.to_double(), lines.length(), rect.h.to_double())
  let (all, sy0) = (ln_n <= 400, (sy - 8.0).max(0.0))
  let ey = if ln_n > 0 { band(ln_n - 1).1.to_double() } else { 0.0 }
  let (vtop, vbot) = if all { (0.0, ey.max(rh)) } else { (sy0, sy0 + rh) }
  let fli = last_before(ln_n, i => band(i).1.to_double() < vtop) + 1
  let strokes : Array[@engine.Stroke] = []
  let sln = (a, b, x, y, w, c) => {
    @engine.Stroke::line(a, b, x, y, width=w, color=c)
  }
  let push = (a, b, x, y, w, c) => strokes.push(sln(a, b, x, y, w, c))
  let rd = (c : @nb.Color) => readable(c, p.bg_input)
  let act_c = rd(mix_code(p.border, p.text_primary, 65))
  let bc = mix_code(p.bg_input, p.text_muted, 72)
  let (add_c, mod_c, del_c) = (rd(p.success), rd(p.info), rd(p.text_error))
  let sels = if bmode is Selection { ed.selections() } else { [] }
  let mx = mono * 4.0
  let (vx0, vx1) = ((sx - mx).max(0.0), sx + rect.w.to_double() + mx)
  let has_s = !(bmode is Selection) || sels.any(r => r.0 != r.1)
  let mut budget = if bmode is Hidden || comp || !has_s { 0 } else { 1024 }
  let (pt, t0) = (self.pitch.peek(), tab.to_double() * mono)
  let pw = if pt.length() == 5 { pt[4].to_double() } else { 0.0 }
  let ptw = if pw > mono * 1.5 { pw } else { t0 }
  let segs : Array[(Double, Double)] = []
  let mut stop = vtop
  for li in fli..<lines.length() {
    let (lt, lb) = band(li)
    let (y0, y1) = (lt.to_double(), lb.to_double())
    guard y0 <= vbot else { break }
    let ln = lines[li]
    let src = fm.line_of(ln.utf16_start)
    if ln.gap_after_pt > 0.0 {
      segs.push((stop, y1.min(vbot)))
      stop = stop.max(y1 + ln.gap_after_pt.to_double())
    }
    if guides.get(src) is Some((cnt, act)) {
      let s0 = fm.line_text(src)
      let tln = s0.has_prefix("\t") || (s0.is_empty() && text.contains("\t\t"))
      let tw = if tln { ptw } else { t0 }
      for l in 0..<cnt {
        let gx = pad_l + l.to_double() * tw + 0.5
        let (gw, gc) = if l == act { (1.4, act_c) } else { (1.0, p.border) }
        push(gx, y0, gx, y1, gw, gc)
      }
    }
    let my = (ln.baseline_y_pt - sz * 0.28).to_double()
    let end = (ln.utf16_start + ln.utf16_len).min(text.length())
    let cx = (k : Int32) => shaper.caret_x_for_utf16(sp.shape_id, li, k)
    for idx in ln.utf16_start..<(if budget > 0 { end } else { 0 }) {
      guard budget > 0 else { break }
      let cu = text[idx].to_int()
      let in_s = sels.any(r => idx >= r.0.min(r.1) && idx < r.0.max(r.1))
      let ws = (cu == 0x20 || cu == 0x09) && (!(bmode is Selection) || in_s)
      guard ws && cx(idx) is Some(a) && cx(idx + 1) is Some(b) else { continue }
      let (x0, x1) = (a.to_double(), b.to_double())
      guard x1 > x0 && x1 >= vx0 && x0 <= vx1 else { continue }
      budget -= 1
      if cu == 0x20 {
        let (cx0, dw) = (pad_l + (x0 + x1) * 0.5, (szd * 0.15).max(1.6))
        strokes.push(sln(cx0 - 0.35, my, cx0 + 0.35, my, dw, bc).round_ends())
      } else if x1 - x0 > 3.4 {
        let (ax, bx) = (pad_l + x0 + 1.2, pad_l + x1 - 1.2)
        let aw = (szd * 0.085).max(1.1)
        let hd = ((bx - ax) * 0.35).min(szd * 0.24).max(1.5)
        push(ax, my, bx, my, aw, bc)
        push(bx - hd, my - hd * 0.85, bx, my, aw, bc)
        push(bx, my, bx - hd, my + hd * 0.85, aw, bc)
      }
    }
    let frow = li == 0 || !@engine.is_soft_wrap_boundary(lines, li - 1)
    let bx = pad_l - 5.5
    for c in chgs {
      if c.kind is Removed {
        let on_row = frow && c.start_line == src
        if on_row || (li == ln_n - 1 && c.start_line >= fm.starts.length()) {
          let ym = if on_row { y0.max(3.5) } else { y1 }
          push(bx - 1.5, ym - 3.0, bx - 1.5, ym + 3.0, 2.0, del_c)
          push(bx - 1.5, ym, bx + 4.0, ym, 2.0, del_c)
        }
      } else if src >= c.start_line && src < c.end_line {
        let col = if c.kind is Added { add_c } else { mod_c }
        let s = sln(bx, y0, bx, y1, 3.0, col)
        strokes.push(if c.kind is Modified { s.dashed(3.0, 2.0) } else { s })
      }
    }
  }
  segs.push((stop, vbot))
  for col in rulers {
    guard col is (1..<=10000) && mono > 0.0 else { continue }
    let rx = pad_l + col.to_double() * mono
    segs.each(s => if s.1 > s.0 { push(rx, s.0, rx, s.1, 1.0, p.border) })
  }
  scene.set_strokes(fid, strokes) |> ignore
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
      let dg = (self.fmap)().starts.length().to_string().length()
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
    let tf = Float::from_int((self.fmap)().starts.length().max(1))
    let f = (n : Int32) => Float::from_int(n) / tf
    (self.changes)().map(c => (f(c.start_line), f(c.end_line)))
  }
  let _ = ui.bind_overview_slider(sc, ov, ranges, i => {
    if !ed.is_composing() && (self.changes)().get(i) is Some(c) {
      let st = sc.graph().untrack(() => (self.fmap)().starts)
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
    let (p, fm) = (ui.palette.get(), (self.fmap)())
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
