///|
fn register(f : FuncRef[(Int32, String) -> Unit]) -> Unit = "host" "machine_register"

///|
fn toggle(enable : Bool) -> Bool = "host" "machine_toggle"

///|
let shared : Ref[@api.Source?] = Ref(None)

///|
pub fn source() -> @api.Source {
  if shared.val is Some(s) {
    return s
  }
  let s = @api.Source::new(acquire=(mode, _) => {
    guard mode is Display && toggle(true) else {
      return Err(Absent(Unsupported))
    }
    Ok(() => toggle(false) |> ignore)
  })
  shared.val = Some(s)
  register(fn(code, text) {
    if shared.val is Some(src) {
      src.accept(code, text)
    }
  })
  s
}
