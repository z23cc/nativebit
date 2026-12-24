///|
priv struct InlineHooks {
  style : (Ui, @engine.TextStyle) -> @engine.TextStyle
  keys : (Array[(UInt32, () -> Unit)]) -> Unit
  command : (UInt32) -> Bool
  mount : (Ui, @signal.Scope, @signal.NodeHandle) -> Unit
}

///|
/// A collapsed selection in committed source. Reply once on the editor's loop.
/// A reply after another request, a move, composition or an edit is ignored.
pub struct InlineRequest {
  source : String
  caret : Int32
  revision : Int32
  reply : (String) -> Bool
}

///|
priv struct Ghost {
  text : String
  at : Int32
  revision : Int32
  source : String
}

///|
/// Enable before mounting the editor. Hints are (UTF-16 position, label) pairs.
/// At one position the caret sits before ghost text and after all hints.
/// Tab accepts, Alt+Right takes one word, Escape dismisses.
pub fn EditorAssist::inline_help(
  self : EditorAssist,
  hints~ : () -> Array[(Int32, String)] = () => [],
  suggest? : (InlineRequest) -> Unit,
) -> Unit {
  let ed = self.editor
  let sc = self.scope
  ed.driver.enable_virtual_text()
  let pending : @signal.Signal[Ghost?] = sc.signal(None)
  let current = () => {
    guard pending.get() is Some(g) &&
      g.revision == ed.history_rev.get() &&
      !ed.is_composing() &&
      ed.selections() == [(g.at, g.at)] &&
      ed.text() == g.source else {
      return None
    }
    Some(g)
  }
  if suggest is Some(ask) {
    sc.effect(() => {
      let rev = ed.history_rev.get()
      let ranges = ed.selections()
      guard !ed.is_composing() else { return }
      let (at, end) = ranges[0]
      if sc.graph().untrack(current) is Some(_) {
        return
      }
      pending.set(None)
      guard ranges.length() == 1 && at == end else { return }
      let source = ed.text()
      let token = self.revision.peek()
      let mut answered = false
      sc
      .graph()
      .untrack(() => {
        ask({
          source,
          caret: at,
          revision: rev,
          reply: text => {
            guard !answered &&
              !sc.is_disposed() &&
              self.revision.peek() == token &&
              ed.history_rev.peek() == rev &&
              !ed.is_composing() else {
              return false
            }
            answered = true
            guard !text.is_empty() else { return false }
            pending.set(Some({ text, at, revision: rev, source, }))
            true
          },
        })
      })
    })
  }
  let accept = (word : Bool) => {
    guard current() is Some(g) else { return false }
    let n = if word {
      @engine.next_word_boundary(g.text, 0)
    } else {
      g.text.length()
    }
    guard n > 0 && ed.replace_selections(g.text[:n].to_owned()) else {
      return false
    }
    pending.set(
      if n == g.text.length() {
        None
      } else {
        Some({
          text: g.text[n:].to_owned(),
          at: g.at + n,
          revision: ed.history_rev.peek(),
          source: ed.text(),
        })
      },
    )
    true
  }
  self.inline_help = Some({
    style: (ui, style) => {
      ed.doc.display() |> ignore
      guard !ed.is_composing() else { return style }
      let color = ui.palette.get().text_muted
      let pieces : Array[@engine.VirtualText] = hints().map(p => {
        at: p.0,
        text: p.1,
        color,
        ghost: false,
      })
      if current() is Some(g) {
        let n = g.text.find("\n").unwrap_or(g.text.length())
        pieces.push({
          at: g.at,
          text: g.text[:n].to_owned(),
          color,
          ghost: true,
        })
      }
      style.with_virtual_text(pieces)
    },
    keys: keys => {
      if current() is Some(_) {
        keys.push(
          (@engine.chord_key(0U, @engine.vk_escape), () => pending.set(None)),
        )
        keys.push(
          (
            @engine.chord_key(@engine.mod_alt, @engine.vk_right),
            () => accept(true) |> ignore,
          ),
        )
      }
    },
    command: sel => sel == @engine.sel_insert_tab && accept(false),
    mount: (ui, scope, root) => {
      let status = ui.add_box(
        scope,
        root,
        0UL,
        layout=@engine.LayoutStyle::default().with_w(Pt(1)).with_h(Pt(1)),
      )
      ui.driver.set_ax_role(status, Some(Status)) |> ignore
      ui.bind_ax_label(scope, status, () => {
        match pending.get() {
          Some(g) => ui.word(Suggestions, "Suggestions") + " " + g.text
          None => ""
        }
      })
      let mut remove = () => ()
      scope.effect(() => {
        let ghost = current()
        scope
        .graph()
        .untrack(() => {
          remove()
          remove = () => ()
          guard ghost is Some(g) && g.text.find("\n") is Some(i) else { return }
          let tail = g.text[i + 1:].to_owned()
          let line = g.source[:g.at].split("\n").count() - 1
          remove = self.block(
            line,
            Float::from_int(tail.split("\n").count()) * 20,
            (child, row) => {
              let label = ui.text(
                child,
                row,
                () => tail,
                size=14,
                color=p => p.text_muted,
                wrap=false,
                format=@engine.TextStyle::default().with_family(Mono).format,
              )
              ui.driver.set_ax_hidden(label, true) |> ignore
            },
          )
        })
      })
      scope.on_cleanup(() => remove())
    },
  })
}
