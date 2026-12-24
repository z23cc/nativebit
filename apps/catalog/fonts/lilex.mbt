///|
/// Lilex subsets (OFL.txt). pyftsubset Lilex-{Regular,Bold}.ttf with
/// --unicodes=U+0020-007E --no-hinting --layout-features=''
pub fn lilex() -> Array[@engine.FontFace] {
  [@engine.FontFace::new(regular), @engine.FontFace::new(bold, weight=700)]
}

///|
/// Roboto Flex (Flex-OFL.txt). pyftsubset --text='Flex 12fi' --no-hinting --layout-features='liga,pnum'
pub fn roboto_flex() -> @engine.FontFace {
  @engine.FontFace::new(flex)
}
