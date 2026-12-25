///|
fn system_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  tray_section(d, sc, page)
  machine_section(d, sc, page)
  let last = sc.signal("Choose an action")
  let links = @links.fake((verb, value) => last.set("\{verb} · \{value}"))
  let info = @launch.AppInfo::decode(
    "/demo\u0000Notes\u00001.0.0\u00001\u0000demo.notes",
  )
  let file = @launch.asset("notes.txt", info?=info.to_option()).unwrap()
  d.section(
    sc,
    page,
    "System services",
    "Simulation only. Files stay untouched.",
    body => {
      let row = d.line(sc, body)
      d.ui.button(sc, row, 31301UL, () => "Open URL", () => {
        (links.open_url.call)(@links.Url::new("https://example.org"), _ => ())
        |> ignore
      })
      |> ignore
      d.ui.button(sc, row, 31302UL, () => "Open file", () => {
        (links.open.call)(file, _ => ()) |> ignore
      })
      |> ignore
      let files = d.line(sc, body)
      d.ui.button(sc, files, 31303UL, () => "Reveal", () => {
        (links.reveal.call)(file, _ => ()) |> ignore
      })
      |> ignore
      d.ui.button(sc, files, 31304UL, () => "Trash", () => {
        (links.trash.call)(file, _ => ()) |> ignore
      })
      |> ignore
      d.note(sc, body, () => last.get())
      let client = @updates.fake(sc)
      let actions = d.line(sc, body)
      let available = () => client.state() is Available(_)
      d.ui.button(
        sc,
        actions,
        31395UL,
        () => if available() { "Download" } else { "Check updates" },
        () => if available() { client.download() } else { client.check() },
      )
      |> ignore
      d.ui.button(sc, actions, 31397UL, () => "Cancel", () => client.cancel())
      |> ignore
      d.note(sc, body, () => {
        match client.state() {
          Available(o) => "Version " + o.version + " available"
          Ready(o) => "Version " + o.version + " ready"
          _ => "No pending update"
        }
      })
    },
  )
  let state = sc.signal("Permission not requested")
  let notes = @notify.fake(Undecided, (_, _) => ())
  let marks = @indicators.fake((_, _) => ())
  sc.on_cleanup(notes.close)
  sc.on_cleanup(marks.close)
  d.section(
    sc,
    page,
    "Notifications",
    "Simulated permission and app indicators.",
    body => {
      let row = d.line(sc, body)
      d.ui.button(sc, row, 31305UL, () => "Allow", () => {
        (notes.permission.call)(Request, _ => state.set("Permission granted"))
        |> ignore
      })
      |> ignore
      d.ui.button(sc, row, 31306UL, () => "Notify", () => {
        (notes.show.call)(
          {
            id: "demo",
            title: "Sync",
            body: "Ready",
            actions: [Button("view", "View")],
          },
          r => {
            state.set(
              if r is Ok(Granted) {
                "Notice sent"
              } else {
                "Allow first"
              },
            )
          },
        )
        |> ignore
      })
      |> ignore
      d.ui.button(sc, row, 31307UL, () => "Update app", () => {
        (marks.badge.call)(3, _ => ()) |> ignore
        (marks.progress.call)(Some(50), _ => {
          state.set("Badge 3 · Progress 50%")
        })
        |> ignore
      })
      |> ignore
      d.note(sc, body, () => state.get())
    },
  )
  let tw : @settings.Snapshot = {
    languages: ["zh-TW"],
    region: "TW",
    first_day: 7,
    hour24: false,
    text_scale: 1.0,
    reduced_motion: false,
    increased_contrast: false,
  }
  let de : @settings.Snapshot = {
    languages: ["de-DE"],
    region: "DE",
    first_day: 1,
    hour24: true,
    text_scale: 1.25,
    reduced_motion: true,
    increased_contrast: true,
  }
  let source = @settings.Source::new(tw)
  let prefs = source.watch(sc)
  d.section(
    sc,
    page,
    "Window preferences",
    "Switch profiles here without changing the system.",
    body => {
      let row = d.line(sc, body)
      for i, item in [tw, de] {
        d.ui.button(
          sc,
          row,
          31308UL + i.to_uint64(),
          () => item.languages[0],
          () => source.publish(item),
          enabled=() => prefs.region.get() != item.region,
        )
        |> ignore
      }
      d.note(sc, body, () => {
        let day = if prefs.first_day.get() == 7 { "Sun" } else { "Mon" }
        let clock = if prefs.hour24.get() { "24h" } else { "12h" }
        let size = (prefs.text_scale.get() * 100).to_int()
        "\{prefs.region.get()} · \{day} · \{clock} · \{size}%"
      })
      d.note(sc, body, () => {
        let motion = if prefs.reduced_motion.get() {
          "Reduced motion"
        } else {
          "Full motion"
        }
        let contrast = if prefs.increased_contrast.get() {
          "High contrast"
        } else {
          "Normal contrast"
        }
        "\{motion} · \{contrast}"
      })
      let ui = d.ui.with_words(
        @words.for_language(() => prefs.languages.get()[0]),
      )
      ui.copy_button(sc, row, 31310UL, () => prefs.languages.get()[0]) |> ignore
    },
  )
  d.section(sc, page, "Voice memo", "Silent simulation · 12 seconds", body => {
    let now = Ref(0UL)
    let audio = @sound.Audio::new(sc, now_ns=() => now.val)
    audio.simulate_track(12.0)
    let player = audio.track()
    let paused = sc.signal(true)
    let wish = @signal.MediaWish::new("memo.wav")
    audio.set_track(wish)
    let timer = d.ui.driver.timer(sc, () => {
      now.val += 250000000UL
      audio.step()
    })
    sc.effect(() => {
      if paused.get() || player.state().ended {
        timer.stop()
      } else {
        timer.start(250)
      }
    })
    let row = d.line(sc, body)
    d.ui.button(
      sc,
      row,
      31311UL,
      () => {
        if player.state().ended {
          "Replay"
        } else if paused.get() {
          "Play"
        } else {
          "Pause"
        }
      },
      () => {
        if player.state().ended {
          player.seek(0.0) |> ignore
          paused.set(false)
        } else {
          paused.set(!paused.get())
        }
        audio.set_track({ ..wish, paused: paused.get(), })
      },
      primary=true,
    )
    |> ignore
    d.ui.toggle_switch(sc, row, 31312UL, "Mute", () => audio.muted(), () => {
      audio.mute(!audio.muted())
    })
    |> ignore
    d.ui.slider(
      sc,
      body,
      31313UL,
      "Seconds",
      () => player.state().time,
      t => player.seek(t) |> ignore,
      max=12.0,
      step=0.25,
      width_pt=180.0,
    )
    |> ignore
    d.note(sc, body, () => {
      let elapsed = player.state().time.to_int()
      let sound = if audio.muted() { "Muted" } else { "Sound on" }
      "\{elapsed} / 12 s · \{sound}"
    })
  })
  d.section(
    sc,
    page,
    "Waveform",
    "Click to move, drag to select, use the arrow keys with or without Shift.",
    body => {
      let peaks = @sound.Peaks::new(sc)
      let samples = Array::makei(48000, i => {
        let t = i.to_double() / 4000
        let word = @math.sin(t * 0.7).abs()
        let loud = word * (0.35 + 0.65 * @math.sin(t * 5.3).abs())
        Float::from_double(@math.sin(t * 700) * loud)
      })
      ignore(peaks.push(samples, channels=1, rate=4000))
      let at = sc.signal(4.2)
      let range = sc.signal(Some((6.0, 8.5)))
      d.ui.waveform(
        sc,
        body,
        31315UL,
        "Voice memo",
        () => peaks.seconds(),
        (from, to) => peaks.range(from, to),
        () => at.get(),
        t => at.set(t),
        selection=() => range.get(),
        on_select=r => range.set(r),
      )
      |> ignore
    },
  )
  system_color(d, sc, page)
  let insets = @insets.Source::new(@insets.Snapshot::zero())
  let page_insets = insets.watch(sc)
  d.section(
    sc,
    page,
    "Page insets",
    "Simulated here; a phone reports the real safe area and keyboard.",
    body => {
      let row = d.line(sc, body)
      d.ui.button(sc, row, 31320UL, () => "Keyboard opens", () => {
        insets.publish({
          ..@insets.Snapshot::zero(),
          top: 47.0,
          bottom: 34.0,
          keyboard: 300.0,
        })
      })
      |> ignore
      d.ui.button(sc, row, 31321UL, () => "Keyboard closes", () => {
        insets.publish(@insets.Snapshot::zero())
      })
      |> ignore
      d.note(sc, body, () => {
        "Top \{page_insets.top.get()} · bottom \{page_insets.bottom.get()} · keyboard \{page_insets.keyboard.get()}"
      })
    },
  )
  d.section(
    sc,
    page,
    "Now playing",
    "Try the media keys in a silent preview.",
    body => {
      let title = sc.signal("First light")
      let key = Ref(-64.0)
      let paused = sc.signal(false)
      let panel = @sound.Panel::new(sc, {
        send: (_, name, _, _, mask, _, _, rate) => {
          title.set(name)
          paused.set(rate == 0)
          mask | 64
        },
        poll: () => key.val,
      })
      let audio = @sound.Audio::new(sc)
      audio.simulate_track(90)
      fn song(name : String) -> Bool {
        let w = @signal.MediaWish::new(name, paused=false)
        audio.set_track(w)
        audio.step()
        let play = paused => {
          audio.set_track({ ..w, paused, })
          true
        }
        let next = if name == "First light" {
          "High tide"
        } else {
          "First light"
        }
        panel.publish(Track(audio), name, "North Pier", [
          (Play, _ => play(false)),
          (Pause, _ => play(true)),
          (Next, _ => song(next)),
        ])
        is Ok(_)
      }
      ignore(song("First light"))
      d.note(sc, body, () => "\{title.get()} · North Pier")
      let row = d.line(sc, body)
      d.ui.button(
        sc,
        row,
        31331UL,
        () => if paused.get() { "Play" } else { "Pause" },
        () => {
          key.val = if paused.get() { -1 } else { -2 }
          ignore(panel.step())
        },
        primary=true,
      )
      |> ignore
      d.ui.button(sc, row, 31332UL, () => "Next", () => {
        key.val = -16
        ignore(panel.step())
      })
      |> ignore
    },
  )
  d.section(sc, page, "Speech", "Step through word boundaries without sound.", body => {
    let words = [4 << 16, (9 << 16) | 5, (16 << 16) | 10]
    let i = Ref(0)
    let text = "Blue moon rising"
    let line = sc.signal(text)
    let speech = @sound.Speech::new(sc, {
      voice: _ => "",
      begin: (_, _, _, _, _) => 1L,
      command: (h, _) => if h == 0L { 5 } else { words[i.val] },
    })
    speech.speak(text, on_word=w => {
      if w is Some(r) {
        line.set("\{text[:r.start]}[\{text[r.start:r.end]}]\{text[r.end:]}")
      }
    })
    |> ignore
    speech.step() |> ignore
    d.note(sc, body, () => line.get())
    d.ui.button(sc, d.line(sc, body), 31333UL, () => "Next word", () => {
      i.val = (i.val + 1) % 3
      speech.step() |> ignore
    })
    |> ignore
  })
  d.section(sc, page, "Export notes", "Check the archive before sharing it.", body => {
    let feedback = sc.signal("Ready to compress")
    let notes = () => {
      @utf8.encode("Order paid, ready for dispatch.\n".repeat(60))
    }
    d.ui.button(sc, d.line(sc, body), 31394UL, () => "Pack notes", () => {
      let src = notes()
      let packed = @compress.Gzip.compress(src, max_output=4096).unwrap()
      if @compress.Gzip.decompress(packed, max_output=src.length()) == Ok(src) {
        feedback.set(
          "\{src.length()} bytes → \{packed.length()} bytes · verified",
        )
      }
    })
    |> ignore
    d.note(sc, body, () => feedback.get())
    let receipt = sc.signal("No receipt")
    d.ui.button(sc, d.line(sc, body), 31377UL, () => "Create receipt", () => {
      let digest = @digest.Sha256.hash(notes())
      let id = (d.uuid)().unwrap_or("ID unavailable")
      receipt.set("\{id}\nSHA-256 · \{@hex.encode(digest[:8])}…")
    })
    |> ignore
    d.note(sc, body, () => receipt.get())
  })
  d.section(
    sc,
    page,
    "Download redirect",
    "Simulation only. Review the destination before continuing.",
    body => {
      let preview = sc.signal("Ready to check")
      let port = @http.fake((_, call, send) => {
        let (code, headers) = if call.manual_redirects {
          (302, [("Location", "/notes.gz")])
        } else {
          (200, [])
        }
        send(Data(1UL, Head(code, headers))) |> ignore
        send(End(Ok(()))) |> ignore
      })
      sc.on_cleanup(() => port.close())
      let mut ticket = 0
      d.ui.button(sc, d.line(sc, body), 31378UL, () => "Check destination", () => {
        ticket += 1
        let request = @http.Call::new(
          @http.Method::get(),
          "https://example.test/export",
        ).manual()
        port.start(ticket, request).unwrap()
        while port.poll() is Some((id, update)) {
          if update is Data(_, part) {
            preview.set(part.location().unwrap_or("Destination unavailable"))
            port.ack(id)
          }
        }
      })
      |> ignore
      d.note(sc, body, () => preview.get())
    },
  )
  d.section(sc, page, "MIDI", "Simulated input. No device required.", body => {
    let parser = @hardware.Decoder::new()
    let value = sc.signal(0)
    d.ui.button(sc, d.line(sc, body), 31396UL, () => "Move dial", () => {
      let pos = (value.get() + 16) % 128
      for b in [b'\xb0', b'\x01', pos.to_byte()] {
        if parser.feed(0, b) is Some(Message(_, msg)) {
          value.set(msg[2].to_int())
        }
      }
    })
    |> ignore
    d.note(sc, body, () => "Controller 1 · \{value.get()}")
  })
  d.section(
    sc,
    page,
    "TCP half-close",
    "Simulated receipt. Close the write side and read the reply.",
    body => {
      let status = sc.signal("Ready to send")
      d.ui.button(sc, d.line(sc, body), 31379UL, () => "Request receipt", () => {
        let mut sent = false
        let mut finished = false
        let connection = @tcp.Connection::open(
          Plain,
          {
            start: (op, reply) => {
              match op {
                Write(bytes) => sent = bytes == b"order"
                Finish => finished = sent
                Read(_) if finished => return reply(Ok(b"OK"))
                _ => ()
              }
              reply(Ok(b""))
            },
            close: () => (),
          },
          r => r.unwrap(),
        )
        connection.write(b"order", r => r.unwrap())
        connection.finish_write(r => r.unwrap())
        connection.read(r => {
          if r is Ok(b"OK") {
            status.set("Write closed · receipt received")
          }
        })
        connection.close()
      })
      |> ignore
      d.note(sc, body, () => status.get())
    },
  )
  d.section(sc, page, "Serial and HID", "Simulated devices. Choose an input.", body => {
    let status = sc.signal("Waiting for data")
    let items : Array[(Int32, Double, Bytes)] = []
    let link : @hardware.Link = {
      take: () => items.pop(),
      send: (_, _, _) => true,
      close: _ => (),
    }
    let port : @hardware.Port = {
      start: (_, _, _) => Some(link),
      now_ms: () => 0,
    }
    let serial = port.devices(sc, Serial).unwrap()
    let hid = port.devices(sc, Hid).unwrap()
    let row = d.line(sc, body)
    d.ui.button(sc, row, 31364UL, () => "Serial", () => {
      items.push((3, 0, b"24.5"))
      serial.step(e => {
        if e is Input(b) {
          status.set("Sensor · \{@utf8.decode_lossy(b)} °C")
        }
      })
    })
    |> ignore
    d.ui.button(sc, row, 31365UL, () => "HID", () => {
      items.push((6, 0, b"\x01\x40"))
      hid.step(e => {
        if e is Report(id, b) {
          status.set("Report \{id.to_int()} · \{b[0].to_int()}")
        }
      })
    })
    |> ignore
    d.note(sc, body, () => status.get())
  })
}

///|
fn system_color(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let store = @store.fake()
  sc.on_cleanup(() => store.close())
  let saved = try! store.watch(sc, "accent")
  let get = () => {
    @widgets.parse_color(saved.get().unwrap_or("#2786da")).unwrap()
  }
  let picker = @widgets.ColorPicker::new(sc, get, c => {
    try! store.set("accent", @widgets.format_color(c))
  })
  let pick = @panels.picker(@panels.fake(_ => 0xe04d58))
  d.section(
    sc,
    page,
    "Screen color",
    "Simulate a sample and save it in memory.",
    body => {
      d.ui.color_picker(sc, body, 31341UL, "Accent", picker, pick?) |> ignore
      d.note(sc, body, () => @widgets.format_color(get()))
    },
  )
}

///|
fn machine_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let s = @machine.Source::new(desktop=true)
  let startup = sc.signal(false)
  s.controls(bind=(_, _) => 0, login=op => {
    if op == 1 || op == 2 {
      startup.set(op == 2)
    }
    if startup.get() {
      1
    } else {
      0
    }
  })
  let view = s.watch(sc)
  let asleep = () => view.session.get().unwrap().sleeping
  let toggle = () => {
    let wake = asleep()
    s.publish(if wake { Wake } else { Sleep })
    s.accept(if wake { 17 } else { 16 }, "")
  }
  d.section(
    sc,
    page,
    "Device status",
    "Simulated sleep, network and startup.",
    body => {
      let label = () => if asleep() { "Wake" } else { "Sleep" }
      d.ui.button(sc, d.line(sc, body), 31380UL, label, toggle) |> ignore
      let enabled = () => s.login(Read) is Ok(On)
      d.ui.checkbox(sc, body, 31381UL, "Start at login", enabled, () => {
        s.login(Set(!enabled())) |> ignore
      })
      |> ignore
      let offline = () => view.network.get() is Some({ online: false, .. })
      d.note(sc, body, () => if offline() { "Offline" } else { "Online" })
    },
  )
}

///|
fn tray_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let recent = sc.signal("")
  let files = @recents.Recents::new(
    record=path => {
      recent.set(path)
      true
    },
    menu=_ => true,
  )
  let tray = @tray.Source::new()
  let label = sc.signal("Hidden")
  tray.connect(
    (icon, _) => {
      label.set(icon.tooltip)
      true
    },
    () => label.set("Hidden"),
  )
  let image = @engine.PixelBuffer::new(16, 16).unwrap()
  for x in 3..<13 {
    for y in 3..<13 {
      image.set(x, y, @nb.Color::rgb(38, 139, 88))
    }
  }
  let icon : @tray.Icon = {
    image,
    template: true,
    tooltip: "Sync ready",
    title: "",
    menu: @menu_codec.standard_menu(
      AppQuit,
      1U,
      0U,
      words=key => d.ui.menu_word(key),
      app="Sync",
    ),
  }
  let mut current : @tray.Item? = None
  d.section(
    sc,
    page,
    "Tray icon",
    "Simulated tray. Show it, then pause sync.",
    body => {
      let row = d.line(sc, body)
      d.ui.button(
        sc,
        row,
        31390UL,
        () => if label.get() == "Hidden" { "Show" } else { "Hide" },
        () => {
          if current is Some(active) {
            (active.remove)()
            current = None
          } else if tray.show(sc, icon, event => {
              if event is Click(_) && current is Some(active) {
                let tooltip = if label.get() == "Sync ready" {
                  "Paused"
                } else {
                  "Sync ready"
                }
                (active.update)({ ..icon, tooltip, }) |> ignore
              }
            })
            is Ok(item) {
            current = Some(item)
          }
        },
      )
      |> ignore
      d.ui.button(
        sc,
        row,
        31391UL,
        () => label.get(),
        () => tray.send(Click(@nb.Rect::new(0, 0, 16, 16))),
        enabled=() => label.get() != "Hidden",
      )
      |> ignore
      let empty = () => recent.get() == ""
      d.ui.button(
        sc,
        row,
        31392UL,
        () => if empty() { "Add recent" } else { "Clear" },
        () => {
          if empty() {
            files.add("/demo/notes.txt") |> ignore
          } else {
            files.clear() |> ignore
          }
        },
      )
      |> ignore
      d.note(sc, body, () => {
        if empty() {
          "No recent documents"
        } else {
          recent.get()
        }
      })
    },
  )
}
