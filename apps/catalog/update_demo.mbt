///|
let demo_notes : String =
  #|## What is new
  #|
  #|- Search finds words **inside tables**
  #|- Notes open twice as fast
  #|- Fixed: a pasted picture could lose its caption
  #|
  #|Read the [full list](https://example.org/notes).

///|
/// A client whose server answers after a moment. Nothing leaves the window.
fn demo_client(
  d : Demo,
  sc : @signal.Scope,
  stop_at : () -> Int32,
) -> @updates.Client {
  let size = 48000000
  let file = (version : String) => {
    @updates.Package::read(
      @utf8.encode(
        "{\"identifier\":\"demo.notes\",\"version\":\"\{version}\",\"feed\":\"https://example.org/latest.json\",\"target\":\"macos-arm64\",\"publicKey\":\"04\{"0".repeat(128)}\"}",
      ),
    )
  }
  let pkg = file("1.0.0").unwrap()
  let block = Bytes::make(1000000, 0)
  @updates.connect(sc, {
    pkg,
    rollback: None,
    now: () => 0L,
    verify: (_, _, _) => Ok(()),
    stage: (_, _) => {
      Ok({
        write: _ => true,
        finish: done => done(file("1.1.0")),
        discard: () => (),
      })
    },
    send: (life, call, receive) => {
      let mut sent = -1
      // Send the next part. True while there is more to come.
      let step = () => {
        if sent < 0 {
          sent = 0
          receive(Data(0UL, Head(200, [])))
          if call.url.has_suffix(".json") {
            receive(
              Data(
                0UL,
                Chunk(
                  Bytes::make(128, 48) +
                  @utf8.encode(
                    "\n{\"format\":1,\"identifier\":\"demo.notes\",\"target\":\"macos-arm64\",\"version\":\"1.1.0\",\"archive\":\"demo.zip\",\"size\":\{size},\"sha256\":\"\{"0".repeat(64)}\"}",
                  ),
                ),
              ),
            )
            receive(End(Ok(())))
            return false
          }
        } else if sent >= size {
          receive(End(Ok(())))
          return false
        } else if sent >= stop_at() {
          receive(End(Err(Network)))
          return false
        } else {
          sent += block.length()
          receive(Data(0UL, Chunk(block)))
        }
        true
      }
      // A snapshot draws only the first frame.
      if d.open.contains("update-") {
        let hold = d.open.has_suffix("update-progress")
        while !(hold && sent >= 20000000) && step() {

        }
        return Ok(() => ())
      }
      let clock : Ref[@signal.Timer?] = Ref(None)
      let timer = d.ui.driver.timer(life, () => {
        if step() && clock.val is Some(t) {
          t.start(40)
        }
      })
      clock.val = Some(timer)
      timer.start(400)
      Ok(() => timer.stop())
    },
  })
}

///|
fn update_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let fails = sc.signal(d.open.has_suffix("update-failed"))
  let skipped = sc.signal("")
  let last = sc.signal("No update installed")
  let client = demo_client(d, sc, () => {
    if fails.get() {
      20000000
    } else {
      2147483647
    }
  })
  let prompt = @prompt.prompt(
    d.ui,
    sc,
    31398UL,
    client,
    app="Notes",
    version="1.0.0",
    install=(restart, answer) => {
      last.set(if restart { "Restart requested" } else { "Installs on quit" })
      answer(true)
    },
    notes=_ => demo_notes,
    on_link=link => last.set(link.url),
    skipped=() => skipped.get(),
    on_skip=v => skipped.set(v),
    motion=d.ui.driver.surface_ext(),
  )
  d.section(
    sc,
    page,
    "Software update",
    "A simulated server and app. Nothing is downloaded or installed.",
    body => {
      let row = d.line(sc, body)
      d.ui.button(sc, row, 31395UL, () => "Check for updates", () => {
        prompt.check()
      })
      |> ignore
      d.ui.button(sc, row, 31397UL, () => "Check as at start", () => {
        client.cancel()
        prompt.check_quietly()
      })
      |> ignore
      d.ui.button(
        sc,
        row,
        31399UL,
        () => "Forget skipped",
        () => skipped.set(""),
        enabled=() => skipped.get() != "",
      )
      |> ignore
      d.ui.checkbox(
        sc,
        body,
        31400UL,
        "Lose the connection during the download",
        () => fails.get(),
        () => fails.update(x => !x),
      )
      |> ignore
      d.note(sc, body, () => {
        if skipped.get() == "" {
          last.get()
        } else {
          "Skipped \{skipped.get()}"
        }
      })
    },
  )
  // The steps a snapshot can start on.
  guard d.open.contains("update-") else { return }
  if d.open.has_prefix("ar-") {
    d.ui.driver.bind_direction(sc, () => Rtl)
  }
  prompt.check()
  if !d.open.has_suffix("update-offer") {
    sc.effect(() => if client.state() is Available(_) { client.download() })
  }
}
