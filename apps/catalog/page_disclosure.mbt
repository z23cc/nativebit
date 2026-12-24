///|
fn disclosure_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  let motion = ui.driver.surface_ext()
  let curve = @engine.Curve::Timed(280, InOut)
  let section = (
    title : String,
    description : String,
    build : (@signal.NodeHandle) -> Unit,
  ) => {
    let card = ui.card(sc, page, build, title~, description~)
    motion.glide(card, curve) |> ignore
  }
  section("Order summary", "Toggle the breakdown to check the total.", body => {
    let expanded = sc.signal(true)
    let receipt = ui.surface(
      sc,
      body,
      layout={
        ..@engine.LayoutStyle::default(),
        pad_t: 10,
        pad_b: 10,
        pad_l: 12,
        pad_r: 12,
        gap: 10,
      },
      paint=p => {
        ..@engine.PaintStyle::default(),
        bg: p.bg_input,
        radius: @nb.Corners::all(10),
      },
    )
    motion.glide(receipt, curve) |> ignore
    let lines = ui.column(sc, receipt)
    motion.glide(lines, curve) |> ignore
    ui.collapsible(
      sc,
      lines,
      1231UL,
      () => "Price breakdown",
      () => expanded.get(),
      next => expanded.set(next),
      (s, region) => {
        motion.glide(region, curve) |> ignore
        motion.exit(region, curve) |> ignore
        let line = (label : String, amount : String) => {
          let row = ui.surface(s, region, layout={
            ..@engine.LayoutStyle::default(),
            direction: Row,
            justify_content: SpaceBetween,
          })
          d.note(s, row, () => label)
          d.note(s, row, () => amount)
        }
        line("2 × Field notebook", "$24.00")
        line("Tracked shipping", "$5.00")
        line("Welcome credit", "−$4.00")
      },
    )
    |> ignore
    let total = ui.badge(sc, receipt, () => "Total    $25.00", tone=() => {
      Success
    })
    motion.glide(total, curve) |> ignore
  })
  section("Delivery", "Follow a shipment from the list to its tracking page.", body => {
    let pages = sc.signal([1UL])
    let pane = d.pane(sc, body, height=152)
    ui.nav_stack(
      sc,
      pane,
      1240UL,
      () => pages.get(),
      next => pages.set(next),
      id => if id == 1 { "Orders" } else { "Tracking" },
      (s, content, id) => {
        let list = id == 1
        let panel = ui.surface(s, content, layout={
          ..@engine.LayoutStyle::default(),
          pad_l: 10,
          pad_r: 10,
          pad_t: 6,
          gap: 8,
        })
        let waybill = ui.surface(
          s,
          panel,
          layout={
            ..@engine.LayoutStyle::default().with_w(
              if list {
                Pt(114)
              } else {
                Auto
              },
            ),
            align_self: if list {
              End
            } else {
              Stretch
            },
            pad_t: 7,
            pad_b: 7,
            pad_l: 10,
          },
          paint=p => {
            ..@engine.PaintStyle::default(),
            bg: p.tone_soft(Info),
            radius: @nb.Corners::all(8),
          },
        )
        motion.glide(waybill, curve, shared=1241UL) |> ignore
        ui.text(s, waybill, () => "NB 482 016", size=14, color=p => {
          p.text_primary
        })
        |> ignore
        if list {
          ui.button(
            s,
            panel,
            1242UL,
            () => "Track package",
            () => pages.set([1UL, 2UL]),
            variant=Soft,
          )
          |> ignore
        } else {
          d.note(s, panel, () => "Out for delivery · Due by 6 pm")
        }
      },
    )
    |> ignore
  })
  let answer = (text : String) => {
    (s : @signal.Scope, body : @signal.NodeHandle) => {
      d.note(s, body, () => text)
    }
  }
  let faq = (base : UInt64) => {
    [
      @widgets.AccordionItem::new(
        base + 1UL,
        "When will my order ship?",
        answer("Orders placed before 2 pm leave the same day."),
      ),
      @widgets.AccordionItem::new(
        base + 2UL,
        "How do I return an item?",
        answer(
          "Print the label from your order within 30 days and drop the parcel at any pickup point. The refund arrives a few days after we receive it.",
        ),
      ),
      @widgets.AccordionItem::new(
        base + 3UL,
        "Do you ship abroad?",
        answer("Not yet."),
        disabled=true,
      ),
      @widgets.AccordionItem::new(
        base + 4UL,
        "Can I change my address?",
        answer("Yes, until the parcel leaves."),
      ),
    ]
  }
  section("Accordion", "One section open at a time.", body => {
    let open : @signal.Signal[Array[UInt64]] = sc.signal([1202UL])
    ui.accordion(sc, body, 1200UL, "Questions", faq(1200UL), () => open.get(), next => {
      open.set(next)
    })
    |> ignore
  })
  section("Several open", "Each section opens on its own; one always stays.", body => {
    let open : @signal.Signal[Array[UInt64]] = sc.signal([1211UL, 1214UL])
    ui.accordion(
      sc,
      body,
      1210UL,
      "More questions",
      faq(1210UL),
      () => open.get(),
      next => open.set(next),
      multiple=true,
      collapsible=false,
    )
    |> ignore
  })
  section("Collapsible", "One header, one region.", body => {
    let open = sc.signal(false)
    ui.collapsible(
      sc,
      body,
      1221UL,
      () => "Advanced settings",
      () => open.get(),
      v => open.set(v),
      (s, region) => {
        let verbose = s.signal(false)
        ui.checkbox(s, region, 1222UL, "Verbose log", () => verbose.get(), () => {
          verbose.update(v => !v)
        })
        |> ignore
        d.note(s, region, () => "Closing the region disposes its state.")
      },
    )
    |> ignore
  })
  section("Boarding pass", "Open the pass, then fold it during the fade.", body => {
    let opened = sc.signal(false)
    let stage = ui.surface(sc, body, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(112)),
      flex_shrink: 0,
      justify_content: Center,
    })
    @signal.for_each_in(
      sc,
      stage,
      () => if opened.get() { [1251UL] } else { [1250UL] },
      (s, k) => {
        let full = k == 1251
        let pass = @signal.NodeHandle::box(
          s,
          ui.driver.scene(),
          k,
          layout={
            ..@engine.LayoutStyle::default()
            .with_w(Pt(if full { 216 } else { 126 }))
            .with_h(Pt(if full { 96 } else { 56 })),
            align_self: if full {
              End
            } else {
              Start
            },
            justify_content: Center,
            align_items: Center,
            gap: 6,
          },
          paint={
            ..@engine.PaintStyle::default(),
            bg: if full {
              @nb.Color::rgb(25, 92, 100)
            } else {
              @nb.Color::rgb(52, 69, 170)
            },
            radius: @nb.Corners::all(if full { 12 } else { 28 }),
          },
        )
        motion.glide(
          pass,
          Timed(400, InOut),
          shared=1250UL,
          shared_group=12UL,
          fade=Fit,
        )
        |> ignore
        let line = (title : String, size : Float) => {
          ui.text(s, pass, () => title, size~, color=_ => {
            @nb.Color::rgb(255, 255, 255)
          })
          |> ignore
        }
        if full {
          line("Central to Harbor", 18)
          line("08:30    ·    Seat 14A", 14)
        } else {
          line("Express  82", 14)
        }
        pass
      },
    )
    ui.button(
      sc,
      body,
      1252UL,
      () => if opened.get() { "Fold pass" } else { "Open pass" },
      () => opened.update(v => !v),
      primary=true,
    )
    |> ignore
  })
}
