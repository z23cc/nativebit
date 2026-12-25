///|
priv struct View {
  ui : @widgets.Ui
  key : UInt64
  app : String
  version : String
  prompt : Prompt
  install : (Bool, (Bool) -> Unit) -> Unit
  notes : (String) -> String
  on_link : (@markdown.Link) -> Unit
  on_skip : ((String) -> Unit)?
  motion : @signal.WorkbenchExt?
  offer : () -> @updates.Offer?
  found : () -> String
}

///|
/// Escape, or the button that gives up nothing but the work under way.
fn View::leave(self : View) -> Unit {
  let prompt = self.prompt
  prompt.graph.untrack(() => {
    if prompt.step() is (Checking | Loading) {
      prompt.client.cancel()
    }
  })
  prompt.wanted.set("")
  prompt.open.set(false)
}

///|
fn View::start(self : View, restart : Bool) -> Unit {
  let prompt = self.prompt
  guard !prompt.starting else { return }
  prompt.starting = true
  (self.install)(restart, started => {
    prompt.starting = false
    guard !prompt.scope.is_disposed() else { return }
    prompt.graph.batch(() => {
      prompt.refused.set(!started)
      if started {
        prompt.scheduled.set(!restart)
        prompt.open.set(false)
      }
    })
  })
}

///|
fn View::download(self : View) -> Unit {
  let prompt = self.prompt
  prompt.graph.batch(() => {
    prompt.wanted.set(prompt.graph.untrack(self.found))
    prompt.client.download()
  })
}

///|
fn megabytes(bytes : Int32) -> String {
  ((bytes.to_int64() + 999999L) / 1000000L).to_string()
}

///|
fn reason(ui : @widgets.Ui, failure : @updates.Failure) -> String {
  match failure {
    Transport(_) | Response =>
      ui.update_word("The update server could not be reached.")
    Storage =>
      ui.update_word("There was no room or no access to save the update.")
    NotWritable | Translocated =>
      ui.update_word(
        "The app cannot be changed where it is. Move it to a folder you can write to.",
      )
    Unsupported => ui.update_word("This copy cannot update itself.")
    _ =>
      ui.update_word(
        "The update could not be verified, so it was not installed.",
      )
  }
}

///|
fn View::body(
  self : View,
  sc : @signal.Scope,
  panel : @signal.NodeHandle,
) -> Unit {
  let gap = () => self.ui.metrics.get().padding_pt * 1.5
  let stack = self.ui.surface(sc, panel)
  stack.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: gap(),
  })
  let step = sc.memo(() => self.prompt.step())
  @signal.for_each_in(sc, stack, () => [step.get().key()], (s, _) => {
    let page = self.detached(s)
    page.bind_layout(() => {
      ..@engine.LayoutStyle::default(),
      direction: Column,
      gap: gap(),
    })
    self.page(s, page, step.peek())
    page
  })
  // The first button is the one that changes nothing, and it gets the focus: a dialog that opens
  // by itself must not install because of a key meant for the page below.
  let driver = self.ui.driver
  let focus = () => {
    driver.focus_id(driver.scene().find_unique_by_key(self.part(16UL)))
  }
  // While the layer opens, only its autofocus counts, and that takes the notes.
  let opened = driver.timer(sc, () => focus() |> ignore)
  sc.effect(() => {
    step.get() |> ignore
    if !focus() {
      opened.start(0)
    }
  })
}

///|
/// The root of a branch. `for_each_in` and `show_in` put it into the tree themselves.
fn View::detached(self : View, sc : @signal.Scope) -> @signal.NodeHandle {
  @signal.NodeHandle::box(sc, self.ui.driver.scene(), self.ui.next_key(), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
  })
}

///|
fn View::say(
  self : View,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
  text : () -> String,
) -> Unit {
  let node = self.ui.text(
    sc,
    page,
    text,
    size=self.ui.metrics.peek().font_size_pt,
    color=p => p.text_muted,
    wrap=true,
    // In a low window the notes give way.
    layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
  )
  // A change of the step is spoken, not only the control that gets the focus.
  self.ui.driver.set_ax_role(node, Some(Status)) |> ignore
}

///|
fn View::page(
  self : View,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
  step : Step,
) -> Unit {
  let ui = self.ui
  let word = (english : String) => () => ui.update_word(english)
  let close = () => self.leave()
  let buttons : Array[(() -> String, () -> Unit, Bool)] = match step {
    Checking => {
      ui.progress(
        sc,
        page,
        self.part(1UL),
        ui.update_word("Checking for updates"),
        () => 0,
        indeterminate=() => true,
        layout=l => l.with_w(Auto),
        motion?=self.motion,
      )
      |> ignore
      [(word("Cancel"), close, false)]
    }
    Newest => {
      self.say(sc, page, () => {
        ui.update_word("You have version {name}.", name=self.version)
      })
      [(word("Close"), close, true)]
    }
    Offered => {
      self.say(sc, page, () => {
        ui.update_word(
          "You have version {name}. The download is {value} MB.",
          name=self.version,
          value=megabytes((self.offer)().map_or(0, o => o.size)),
        )
      })
      self.release_notes(sc, page)
      [
        (word("Later"), close, false),
        ..match self.on_skip {
          Some(skip) =>
            [
              (
                word("Skip this version"),
                () => {
                  let version = self.prompt.graph.untrack(self.found)
                  close()
                  skip(version)
                },
                false,
              ),
            ]
          None => []
        },
        (word("Install"), () => self.download(), true),
      ]
    }
    Loading => {
      // The last bytes are followed by the checks of the archive.
      let part = sc.memo(() => {
        match self.prompt.client.state() {
          Downloading(got, total) => (got, total)
          _ => (0, 0)
        }
      })
      ui.progress(
        sc,
        page,
        self.part(1UL),
        ui.update_word("Downloading version {name}", name=(self.found)()),
        () => {
          let (got, total) = part.get()
          if total > 0 {
            Float::from_int(got) / Float::from_int(total)
          } else {
            0
          }
        },
        layout=l => l.with_w(Auto),
        motion?=self.motion,
      )
      |> ignore
      ui.text(
        sc,
        page,
        () => {
          let (got, total) = part.get()
          if got >= total {
            ui.update_word("Checking the download")
          } else {
            ui.update_word(
              "{name} of {value} MB",
              name=megabytes(got),
              value=megabytes(total),
            )
          }
        },
        size=ui.metrics.peek().font_size_pt,
        color=p => p.text_muted,
        wrap=true,
      )
      |> ignore
      [(word("Cancel"), close, false)]
    }
    Finished => {
      self.say(sc, page, () => {
        if self.prompt.refused.get() {
          ui.update_word("The installation did not start. Try again.")
        } else {
          ui.update_word(
            "{name} closes and opens again with the new version.",
            name=self.app,
          )
        }
      })
      [
        (word("Later"), close, false),
        (word("Install on quit"), () => self.start(false), false),
        (word("Restart now"), () => self.start(true), true),
      ]
    }
    Waiting => {
      self.say(sc, page, () => {
        ui.update_word(
          "It will be installed when you quit {name}.",
          name=self.app,
        )
      })
      [(word("Close"), close, true)]
    }
    Broken => {
      self.say(sc, page, () => {
        if self.prompt.client.state() is Failed(e) {
          reason(ui, e)
        } else {
          ""
        }
      })
      [
        (word("Close"), close, false),
        (word("Retry"), () => self.prompt.check(), true),
      ]
    }
  }
  self.buttons(sc, page, buttons)
}

///|
fn View::part(self : View, salt : UInt64) -> UInt64 {
  @widgets.part_key(self.key, 0x55504400UL + salt)
}

///|
fn View::buttons(
  self : View,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
  buttons : Array[(() -> String, () -> Unit, Bool)],
) -> Unit {
  let bar = self.ui.surface(sc, page)
  bar.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    justify_content: End,
    flex_wrap: true,
    gap: self.ui.metrics.get().space(Sm),
    flex_shrink: 0.0,
  })
  for i, item in buttons {
    let (label, run, main) = item
    self.ui.button(
      sc,
      bar,
      self.part(16UL + i.to_uint64()),
      label,
      run,
      variant=if main { Solid } else { Outline },
      layout=l => { ..l, flex_shrink: 1.0, overflow: Clip, },
    )
    |> ignore
  }
}

///|
fn View::release_notes(
  self : View,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let text = sc.memo(() => (self.notes)((self.found)()))
  @signal.show_in(sc, page, () => text.get() != "", s => {
    let root = self.detached(s)
    let area = self.ui.scroll_area(
      s,
      root,
      self.part(2UL),
      height=220.0,
      label=self.ui.update_word("Release notes"),
    )
    // Short notes take no more room than they need.
    for node in [area.root, area.viewport] {
      let clip = physical_equal(node, area.viewport)
      node.bind_layout(() => {
        ..@engine.LayoutStyle::default().with_max_h(Pt(220.0)),
        direction: Column,
        flex_shrink: 1.0,
        overflow: if clip {
          Clip
        } else {
          Visible
        },
      })
    }
    self.ui.text_view(
      s,
      area.viewport,
      self.part(3UL),
      () => Document(@markdown.parse(text.get())),
      on_link=self.on_link,
      padding=0.0,
    )
    |> ignore
    root
  })
}
