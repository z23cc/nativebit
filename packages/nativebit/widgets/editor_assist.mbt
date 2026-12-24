///|
/// A one-shot completion token. The provider receives the committed source and
/// replaces the UTF-16 range [start, end), from the identifier start to the caret.
pub struct CompletionRequest {
  source : String
  start : Int32
  end : Int32
  prefix : String
  priv revision : Int32
}

///|
priv enum CompletionState {
  Closed
  Pending(CompletionRequest)
  Open(
    CompletionRequest,
    Array[String],
    Int32,
    ((EditorAssist, String) -> Bool)?,
  )
}

///|
/// Optional, scope-owned assistance for one editor. Return requests unchanged
/// when publishing async results on the editor's event loop.
struct EditorAssist {
  scope : @signal.Scope
  editor : CodeEditor
  mut columns : ColumnSelection?
  mut snippet : Snippet?
  mut inline_help : InlineHooks?
  mut guides : EditorGuides?
  blocks : @signal.Signal[Array[EditorBlock]]
  mut serial : UInt64
  mut source : String
  mut marks : Array[EditorDiagnostic]
  mut folds : Array[(Int32, Int32)]
  revision : @signal.Memo[Int32]
  scroll : @signal.Signal[Int32]
  completion : @signal.Signal[CompletionState]
  provider : ((CompletionRequest) -> Bool)?
  provider_status : (() -> String)?
  hover : ((
    Int32,
    (Int32, Int32, (@signal.Scope, @signal.NodeHandle) -> Unit) -> Unit,
  ) -> Unit)?
  definition : ((Int32) -> Unit)?
  actions : ((Int32) -> Array[MenuItem])?
  on_action : (UInt32) -> Unit
  diagnostics : @signal.Signal[DiagnosticState]
}

///|
/// Use the editor's scope or a child of it. A provider returns true when
/// it takes responsibility for publishing this request. Return false to
/// use the local suggestions immediately.
pub fn EditorAssist::new(
  scope : @signal.Scope,
  editor : CodeEditor,
  provider? : (CompletionRequest) -> Bool,
  provider_status? : () -> String,
  hover? : (
    Int32,
    (Int32, Int32, (@signal.Scope, @signal.NodeHandle) -> Unit) -> Unit,
  ) -> Unit,
  definition? : (Int32) -> Unit,
  actions? : (Int32) -> Array[MenuItem],
  on_action~ : (UInt32) -> Unit = _ => (),
) -> EditorAssist {
  // Even a caret excursion or a cancelled composition can end with identical
  // text and selection. Invalidate on the buffers' writes, including batched ones.
  let mut revision = 0
  let scroll = scope.signal(0)
  let observed = scope.memo(() => {
    scroll.get() |> ignore
    editor.doc.display() |> ignore
    editor.multi.get() |> ignore
    editor.query.display() |> ignore
    editor.replacement.display() |> ignore
    revision += 1
    revision
  })
  let assist = {
    scope,
    editor,
    source: editor.text(),
    marks: [],
    folds: [],
    revision: observed,
    scroll,
    columns: None,
    snippet: None,
    inline_help: None,
    guides: None,
    blocks: scope.signal([]),
    serial: 0UL,
    provider,
    provider_status,
    hover,
    definition,
    actions,
    on_action,
    completion: scope.signal(Closed),
    diagnostics: scope.signal(NoDiagnostics),
  }
  editor.moved = Some((edits, undo) => {
    assist.sync(next=editor.known)
    assist.sync(edits~, undo~)
  })
  scope.on_cleanup(() => editor.moved = None)
  assist
}

///|
fn EditorAssist::current_completion(self : EditorAssist) -> CompletionState {
  guard !self.scope.is_disposed() else { return Closed }
  let state = self.completion.get()
  match state {
    Closed => Closed
    Pending(req) | Open(req, _, _, _) =>
      if req.revision == self.revision.get() && !self.editor.is_composing() {
        state
      } else {
        Closed
      }
  }
}

///|
/// Request completions at a single caret, superseding any earlier request.
pub fn EditorAssist::request_completion(
  self : EditorAssist,
) -> CompletionRequest? {
  guard !self.scope.is_disposed() && !self.editor.is_composing() else {
    return None
  }
  let (caret, end) = self.editor.selection_range()
  guard caret == end && self.editor.selections().length() == 1 else {
    return None
  }
  let source = self.editor.text()
  let mut start = caret
  while start > 0 && assist_word_unit(source[start - 1]) {
    start -= 1
  }
  guard source.get_view(start~, end~) is Some(prefix) else { return None }
  let req : CompletionRequest = {
    source,
    start,
    end,
    prefix: prefix.to_owned(),
    revision: self.revision.peek(),
  }
  self.completion.set(Pending(req))
  Some(req)
}

///|
/// Check ownership before starting or continuing asynchronous provider work.
pub fn EditorAssist::completion_pending(
  self : EditorAssist,
  request : CompletionRequest,
) -> Bool {
  self.current_completion() is Pending(current) &&
  physical_equal(current, request)
}

///|
/// Publish labels once. Without a custom accept handler a label replaces the prefix.
/// A valid empty result closes the list.
pub fn EditorAssist::publish_completions(
  self : EditorAssist,
  request : CompletionRequest,
  items : Array[String],
  accept? : (EditorAssist, String) -> Bool,
) -> Bool {
  guard self.current_completion() is Pending(current) &&
    physical_equal(current, request) else {
    return false
  }
  let valid = items.filter(item => {
    !item.is_empty() && (accept is Some(_) || item != request.prefix)
  })
  self.completion.set(
    if valid.is_empty() {
      Closed
    } else {
      Open(request, valid, 0, accept)
    },
  )
  true
}

///|
/// A snapshot of the active list, in keyboard navigation order.
pub fn EditorAssist::completions(self : EditorAssist) -> Array[String] {
  guard self.current_completion() is Open(_, items, _, _) else { return [] }
  items.copy()
}

///|
/// Zero-based selection, or -1 while closed or waiting.
pub fn EditorAssist::completion_index(self : EditorAssist) -> Int32 {
  guard self.current_completion() is Open(_, _, index, _) else { return -1 }
  index
}

///|
fn EditorAssist::cycle(self : EditorAssist, step : Int32) -> Bool {
  guard self.current_completion() is Open(req, items, index, accept) else {
    return false
  }
  let next = (index + step + items.length()) % items.length()
  self.completion.set(Open(req, items, next, accept))
  true
}

///|
pub fn EditorAssist::next_completion(self : EditorAssist) -> Bool {
  self.cycle(1)
}

///|
pub fn EditorAssist::previous_completion(self : EditorAssist) -> Bool {
  self.cycle(-1)
}

///|
/// Dismiss a list or revoke an outstanding request.
pub fn EditorAssist::cancel_completion(self : EditorAssist) -> Bool {
  if self.current_completion() is Closed {
    return false
  }
  self.completion.set(Closed)
  true
}

///|
/// Replace the prefix in one history edit. A refused write keeps the list open.
pub fn EditorAssist::accept_completion(self : EditorAssist) -> Bool {
  guard self.current_completion() is Open(req, items, index, accept) else {
    return false
  }
  let accepted = match accept {
    Some(apply) => apply(self, items[index])
    None => self.editor.replace_range(req.start, req.end, items[index])
  }
  guard accepted else { return false }
  self.completion.set(Closed)
  true
}
