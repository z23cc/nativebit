///|
/// Lilex subsets (OFL.txt). pyftsubset Lilex-{Regular,Bold}.ttf with
/// --unicodes=U+0020-007E --no-hinting --layout-features=''
pub fn lilex() -> Array[@engine.FontFace] {
  [@engine.FontFace::new(regular), @engine.FontFace::new(bold, weight=700)]
}
