///|
/// A themed non-modal popover panel keyed `key`, anchored to `anchor` and open while `when()`
/// holds. `build` populates the raised panel with arbitrary content in the layer instance's
/// scope, so closing the popover or disposing `sc` tears down all content nodes and bindings.
///
/// Positioned at `placement` (flipping and clamping inside `margin_pt` of the viewport when
/// space is tight). Escape (`Cancel`), an outside press when `dismiss_on_outside`
/// (`OutsideClick`), and losing the anchor (`AnchorLost`) call `on_dismiss`; the caller closes
/// the popover by making `when()` false. When `autofocus` is set, focus moves to the first
/// focusable control inside; when `restore_focus` is set, closing returns focus to the opener.
/// Pass the installed extension as `fade_out` to keep painting the inert panel until
/// its opacity settles. `on_exit_done` fires after the final accepted frame of that
/// exit. Reopening during the fade cancels that completion.
/// Passing a non-positive `width()` leaves the panel width content-sized (`Auto`). Returns
/// `false` if the anchor is unkeyed, disposed or from another scene, or if
/// `SceneDriver::show_layer` rejects the declaration.
pub fn Ui::popover(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  anchor : @signal.NodeHandle,
  when : () -> Bool,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  on_dismiss : (@signal.DismissReason) -> Unit,
  placement~ : @engine.Placement = BottomStart,
  width~ : () -> Float = () => 260.0,
  dismiss_on_outside~ : Bool = true,
  autofocus~ : Bool = true,
  restore_focus~ : Bool = true,
  topmost~ : Bool = false,
  gap_pt~ : Float = 4.0,
  margin_pt~ : Float = 8.0,
  label~ : String = "",
  fade_out? : @signal.WorkbenchExt,
  on_exit_done? : () -> Unit,
) -> Bool {
  guard anchor.is_alive() &&
    physical_equal(anchor.scene(), self.driver.scene()) &&
    anchor.key() != 0UL &&
    anchor.key() != key else {
    return false
  }
  if fade_out is Some(ext) && !physical_equal(ext.driver(), self.driver) {
    return false
  }
  let spec = @signal.LayerSpec::new(
    key,
    topmost~,
    exit_phase=fade_out is Some(_) || on_exit_done is Some(_),
    dismiss_on_outside~,
    autofocus~,
    restore_focus~,
    anchor_key=anchor.key(),
    placement~,
    gap_pt~,
    margin_pt~,
  )
  let mut exit_id = @engine.StableId::invalid()
  self.driver.show_layer(
    sc,
    when,
    spec,
    (s, mount) => {
      // A row mount puts the panel's width on the main axis so `flex_shrink: 1.0`
      // lets it shrink inside viewport margins when the window is narrower than `width()`.
      mount.write_layout({ ..@engine.LayoutStyle::default(), direction: Row, })
      |> ignore
      let panel = self.add_box(s, mount, part_key(key, 0x504F505F50414E4CUL))
      exit_id = panel.id()
      panel.bind_layout(() => {
        let m = self.metrics.get()
        let pad = m.space(Md)
        let w = width()
        let base = if w > 0.0 {
          @engine.LayoutStyle::default().with_w(Pt(w))
        } else {
          @engine.LayoutStyle::default()
        }
        {
          ..base,
          direction: Column,
          gap: m.space(Sm),
          flex_shrink: 1.0,
          border_width: 1.0,
          pad_l: pad,
          pad_r: pad,
          pad_t: pad,
          pad_b: pad,
        }
      })
      if fade_out is Some(ext) {
        self.transition(panel, ext, [
          @engine.SpringSpec::new(Opacity, @engine.SpringConfig::snappy()),
        ])
        |> ignore
      }
      panel.bind_paint(() => {
        let p = self.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          bg: p.bg_elevated,
          opacity: if spec.exit_phase && !when() {
            0.0
          } else {
            1.0
          },
          border_color: p.border,
          radius: @nb.Corners::all(self.metrics.get().radius(Md)),
          shadows: [
            @engine.Shadow::new(
              @nb.Color::rgba(0, 0, 0, 72),
              blur_pt=12.0,
              offset_y_pt=4.0,
            ),
          ],
        })
      })
      self.driver.set_ax_role(panel, Some(Dialog)) |> ignore
      if !label.is_empty() {
        self.driver.set_ax_label(panel, label) |> ignore
      }
      // A parent dialog traps focus in its own subtree. The anchored
      // panel is mounted in a sibling layer and must take over that trap.
      if autofocus && self.scene().active_focus_trap().is_present() {
        panel.bind_focus_scope(() => @engine.scope_trap)
      }
      build(s, panel)
    },
    on_dismiss~,
    on_exit_done?,
    exit_target=() => exit_id,
  )
}
