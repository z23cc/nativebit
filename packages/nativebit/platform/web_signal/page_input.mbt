///|
/// A browser field's purpose and preferred keyboard. Use password purposes
/// only on secure fields. Requires connectPage in the browser entry point.
struct FieldPurpose {
  token : String
  keyboard : String
}

///|
pub let username_field : FieldPurpose = { token: "username", keyboard: "text", }

///|
pub let current_password_field : FieldPurpose = {
  token: "current-password",
  keyboard: "text",
}

///|
pub let new_password_field : FieldPurpose = {
  token: "new-password",
  keyboard: "text",
}

///|
pub let one_time_code_field : FieldPurpose = {
  token: "one-time-code",
  keyboard: "numeric",
}

///|
pub let email_field : FieldPurpose = { token: "email", keyboard: "email", }

///|
pub let tel_field : FieldPurpose = { token: "tel", keyboard: "tel", }

///|
pub let url_field : FieldPurpose = { token: "url", keyboard: "url", }

///|
pub let name_field : FieldPurpose = { token: "name", keyboard: "text", }

///|
pub let given_name_field : FieldPurpose = {
  token: "given-name",
  keyboard: "text",
}

///|
pub let additional_name_field : FieldPurpose = {
  token: "additional-name",
  keyboard: "text",
}

///|
pub let family_name_field : FieldPurpose = {
  token: "family-name",
  keyboard: "text",
}

///|
pub let organization_field : FieldPurpose = {
  token: "organization",
  keyboard: "text",
}

///|
pub let street_address_field : FieldPurpose = {
  token: "street-address",
  keyboard: "text",
}

///|
pub let address_line1_field : FieldPurpose = {
  token: "address-line1",
  keyboard: "text",
}

///|
pub let address_line2_field : FieldPurpose = {
  token: "address-line2",
  keyboard: "text",
}

///|
pub let address_line3_field : FieldPurpose = {
  token: "address-line3",
  keyboard: "text",
}

///|
pub let address_level1_field : FieldPurpose = {
  token: "address-level1",
  keyboard: "text",
}

///|
pub let address_level2_field : FieldPurpose = {
  token: "address-level2",
  keyboard: "text",
}

///|
pub let address_level3_field : FieldPurpose = {
  token: "address-level3",
  keyboard: "text",
}

///|
pub let address_level4_field : FieldPurpose = {
  token: "address-level4",
  keyboard: "text",
}

///|
pub let postal_code_field : FieldPurpose = {
  token: "postal-code",
  keyboard: "text",
}

///|
pub let country_field : FieldPurpose = { token: "country", keyboard: "text", }

///|
pub let country_name_field : FieldPurpose = {
  token: "country-name",
  keyboard: "text",
}

///|
pub let alphanumeric_code_field : FieldPurpose = {
  token: "one-time-code",
  keyboard: "text",
}

///|
fn page_field(
  lo : Int32,
  hi : UInt32,
  name : String,
  purpose : String,
  keyboard : String,
) -> Unit = "host" "page_field"

///|
/// Call at mount on the node returned by text_input, mount_secret_field or otp_input.
pub fn field_purpose(
  node : @signal.NodeHandle,
  name : String,
  purpose : FieldPurpose,
) -> Bool {
  let scope = node.scope()
  guard !scope.is_disposed() && !name.is_empty() && name.length() <= 128 else {
    return false
  }
  let id = node.id()
  page_field(id.idx, id.gen, name, purpose.token, purpose.keyboard)
  scope.on_cleanup(() => page_field(id.idx, id.gen, "", "", ""))
  true
}

///|
fn page_link(lo : Int32, hi : UInt32, url : String) -> Int32 = "host" "page_link"

///|
/// Give a link an address at mount. Ordinary activation still calls the app.
pub fn link_address(node : @signal.NodeHandle, url : String) -> Bool {
  guard !node.scope().is_disposed() else { return false }
  let id = node.id()
  let ok = page_link(id.idx, id.gen, url)
  node.scope().on_cleanup(() => page_link(id.idx, id.gen, "") |> ignore)
  ok != 0
}

///|
pub enum PasteError {
  Empty
  Denied
  Unsupported
}

///|
fn page_paste(
  id : Int32,
  send : FuncRef[(Int32, Int32, String) -> Unit],
) -> Unit = "host" "page_paste"

///|
let paste_jobs : Map[Int32, (Int32, String) -> Unit] = Map([])

///|
let paste_serial : Ref[Int32] = Ref(0)

///|
/// Read only from a user action. Disposing the scope suppresses its result.
pub fn read_paste(
  scope : @signal.Scope,
  done : (Result[String, PasteError]) -> Unit,
) -> Unit {
  guard !scope.is_disposed() else { return }
  let job = scope.child()
  paste_serial.val += 1
  let id = paste_serial.val
  paste_jobs[id] = (code, text) => {
    job.dispose()
    done(
      match code {
        0 => Ok(text)
        1 => Err(Empty)
        2 => Err(Denied)
        _ => Err(Unsupported)
      },
    )
  }
  job.on_cleanup(() => paste_jobs.remove(id))
  page_paste(id, fn(id, code, text) {
    if paste_jobs.get(id) is Some(send) {
      send(code, text)
    }
  })
}
