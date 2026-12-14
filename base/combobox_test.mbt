///|
test "combobox retains marked query text and defers navigation and selection until commit" {
  let options = [
    @base.SelectOption::new(31UL, "Red Apple"),
    @base.SelectOption::new(72UL, "Maple"),
  ]
  let update = fn(model, event) {
    @base.combo_box_update(model, event, options, 72UL, visible_rows=1)
  }
  let (opened, _) = update(@base.ComboBoxModel::closed(), Open)
  let (filtered, _) = update(
    opened,
    Edit(@engine.TextEditState::new(text="ap")),
  )
  let (maple, _) = update(filtered, Step(1))
  assert_eq((maple.active_key, maple.top), (Some(72UL), 1))

  let marked = maple.query.edit.apply_set_marked_text(2, 0, -1, 0, "pLe", [])
  let (composing, outcome) = update(maple, Edit(marked))
  assert_true(composing.query.has_marked())
  assert_eq(composing.query.edit.text, "appLe")
  assert_eq(composing.query.committed_text(), "ap")
  assert_eq(
    (composing.active_key, composing.top, outcome),
    (Some(72UL), 1, Idle),
  )

  for event in [@base.ComboBoxEvent::Step(-1), Page(-1), Confirm, Pick(31UL)] {
    let (next, outcome) = update(composing, event)
    assert_eq(
      (next.open, next.active_key, next.top, outcome),
      (true, Some(72UL), 1, Idle),
    )
    assert_true(next.query.has_marked())
  }

  let committed = composing.query.edit.apply_unmark_text()
  let (next, outcome) = update(composing, Edit(committed))
  assert_false(next.query.has_marked())
  assert_eq(next.query.committed_text(), "appLe")
  assert_eq((next.active_key, next.top, outcome), (Some(31UL), 0, Idle))
}

///|
test "combobox filters by case-insensitive substring and skips disabled matches" {
  let options = [
    @base.SelectOption::new(10UL, "Cold BREW", disabled=true),
    @base.SelectOption::new(20UL, "Pour-over"),
    @base.SelectOption::new(30UL, "Nitro Brew"),
    @base.SelectOption::new(40UL, "Decaf brew", disabled=true),
    @base.SelectOption::new(50UL, "Iced brew"),
  ]
  let (opened, _) = @base.combo_box_update(
    @base.ComboBoxModel::closed(),
    Open,
    options,
    50UL,
  )
  assert_eq(opened.active_key, Some(50UL))
  let (filtered, outcome) = @base.combo_box_update(
    opened,
    Edit(@engine.TextEditState::new(text="bReW")),
    options,
    50UL,
  )
  assert_eq((filtered.active_key, filtered.top, outcome), (Some(30UL), 0, Idle))
  let (next, outcome) = @base.combo_box_update(filtered, Step(1), options, 50UL)
  assert_eq((next.active_key, outcome), (Some(50UL), Idle))
  let (previous, outcome) = @base.combo_box_update(
    next,
    Step(-1),
    options,
    50UL,
  )
  assert_eq((previous.active_key, outcome), (Some(30UL), Idle))
}

///|
test "combobox confirms the active key after reorder and ignores a removed key" {
  let first = @base.SelectOption::new(14UL, "First")
  let target = @base.SelectOption::new(91UL, "Target")
  let last = @base.SelectOption::new(26UL, "Last")
  let options = [first, target, last]
  let (opened, _) = @base.combo_box_update(
    @base.ComboBoxModel::closed(),
    Open,
    options,
    first.key,
  )
  let (active, _) = @base.combo_box_update(
    opened,
    Highlight(target.key),
    options,
    first.key,
  )
  assert_eq(active.active_key, Some(target.key))

  let (closed, outcome) = @base.combo_box_update(
    active,
    Confirm,
    [target, last, first],
    first.key,
  )
  assert_eq((closed.open, outcome), (false, Picked(target.key)))

  let (_, outcome) = @base.combo_box_update(
    active,
    Confirm,
    [first, last],
    first.key,
  )
  assert_eq(outcome, Idle)
}

///|
test "combobox ignores stale picks after filtering or closing" {
  let options = [
    @base.SelectOption::new(11UL, "Alpha"),
    @base.SelectOption::new(22UL, "Beta"),
  ]
  let (opened, _) = @base.combo_box_update(
    @base.ComboBoxModel::closed(),
    Open,
    options,
    11UL,
  )
  let (filtered, _) = @base.combo_box_update(
    opened,
    Edit(@engine.TextEditState::new(text="beta")),
    options,
    11UL,
  )
  let (still_open, outcome) = @base.combo_box_update(
    filtered,
    Pick(11UL),
    options,
    11UL,
  )
  assert_eq(
    (still_open.open, still_open.active_key, outcome),
    (true, Some(22UL), Idle),
  )
  assert_eq(still_open.query.committed_text(), "beta")

  let (closed, _) = @base.combo_box_update(still_open, Close, options, 11UL)
  let (next, outcome) = @base.combo_box_update(
    closed,
    Pick(22UL),
    options,
    11UL,
  )
  assert_eq((next.open, outcome), (false, Idle))
}

///|
test "combobox pages over filtered rows and skips a disabled page edge" {
  let options = [
    @base.SelectOption::new(11UL, "Alpha item"),
    @base.SelectOption::new(99UL, "Separator"),
    @base.SelectOption::new(22UL, "Beta item"),
    @base.SelectOption::new(33UL, "Gamma item", disabled=true),
    @base.SelectOption::new(44UL, "Delta item"),
    @base.SelectOption::new(55UL, "Epsilon item"),
  ]
  let update = fn(model, event) {
    @base.combo_box_update(model, event, options, 11UL, visible_rows=2)
  }
  let (opened, _) = update(@base.ComboBoxModel::closed(), Open)
  let (filtered, _) = update(
    opened,
    Edit(@engine.TextEditState::new(text="item")),
  )
  let (paged, outcome) = update(filtered, Page(1))
  assert_eq((paged.active_key, paged.top, outcome), (Some(44UL), 2, Idle))
  let (tail, outcome) = update(paged, Page(1))
  assert_eq((tail.active_key, tail.top, outcome), (Some(44UL), 3, Idle))
  let (first_page, outcome) = update(paged, Page(-1))
  assert_eq(
    (first_page.active_key, first_page.top, outcome),
    (Some(22UL), 0, Idle),
  )

  let (closed, outcome) = update(paged, Pick(11UL))
  assert_eq((closed.open, outcome), (false, Picked(11UL)))
}
