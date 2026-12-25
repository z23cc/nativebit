///|
#derive(Eq, Debug)
pub(all) enum DiagnosticSeverity {
  Error
  Warning
  Info
}

///|
/// A message on a nonempty half-open UTF-16 range of the request's source.
#derive(Eq, Debug)
pub(all) struct EditorDiagnostic {
  start : Int32
  end : Int32
  severity : DiagnosticSeverity
  message : String
}

///|
/// One-shot token for a document-wide scan, independent of caret movement.
pub struct DiagnosticRequest {
  source : String
}

///|
priv enum DiagnosticState {
  NoDiagnostics
  Checking(DiagnosticRequest)
  Checked(String, Array[EditorDiagnostic])
  Tracked
}

///|
/// Supersede the previous scan. The provider can compute off the UI thread.
pub fn EditorAssist::request_diagnostics(
  self : EditorAssist,
) -> DiagnosticRequest? {
  guard !self.scope.is_disposed() && !self.editor.is_composing() else {
    return None
  }
  let request : DiagnosticRequest = { source: self.editor.text(), }
  self.diagnostics.set(Checking(request))
  Some(request)
}

///|
/// Accept one batch for the current source. Invalid UTF-16 ranges reject the
/// entire batch. Equal starts are ordered by increasing end.
pub fn EditorAssist::publish_diagnostics(
  self : EditorAssist,
  request : DiagnosticRequest,
  items : Array[EditorDiagnostic],
) -> Bool {
  guard !self.scope.is_disposed() &&
    !self.editor.is_composing() &&
    self.diagnostics.peek() is Checking(current) &&
    physical_equal(request, current) &&
    request.source == self.editor.text() else {
    return false
  }
  for issue in items {
    guard issue.start < issue.end &&
      request.source.get_view(start=issue.start, end=issue.end) is Some(_) else {
      self.diagnostics.set(NoDiagnostics)
      return false
    }
  }
  let sorted = items.copy()
  sorted.sort_by((a, b) => {
    if a.start == b.start {
      a.end.compare(b.end)
    } else {
      a.start.compare(b.start)
    }
  })
  self.diagnostics.set(Checked(request.source, sorted))
  true
}

///|
fn EditorAssist::issues(self : EditorAssist) -> Array[EditorDiagnostic] {
  guard !self.scope.is_disposed() else { return [] }
  self.revision.get() |> ignore
  guard !self.editor.is_composing() else { return [] }
  match self.diagnostics.get() {
    Tracked => {
      self.sync()
      self.marks
    }
    Checked(source, issues) if source == self.editor.text() => issues
    _ => []
  }
}

///|
/// A snapshot of the current diagnostics in document order.
pub fn EditorAssist::diagnostics(
  self : EditorAssist,
) -> Array[EditorDiagnostic] {
  self.issues().copy()
}

///|
/// Prefer an exact selection from a jump, whose focus is the exclusive end.
pub fn EditorAssist::diagnostic_at_caret(
  self : EditorAssist,
) -> EditorDiagnostic? {
  let issues = self.issues()
  let (start, end) = self.editor.selection_range()
  let caret = self.editor.doc.state().focus
  let mut hit = None
  for item in issues {
    if item.start == start && item.end == end {
      return Some(item)
    }
    if hit is None && item.start <= caret && caret < item.end {
      hit = Some(item)
    }
  }
  hit
}

///|
fn EditorAssist::jump_diagnostic(self : EditorAssist, forward : Bool) -> Bool {
  let items = self.issues()
  guard !items.is_empty() else { return false }
  let (start, end) = self.editor.selection_range()
  let mut index = 0
  while index < items.length() {
    let item = items[index]
    if item.start > start ||
      (item.start == start && (item.end > end || (!forward && item.end == end))) {
      break
    }
    index += 1
  }
  let n = items.length()
  let item = items[if forward { index % n } else { (index + n - 1) % n }]
  self.editor.select_range(item.start, item.end)
}

///|
/// Select and reveal the next diagnostic, wrapping at the end.
pub fn EditorAssist::next_diagnostic(self : EditorAssist) -> Bool {
  self.jump_diagnostic(true)
}

///|
/// Select and reveal the previous diagnostic, wrapping at the start.
pub fn EditorAssist::previous_diagnostic(self : EditorAssist) -> Bool {
  self.jump_diagnostic(false)
}

///|
/// Overlay diagnostics on sorted disjoint syntax/search spans. Earlier
/// diagnostics take precedence in overlaps. The input is never modified. The colours suit a dark
/// field. With `paper`, the colour of the field, they can be read on it, see `display_spans`.
pub fn EditorAssist::decorate(
  self : EditorAssist,
  spans : Array[@engine.TextRun],
  paper? : @nb.Color,
) -> Array[@engine.TextRun] {
  let issues = self.issues()
  guard !issues.is_empty() else { return spans }
  let result : Array[@engine.TextRun] = []
  let mut index = 0
  let mut covered = 0
  for item in issues {
    if item.end <= covered {
      continue
    }
    while index < spans.length() && spans[index].start < item.start {
      let span = spans[index]
      let start = span.start.max(covered)
      let end = span.end.min(item.start)
      if start < end {
        result.push(span.with_range(start, end))
      }
      if span.end > item.start {
        break
      }
      index += 1
    }
    let color = match item.severity {
      Error => @nb.Color::rgb(255, 125, 125)
      Warning => @nb.Color::rgb(255, 200, 96)
      Info => @nb.Color::rgb(124, 193, 255)
    }
    let color = paper.map_or(color, bg => readable(color, bg))
    result.push(
      @engine.TextRun::colored(item.start.max(covered), item.end, color),
    )
    covered = item.end
  }
  for i in index..<spans.length() {
    let span = spans[i]
    if span.end > covered {
      result.push(span.with_range(span.start.max(covered), span.end))
    }
  }
  result
}
