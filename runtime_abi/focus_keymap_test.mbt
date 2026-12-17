///|
let palette_manifest : String =
  #|{"version":1,"contract_version":"taskdesk@0.1.0","templates":[],
  #| "keymaps":[{"id":"km_app","bindings":[
  #|   {"key":"Mod+K","action":"open_palette"}]},
  #|  {"id":"km_palette","bindings":[
  #|   {"key":"Escape","action":"close_palette"}]}]}

///|
test "a root keymap opens a trapped palette that hands focus back on close" {
  let (host, bundle) = fixture()
  let mut palette = 0
  let mut root_scope = 0
  bundle.on_mount = (h, scope, root) => {
    root_scope = scope
    let zone = h.nb_rt_create_box(scope, root, 10, 0, 0)
    let a = h.nb_rt_create_text(scope, zone, 11, 0, "A", 0)
    h.nb_rt_register_action(scope, a, "pick_a") |> ignore
    palette = h.nb_rt_create_box(scope, root, 20, 0, 0)
    for k in [21, 22] {
      let p = h.nb_rt_create_text(scope, palette, k, 0, "P", 0)
      h.nb_rt_register_action(scope, p, "pick_\{k}") |> ignore
    }
    h.nb_rt_set_visible(palette, 0) |> ignore
    // A trap stops keymap bubbling, so the palette carries its own Escape.
    let km = h.nb_rt_bind_keymap(scope, root, 0)
    let pk = h.nb_rt_bind_keymap(scope, palette, 1)
    if km > 0 && pk > 0 {
      0
    } else {
      -3
    }
  }
  bundle.on_dispatch = (h, name, _) => {
    match name {
      "open_palette" => {
        h.nb_rt_set_visible(palette, 1) |> ignore
        h.nb_rt_bind_focus_scope(root_scope, palette, 7)
      }
      "close_palette" => {
        h.nb_rt_set_visible(palette, 0) |> ignore
        h.nb_rt_bind_focus_scope(root_scope, palette, 0)
      }
      _ => 0
    }
  }
  assert_eq(host.load(bundle, palette_manifest), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let step = () => {
    host.dispatch_pending() |> ignore
    host.flush(shaper) |> ignore
  }
  step()
  let driver = host.driver()
  let scene = driver.scene()
  let a_id = scene.find_by_key(11UL)
  assert_true(driver.push_ax_action(2, 11UL))
  step()
  assert_eq(scene.focused_id(), a_id)
  // A miss reaches no script.
  let calls = host.bundle_calls()
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'j')),
    Unhandled,
  )
  step()
  assert_eq(bundle.dispatched.length(), 0)
  assert_eq(host.bundle_calls() - calls, 1) // the flush only
  // Mod+K: one dispatch, focus moves into the trapped palette.
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  step()
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette"])
  step()
  let p1 = scene.find_by_key(21UL)
  let p2 = scene.find_by_key(22UL)
  assert_eq(scene.focused_id(), p1)
  // Tab stays inside the trap.
  for _ in 0..<3 {
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    step()
    let f = scene.focused_id()
    assert_true(f == p1 || f == p2)
  }
  // The root's Mod+K is outside the trap.
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')),
    Unhandled,
  )
  // Escape closes it; focus returns to where it was.
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_escape)), L3)
  step()
  step()
  assert_eq(bundle.dispatched.map(d => d.0), ["open_palette", "close_palette"])
  assert_eq(scene.focused_id(), a_id)
}
