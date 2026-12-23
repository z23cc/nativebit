///|
fn disclosure_page(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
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
  d.section(sc, page, "Accordion", "One section open at a time.", body => {
    let open : @signal.Signal[Array[UInt64]] = sc.signal([1202UL])
    ui.accordion(sc, body, 1200UL, "Questions", faq(1200UL), () => open.get(), next => {
      open.set(next)
    })
    |> ignore
  })
  d.section(
    sc,
    page,
    "Several open",
    "Each section opens on its own; one always stays.",
    body => {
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
    },
  )
  d.section(sc, page, "Collapsible", "One header, one region.", body => {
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
}
