///|
fn load(refresh : FuncRef[(String) -> Unit]) -> String = "host" "store_load"

///|
fn save(s : String) -> Int32 = "host" "store_save"

///|
let active : Ref[@api.Store?] = Ref(None)

///|
pub fn open() -> @api.Store raise @api.StoreError {
  let text = load(fn(s) {
    if active.val is Some(current) {
      current.reload(s) catch {
        _ => ()
      }
    }
  })
  guard text != "!" else { raise @api.Io }
  let store = @api.connect(text, save)
  active.val = Some(store)
  store
}
