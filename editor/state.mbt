///|
pub(all) enum Language {
  PlainText
  MoonBit
}

///|
pub(all) enum Msg {
  Edit(@engine.TextEditState)
  EditWithHistory(@engine.TextEditState, @engine.EditOp)
  EditQuery(@engine.TextEditState)
  EditReplacement(@engine.TextEditState)
  SetQuery(String)
  SetReplacement(String)
  FindNext
  FindPrevious
  ReplaceCurrent
  ReplaceAll
  Undo
  Redo
}

///|
pub struct State {
  priv source : String
  priv edit : @engine.TextEditState
  priv history : @engine.EditHistory
  priv reveal : UInt64
  priv language : Language
  priv syntax : Array[@engine.TextSpan]
  priv query : @engine.TextEditState
  priv replacement : @engine.TextEditState
  priv matches : Array[Int32]
}

///|
pub fn State::new(text : String, language~ : Language = PlainText) -> State {
  {
    source: text,
    edit: @engine.TextEditState::new(text~),
    history: @engine.EditHistory::empty(),
    reveal: 0UL,
    language,
    syntax: syntax_spans(text, language),
    query: @engine.TextEditState::new(),
    replacement: @engine.TextEditState::new(),
    matches: [],
  }
}

///|
/// The latest committed source, excluding provisional IME edits.
pub fn State::text(self : State) -> String {
  self.source
}

///|
pub fn State::selection_range(self : State) -> (Int32, Int32) {
  self.edit.selection_range()
}

///|
pub fn State::match_count(self : State) -> Int32 {
  self.matches.length()
}

///|
pub fn State::can_undo(self : State) -> Bool {
  self.history.can_undo() && !self.edit.has_marked()
}

///|
pub fn State::can_redo(self : State) -> Bool {
  self.history.can_redo() && !self.edit.has_marked()
}

///|
fn State::with_edit(self : State, edit : @engine.TextEditState) -> State {
  if edit.has_marked() || self.source == edit.text {
    { ..self, edit, }
  } else {
    {
      ..self,
      source: edit.text,
      edit,
      syntax: syntax_spans(edit.text, self.language),
      matches: find_all(edit.text, self.query.committed_text()),
    }
  }
}

///|
fn State::with_query(self : State, query : @engine.TextEditState) -> State {
  let text = query.committed_text()
  if text == self.query.committed_text() {
    { ..self, query, }
  } else {
    { ..self, query, matches: find_all(self.source, text), }
  }
}

///|
pub fn update(state : State, msg : Msg) -> State {
  match msg {
    Edit(edit) => state.with_edit(edit)
    EditWithHistory(edit, op) =>
      { ..state.with_edit(edit), history: state.history.push(op), }
    EditQuery(query) => state.with_query(query)
    EditReplacement(replacement) => { ..state, replacement, }
    SetQuery(text) => state.with_query(@engine.TextEditState::new(text~))
    SetReplacement(text) =>
      { ..state, replacement: @engine.TextEditState::new(text~), }
    FindNext => state.find(forward=true)
    FindPrevious => state.find(forward=false)
    ReplaceCurrent => state.replace_current()
    ReplaceAll => state.replace_all()
    Undo =>
      if state.can_undo() {
        let (edit, history, _) = state.history.undo(state.edit)
        { ..state.with_edit(edit), history, reveal: state.reveal + 1UL, }
      } else {
        state
      }
    Redo =>
      if state.can_redo() {
        let (edit, history, _) = state.history.redo(state.edit)
        { ..state.with_edit(edit), history, reveal: state.reveal + 1UL, }
      } else {
        state
      }
  }
}

///|
/// True while the input method holds an uncommitted composition in the editor.
pub fn State::is_composing(self : State) -> Bool {
  self.edit.has_marked() ||
  self.query.has_marked() ||
  self.replacement.has_marked()
}

///|
/// Mark a successful save without resetting selection, undo, or redo.
pub fn State::checkpoint(self : State) -> State {
  { ..self, history: self.history.checkpoint(), }
}
