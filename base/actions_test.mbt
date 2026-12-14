///|
fn catalog_error(
  actions : Array[@base.Action[Int32]],
) -> @base.ActionCatalogError? {
  try @base.ActionCatalog::new(actions) catch {
    error => Some(error)
  } noraise {
    _ => None
  }
}

///|
test "action catalog validates IDs and shortcuts for disabled actions" {
  for id in ["", " \t", "-submit", "file save"] {
    let error = catalog_error([@base.action(id, "Save", 1, enabled=false)])
    assert_true(error is Some(InvalidId(actual)) && actual == id)
  }
  let duplicate = catalog_error([
    @base.action("save", "Save", 1),
    @base.action("save", "Editor save", 2, context="editor", enabled=false),
  ])
  assert_true(duplicate is Some(DuplicateId("save")))
  let malformed = catalog_error([
    @base.action("save", "Save", 1, shortcut="Primary+", enabled=false),
  ])
  assert_true(malformed is Some(InvalidShortcut("save", "Primary+")))
  let conflict = catalog_error([
    @base.action("submit", "Submit", 1, shortcut="Primary+Enter", enabled=false),
    @base.action("open", "Open", 2, shortcut=" cmd + RETURN "),
  ])
  assert_true(conflict is Some(ConflictingShortcut("window", "submit", "open")))

  let catalog = @base.ActionCatalog::new([
    @base.action("1file.save-as:Draft_v2", "Save draft", 1),
    @base.action("1file.save-as:draft_v2", "Save another draft", 2),
  ])
  assert_eq(catalog.resolve("1file.save-as:Draft_v2"), Some(1))
  assert_eq(catalog.resolve("1file.save-as:draft_v2"), Some(2))
}

///|
#derive(Eq, Debug)
priv enum CatalogMsg {
  Submit(String)
  Export
  Find
}

///|
fn catalog_for_export_state(
  can_export : Bool,
) -> @base.ActionCatalog[CatalogMsg] raise @base.ActionCatalogError {
  @base.ActionCatalog::new([
    @base.action(
      "submit",
      "Submit",
      Submit("private payload"),
      shortcut="Primary+Enter",
    ),
    @base.action(
      "export",
      "Export \"draft\"",
      Export,
      context="editor",
      enabled=can_export,
    ),
    @base.action("find", "Find", Find, shortcut="Primary+F"),
  ])
}

///|
test "action catalog keeps declaration commands across state and projections" {
  let catalog = catalog_for_export_state(false)
  assert_eq(catalog.resolve("submit"), Some(Submit("private payload")))
  assert_eq(catalog.resolve("export"), None)
  assert_eq(catalog.resolve("missing"), None)
  assert_eq(catalog.id_for(0U), None)
  assert_eq(catalog.id_for(1U), Some("submit"))
  assert_eq(catalog.id_for(2U), Some("export"))
  assert_eq(catalog.id_for(3U), Some("find"))
  assert_eq(catalog.id_for(4U), None)
  assert_eq(catalog.items(), [
    @base.command_item(1U, "Submit", shortcut_label="⌘↩"),
    @base.command_item(3U, "Find", shortcut_label="⌘F"),
  ])
  assert_eq(
    catalog
    .menu_items()
    .map(item => (item.kind, item.label, item.disabled, item.shortcut_label)),
    [
      (@base.MenuItemKind::Action(1U), "Submit", false, "⌘↩"),
      (Action(2U), "Export \"draft\"", true, ""),
      (Action(3U), "Find", false, "⌘F"),
    ],
  )

  let export_ready = catalog_for_export_state(true)
  assert_eq(export_ready.resolve("export"), Some(Export))
  assert_eq(export_ready.id_for(2U), Some("export"))
  assert_eq(export_ready.items().map(item => item.id), [1U, 2U, 3U])
  assert_false(export_ready.menu_items()[1].disabled)
}

///|
test "action catalog JSON exports only metadata in declaration order" {
  let catalog = catalog_for_export_state(false)
  let expected : Json = [
    {
      "id": "submit",
      "title": "Submit",
      "enabled": true,
      "shortcut": "Primary+Enter",
      "context": "window",
    },
    {
      "id": "export",
      "title": "Export \"draft\"",
      "enabled": false,
      "shortcut": "",
      "context": "editor",
    },
    {
      "id": "find",
      "title": "Find",
      "enabled": true,
      "shortcut": "Primary+F",
      "context": "window",
    },
  ]
  assert_eq(@json.parse(catalog.json(), reject_duplicate_keys=true), expected)
}

///|
fn catalog_key_messages(
  bind : (@element.Element[String]) -> @element.Element[String],
  keys : Array[@engine.HostEvent],
) -> Array[String] raise {
  let app : @element.App[Array[String], String] = {
    update: (messages, msg) => messages + [msg],
    view: _ => bind(@element.div().child(@element.div().h_pt(20.0).focusable())),
    on_host: _ => None,
  }
  let h = ControlsHarness::new(app, [])
  h.frame([p29_key(@engine.vk_tab, 0U)])
  for key in keys {
    h.frame([key])
  }
  h.rt.state()
}

///|
test "action catalog binds enabled shortcuts in their exact context with a primary override" {
  let actions = [
    @base.action("submit", "Submit", "submit payload", shortcut="Primary+Enter"),
    @base.action(
      "palette",
      "Palette",
      "palette payload",
      shortcut="Primary+Shift+P",
    ),
    @base.action(
      "find",
      "Find",
      "find payload",
      context="editor",
      shortcut="Primary+F",
    ),
    @base.action("cancel", "Cancel", "cancel payload", shortcut="Escape"),
    @base.action(
      "editor.submit",
      "Editor submit",
      "editor payload",
      context="editor",
      shortcut="Primary+Enter",
    ),
    @base.action(
      "editor.cancel",
      "Editor cancel",
      "disabled payload",
      context="editor",
      shortcut="Escape",
      enabled=false,
    ),
  ]
  for
    (primary, other) in [
      (@engine.mod_meta, @engine.mod_ctrl),
      (@engine.mod_ctrl, @engine.mod_meta),
    ] {
    let catalog = if primary == @engine.mod_meta {
      @base.ActionCatalog::new(actions)
    } else {
      @base.ActionCatalog::new(actions, primary_mod=primary)
    }
    let enter = p29_key(@engine.vk_return, primary)
    let palette = p29_key(35U, primary | @engine.mod_shift, unmod="p")
    let find = p29_key(3U, primary, unmod="f")
    let escape = p29_key(@engine.vk_escape, 0U)
    let wrong_primary = p29_key(@engine.vk_return, other)
    let keys = [wrong_primary, enter, palette, find, escape]
    assert_eq(catalog_key_messages(el => catalog.bind(el, id => id), keys), [
      "submit", "palette", "cancel",
    ])
    assert_eq(
      catalog_key_messages(
        el => catalog.bind(el, id => id, context="editor"),
        keys,
      ),
      ["editor.submit", "find"],
    )
    assert_eq(
      catalog_key_messages(
        el => catalog.bind(el, id => id, context="Editor"),
        keys,
      ),
      [],
    )
  }
}
