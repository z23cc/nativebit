///|
/// Fixed dates, so the page looks the same on every day.
fn demo_day(day : Int32) -> @widgets.CalendarDate {
  @widgets.CalendarDate::new(2026, 12, day).unwrap()
}

///|
fn demo_time(hour : Int32, minute : Int32) -> @widgets.TimeOfDay {
  @widgets.TimeOfDay::new(hour, minute).unwrap()
}

///|
fn inputs_page(
  demo : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = demo.ui
  if demo.open == "trees" {
    return tree_examples(demo, sc, page)
  }
  let off = () => false
  demo.section(
    sc,
    page,
    "Message",
    "Right-click an underlined word for suggestions. Tab back to select all.",
    body => {
      let draft = @signal.TextBuffer::new(
        sc,
        initial="The pagge is ready for releese.",
        multiline=true,
      )
      draft.select_all_on_focus()
      let field = ui.text_input(
        sc,
        body,
        105930UL,
        draft,
        label="Message",
        show_label=false,
        layout=l => l.with_w(Pct(100.0)),
      )
      ui.spellcheck(field, demo.spelling) |> ignore
      ui.placeholder(sc, field, () => "Write a message…")
      ui.grow_lines(sc, field, min=2, max=4)
      let hint = sc.signal("Paste a PNG or files to attach them.")
      let attachment : @signal.Signal[@signal.ClipData?] = sc.signal(None)
      ui.driver.on_paste_data(field, data => {
        attachment.set(Some(data))
        hint.set(
          match data {
            Png(bytes) => "PNG · \{bytes.length()} bytes"
            Files(paths) => "Files · \{paths.length()}"
            WebFiles(files) => "Files · \{files.length()}"
          },
        )
      })
      ui.button(
        sc,
        body,
        105931UL,
        () => "Copy attachment",
        () => {
          if attachment.peek() is Some(data) {
            ui.driver.copy_data(data, result => {
              hint.set(
                if result is Done {
                  "Copied"
                } else {
                  "Copy unavailable"
                },
              )
            })
          }
        },
        enabled=() => attachment.get() is Some(_),
      )
      |> ignore
      ui.text(
        sc,
        body,
        () => hint.get(),
        size=14,
        color=p => p.text_primary,
        wrap=true,
      )
      |> ignore
      ui.field_colors(sc, field, caret=() => ui.palette.get().accent, selection=() => {
        ui.palette.get().selection()
      })
    },
  )
  demo.section(
    sc,
    page,
    "Checkbox",
    "Partial selection. Press to select all.",
    body => {
      let state = sc.signal(2)
      ui.checkbox(
        sc,
        body,
        105900UL,
        "All notifications",
        () => state.get() == 1,
        () => state.set(if state.peek() == 1 { 0 } else { 1 }),
        mixed=() => state.get() == 2,
      )
      |> ignore
    },
  )
  tree_examples(demo, sc, page)
  demo.section(
    sc,
    page,
    "Exact numbers and smart punctuation",
    "Exact integers never pass through a double. Drag the handle of the first, Shift fast, Alt fine. Type quotes in the last.",
    body => {
      let exact = sc.signal(9007199254740993L)
      ui.int64_input(
        sc,
        body,
        1504UL,
        "Exact count (drag the handle, Shift fast, Alt fine)",
        () => exact.get(),
        v => exact.set(v),
        scrub=true,
      )
      |> ignore
      let big = sc.signal(18446744073709551615UL)
      ui.uint64_input(sc, body, 1505UL, "Exact unsigned", () => big.get(), v => {
        big.set(v)
      })
      |> ignore
      let quote = @signal.TextBuffer::new(sc)
      ui.enable_smart_punctuation(quote)
      ui.text_input(
        sc,
        body,
        1506UL,
        quote,
        label="Smart punctuation (type \"quotes\" -- wait... )",
      )
      |> ignore
    },
  )
  demo.section(
    sc,
    page,
    "Logarithmic sliders",
    "Each step doubles the value. Use Up and Down.",
    body => {
      let row = ui.row(sc, body, gap=16.0)
      let gain = sc.signal(8.0)
      let band = sc.signal((2.0, 32.0))
      ui.slider(
        sc,
        row,
        105920UL,
        "Gain",
        () => gain.get(),
        v => gain.set(v),
        min=1,
        max=64,
        step=1.0 / 6.0,
        vertical=true,
        logarithmic=true,
        width_pt=140,
      )
      |> ignore
      ui.range_slider(
        sc,
        row,
        105921UL,
        "Band",
        () => band.get(),
        v => band.set(v),
        min=1,
        max=64,
        step=1.0 / 6.0,
        vertical=true,
        logarithmic=true,
        width_pt=140,
      )
      |> ignore
      ui.text(
        sc,
        row,
        () => {
          let (lo, hi) = band.get()
          "Gain  \{gain.get().round().to_int()}×\nBand  \{lo.round().to_int()}–\{hi.round().to_int()}"
        },
        size=14,
        color=p => p.text_primary,
      )
      |> ignore
    },
  )
  demo.section(
    sc,
    page,
    "Number input",
    "Hold a button to repeat. Shift steps by ten.",
    body => {
      let count = sc.signal(3.0)
      ui.number_input(
        sc,
        body,
        1501UL,
        "Seats",
        () => count.get(),
        v => count.set(v),
        min=1.0,
        max=50.0,
      )
      |> ignore
      let ratio = sc.signal(0.2)
      ui.number_input(
        sc,
        body,
        1502UL,
        "Opacity",
        () => ratio.get(),
        v => ratio.set(v),
        min=0.0,
        max=1.0,
        step=0.1,
        precision=2,
      )
      |> ignore
      ui.number_input(
        sc,
        body,
        1503UL,
        "Disabled",
        () => 12.0,
        _ => (),
        enabled=off,
      )
      |> ignore
    },
  )
  demo.section(sc, page, "One-time code", "Paste 123-456 into any cell.", body => {
    let code = sc.signal("123")
    let done = sc.signal("")
    ui.otp_input(
      sc,
      body,
      1511UL,
      "Code",
      () => code.get(),
      v => code.set(v),
      on_complete=v => done.set(v),
      groups=[3, 3],
    )
    |> ignore
    demo.note(sc, body, () => {
      if done.get().is_empty() {
        "Waiting for six digits."
      } else {
        "Entered \{done.get()}."
      }
    })
    let pin = sc.signal("42")
    ui.otp_input(
      sc,
      body,
      1512UL,
      "PIN",
      () => pin.get(),
      v => pin.set(v),
      length=4,
      masked=true,
      error=() => if pin.get().length() < 4 { "Four digits" } else { "" },
    )
    |> ignore
    ui.otp_input(
      sc,
      body,
      1513UL,
      "Disabled",
      () => "A7",
      _ => (),
      length=4,
      kind=Alphanumeric,
      enabled=off,
    )
    |> ignore
  })
  demo.section(sc, page, "Time field", "Type digits, or use the arrow keys.", body => {
    let at = sc.signal(demo_time(9, 30))
    ui.time_field(
      sc,
      body,
      1521UL,
      "Opens, 09:00 to 17:00",
      () => at.get(),
      v => at.set(v),
      min=demo_time(9, 0),
      max=demo_time(17, 0),
    )
    |> ignore
    ui.time_field(
      sc,
      body,
      1522UL,
      "With seconds, 12 hour",
      () => at.get(),
      v => at.set(v),
      seconds=true,
      hour12=true,
    )
    |> ignore
    ui.time_field(
      sc,
      body,
      1523UL,
      "Disabled",
      () => at.get(),
      _ => (),
      enabled=off,
    )
    |> ignore
  })
  demo.section(
    sc,
    page,
    "Multi-select",
    "Picked options are tags. Backspace removes the last.",
    body => {
      let picked : @signal.Signal[Array[UInt64]] = sc.signal([1UL, 3UL, 4UL])
      let model = sc.signal(@widgets.SelectModel::closed())
      let options = [
        "Rust", "MoonBit", "Swift", "Kotlin", "Zig", "OCaml", "Haskell", "Go",
      ].mapi((i, name) => @widgets.SelectOption::new((i + 1).to_uint64(), name))
      ui.multi_select(
        sc,
        body,
        1531UL,
        "Languages",
        () => options,
        () => picked.get(),
        v => picked.set(v),
        model,
        placeholder="Pick languages",
        max_tags=2,
        width=260.0,
      )
      |> ignore
      let shut = sc.signal(@widgets.SelectModel::closed())
      ui.multi_select(
        sc,
        body,
        1532UL,
        "Disabled",
        () => options,
        () => [2UL],
        _ => (),
        shut,
        enabled=off,
        width=260.0,
      )
      |> ignore
    },
  )
  demo.section(sc, page, "Tags", "Delete removes the focused tag.", body => {
    let tags = sc.signal([
      @widgets.Choice::new(1UL, "Owner", disabled=true),
      @widgets.Choice::new(2UL, "Design"),
      @widgets.Choice::new(3UL, "Urgent"),
      @widgets.Choice::new(4UL, "Q4"),
    ])
    ui.tag_group(sc, body, 1541UL, "Labels", () => tags.get(), k => {
      tags.update(all => all.filter(t => t.key != k))
    })
    |> ignore
    let line = demo.line(sc, body)
    ui.tag(sc, line, 1542UL, () => "Plain") |> ignore
    ui.tag(sc, line, 1543UL, () => "Success", tone=Success) |> ignore
    ui.tag(sc, line, 1544UL, () => "Disabled", on_remove=() => (), enabled=off)
    |> ignore
  })
  demo.section(sc, page, "Shortcut input", "Click, then press the keys.", body => {
    let primary = ui.driver.primary_mod()
    let chord = sc.signal(@engine.chord_char(primary | @engine.mod_shift, 'k'))
    ui.shortcut_input(
      sc,
      body,
      1551UL,
      "Open palette",
      () => chord.get(),
      v => chord.set(v),
      validate=c => {
        if (c & (@engine.mod_ctrl | @engine.mod_alt | @engine.mod_meta)) == 0U {
          "Add Control, Option or Command"
        } else {
          ""
        }
      },
    )
    |> ignore
    let none = sc.signal(0U)
    ui.shortcut_input(sc, body, 1552UL, "New tab", () => none.get(), v => {
      none.set(v)
    })
    |> ignore
    ui.shortcut_input(
      sc,
      body,
      1553UL,
      "Disabled",
      () => @engine.chord_char(primary, 'q'),
      _ => (),
      enabled=off,
    )
    |> ignore
  })
  demo.section(sc, page, "Range slider", "At least 10 apart.", body => {
    let price = sc.signal((20.0, 65.0))
    ui.range_slider(
      sc,
      body,
      1561UL,
      "Price",
      () => price.get(),
      v => price.set(v),
      max=100.0,
      step=5.0,
      min_distance=10.0,
      thumb=(s, parent, idx) => {
        let label = ui.text(
          s,
          parent,
          () => {
            let (lo, hi) = price.get()
            (if idx == 0 { lo } else { hi }).to_int().to_string()
          },
          size=9.0,
          color=p => p.text_primary,
        )
        label.bind_layout(() => {
          @engine.LayoutStyle::default().with_absolute(top=Pt(-16.0))
        })
      },
    )
    |> ignore
    demo.note(sc, body, () => {
      let (low, high) = price.get()
      "\{low.to_int()} to \{high.to_int()}"
    })
    ui.range_slider(
      sc,
      body,
      1562UL,
      "Disabled",
      () => (0.3, 0.3),
      _ => (),
      enabled=off,
    )
    |> ignore
  })
  demo.section(sc, page, "Calendar", "A single date, weekends refused.", body => {
    let day = sc.signal(Some(demo_day(17)))
    ui.calendar(
      sc,
      body,
      1571UL,
      "Due date",
      () => day.get(),
      d => day.set(Some(d)),
      selectable=d => d.weekday() < 5,
      today=() => Some(demo_day(9)),
      day=@widgets.CalendarDay::new(
        (s, parent, date, foreground) => {
          if date.day == 12 || date.day == 17 {
            ui.text(s, parent, () => "•", size=10.0, color=_ => foreground())
            |> ignore
          }
        },
        height=38.0,
        label=date => {
          if date.day == 12 || date.day == 17 {
            "Event"
          } else {
            ""
          }
        },
      ),
    )
    |> ignore
  })
  demo.section(
    sc,
    page,
    "Range calendar",
    "Pick the first day, then the last.",
    body => {
      let stay = sc.signal(
        Some(@widgets.DateRange::new(demo_day(9), demo_day(16))),
      )
      ui.range_calendar(
        sc,
        body,
        1572UL,
        "Stay",
        () => stay.get(),
        r => stay.set(Some(r)),
        min=demo_day(3),
        week_start=Sunday,
        today=() => Some(demo_day(9)),
      )
      |> ignore
    },
  )
  demo.section(
    sc,
    page,
    "Form rules",
    "A four digit code: pattern, length and required rules report on blur.",
    body => {
      let form = @widgets.Form::new(sc, ui.driver)
      let draft = @signal.TextBuffer::new(sc, initial="12")
      let code = form.field(draft, ui.pattern("[0-9]{4}"))
      let field = ui.text_input(sc, body, 1580UL, draft, label="Code", error=() => {
        code.error()
      })
      code.bind(field) |> ignore
      demo.note(sc, body, () => {
        if form.can_submit() {
          "Ready"
        } else {
          "Not ready"
        }
      })
    },
  )
}

///|
/// A fixed pair for the Web and offscreen pictures. Never writes a dictionary.
let sample_spelling : @widgets.SpellPort = {
  check: (_, text, _, done) => {
    let hits = []
    for word in ["pagge", "releese"] {
      if text.find(word) is Some(i) {
        hits.push((i, i + word.length()))
      }
    }
    done(hits)
  },
  suggest: (_, word, _, done) => {
    done(if word == "pagge" { ["page", "pages"] } else { ["release"] })
  },
  learn: (_, _) => (),
}

///|
fn tree_examples(
  demo : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = demo.ui
  demo.section(
    sc,
    page,
    "Find by initial",
    "Press B twice in the tree. Space checks a city. Enter selects it.",
    body => {
      let cities = ["Berlin", "Bern", "London", "Paris"]
      let options = cities.mapi((i, name) => {
        @widgets.SelectOption::new((i + 1).to_uint64(), name)
      })
      let rows = options.map(o => @widgets.TreeItem::new(o.key, o.label))
      let city = sc.signal(3UL)
      let checks : @signal.Signal[Map[UInt64, @widgets.TreeCheck]] = sc.signal({
        1UL: On,
        2UL: Mixed,
      })
      let read = (k : UInt64) => checks.get().get(k).unwrap_or(Off)
      ui.select(
        sc,
        body,
        105910UL,
        "City",
        options,
        () => city.get(),
        k => city.set(k),
        sc.signal(@widgets.SelectModel::closed()),
      )
      |> ignore
      ui.tree_view(
        sc,
        body,
        105911UL,
        "Cities",
        () => rows,
        () => city.get(),
        on_select=k => city.set(k),
        options=@widgets.TreeOptions::new(
          checks=(
            read,
            k => checks.set(@widgets.tree_toggle_checks(rows, read, k)),
          ),
          content=(scope, parent, key, selected, _, enabled) => {
            ui.text(
              scope,
              parent,
              () => {
                if key() == 0UL {
                  ""
                } else {
                  cities[key().to_int() - 1] +
                  (if selected() { "  •" } else { "" })
                }
              },
              size=14.0,
              color=p => {
                if selected() {
                  p.text_selected()
                } else if enabled() {
                  p.text_primary
                } else {
                  p.text_disabled
                }
              },
            )
            |> ignore
          },
        ),
        viewport_h=90.0,
      )
      |> ignore
    },
  )
  demo.section(
    sc,
    page,
    "Compact folders",
    "Combine folders with a single child directory.",
    body => {
      let tree = @filetree.Tree::new()
      for
        (path, name) in [
          ("", "src"),
          ("src", "main"),
          ("src/main", "java"),
          ("src/main/java", "App.java"),
        ] {
        if path != "" {
          tree.toggle(path) |> ignore
        }
        if tree.next_scan() is Some(scan) {
          tree.complete(
            scan,
            Ok({
              entries: [
                {
                  name,
                  kind: if name == "App.java" {
                    File
                  } else {
                    Directory
                  },
                },
              ],
              truncated: false,
              watch_error: None,
            }),
          )
          |> ignore
        }
      }
      let compact = sc.signal(true)
      ui.toggle_switch(
        sc,
        body,
        105912UL,
        "Compact folders",
        () => compact.get(),
        () => compact.update(v => !v),
      )
      |> ignore
      let paths = tree.rows().map(r => r.path)
      let folded = sc.signal(0UL)
      let current = sc.signal(4UL)
      let rows = sc.memo(() => {
        tree
        .rows(compact=compact.get())
        .map(r => {
          let k = paths.search(r.path).unwrap().to_uint64() + 1UL
          @widgets.TreeItem::new(
            k,
            if r.path == "" {
              "Project"
            } else {
              r.name
            },
            depth=r.depth,
            branch=if r.kind != Directory {
              Leaf
            } else if folded.get() == k {
              Collapsed
            } else {
              Expanded
            },
          )
        })
      })
      ui.tree(
        sc,
        body,
        105913UL,
        "Project",
        () => rows.get(),
        () => current.get(),
        on_select=k => current.set(k),
        on_expand=_ => folded.set(0UL),
        on_collapse=k => folded.set(k),
      )
      |> ignore
    },
  )
}
