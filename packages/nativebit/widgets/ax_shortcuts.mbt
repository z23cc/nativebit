///|
/// Publish active local key bindings separately from the control's name.
pub fn Ui::expose_shortcuts(self : Ui, node : @signal.NodeHandle) -> Bool {
  self.driver.expose_shortcuts(node, chord => {
    let label = chord_label(chord, @engine.mod_ctrl)
    let key = label
      .replace(old="Ctrl+", new="Control+")
      .replace(old="Win+", new="Meta+")
    for
      (from, to) in [
        ("Esc", "Escape"),
        ("Right", "ArrowRight"),
        ("Left", "ArrowLeft"),
        ("Up", "ArrowUp"),
        ("Down", "ArrowDown"),
        ("+", "plus"),
      ] {
      if key == from || key.has_suffix("+" + from) {
        return key[:key.length() - from.length()].to_owned() + to
      }
    }
    key
  })
}
