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

///|
/// A validator that rejects text shorter than `min` UTF-16 units. Empty text passes:
/// combine with `required` when a value must be present. A negative `min` behaves as `0`.
pub fn min_length(min : Int32, message : String) -> (String) -> String {
  min_length_with(min, () => {
    if message.is_empty() {
      "Enter at least \{min.max(0)} characters"
    } else {
      message
    }
  })
}

///|
/// A minimum-length validator that follows the widget language.
pub fn Ui::min_length(self : Ui, min : Int32) -> (String) -> String {
  min_length_with(min, () => {
    self.word(TooShort(min.max(0)), "Enter at least \{min.max(0)} characters")
  })
}

///|
fn min_length_with(min : Int32, message : () -> String) -> (String) -> String {
  let min = min.max(0)
  text => if text.is_empty() || text.length() >= min { "" } else { message() }
}

///|
/// A validator that rejects text longer than `max` UTF-16 units. A negative `max`
/// behaves as `0`, so any non-empty text fails.
pub fn max_length(max : Int32, message : String) -> (String) -> String {
  max_length_with(max, () => {
    if message.is_empty() {
      "Enter at most \{max.max(0)} characters"
    } else {
      message
    }
  })
}

///|
/// A maximum-length validator that follows the widget language.
pub fn Ui::max_length(self : Ui, max : Int32) -> (String) -> String {
  max_length_with(max, () => {
    self.word(TooLong(max.max(0)), "Enter at most \{max.max(0)} characters")
  })
}

///|
fn max_length_with(max : Int32, message : () -> String) -> (String) -> String {
  let max = max.max(0)
  text => if text.length() <= max { "" } else { message() }
}

///|
/// A validator that rejects non-empty text that does not fully match `pattern`, a regular
/// expression in the syntax of the find bar. The engine has no backtracking; a pattern
/// that does not compile, or text past the find bar's size limit, fails with `message`.
/// Empty text passes: combine with `required` when a value must be present.
pub fn pattern(pattern : String, message : String) -> (String) -> String {
  pattern_with(pattern, () => {
    if message.is_empty() {
      "Does not match the required pattern"
    } else {
      message
    }
  })
}

///|
/// A pattern validator that follows the widget language.
pub fn Ui::pattern(self : Ui, pattern : String) -> (String) -> String {
  pattern_with(pattern, () => {
    self.word(PatternMismatch, "Does not match the required pattern")
  })
}

///|
fn pattern_with(pattern : String, message : () -> String) -> (String) -> String {
  let compiled : @string.Regex? = Some(@string.Regex("^(?:\{pattern})$"[:])) catch {
    _ => None
  }
  text => {
    guard !text.is_empty() else { return "" }
    guard text.length() <= find_max_units && compiled is Some(re) else {
      return message()
    }
    if re.execute(text[:]) is Some(_) {
      ""
    } else {
      message()
    }
  }
}
