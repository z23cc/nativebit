///|
struct Syntax {
  ui : Ui
  lang : @grammars.Language
}

///|
pub fn Ui::syntax(self : Ui, lang : @grammars.Language) -> Syntax {
  { ui: self, lang, }
}

///|
pub fn Syntax::install(self : Syntax, editor : CodeEditor) -> Unit {
  let mut scanner = self.lang.scanner()
  let mut dark = false
  editor.set_syntax(
    (s, state) => {
      let (tokens, next) = scanner.line(s, state)
      (token_runs(tokens, dark), next)
    },
    comment=self.lang.comment,
    pairs="()[]{}",
    indent=line => {
      if line.trim_end().has_suffix("{") ||
        (self.lang.name == "python" && line.trim_end().has_suffix(":")) {
        "  "
      } else {
        ""
      }
    },
  )
  editor.rules.unwrap().refresh = rows => {
    let tone = self.ui.palette.get().bg_input.r() < 128
    let reset = tone != dark || scanner.states() > rows * 2 + 256
    if reset {
      dark = tone
      scanner = self.lang.scanner()
    }
    reset
  }
}

///|
pub fn Syntax::markdown(
  self : Syntax,
) -> (@markdown.CodeBlock, Palette) -> Array[@engine.TextRun] {
  (block, p) => {
    let scanner = self.lang.scanner(path=block.language)
    let spans = []
    let mut state = 0
    let mut at = 0
    for line in block.code.split("\n") {
      let (tokens, next) = scanner.line(line, state)
      for run in token_runs(tokens, p.bg_input.r() < 128) {
        spans.push(run.with_range(run.start + at, run.end + at))
      }
      state = next
      at += line.length() + 1
    }
    spans
  }
}

///|
priv struct LineStates {
  scan : @grammars.Scanner
  lines : Iter[StringView]
  states : Array[Int32]
}

///|
priv struct DiffSyntax {
  input : DiffInput
  files : Map[(String, Bool, Int32), LineStates]
}

///|
impl Eq for DiffSyntax with fn equal(a, b) {
  physical_equal(a, b)
}

///|
/// Pass the same source as diff_view. Each source revision owns both the
/// state numbers and their scanners. Rows beyond this frame's budget wait.
pub fn Syntax::diff(
  self : Syntax,
  sc : @signal.Scope,
  source : () -> DiffInput,
) -> (DiffLine) -> Array[@engine.TextRun] {
  let cache = sc.memo(() => DiffSyntax::{ input: source(), files: Map([]), })
  let tick = sc.signal(0)
  let mut budget = 0
  let timer = self.ui.driver.timer(sc, () => {
    budget = 16384
    tick.update(i => i + 1)
  })
  let mut frame = -1
  line => {
    let doc = cache.get()
    let old = line.side is Before
    let row = line.number - 1
    let mut start = 0
    let mut parts : Array[Array[String]] = []
    if doc.input is Patch(files) {
      for f in files {
        if line.path != (if old { f.old_path } else { f.new_path }) {
          continue
        }
        let mut end = 0
        for h in f.hunks {
          let at = if old { h.old_start } else { h.new_start }
          if at > row && at != end {
            break
          }
          if at != end {
            start = at
            parts = []
          }
          let lines = if old { h.old } else { h.new }
          parts.push(lines)
          end = at + lines.length()
        }
        break
      }
    }
    let file = doc.files.get_or_init((line.path, old, start), () => {
      let lines = match doc.input {
        Texts(a, b) => (if old { a } else { b }).split("\n")
        Patch(_) =>
          parts
          .iter()
          .flat_map(xs => xs.iter())
          .map(s => s[:].trim_end(chars="\n"))
      }
      LineStates::{
        lines,
        scan: self.lang.scanner(path=line.path),
        states: [0],
      }
    })
    let index = row - start
    if index < 0 {
      return []
    }
    let current = self.ui.driver.accepted_frames()
    if frame != current {
      frame = current
      budget = 16384
    }
    while file.states.length() <= index {
      if budget <= 0 {
        tick.get() |> ignore
        if !timer.is_pending() {
          timer.start(1)
        }
        return []
      }
      guard file.lines.next() is Some(s) else { return [] }
      budget -= s.length() + 32
      file.states.push(file.scan.line(s, file.states.last().unwrap()).1)
    }
    token_runs(
      file.scan.line(line.text[:], file.states[index]).0,
      self.ui.palette.get().bg_input.r() < 128,
    )
  }
}
