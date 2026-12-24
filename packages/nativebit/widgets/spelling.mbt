///|
/// Return half-open UTF-16 ranges. Complete once on the UI thread while
/// the supplied scope is alive. Empty language selects the system default.
pub(all) struct SpellPort {
  check : (@signal.Scope, String, String, (Array[(Int32, Int32)]) -> Unit) -> Unit
  suggest : (@signal.Scope, String, String, (Array[String]) -> Unit) -> Unit
  learn : (String, String) -> Unit
}

///|
priv struct SpellWork {
  port : SpellPort
  enqueue : (() -> Bool) -> Unit
  ignored : Map[String, Bool]
}

///|
/// One queue per editor, including all its visible paragraphs.
fn Ui::spell_work(self : Ui, sc : @signal.Scope, port : SpellPort) -> SpellWork {
  let pending : Array[() -> Bool] = []
  let mut next = () => ()
  let timer = self.driver.timer(sc, () => {
    guard !pending.is_empty() else { return }
    let run = pending.remove(0)
    if run() {
      pending.push(run)
    }
    guard !pending.is_empty() else { return }
    next()
  })
  next = () => timer.start(16)
  let enqueue = run => {
    pending.push(run)
    guard !timer.is_pending() else { return }
    next()
  }
  { port, enqueue, ignored: Map([]), }
}

///|
priv struct Misspelling {
  a : Int32
  b : Int32
  word : String
}

///|
fn Ui::spell_node(
  self : Ui,
  work : SpellWork,
  node : @signal.NodeHandle,
  read : () -> String,
  caret : () -> Int32,
  replace : (Int32, Int32, String) -> Unit,
) -> Bool {
  let sc = node.scope()
  let driver = self.driver
  let mut cache : Map[String, Array[(Int32, Int32)]] = Map([])
  let mut lines : Array[(Int32, String)] = []
  let mut revision = 0
  let mut text = ""
  let mut lang = ""
  let language = () => self.word(SpellingLanguage, "")
  let valid = rev => {
    !sc.is_disposed() && rev == revision && read() == text && language() == lang
  }
  let pause = driver.timer(sc, () => {
    let rev = revision
    let keep : Map[String, Array[(Int32, Int32)]] = Map([])
    let jobs = []
    let seen : Map[String, Bool] = Map([])
    let mut offset = 0
    for part in text.split("\n") {
      let p = part.to_owned()
      lines.push((offset, p))
      offset += p.length() + 1
      guard p.length() is (1..<=32768) && !seen.contains(p) else { continue }
      seen[p] = true
      if cache.get(p) is Some(found) {
        keep[p] = found
      } else {
        jobs.push(p)
      }
    }
    cache = keep
    self.scene().mark_dirty(@engine.dirty_paint)
    guard !jobs.is_empty() else { return }
    let mut i = 0
    (work.enqueue)(() => {
      guard valid(rev) else { return false }
      let p = jobs[i]
      i += 1
      (work.port.check)(sc, p, lang, ranges => {
        if valid(rev) {
          keep[p] = ranges
          self.scene().mark_dirty(@engine.dirty_paint)
        }
      })
      i < jobs.length()
    })
  })
  sc.effect(() => {
    let next = read()
    let tag = language()
    if text != next || tag != lang {
      revision += 1
      if tag != lang {
        cache = Map([])
      }
      text = next
      lang = tag
      lines = []
      pause.start(260)
      self.scene().mark_dirty(@engine.dirty_paint)
    }
  })
  let marks = () => {
    let found : Array[Misspelling] = []
    let at = caret()
    for (base, p) in lines {
      guard cache.get(p) is Some(ranges) else { continue }
      for (a, b) in ranges {
        if a < 0 ||
          b <= a ||
          b > p.length() ||
          (base + a <= at && at <= base + b) ||
          @engine.align_utf16_down(p, a) != a ||
          @engine.align_utf16_down(p, b) != b {
          continue
        }
        let word = p[a:b].to_owned()
        if !work.ignored.contains(word) {
          found.push({ a: base + a, b: base + b, word, })
        }
        if found.length() == 1024 {
          return found
        }
      }
    }
    found
  }
  driver.bind_squiggles(node, () => {
    marks().map(m => Squiggle(m.a, m.b, @nb.Color::rgb(220, 40, 40)))
  })
  let mut target : Misspelling? = None
  let choices : @signal.Signal[Array[String]] = sc.signal([])
  let mut current = 0
  self.context_menu(
    sc,
    node,
    self.next_key(),
    sc.signal(MenuModel::closed()),
    _ => {
      let items = []
      for i, s in choices.get() {
        let id = i + 3
        items.push(menu_action(id.to_uint64(), s, id.reinterpret_as_uint()))
      }
      items.push(menu_action(1UL, self.word(SpellIgnore, "Ignore"), 1U))
      items.push(menu_action(2UL, self.word(SpellLearn, "Learn"), 2U))
      items
    },
    id => {
      guard valid(current) &&
        target is Some(m) &&
        !driver.is_disabled_within(node) else {
        return
      }
      if id == 1U || id == 2U {
        work.ignored[m.word] = true
        self.scene().mark_dirty(@engine.dirty_paint)
        if id == 2U {
          (work.port.learn)(m.word, lang)
        }
      } else if choices.peek().get(id.reinterpret_as_int() - 3) is Some(s) {
        replace(m.a, m.b, s)
      }
    },
    accepts=(x, y) => {
      guard driver.text_position_at(node, x, y) is Some(pos) else {
        return false
      }
      target = marks().iter().find_first(m => m.a <= pos && pos < m.b)
      target is Some(_)
    },
    on_open=() => {
      guard target is Some(m) else { return }
      current = revision
      choices.set([])
      (work.port.suggest)(sc, m.word, lang, list => {
        if valid(current) && target is Some(t) && physical_equal(t, m) {
          choices.set(list)
        }
      })
    },
  )
}

///|
/// Attach after mounting an ordinary single- or multiline field.
pub fn Ui::spellcheck(
  self : Ui,
  node : @signal.NodeHandle,
  port : SpellPort,
) -> Bool {
  guard self.driver.spelling_field(node) is Some((buf, replace)) else {
    return false
  }
  let focus = self.driver.watch_focus(node)
  self.spell_node(
    self.spell_work(node.scope(), port),
    node,
    () => {
      let text = buf.display()
      guard !buf.is_composing() else { return "" }
      text
    },
    () => {
      let (a, b) = buf.selection()
      guard focus() && a == b else { return -1 }
      a
    },
    replace,
  )
}

///|
/// Enable before mounting the editor. Only visible prose leaves participate.
pub fn Ui::spellcheck_rich(
  self : Ui,
  sc : @signal.Scope,
  ed : RichEditor,
  port : SpellPort,
) -> Bool {
  guard ed.view is None && ed.spell is None else { return false }
  let work = self.spell_work(sc, port)
  ed.spell = Some((rows, id, node) => {
    let pos = offset => ed.source_pos({ key: id, offset, })
    self.spell_node(
      work,
      node,
      () => {
        ed.rev.get() |> ignore
        guard !ed.is_composing() && !(rows.read_only)() else { return "" }
        rows.text(id)
      },
      () => {
        let (a, b) = ed.ends()
        guard (rows.focused)() && a == b && a.text == id else { return -1 }
        ed.shown_point(a).offset
      },
      (a, b, s) => {
        ed.change(doc => {
          doc.insert(s, range=(pos(a), pos(b)), at_ms=self.driver.frame_ms())
        })
        |> ignore
      },
    )
    |> ignore
  })
  sc.on_cleanup(() => ed.spell = None)
  true
}
