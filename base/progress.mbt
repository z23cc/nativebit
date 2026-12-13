///|
/// Display a determinate progress ratio owned by the app. Values are clamped
/// to [0, 1], with NaN treated as 0. The passive AX status includes the name
/// and the nearest whole percent.
pub fn[Msg] progress(
  label : String,
  value : Float,
  theme : Theme,
  key : UInt64,
) -> @element.Element[Msg] {
  let ratio : Float = if value.is_nan() {
    0.0
  } else {
    value.clamp(min=0.0, max=1.0)
  }
  let percent = (ratio * 100.0).round().to_int()
  @element.div()
  .key(key)
  .ax(role=Status, label="\{label}: \{percent}%")
  .row()
  .w(Pct(100.0))
  .h_pt(8.0)
  .bg(theme.bg_input)
  .radius(theme.radius_pt)
  .clip_rounded()
  .children([
    @element.div().flex_grow(ratio).bg(theme.accent).ax_hidden(),
    @element.div().flex_grow(1.0 - ratio),
  ])
}
