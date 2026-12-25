///|
fn pickers_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  d.section(
    sc,
    page,
    "Dates",
    "Press a month title to browse months and years.",
    body => {
      let day = sc.signal(Some(demo_day(24)))
      let week = @widgets.DateRange::new(demo_day(18), demo_day(24))
      let span = sc.signal(Some(week))
      let wall : @widgets.CalendarDateTime = {
        date: demo_day(24),
        time: demo_time(14, 30),
      }
      let time = sc.signal(Some(wall))
      let today = () => Some(demo_day(24))
      d.ui.date_picker(
        sc,
        body,
        5151UL,
        "Day",
        () => day.get().unwrap_or(demo_day(24)),
        v => day.set(Some(v)),
        today~,
        empty=() => day.get() is None,
        on_clear=() => day.set(None),
        presets=[("Today", demo_day(24))],
        open=sc.signal(d.open == "date"),
      )
      |> ignore
      d.ui.date_range_picker(
        sc,
        body,
        5152UL,
        "Period",
        () => span.get(),
        v => span.set(v),
        today~,
        presets=[
          ("Last 7 days", week),
          ("This month", @widgets.DateRange::new(demo_day(1), demo_day(31))),
        ],
        open=sc.signal(d.open == "range"),
      )
      |> ignore
      d.ui.date_time_picker(
        sc,
        body,
        5153UL,
        "Appointment",
        () => time.get(),
        v => time.set(v),
        today~,
        open=sc.signal(d.open == "datetime"),
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Destinations",
    "Choose a city. Clear with ⌘ Backspace.",
    body => {
      let ui = d.ui
      let cities = sc.signal(["Berlin", "London", "Osaka", "Tokyo"])
      let options = () => {
        cities
        .get()
        .mapi((i, name) => @widgets.SelectOption::new((i + 1).to_uint64(), name))
      }
      let single = sc.signal(2UL)
      let many = sc.signal([1UL, 3UL])
      for i, name in ["select", "combo", "multi"] {
        let key = 53000UL + i.to_uint64()
        let model = sc.signal({
          ..@widgets.SelectModel::closed(),
          open: d.open == name,
        })
        let parts = @widgets.SelectParts::new(
          group=k => if k <= 2UL { "Europe" } else { "Japan" },
          before=(s, p) => {
            ui.text(s, p, () => "◎", size=16, color=c => c.accent) |> ignore
          },
          clear=() => if i == 2 { many.set([]) } else { single.set(0UL) },
          above=(s, p) => {
            ui.text(s, p, () => "Popular cities", size=12, color=c => {
              c.text_muted
            })
            |> ignore
          },
          below=(s, p) => {
            ui.button(
              s,
              p,
              key + 10UL,
              () => "Use Tokyo",
              () => {
                if i == 2 {
                  many.set([4UL])
                } else {
                  single.set(4UL)
                }
                model.set(@widgets.SelectModel::closed())
              },
              variant=Soft,
            )
            |> ignore
          },
        )
        if i == 0 {
          ui.select(
            sc,
            body,
            key,
            "Destination",
            options(),
            () => single.get(),
            v => single.set(v),
            model,
            parts~,
            placeholder="City",
            width=260,
          )
          |> ignore
        } else if i == 1 {
          ui.combo_box(
            sc,
            body,
            key,
            "Search cities",
            options,
            () => single.get(),
            v => single.set(v),
            model,
            parts~,
            placeholder="Search cities",
            width=260,
          )
          |> ignore
        } else {
          ui.multi_select(
            sc,
            body,
            key,
            "Cities",
            options,
            () => many.get(),
            v => many.set(v),
            model,
            parts~,
            placeholder="Cities",
            width=260,
          )
          |> ignore
        }
      }
    },
  )
  d.section(sc, page, "Contacts", "Search by name or choose a teammate.", body => {
    let ui = d.ui
    let contacts = [
      ("Mina Park", "Product designer"),
      ("Leo Martin", "Illustrator"),
      ("Ada Chen", "iOS engineer"),
      ("Theo Diaz", "Web engineer"),
    ]
    let value = sc.signal(1UL)
    let people = contacts.mapi((i, c) => {
      @widgets.SelectOption::new(i.to_uint64(), c.0)
    })
    let parts = @widgets.SelectParts::new(
      row_height=52,
      group=k => if k < 2UL { "Design" } else { "Engineering" },
      header=(s, p, name) => {
        ui.text(s, p, name, size=12, color=c => c.text_muted) |> ignore
      },
      row=(s, p, k, active, selected) => {
        let (name, role) = contacts[k.to_int()]
        ui.avatar(s, p, () => name, size_pt=34, image=() => {
          sceneries[k.to_int()].source(160, 112)
        })
        |> ignore
        let col = ui.column(s, p, gap=2)
        ui.text(s, col, () => name, size=14, color=c => {
          if active() {
            c.accent
          } else {
            c.text_primary
          }
        })
        |> ignore
        ui.text(s, col, () => role, size=12, color=c => c.text_muted) |> ignore
        ui.spacer(s, p) |> ignore
        ui.text(s, p, () => if selected() { "✓" } else { "" }, size=14, color=c => {
          c.accent
        })
        |> ignore
      },
    )
    ui.combo_box(
      sc,
      body,
      53020UL,
      "Teammate",
      () => people,
      () => value.get(),
      k => value.set(k),
      sc.signal({
        ..@widgets.SelectModel::closed(),
        open: d.open == "contacts",
      }),
      parts~,
      width=260,
    )
    |> ignore
  })
  emoji_section(d, sc, page)
  wheel_section(d, sc, page)
  pad_section(d, sc, page)
  swipe_section(d, sc, page)
  wrap_section(d, sc, page)
}

///|
fn wrap_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Wrapped tags",
    "Chips wrap by width; past two lines they fold into a count.",
    body => {
      let tags = sc.signal(
        Array::makei(9, i => {
          @widgets.Choice::new((i + 1).to_uint64(), "Keyword \{i + 1}")
        }),
      )
      ui.tag_group(
        sc,
        body,
        5500UL,
        "Keywords",
        () => tags.get(),
        k => tags.update(all => all.filter(t => t.key != k)),
        max_lines=2,
      )
      |> ignore
      let many = sc.signal([1UL, 2UL, 3UL, 4UL, 5UL])
      let model = sc.signal(@widgets.SelectModel::closed())
      ui.multi_select(
        sc,
        body,
        5510UL,
        "Cities",
        () => {
          [
            @widgets.SelectOption::new(1UL, "Lisbon"),
            @widgets.SelectOption::new(2UL, "Porto"),
            @widgets.SelectOption::new(3UL, "Coimbra"),
            @widgets.SelectOption::new(4UL, "Braga"),
            @widgets.SelectOption::new(5UL, "Aveiro"),
          ]
        },
        () => many.get(),
        v => many.set(v),
        model,
        max_tags=5,
        max_lines=2,
        width=230.0,
      )
      |> ignore
    },
  )
}

///|
fn emoji_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Emoji picker",
    "In a popover or in the page. Arrows walk the grid; the recent ones are the application's.",
    body => {
      let table = @emoji.english()
      let set = @widgets.EmojiSet::new(table.groups, table.tone_bases)
      let recents = sc.signal(["🎉", "👍🏽", "🚀"])
      let tone : @signal.Signal[@widgets.SkinTone] = sc.signal(Untoned)
      let open = sc.signal(d.open == "emoji")
      let pick = (emoji : String) => {
        recents.update(old => [emoji, ..old.filter(e => e != emoji)])
      }
      let spec = (rows : Int32) => {
        @widgets.EmojiPickerSpec::new(
          columns=7,
          rows~,
          recents=() => recents.get(),
          tone=() => tone.get(),
          on_tone=t => tone.set(t),
        )
      }
      let row = d.line(sc, body)
      let button = ui.button(sc, row, 5101UL, () => "Add emoji", () => {
        open.update(on => !on)
      })
      ui.text(sc, row, () => recents.get()[0], key=5105UL, size=22.0, color=p => {
        p.text_primary
      })
      |> ignore
      ui.popover(
        sc,
        5102UL,
        button,
        () => open.get(),
        (sc, at) => {
          ui.emoji_picker(
            sc,
            at,
            5103UL,
            set,
            emoji => {
              pick(emoji)
              open.set(false)
            },
            spec=spec(6),
          )
          |> ignore
        },
        _ => open.set(false),
        width=() => 0.0,
        label="Add emoji",
      )
      |> ignore
      ui.emoji_picker(sc, body, 5104UL, set, pick, spec=spec(4)) |> ignore
    },
  )
}

///|
fn wheel_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Wheel picker",
    "Turn, drag, press a row or use the keys. Hours and minutes go round; weekends cannot be chosen.",
    body => {
      let two = (n : Int32) => if n < 10 { "0\{n}" } else { "\{n}" }
      let hour = sc.signal(9)
      let minute = sc.signal(30)
      let day = sc.signal(0)
      let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
      let row = d.line(sc, body)
      ui.wheel_picker(sc, row, 5201UL, "Meeting", [
        @widgets.WheelColumn::new(
          "Day",
          () => days.length(),
          i => days[i],
          () => day.get(),
          i => day.set(i),
          disabled=i => i > 4,
        ),
        @widgets.WheelColumn::new(
          "Hour",
          () => 24,
          two,
          () => hour.get(),
          i => hour.set(i),
          wrap=true,
          width=56.0,
        ),
        @widgets.WheelColumn::new(
          "Minute",
          () => 12,
          i => two(i * 5),
          () => minute.get() / 5,
          i => minute.set(i * 5),
          wrap=true,
          width=56.0,
        ),
      ])
      |> ignore
      ui.wheel_picker(
        sc,
        row,
        5202UL,
        "Fixed",
        [
          @widgets.WheelColumn::new(
            "Size",
            () => 3,
            i => ["S", "M", "L"][i],
            () => 1,
            _ => (),
          ),
        ],
        enabled=() => false,
      )
      |> ignore
      d.note(sc, body, () => {
        "\{days[day.get()]}, \{two(hour.get())}:\{two(minute.get())}"
      })
      let wheel_date = sc.signal(
        @widgets.CalendarDate::new(2026, 3, 15).unwrap(),
      )
      let wheel_time = sc.signal(@widgets.TimeOfDay::new(9, 45).unwrap())
      let wheels = d.line(sc, body)
      ui.date_wheel(
        sc,
        wheels,
        5203UL,
        "Date wheel",
        () => wheel_date.get(),
        v => wheel_date.set(v),
        min=@widgets.CalendarDate::new(2024, 1, 1).unwrap(),
        max=@widgets.CalendarDate::new(2028, 12, 31).unwrap(),
      )
      |> ignore
      ui.time_wheel(
        sc,
        wheels,
        5204UL,
        "Time wheel",
        () => wheel_time.get(),
        v => wheel_time.set(v),
        carry=true,
      )
      |> ignore
      d.note(sc, body, () => {
        "\{wheel_date.get().iso()} \{wheel_time.get().iso()}"
      })
    },
  )
}

///|
fn pad_section(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Number pad and rolling text",
    "The pad types into the application's own text. Hold ⌫ to clear it; the keyboard types too.",
    body => {
      let amount = sc.signal("48.5")
      ui.rolling_text(
        sc,
        body,
        5301UL,
        () => if amount.get() == "" { "$0" } else { "$\{amount.get()}" },
        size=_ => 28.0,
      )
      |> ignore
      ui.number_pad(
        sc,
        body,
        5302UL,
        "Amount",
        () => amount.get(),
        text => amount.set(text),
        spec=@widgets.NumberPadSpec::new(decimals=2, max_length=9),
      )
      |> ignore
      let pin = sc.signal("")
      d.note(sc, body, () => {
        "PIN " +
        "●".repeat(pin.get().length()) +
        "○".repeat(4 - pin.get().length())
      })
      ui.number_pad(
        sc,
        body,
        5303UL,
        "PIN",
        () => pin.get(),
        text => pin.set(text),
        spec=@widgets.NumberPadSpec::new(max_length=4),
        secret=true,
      )
      |> ignore
    },
  )
}

///|
fn swipe_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Swipe row",
    "Drag a row sideways, all the way to run its first action. The … button has the same actions.",
    body => {
      let mails = [
        (1UL, "Design review moved to Thursday"),
        (2UL, "Build 1204 is green"),
        (3UL, "Lunch?"),
        (4UL, "Your invoice for December"),
      ]
      let left = sc.signal(mails.map(m => m.0))
      let open : @signal.Signal[(UInt64, @widgets.SwipeSide)?] = sc.signal(
        match d.open {
          "swipe" => Some((2UL, Trailing))
          "swipe-leading" => Some((2UL, Leading))
          _ => None
        },
      )
      let said = sc.signal("Nothing done yet")
      let name = (id : UInt64) => {
        mails.iter().find_first(m => m.0 == id).map(m => m.1).unwrap_or("")
      }
      let drop = (what : String) => {
        (id : UInt64) => {
          said.set("\{what}: \{name(id)}")
          left.update(old => old.filter(m => m != id))
        }
      }
      let list = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_shrink: 0.0,
      })
      @signal.for_each_in(sc, list, () => left.get(), (sc, id) => {
        let holder = ui.new_box(sc, 5410UL + id, layout={
          ..@engine.LayoutStyle::default(),
          direction: Column,
          flex_shrink: 0.0,
        })
        ui.swipe_row(
          sc,
          holder,
          5400UL + id,
          () => id,
          () => name(id),
          open,
          (sc, at) => {
            let line = ui.surface(sc, at, layout={
              ..@engine.LayoutStyle::default()
              .with_h(Pt(44.0))
              .with_min_w(Pt(0.0)),
              direction: Row,
              align_items: Center,
              flex_grow: 1.0,
              flex_shrink: 1.0,
              overflow: Clip,
              pad_l: 8.0,
            })
            ui.text(sc, line, () => name(id), size=14.0, color=p => {
              p.text_primary
            })
            |> ignore
          },
          leading=[
            @widgets.SwipeAction::new(
              "Unread",
              id => said.set("Unread: \{name(id)}"),
              tone=Accent,
            ),
          ],
          trailing=[
            @widgets.SwipeAction::new("Delete", drop("Deleted"), tone=Danger),
            @widgets.SwipeAction::new("Archive", drop("Archived")),
          ],
          on_press=id => said.set("Opened: \{name(id)}"),
          full_swipe=true,
        )
        |> ignore
        holder
      })
      |> ignore
      d.note(sc, body, () => said.get())
    },
  )
}
