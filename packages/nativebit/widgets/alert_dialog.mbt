///|
/// `Cancel` is also what Escape picks. `Destructive` is drawn in the danger colour.
#derive(Eq, Debug)
pub(all) enum AlertRole {
  Default
  Cancel
  Destructive
}

///|
/// One answer to an alert. `key` must be non-zero and unique in the alert.
#derive(Eq, Debug)
pub struct AlertAction {
  key : UInt64
  label : String
  role : AlertRole
}

///|
pub fn AlertAction::new(
  key : UInt64,
  label : String,
  role~ : AlertRole = Default,
) -> AlertAction {
  { key, label, role, }
}

///|
/// A question that must be answered: a modal dialog with a title, a message and one button per
/// action, `Cancel` first so that focus starts on the safe answer. `on_action` gets the key of
/// the answer; the caller closes the alert by making `when()` false.
///
/// Escape picks the `Cancel` action and does nothing without one. A press outside never answers.
/// Up to two actions share a row; more are stacked at full width. Returns `false` where
/// `Ui::dialog` would.
pub fn Ui::alert_dialog(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  when : () -> Bool,
  title : String,
  message : () -> String,
  actions : Array[AlertAction],
  on_action : (UInt64) -> Unit,
  width~ : () -> Float = () => 340.0,
) -> Bool {
  let cancel = actions.iter().find_first(a => a.role is Cancel)
  let ordered = [
    ..actions.filter(a => a.role is Cancel),
    ..actions.filter(a => !(a.role is Cancel)),
  ]
  self.dialog(
    sc,
    key,
    when,
    title,
    (s, panel) => {
      self.add_text(
        s,
        panel,
        part_key(key, 0x4D455353UL),
        message,
        size=m => m.font_size_pt,
        color=p => p.text_muted,
        wrap=true,
      )
      |> ignore
      let stacked = ordered.length() > 2
      let bar = self.add_box(s, panel, part_key(key, 0x41435453UL))
      bar.bind_layout(() => {
        ..@engine.LayoutStyle::default(),
        direction: if stacked {
          Column
        } else {
          Row
        },
        justify_content: if stacked {
          Start
        } else {
          End
        },
        gap: self.metrics.get().space(Sm),
        flex_shrink: 0.0,
      })
      // The default action is filled when nothing destructive competes with it.
      let risky = ordered.iter().any(a => a.role is Destructive)
      for action in ordered {
        let (variant, tone) : (ControlVariant, Tone) = match action.role {
          Cancel => (Outline, Accent)
          Destructive => (Solid, Danger)
          Default => (if risky { Outline } else { Solid }, Accent)
        }
        self.button(
          s,
          bar,
          action.key,
          () => action.label,
          () => on_action(action.key),
          variant~,
          tone~,
        )
        |> ignore
      }
    },
    reason => if reason is Cancel && cancel is Some(a) { on_action(a.key) },
    width~,
    dismiss_on_outside=false,
  )
}
