///|
/// The text of a block as a view draws it: an atom in it shows its label, so offsets differ from
/// those in the document.
pub struct Shown {
  text : String
  /// Together they cover the text.
  runs : ReadOnlyArray[ShownRun]
}

///|
pub struct ShownRun {
  /// In the drawn text.
  start : Int32
  end : Int32
  style : Style
  atom : Atom?
  /// Where it starts in the document.
  priv source : Int32
}

///|
/// The text of a block to draw. `None` for a block that is an atom. A picture in the text shows
/// what stands for it, or U+FFFC when nothing does.
pub fn Editor::shown(self : Editor, id : UInt64) -> Shown? {
  guard self.blocks.find(id) is Some(i) &&
    self.blocks.list[i].body.inlines() is Some(text) else {
    return None
  }
  let out = StringBuilder()
  let runs = []
  let mut at = 0
  for run in text.runs {
    let part = match run.atom {
      Some(atom) => {
        let label = atom.label()
        if label.is_empty() {
          "\u{FFFC}"
        } else {
          label
        }
      }
      None => text.text[run.start:run.end].to_owned()
    }
    let start = at
    at += part.length()
    out.write_string(part)
    runs.push({
      start,
      end: at,
      style: run.style,
      atom: run.atom,
      source: run.start,
    })
  }
  Some({ text: out.to_string(), runs: ReadOnlyArray::from_array(runs), })
}

///|
/// Where an offset of the document is in the drawn text.
pub fn Shown::from_source(self : Shown, offset : Int32) -> Int32 {
  for run in self.runs {
    let length = match run.atom {
      Some(_) => 1
      None => run.end - run.start
    }
    if offset <= run.source {
      return run.start
    }
    if offset < run.source + length {
      return run.start + offset - run.source
    }
  }
  self.text.length()
}

///|
/// The offset of the document for one of the drawn text. In a label it is the nearer end of the
/// atom.
pub fn Shown::to_source(self : Shown, offset : Int32) -> Int32 {
  let mut end = 0
  for run in self.runs {
    let into = offset - run.start
    end = match run.atom {
      Some(_) => {
        if offset < run.end {
          return run.source +
            (if into * 2 > run.end - run.start { 1 } else { 0 })
        }
        run.source + 1
      }
      None => {
        if offset < run.end {
          return run.source + into.max(0)
        }
        run.source + run.end - run.start
      }
    }
  }
  end
}
