///|
priv struct CopyRequest {
  lo : Int32
  hi : Int32
  generation : Int32
  text : String
}

///|
priv struct CopyPage {
  entry : SignalWebEntry[@runtime_abi.RuntimeHost]
  web : SignalWebDriver
  button : @engine.StableId
  copy : () -> Unit
  replies : @signal.Signal[Array[@signal_work.CommandResult]]
  calls : Array[CopyRequest]
  mut answer : Int32
}

///|
fn copy_page(
  entry : SignalWebEntry[@runtime_abi.RuntimeHost],
) -> CopyPage raise {
  let web = entry.web.unwrap()
  let driver = web.driver()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let root = driver.root().unwrap()
  let scope = root.scope()
  let layout = @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(24.0))
  let button = @signal.NodeHandle::box(scope, driver.scene(), 41UL, layout~)
  button.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(root.append(button))
  let replies = scope.signal(([] : Array[@signal_work.CommandResult]))
  let copy = () => {
    work.copy(scope, "copy me", result => {
      replies.set([..replies.peek(), result])
    })
    |> ignore
  }
  assert_true(driver.on_action(button, copy))
  assert_true(driver.set_ax_role(button, Some(Button)))
  let page : CopyPage = {
    entry,
    web,
    button: button.id(),
    copy,
    replies,
    calls: [],
    answer: -1,
  }
  // moonrun has no host.command_copy. Record at the writer boundary and leave
  // pending replies in the real driver table for the entry to resolve.
  driver.set_clipboard_writer(
    Some((text, done) => {
      web.next_copy += 1
      let lo = web.next_copy
      let generation = web.host().generation()
      web.copies[lo] = done
      page.calls.push({ lo, hi: web.copy_session, generation, text, })
      if page.answer != -1 {
        web.finish_copy(lo, page.answer, generation)
      }
    }),
  )
  assert_true(page.flush() is Frame(Staged(Accepted)))
  page
}

///|
fn CopyPage::flush(
  self : CopyPage,
  submit~ : @engine.SubmitResult = Accepted,
  during~ : () -> Unit = () => (),
) -> @runtime_abi.FlushOutcome {
  self.web
  .host()
  .flush(@engine.DeterministicMetricsShaper::new(), submit=_ => {
    // Mirror step_frame's counter at the headless submit port.
    self.web.submit_attempts += 1
    during()
    submit
  })
}

///|
fn CopyPage::click(self : CopyPage) -> Unit {
  self.entry.push_pointer(50.0, 10.0, 0, 0, 0, 1)
  self.entry.push_pointer(50.0, 10.0, 2, 0, 0, 1)
}

///|
fn CopyPage::finish(
  self : CopyPage,
  request : CopyRequest,
  code : Int32,
) -> Unit {
  self.entry.finish_copy(request.lo, request.hi, code, request.generation)
}

///|
test "Signal entry starts copy before pointer up returns and delivers each verdict once" {
  let page = copy_page(mounted_entry())
  page.entry.push_pointer(50.0, 10.0, 0, 0, 0, 1)
  assert_true(page.calls.is_empty())
  page.entry.push_pointer(50.0, 10.0, 2, 0, 0, 1)
  assert_eq(page.calls.length(), 1)
  let first = page.calls[0]
  assert_eq(first.text, "copy me")
  assert_true(page.replies.peek().is_empty())
  page.finish(first, 0)
  assert_true(page.web.copies.is_empty())
  page.flush() |> ignore
  assert_eq(page.replies.peek(), [Done])
  page.finish(first, 1)
  page.flush() |> ignore
  assert_eq(page.replies.peek(), [Done])
  page.answer = 1
  page.click()
  assert_eq(page.calls.length(), 2)
  assert_eq(page.replies.peek(), [Done, Denied])
  assert_true(page.web.copies.is_empty())
  assert_eq(page.web.host().close(), 0)
}

///|
test "Signal entry rejects an earlier session's copy with the same low id and generation" {
  let entry = mounted_entry()
  let first = copy_page(entry)
  first.click()
  assert_eq(first.calls.length(), 1)
  let old = first.calls[0]
  assert_true(first.replies.peek().is_empty())
  assert_eq(first.web.host().close(), 0)

  // init also replaces both fields, but would link browser-only imports.
  let fresh = mounted_entry()
  entry.app = fresh.app
  entry.web = fresh.web
  let second = copy_page(entry)
  second.click()
  assert_eq(second.calls.length(), 1)
  let current = second.calls[0]
  assert_eq(current.lo, old.lo)
  assert_eq(current.generation, old.generation)
  assert_false(current.hi == old.hi)
  second.finish(old, 0)
  second.flush() |> ignore
  assert_true(second.replies.peek().is_empty())
  assert_true(second.web.copies.contains(current.lo))
  second.finish(current, 0)
  second.flush() |> ignore
  assert_eq(second.replies.peek(), [Done])
  assert_eq(second.web.host().close(), 0)
}

///|
test "Signal entry counts submit attempts and defers a click across Retry exactly once" {
  let page = copy_page(mounted_entry())
  let entry = page.entry
  assert_eq(entry.stat(20), 1)
  assert_true(page.flush() is Frame(Unchanged))
  assert_eq(entry.stat(20), 1)
  page.web.driver().scene().mark_dirty(@engine.dirty_paint)
  let mut queued = false
  assert_true(
    page.flush(submit=Retry, during=() => {
      page.click()
      queued = page.web.driver().pending_input() > 0 && page.calls.is_empty()
    })
    is Frame(Staged(Retry)),
  )
  assert_true(queued)
  assert_eq(entry.stat(20), 2)
  assert_eq(page.web.driver().pending_input(), 0)
  assert_true(page.calls.is_empty())
  assert_true(page.flush(submit=Retry) is Frame(Staged(Retry)))
  assert_eq(entry.stat(20), 3)
  assert_eq(page.calls.length(), 1)
  assert_true(page.flush() is Frame(Staged(Accepted)))
  assert_eq(entry.stat(20), 4)
  page.flush() |> ignore
  assert_eq(page.calls.length(), 1)
  assert_eq(page.calls[0].text, "copy me")
  page.finish(page.calls[0], 1)
  page.flush() |> ignore
  assert_eq(page.replies.peek(), [Denied])
  assert_eq(page.calls.length(), 1)
  assert_eq(page.web.host().close(), 0)
}

///|
test "Signal entry flushes keyboard and AX copy within each input event" {
  let page = copy_page(mounted_entry())
  let entry = page.entry
  let id = page.button
  let packet = entry.encode_ax(page.web.driver()).unwrap()
  assert_true(page.web.driver().focus_id(id))
  let space = (lo, hi) => {
    let vk = @engine.vk_space.reinterpret_as_int()
    entry.push_key(vk, 0, 0, 0, " ", "", lo, hi)
  }
  space(0, 0) |> ignore
  assert_eq(page.calls.length(), 1)
  // For another node the key is nobody's; for the focused one it is as before.
  assert_eq(space(id.idx + 1, id.gen.reinterpret_as_int()), 7)
  assert_eq(page.calls.length(), 1)
  assert_true(space(id.idx, id.gen.reinterpret_as_int()) != 7)
  assert_eq(page.calls.length(), 2)
  entry.push_ax_action(
    1,
    packet.rev.reinterpret_as_int(),
    id.idx,
    id.gen.reinterpret_as_int(),
    "",
  )
  assert_eq(page.calls.length(), 3)
  assert_eq(page.web.host().close(), 0)
}

///|
test "Signal entry reports marked composition and flushes commands on commit and paste" {
  let page = copy_page(mounted_entry())
  let entry = page.entry
  let driver = page.web.driver()
  let root = driver.root().unwrap()
  let scope = root.scope()
  let text = @signal.TextBuffer::new(scope)
  let layout = @engine.LayoutStyle::default().with_h(Pt(24.0))
  let field = driver.mount_text_field(scope, root, 42UL, text, layout~).unwrap()
  assert_true(page.flush() is Frame(Staged(Accepted)))
  assert_true(driver.focus_id(field.id()))
  page.web.last_ime = driver.ime_model()
  assert_eq(entry.stat(5), 0)
  entry.push_ime_marked("ni", 2, 0, -1, 0, 0)
  assert_eq(entry.stat(5), 1)
  (page.copy)()
  assert_true(page.calls.is_empty())
  entry.push_ime_commit("你")
  assert_eq(page.calls.length(), 1)
  assert_eq(entry.stat(5), 0)
  assert_eq(text.text(), "你")
  (page.copy)()
  entry.push_paste("好")
  assert_eq(page.calls.length(), 2)
  assert_eq(text.text(), "你好")
  entry.push_ime_marked("a", 1, 0, -1, 0, 0)
  assert_eq(entry.stat(5), 1)
  entry.push_ime_unmark()
  assert_eq(entry.stat(5), 0)
  assert_eq(page.web.host().close(), 0)
}
