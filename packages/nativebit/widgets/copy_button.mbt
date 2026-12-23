///|
/// A button that copies `text()` and says how it went: its label turns to `done` or `failed`
/// until the text changes or the button loses focus, so nothing runs on a timer. `on_result`
/// hears every attempt.
pub fn Ui::copy_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  text : () -> String,
  label~ : String = "Copy",
  done~ : String = "Copied",
  failed~ : String = "Copy failed",
  enabled~ : () -> Bool = always,
  on_result? : (@signal.ClipboardResult) -> Unit,
) -> @signal.NodeHandle {
  let result : @signal.Signal[@signal.ClipboardResult?] = sc.signal(None)
  let node = self.button(
    sc,
    parent,
    key,
    () => {
      match result.get() {
        None => label
        Some(Done) => done
        Some(Denied | Unavailable) => failed
      }
    },
    () => {
      self.driver.request_copy(text(), r => {
        // A slow host can answer after the button has gone.
        guard !sc.is_disposed() else { return }
        result.set(Some(r))
        if on_result is Some(f) {
          f(r)
        }
      })
    },
    enabled~,
  )
  let mut last = ""
  sc.effect(() => {
    let now = text()
    if now != last {
      last = now
      result.set_if_changed(None) |> ignore
    }
  })
  self.driver.on_blur(node, () => result.set_if_changed(None) |> ignore)
  |> ignore
  node
}
