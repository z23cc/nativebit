///|
test "one change updates two window graphs atomically until disposal" {
  let old = @settings.decode("de-DE,ja\nDE\n1\n1\n125\n0\n1").unwrap()
  let next = @settings.decode("en-US\nUS\n7\n0\n100\n1\n0").unwrap()
  let source = @settings.Source::new(old)
  old.languages.clear()
  assert_eq(source.snapshot().languages, ["de-DE", "ja"])
  let a = @signal.Scope::root(@signal.Graph::new())
  let b = @signal.Scope::root(@signal.Graph::new())
  let first = source.watch(a)
  let second = source.watch(b)
  let stops = []
  let off = (source.changes().listen)(s => {
    stops.push(s.region)
    s.languages.clear()
  })
  let seen = []
  a.effect(() => {
    seen.push(
      (
        first.languages.get()[0],
        first.first_day.get(),
        first.reduced_motion.get(),
      ),
    )
  })
  a.graph().flush() |> ignore
  assert_eq(first.text_scale.get(), 1.25)
  assert_true(second.hour24.get() && first.increased_contrast.get())
  source.publish(next)
  source.publish(next)
  a.graph().flush() |> ignore
  b.graph().flush() |> ignore
  assert_eq(seen, [("de-DE", 1, false), ("en-US", 7, true)])
  assert_eq(stops, ["US"])
  assert_eq(first.region.get(), "US")
  assert_eq(second.languages.get(), ["en-US"])
  assert_false(first.hour24.get() || second.increased_contrast.get())
  off()
  a.dispose()
  source.publish({ ..next, region: "CA", reduced_motion: false, })
  b.graph().flush() |> ignore
  assert_eq(second.region.get(), "CA")
  assert_eq(stops, ["US"])
  b.dispose()
}

///|
test "reject damaged settings and invalid week, text scale and flag values" {
  for
    raw in [
      "", "\nGB\n1\n1\n100\n0\n0", "en\nGB\n0\n1\n100\n0\n0", "ja\nJP\n8\n1\n100\n0\n0",
      "en\nGB\n7\n1\n0\n0\n0", "en\nGB\n1\n0\nabc\n0\n1", "en\nUS\n7\n1\n100\n0\n2",
    ] {
    assert_true(@settings.decode(raw) is None)
  }
}

///|
test "n16 a reader can start and stop with the same other settings" {
  let source = @settings.Source::new(
    @settings.decode("en-US\nUS\n7\n0\n100\n1\n0").unwrap(),
  )
  let sc = @signal.Scope::root(@signal.Graph::new())
  let w = source.watch(sc)
  assert_eq(w.screen_reader.get(), None)
  for value in [Some(true), Some(false), None] {
    source.publish_reader(value)
    ignore(sc.graph().flush())
    assert_eq(w.screen_reader.get(), value)
  }
}

///|
test "units follow the region until the system says otherwise" {
  let at = region => @settings.decode("en\n\{region}\n1\n1\n100\n0\n0").unwrap()
  let source = @settings.Source::new(at("DE"))
  let root = @signal.Scope::root(@signal.Graph::new())
  let sc = root.child()
  let units = source.units(sc)
  let now = () => {
    ignore(root.graph().flush())
    (units.get().measure, units.get().temperature)
  }
  assert_eq(now(), (Metric, Celsius))
  for
    (region, measure, temperature) in [
      ("US", @settings.Measure::Us, @settings.Temperature::Fahrenheit),
      ("GB", Uk, Celsius),
      ("PR", Metric, Fahrenheit),
      ("", Metric, Celsius),
      ("US", Us, Fahrenheit),
    ] {
    source.publish(at(region))
    assert_eq(now(), (measure, temperature))
  }
  source.publish_units(Some(Metric), Some(Celsius))
  assert_eq(now(), (Metric, Celsius))
  source.publish_units(None, Some(Celsius))
  assert_eq(now(), (Us, Celsius))
  sc.dispose()
  source.publish_units(None, None)
  source.publish(at("GB"))
  let again = source.units(root)
  ignore(root.graph().flush())
  assert_eq(again.get().measure, Uk)
}

///|
test "g16 windows follow the scroll bar preference, a closed one does not" {
  let source = @settings.Source::new(
    @settings.decode("en-US\nUS\n7\n0\n100\n1\n0").unwrap(),
  )
  let root = @signal.Scope::root(@signal.Graph::new())
  source.publish_scrollbars(Some(true))
  let a = source.watch(root)
  let sc = root.child()
  let b = source.watch(sc)
  assert_eq(a.overlay_scrollbars.get(), Some(true))
  source.publish_scrollbars(Some(false))
  ignore(root.graph().flush())
  assert_eq(a.overlay_scrollbars.get(), Some(false))
  assert_eq(b.overlay_scrollbars.get(), Some(false))
  assert_eq(a.screen_reader.get(), None)
  sc.dispose()
  source.publish_scrollbars(None)
  ignore(root.graph().flush())
  assert_eq(a.overlay_scrollbars.get(), None)
}
