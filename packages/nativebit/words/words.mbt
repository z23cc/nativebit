///|
pub fn for_language(
  language : () -> String,
) -> (@widgets.WidgetText, String) -> String {
  @widgets.words_for_language(language)
}
