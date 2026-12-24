///|
/// A button that copies `text()` and says how it went: its label turns to `done` or `failed`
/// until the next press, a change of the text, or the button losing focus or being disabled, so
/// nothing runs on a timer. A result that comes after any of those leaves the label alone.
/// `on_result` hears every attempt while the button is mounted.
pub fn Ui::copy_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  text : () -> String,
  label? : String,
  done? : String,
  failed? : String,
  enabled~ : () -> Bool = always,
  on_result? : (@signal.ClipboardResult) -> Unit,
) -> @signal.NodeHandle {
  let result : @signal.Signal[@signal.ClipboardResult?] = sc.signal(None)
  let mut attempt = 0
  let forget = () => {
    attempt = attempt + 1
    result.set_if_changed(None) |> ignore
  }
  // A slow host can answer after the button has gone. It then holds this cell and nothing of the
  // page: a browser may keep a permission question open for as long as the tab lives.
  let receive : Ref[((Int32, @signal.ClipboardResult) -> Unit)?] = Ref(
    Some((of, r) => {
      if of == attempt {
        result.set(Some(r))
      }
      if on_result is Some(f) {
        f(r)
      }
    }),
  )
  sc.on_cleanup(() => receive.val = None)
  let node = self.button(
    sc,
    parent,
    key,
    () => {
      match result.get() {
        None => label.unwrap_or_else(() => self.word(Copy, "Copy"))
        Some(Done) => done.unwrap_or_else(() => self.word(Copied, "Copied"))
        Some(Denied | Unavailable) =>
          failed.unwrap_or_else(() => self.word(CopyFailed, "Copy failed"))
      }
    },
    () => {
      forget()
      let mine = attempt
      self.driver.request_copy(text(), r => {
        if receive.val is Some(f) {
          f(mine, r)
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
      forget()
    }
  })
  sc.effect(() => if !enabled() { forget() })
  self.driver.on_blur(node, forget) |> ignore
  node
}
