///|
/// A group of committed text drafts in registration order. Use the same
/// reactive graph for the form, its buffers and the driver. The buffers
/// belong to the caller and should live at least as long as the form.
struct Form {
  scope : @signal.Scope
  driver : @signal.SceneDriver
  fields : @signal.Signal[Array[FormField]]
  submitted : @signal.Signal[Bool]
}

///|
/// A field lives with its form. Its input can unmount and bind again.
struct FormField {
  form : Form
  buffer : @signal.TextBuffer
  message : @signal.Memo[String]
  touched : @signal.Signal[Bool]
  mut target : @engine.StableId?
}

///|
pub fn Form::new(scope : @signal.Scope, driver : @signal.SceneDriver) -> Form {
  let fields : @signal.Signal[Array[FormField]] = scope.signal([])
  // Release the validators and their references back to the form.
  scope.on_cleanup(() => fields.set([]))
  { scope, driver, fields, submitted: scope.signal(false), }
}

///|
/// Register a pure validator returning an empty string for a valid draft.
/// It can read other registered buffers with `other.text()`. Pass
/// `error=() => field.error()` to `Ui::text_input`, then bind its result.
pub fn Form::field(
  self : Form,
  buffer : @signal.TextBuffer,
  validate : (String) -> String,
) -> FormField {
  let message = self.scope.memo(() => {
    // Only display() subscribes to edits. Track peers too, since text()
    // reads committed text without recording a dependency.
    for field in self.fields.get() {
      field.buffer.display() |> ignore
    }
    validate(buffer.text())
  })
  let field : FormField = {
    form: self,
    buffer,
    message,
    touched: self.scope.signal(false),
    target: None,
  }
  if !self.scope.is_disposed() {
    let fields = self.fields.peek().copy()
    fields.push(field)
    self.fields.set(fields)
  }
  field
}

///|
/// Bind the input's blur handler and focus target. The node must belong
/// to the form scope or a child scope. Only one live binding per field.
pub fn FormField::bind(self : FormField, node : @signal.NodeHandle) -> Bool {
  guard self.target is None && self.form.scope.owns(node.scope()) else {
    return false
  }
  guard self.form.driver.on_blur(node, () => self.touch()) else { return false }
  self.target = Some(node.id())
  node.scope().on_cleanup(() => self.target = None)
  true
}

///|
/// Reveal the field's error, as on blur.
pub fn FormField::touch(self : FormField) -> Unit {
  if !self.form.scope.is_disposed() {
    self.touched.set_if_changed(true) |> ignore
  }
}

///|
/// Reactive error for the input and its accessibility annotations.
pub fn FormField::error(self : FormField) -> String {
  if !self.form.scope.is_disposed() &&
    (self.touched.get() || self.form.submitted.get()) {
    self.message.get()
  } else {
    ""
  }
}

///|
fn Form::check(self : Form, submit~ : Bool) -> Bool {
  guard !self.scope.is_disposed() else { return false }
  let fields = self.fields.get()
  // Moving focus can end an IME session, even on a later field.
  for field in fields {
    field.buffer.display() |> ignore
    guard !field.buffer.is_composing() else { return false }
  }
  if submit {
    self.submitted.set_if_changed(true) |> ignore
  }
  let mut valid = true
  for field in fields {
    if !field.message.get().is_empty() {
      valid = false
      if !submit {
        return false
      }
      if field.target is Some(id) && self.driver.focus_id(id) {
        return false
      }
    }
  }
  valid
}

///|
/// Reactively test whether submission would succeed, without showing errors.
pub fn Form::can_submit(self : Form) -> Bool {
  self.check(submit=false)
}

///|
/// Call from Return or a submit action. While composing, return false
/// without changing focus or visibility. Otherwise reveal all errors and
/// focus the first invalid input that accepts focus. True permits submission.
pub fn Form::submit(self : Form) -> Bool {
  self.check(submit=true)
}

///|
/// Hide all errors until the next touch or submit. Drafts stay intact.
pub fn Form::reset_validation(self : Form) -> Unit {
  guard !self.scope.is_disposed() else { return }
  self.submitted.set_if_changed(false) |> ignore
  for field in self.fields.peek() {
    field.touched.set_if_changed(false) |> ignore
  }
}

///|
/// A validator that rejects empty and whitespace-only text.
pub fn required(message : String) -> (String) -> String {
  required_with(() => if message.is_empty() { "Required" } else { message })
}

///|
/// A required-field validator that follows the widget language.
pub fn Ui::required(self : Ui) -> (String) -> String {
  required_with(() => self.word(Required, "Required"))
}

///|
fn required_with(message : () -> String) -> (String) -> String {
  text => if text.iter().all(ch => ch.is_whitespace()) { message() } else { "" }
}
