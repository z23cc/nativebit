///|
/// Controlled text-edit wrapper keeping live IME composition in memory while guaranteeing
/// JSON persistence (`ToJson`/`FromJson`) ONLY ever serializes `committed_text()`
/// (`docs/phase2-batch2-spec.md` §2.4 & §2.5 D3).
/// Keeps `engine` 100% free of `@json` so `examples/web_preview.wasm` stays untouched.
#derive(Eq, Debug)
pub(all) struct EditField {
  edit : @engine.TextEditState
}

///|
pub fn EditField::new(text~ : String = "") -> EditField {
  { edit: @engine.TextEditState::new(text~), }
}

///|
pub fn EditField::from_state(edit : @engine.TextEditState) -> EditField {
  { edit: edit.normalized(), }
}

///|
/// Return the committed text (excluding any active IME marked composition range).
pub fn EditField::committed_text(self : EditField) -> String {
  self.edit.committed_text()
}

///|
/// Return `true` when an IME composition is active (must never be clobbered by Clear/filter).
pub fn EditField::has_marked(self : EditField) -> Bool {
  self.edit.has_marked()
}

///|
/// Normalize to the canonical persisted representation (committed text, caret at end, no marked range).
pub fn EditField::normalize_for_persist(self : EditField) -> EditField {
  EditField::new(text=self.edit.committed_text())
}

///|
pub impl ToJson for EditField with fn to_json(self) {
  Json::string(self.edit.committed_text())
}

///|
pub impl @json.FromJson for EditField with fn from_json(json, path) {
  let s : String = @json.from_json(json, path~)
  EditField::new(text=s)
}
