///|
test "required stays quiet until blur and reset hides the error without editing the draft" {
  let f = fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="   ")
  let form = @widgets.Form::new(f.scope, f.driver)
  let name = form.field(buf, @widgets.required("Enter a name"))
  let node = f.ui.text_input(f.scope, f.root, 5UL, buf, error=() => name.error())
  assert_true(name.bind(node))
  let next = f.ui.button(f.scope, f.root, 6UL, () => "Next", () => ())
  f.frame()
  f.click(node)
  assert_false(form.can_submit())
  assert_eq(name.error(), "")
  assert_false(has(f.ax_of(node).flags, ax_invalid))
  f.click(next)
  f.frame()
  assert_true(f.is_focused(next))
  assert_eq(name.error(), "Enter a name")
  assert_true(has(f.ax_of(node).flags, ax_invalid))
  form.reset_validation()
  assert_eq(buf.text(), "   ")
  assert_eq(name.error(), "")
  assert_false(form.can_submit())
  assert_false(has(f.ax_of(node).flags, ax_invalid))
}

///|
test "touch reveals a mismatch and changes to the other field revalidate the form" {
  let f = fx()
  let form = @widgets.Form::new(f.scope, f.driver)
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  let other = @signal.TextBuffer::new(f.scope, initial="Eve")
  form.field(buf, @widgets.required("Enter a name")) |> ignore
  let confirm = form.field(other, text => {
    if text == buf.text() {
      ""
    } else {
      "Mismatch"
    }
  })
  let mut ready = true
  f.scope.effect(() => ready = form.can_submit())
  f.frame()
  assert_false(ready)
  assert_eq(confirm.error(), "")
  confirm.touch()
  assert_eq(confirm.error(), "Mismatch")
  buf.set_text("Eve") |> ignore
  f.frame()
  assert_true(ready)
  assert_eq(confirm.error(), "")
  buf.set_text("Ada") |> ignore
  f.frame()
  assert_false(ready)
  assert_eq(confirm.error(), "Mismatch")
}

///|
test "Return reveals all errors and only submits once both fields pass" {
  let f = fx()
  let form = @widgets.Form::new(f.scope, f.driver)
  let buf = @signal.TextBuffer::new(f.scope)
  let other = @signal.TextBuffer::new(f.scope)
  let name = form.field(buf, @widgets.required("Enter a name"))
  let city = form.field(other, @widgets.required("Enter a city"))
  let mut submits = 0
  let first = f.ui.text_input(f.scope, f.root, 5UL, buf, error=() => {
    name.error()
  })
  let second = f.ui.text_input(
    f.scope,
    f.root,
    6UL,
    other,
    error=() => city.error(),
    on_submit=_ => if form.submit() { submits = submits + 1 },
  )
  assert_true(name.bind(first))
  assert_true(city.bind(second))
  f.frame()
  f.click(second)
  assert_eq(f.press(@engine.vk_return), L3)
  f.frame()
  assert_eq(submits, 0)
  assert_eq(name.error(), "Enter a name")
  assert_eq(city.error(), "Enter a city")
  assert_true(f.is_focused(first))
  buf.set_text("Ada") |> ignore
  assert_false(form.submit())
  f.frame()
  assert_eq(name.error(), "")
  assert_true(f.is_focused(second))
  other.set_text("London") |> ignore
  assert_eq(f.press(@engine.vk_return), L3)
  assert_eq(submits, 1)
  assert_eq(city.error(), "")
  form.reset_validation()
  assert_eq(buf.text(), "Ada")
  assert_eq(other.text(), "London")
  assert_true(form.can_submit())
}

///|
test "submit preserves IME focus even when an earlier field is invalid" {
  let f = fx()
  let form = @widgets.Form::new(f.scope, f.driver)
  let buf = @signal.TextBuffer::new(f.scope)
  let other = @signal.TextBuffer::new(f.scope, initial="Li")
  let name = form.field(buf, @widgets.required("Enter a name"))
  let nickname = form.field(other, @widgets.required("Enter an alias"))
  let first = f.ui.text_input(f.scope, f.root, 5UL, buf)
  let second = f.ui.text_input(f.scope, f.root, 6UL, other)
  assert_true(name.bind(first))
  assert_true(nickname.bind(second))
  f.frame()
  f.click(second)
  assert_true(f.driver.push_ime_marked("ni", session=f.driver.ime_session()))
  assert_false(form.submit())
  f.frame()
  assert_true(f.is_focused(second))
  assert_true(other.is_composing())
  buf.set_text("Ada") |> ignore
  assert_false(form.can_submit())
  assert_false(form.submit())
  assert_true(f.driver.push_ime_unmark(session=f.driver.ime_session()))
  assert_true(form.can_submit())
  assert_true(form.submit())
}

///|
test "pattern, minimum and maximum length rules validate and stay quiet when empty" {
  let code = @widgets.pattern("[0-9]{4}", "Enter the 4 digit code")
  assert_eq(code("1234"), "")
  assert_eq(code("123"), "Enter the 4 digit code")
  assert_eq(code("12345"), "Enter the 4 digit code")
  assert_eq(code("12a4"), "Enter the 4 digit code")
  assert_eq(code(""), "")
  // A pattern that does not compile fails instead of passing everything.
  assert_eq(@widgets.pattern("(", "Bad pattern")("x"), "Bad pattern")
  let short = @widgets.min_length(3, "Too short")
  assert_eq(short("ab"), "Too short")
  assert_eq(short("abc"), "")
  assert_eq(short(""), "")
  assert_eq(@widgets.min_length(-2, "Too short")("a"), "")
  let long = @widgets.max_length(2, "Too long")
  assert_eq(long("abc"), "Too long")
  assert_eq(long("ab"), "")
  assert_eq(@widgets.max_length(-1, "Too long")("a"), "Too long")
}

///|
test "form rules report through the field error and the widget language" {
  let f = fx()
  let form = @widgets.Form::new(f.scope, f.driver)
  let buf = @signal.TextBuffer::new(f.scope, initial="12")
  let field = form.field(buf, f.ui.pattern("[0-9]{4}"))
  let node = f.ui.text_input(f.scope, f.root, 5UL, buf, error=() => {
    field.error()
  })
  assert_true(field.bind(node))
  f.frame()
  assert_eq(field.error(), "")
  field.touch()
  assert_eq(field.error(), "Does not match the required pattern")
  assert_false(form.can_submit())
  buf.set_text("1234") |> ignore
  assert_true(form.can_submit())
  assert_eq(field.error(), "")
}

///|
test "length messages name the count in English" {
  let f = fx()
  assert_eq(f.ui.min_length(3)("ab"), "Enter at least 3 characters")
  assert_eq(f.ui.max_length(2)("abc"), "Enter at most 2 characters")
  assert_eq(@widgets.min_length(3, "")("ab"), "Enter at least 3 characters")
  assert_eq(@widgets.max_length(2, "")("abc"), "Enter at most 2 characters")
}

///|
test "disposing the form scope prevents submission of a valid draft" {
  let f = fx()
  let sc = f.scope.child()
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  let form = @widgets.Form::new(sc, f.driver)
  form.field(buf, @widgets.required("Enter a name")) |> ignore
  assert_true(form.submit())
  sc.dispose()
  assert_false(form.submit())
}
