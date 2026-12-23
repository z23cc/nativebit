///|
/// An emoji table as `EmojiSet::new` in the widgets package reads it: `groups` in the order they
/// are shown, and the ranges of code points a skin tone goes behind.
///
/// A group is UTF-8 text. The first line is its name, every other one an emoji: two characters
/// for the major and minor Emoji version, counted from "0", `-` when it takes no skin tone, `+` when
/// it does or `*` and the version its tones came with when that is a later one, the emoji, a tab,
/// its name, a tab, and its other search words. More tabs may follow, each with the spelling two
/// people in different tones have, without the tones, where that is another.
pub struct EmojiTable {
  groups : Array[Bytes]
  tone_bases : Array[(Int32, Int32)]
}

///|
/// Unicode Emoji 18.0 with the English names and keywords of CLDR 49, about 95 KB. The data is
/// under the Unicode License, in LICENSE-UNICODE next to it.
pub fn english() -> EmojiTable {
  { groups: tables(), tone_bases: bases(), }
}
