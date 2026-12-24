///|
/// A browser field's purpose and preferred keyboard. Use password purposes
/// only on secure fields.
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
#derive(Eq, Debug)
pub enum PasteError {
  Empty
  Denied
  Unsupported
}

///|
/// Use new() without callbacks on a host with neither page nor clipboard.
struct Port {
  field : (@signal.NodeHandle, String, String, String) -> Bool
  link : (@signal.NodeHandle, String) -> Bool
  read : (@signal.Scope, (@signal.ClipboardResult, String) -> Unit) -> Unit
}

///|
pub fn Port::new(
  field~ : (@signal.NodeHandle, String, String, String) -> Bool = (_, _, _, _) => {
    false
  },
  link~ : (@signal.NodeHandle, String) -> Bool = (_, _) => false,
  read~ : (@signal.Scope, (@signal.ClipboardResult, String) -> Unit) -> Unit = (
    _,
    send,
  ) => send(Unavailable, ""),
) -> Port {
  { field, link, read, }
}

///|
pub fn desktop(driver : @signal.SceneDriver) -> Port {
  Port::new(read=(_, send) => {
    match driver.clipboard_text() {
      Some(text) => send(Done, text)
      None => send(Unavailable, "")
    }
  })
}

///|
/// Call when mounting a single-line input, secure field or OTP control.
pub fn Port::field_purpose(
  self : Port,
  node : @signal.NodeHandle,
  name : String,
  purpose : FieldPurpose,
) -> Bool {
  !node.scope().is_disposed() &&
  !name.is_empty() &&
  name.length() <= 128 &&
  (self.field)(node, name, purpose.token, purpose.keyboard)
}

///|
/// Register at mount. A later call replaces the URL on the same link.
pub fn Port::link_address(
  self : Port,
  node : @signal.NodeHandle,
  url : String,
) -> Bool {
  !node.scope().is_disposed() && (self.link)(node, url)
}

///|
/// Invoke only in response to a user action.
pub fn Port::read_paste(
  self : Port,
  scope : @signal.Scope,
  done : (Result[String, PasteError]) -> Unit,
) -> Unit {
  guard !scope.is_disposed() else { return }
  (self.read)(scope, (result, text) => {
    if !scope.is_disposed() {
      done(
        match result {
          Done => if text.is_empty() { Err(Empty) } else { Ok(text) }
          Denied => Err(Denied)
          Unavailable => Err(Unsupported)
        },
      )
    }
  })
}
