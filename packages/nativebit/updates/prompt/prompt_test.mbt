///|
/// A client whose server and disk answer when the test says so.
priv struct Rig {
  app : @testkit.App
  client : @updates.Client
  prompt : @prompt.Prompt
  events : Array[(@http.Update) -> Unit]
  done : Array[(Result[@updates.Package, @updates.Failure]) -> Unit]
  installs : Array[Bool]
  skipped : @signal.Signal[String]
  notes : @signal.Signal[String]
  accept : Ref[Bool]
}

///|
fn package_json(version : String) -> Bytes {
  @utf8.encode(
    "{\"identifier\":\"dev.app\",\"version\":\"\{version}\",\"feed\":\"https://app.test/latest.json\",\"target\":\"macos-arm64\",\"publicKey\":\"04\{"0".repeat(128)}\"}",
  )
}

///|
fn rig(
  width~ : Float = 640,
  height~ : Float = 480,
  language~ : String = "en",
  manager? : @signal_desktop.SignalWindowManager,
) -> Rig raise {
  let mut made : (
    @updates.Client,
    @prompt.Prompt,
    @signal.Signal[String],
    @signal.Signal[String],
  )? = None
  let events = []
  let done = []
  let installs = []
  let accept = Ref(true)
  let pkg = @updates.Package::read(package_json("1.0.0")).unwrap()
  let app = @testkit.open(
    (ui, sc, root) => {
      let ui = ui.with_words(@words.for_language(() => language))
      let skipped = sc.signal("")
      let notes = sc.signal("## New\n\n- Faster **search**")
      let client = @updates.connect(
        sc,
        {
          pkg,
          rollback: None,
          now: () => 100L,
          verify: (_, _, _) => Ok(()),
          send: (_, _, receive) => {
            events.push(receive)
            Ok(() => ())
          },
          stage: (_, _) => {
            Ok({
              write: _ => true,
              finish: f => done.push(f),
              discard: () => (),
            })
          },
        },
        prepare=(_, restart) => {
          installs.push(restart)
          _ => ()
        },
      )
      ui.button(sc, root, 5UL, () => "Page", () => ()) |> ignore
      let prompt = @prompt.prompt(
        ui,
        sc,
        90UL,
        client,
        app="Notes",
        version="1.0.0",
        install=match manager {
          Some(m) => client.installer(m)
          None =>
            (restart, answer) => {
              if accept.val {
                installs.push(restart)
              }
              answer(accept.val)
            }
        },
        notes=v => if v == "1.1.0" { notes.get() } else { "" },
        skipped=() => skipped.get(),
        on_skip=v => skipped.set(v),
      )
      made = Some((client, prompt, skipped, notes))
    },
    width~,
    height~,
  )
  let (client, prompt, skipped, notes) = made.unwrap()
  { app, client, prompt, events, done, installs, skipped, notes, accept, }
}

///|
fn Rig::answer(self : Rig, version~ : String = "1.1.0") -> Unit raise {
  let push = self.events.last().unwrap()
  let sha = "1".repeat(64)
  push(Data(0UL, Head(200, [])))
  push(Data(0UL, Chunk(Bytes::make(128, 48))))
  push(
    Data(
      0UL,
      Chunk(
        b"\n" +
        @utf8.encode(
          "{\"format\":1,\"identifier\":\"dev.app\",\"target\":\"macos-arm64\",\"version\":\"\{version}\",\"archive\":\"a.zip\",\"size\":12000000,\"sha256\":\"\{sha}\"}",
        ),
      ),
    ),
  )
  push(End(Ok(())))
  self.app.run_for(50)
}

///|
fn Rig::receive(self : Rig, bytes : Int32) -> Unit raise {
  let push = self.events.last().unwrap()
  push(Data(0UL, Head(200, [])))
  push(Data(0UL, Chunk(Bytes::make(bytes, 0))))
  self.app.run_for(50)
}

///|
fn button(name : String) -> @testkit.Selector {
  Role(Button, name)
}

///|
fn Rig::titled(self : Rig, title : String) -> Bool raise {
  self.app.run_for(50)
  self.app.count(Role(ModalDialog, title)) == 1
}

///|
test "a check that was asked for shows each step up to the restart" {
  let f = rig()
  defer f.app.close()
  f.app.focus(button("Page"))
  f.prompt.check()
  assert_true(f.titled("Checking for updates"))
  assert_true(f.app.focused(button("Cancel")))
  f.answer()
  assert_true(f.titled("Notes 1.1.0 is available"))
  assert_true(
    f.app
    .status_messages()
    .contains("You have version 1.0.0. The download is 12 MB."),
  )
  assert_true(f.app.texts().iter().any(t => t.contains("Faster")))
  // A key that was meant for the page changes nothing.
  assert_true(f.app.focused(button("Later")))
  f.app.press(button("Install"))
  assert_true(f.titled("Downloading version 1.1.0"))
  f.receive(6000000)
  assert_eq(
    f.app.value_of(Role(ProgressBar, "Downloading version 1.1.0")),
    "50%",
  )
  assert_true(f.app.texts().contains("6 of 12 MB"))
  let push = f.events.last().unwrap()
  push(Data(0UL, Chunk(Bytes::make(6000000, 0))))
  push(End(Ok(())))
  f.app.run_for(50)
  assert_true(f.app.texts().contains("Checking the download"))
  f.done[0](Ok(@updates.Package::read(package_json("1.1.0")).unwrap()))
  assert_true(f.titled("Version 1.1.0 is ready to install"))
  f.accept.val = false
  f.app.press(button("Restart now"))
  assert_true(
    f.app
    .status_messages()
    .contains("The installation did not start. Try again."),
  )
  f.accept.val = true
  f.app.press(button("Restart now"))
  f.app.run_for(50)
  assert_false(f.prompt.is_open())
  assert_eq(f.installs, [true])
  assert_true(f.app.focused(button("Page")))
}

///|
fn Rig::make_ready(self : Rig) -> Unit raise {
  self.prompt.check()
  self.answer()
  self.app.press(button("Install"))
  self.receive(12000000)
  self.events.last().unwrap()(End(Ok(())))
  self.done[0](Ok(@updates.Package::read(package_json("1.1.0")).unwrap()))
  self.app.run_for(50)
}

///|
test "the button restarts through the windows of the app, also after one kept itself open" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let mut close = false
  group.turn(m => {
    m.open(
      () => {
        @runtime_abi.RuntimeHost::new(
          @signal.SceneDriver::new(@signal.Graph::new()),
          @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
        )
      },
      on_close=() => close,
    )
    |> ignore
  })
  let f = rig(manager=group.manager())
  defer f.app.close()
  f.make_ready()
  let press = () => {
    f.app.press(button("Restart now"))
    f.app.run_for(50)
    assert_true(f.prompt.is_open())
    group.turn(_ => ())
    group.step_all()
    group.advance()
    f.app.run_for(50)
  }
  press()
  // The window that refused has the word now. The release stays.
  assert_false(f.prompt.is_open())
  assert_true(f.client.state() is Ready(_))
  assert_eq(group.live_count(), 1)
  close = true
  f.prompt.check()
  f.app.run_for(50)
  press()
  assert_eq(group.live_count(), 0)
  group.finish()
  assert_eq(f.installs, [true])
}

///|
test "the button says that a restart was refused" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  defer group.finish()
  let f = rig(manager=group.manager())
  defer f.app.close()
  f.make_ready()
  // An install at quit is already arranged elsewhere in the app.
  assert_true(f.client.install_on_quit(group.manager()))
  f.app.press(button("Restart now"))
  group.turn(_ => ())
  f.app.run_for(50)
  assert_true(f.prompt.is_open())
  assert_true(
    f.app
    .status_messages()
    .contains("The installation did not start. Try again."),
  )
}

///|
test "the dialog opens on the button that changes nothing, also when it opens by itself" {
  for quiet in [true, false] {
    let f = rig()
    defer f.app.close()
    f.app.focus(button("Page"))
    if quiet {
      f.prompt.check_quietly()
    } else {
      f.prompt.check()
      f.app.run_for(50)
    }
    f.answer()
    assert_true(f.app.focused(button("Later")))
  }
}

///|
test "in a low window the notes give way and no text is squeezed" {
  let status : @testkit.Selector = Role(
    Status,
    "You have version 1.0.0. The download is 12 MB.",
  )
  let tall = rig(width=300, height=640)
  defer tall.app.close()
  tall.prompt.check()
  tall.answer()
  let whole = tall.app.bounds(status).h
  let f = rig(width=300, height=200)
  defer f.app.close()
  f.notes.set("- one line\n".repeat(80))
  f.prompt.check()
  f.answer()
  let text = f.app.bounds(status)
  assert_eq(text.h, whole)
  let notes = f.app.bounds(Text("Release notes"))
  let later = f.app.bounds(button("Later"))
  let install = f.app.bounds(button("Install"))
  assert_true(text.y + text.h <= notes.y && notes.y + notes.h <= later.y)
  assert_true(install.y + install.h <= 200.0)
}

///|
test "the check at the start speaks only for a version that was not skipped" {
  let f = rig()
  defer f.app.close()
  // Nothing new, no connection.
  f.prompt.check_quietly()
  f.answer(version="1.0.0")
  assert_false(f.prompt.is_open())
  f.prompt.check_quietly()
  f.events.last().unwrap()(End(Err(Network)))
  f.app.run_for(50)
  assert_true(f.client.state() is Failed(_))
  assert_false(f.prompt.is_open())
  f.prompt.check_quietly()
  f.answer()
  assert_true(f.titled("Notes 1.1.0 is available"))
  f.app.press(button("Skip this version"))
  f.app.run_for(50)
  assert_eq(f.skipped.peek(), "1.1.0")
  assert_false(f.prompt.is_open())
  f.prompt.check_quietly()
  f.answer()
  assert_false(f.prompt.is_open())
  // Asked for, the skipped version is still offered.
  f.prompt.check()
  f.answer()
  assert_true(f.titled("Notes 1.1.0 is available"))
  f.app.key("Escape")
  f.app.run_for(50)
  // Later is no answer for the version after it.
  f.prompt.check_quietly()
  f.answer(version="1.2.0")
  assert_true(f.titled("Notes 1.2.0 is available"))
}

///|
test "a question while the quiet check runs turns it into an answer" {
  let f = rig()
  defer f.app.close()
  f.prompt.check_quietly()
  f.prompt.check()
  assert_eq(f.events.length(), 1)
  assert_true(f.titled("Checking for updates"))
  f.answer(version="1.0.0")
  assert_true(f.titled("Notes is up to date"))
  assert_true(f.app.status_messages().contains("You have version 1.0.0."))
  f.app.press(button("Close"))
  f.app.run_for(50)
  assert_false(f.prompt.is_open())
}

///|
test "retry finds the version again and goes on with the download" {
  let f = rig()
  defer f.app.close()
  f.prompt.check()
  f.answer()
  f.app.press(button("Install"))
  f.receive(1000)
  f.events.last().unwrap()(End(Err(Network)))
  assert_true(f.titled("The update failed"))
  assert_true(
    f.app.status_messages().contains("The update server could not be reached."),
  )
  f.app.press(button("Retry"))
  f.answer()
  assert_true(f.titled("Downloading version 1.1.0"))
  // Another version is offered first.
  f.events.last().unwrap()(End(Err(Network)))
  f.app.run_for(50)
  f.app.press(button("Retry"))
  f.answer(version="1.2.0")
  assert_true(f.titled("Notes 1.2.0 is available"))
  f.app.press(button("Install"))
  f.app.run_for(50)
  f.app.press(button("Cancel"))
  f.app.run_for(50)
  assert_false(f.prompt.is_open())
  assert_true(f.client.state() is Nothing)
}

///|
test "an install at quit is remembered until the client moves on" {
  let f = rig()
  defer f.app.close()
  f.prompt.check()
  f.answer()
  f.app.press(button("Install"))
  f.app.run_for(50)
  f.receive(12000000)
  f.events.last().unwrap()(End(Ok(())))
  f.done[0](Ok(@updates.Package::read(package_json("1.1.0")).unwrap()))
  f.app.run_for(50)
  f.app.press(button("Install on quit"))
  f.app.run_for(50)
  assert_eq(f.installs, [false])
  assert_false(f.prompt.is_open())
  f.prompt.check()
  f.app.run_for(50)
  assert_true(
    f.app
    .status_messages()
    .contains("It will be installed when you quit Notes."),
  )
  assert_eq(f.app.count(button("Restart now")), 0)
}

///|
test "long notes scroll inside a small window and short ones take their own height" {
  let f = rig(width=390, height=420)
  defer f.app.close()
  f.prompt.check()
  f.answer()
  let short = f.app.bounds(Text("Release notes"))
  assert_true(short.h > 20.0 && short.h < 120.0)
  f.notes.set("- one line\n".repeat(80))
  f.app.run_for(100)
  let panel = f.app.bounds(Role(ModalDialog, "Notes 1.1.0 is available"))
  assert_true(panel.y >= 0.0 && panel.y + panel.h <= 420.0)
  assert_true(panel.x >= 0.0 && panel.x + panel.w <= 390.0)
  for name in ["Later", "Skip this version", "Install"] {
    let b = f.app.bounds(button(name))
    assert_true(
      b.y + b.h <= panel.y + panel.h && b.x + b.w <= panel.x + panel.w,
    )
  }
}

///|
test "a narrow window keeps the bar visible and wrapped text clear of the buttons" {
  let f = rig(width=390)
  defer f.app.close()
  f.prompt.check()
  f.app.run_for(50)
  assert_true(f.app.bounds(Role(ProgressBar, "Checking for updates")).w > 200.0)
  f.answer()
  f.app.press(button("Install"))
  f.receive(12000000)
  f.events.last().unwrap()(End(Ok(())))
  f.done[0](Ok(@updates.Package::read(package_json("1.1.0")).unwrap()))
  f.app.run_for(50)
  let text = f.app.bounds(
    Role(Status, "Notes closes and opens again with the new version."),
  )
  assert_true(text.h > 30.0)
  let later = f.app.bounds(button("Later"))
  assert_true(text.y + text.h + 8.0 <= later.y)
}

///|
test "the dialog speaks the language of the app" {
  let f = rig(language="zh-Hans")
  defer f.app.close()
  f.prompt.check()
  f.answer()
  assert_true(f.titled("Notes 1.1.0 可供安装"))
  assert_eq(f.app.count(button("跳过此版本")), 1)
}

///|
test "the simulated client goes from the check to the restart" {
  let mut open : @prompt.Prompt? = None
  let app = @testkit.open((ui, sc, _) => {
    open = Some(
      @prompt.prompt(
        ui,
        sc,
        90UL,
        @updates.fake(sc),
        app="Notes",
        version="1.0.0",
        install=(_, answer) => answer(true),
      ),
    )
  })
  defer app.close()
  open.unwrap().check_quietly()
  app.run_for(50)
  assert_eq(app.count(button("Skip this version")), 0)
  app.press(button("Install"))
  app.run_for(50)
  app.press(button("Restart now"))
  app.run_for(50)
  assert_false(open.unwrap().is_open())
}
