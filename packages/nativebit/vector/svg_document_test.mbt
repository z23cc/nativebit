///|
/// Two bodies that have to give the same pixels, and any at all.
fn same_picture(actual : String, expected : String) -> Unit raise {
  let a = svg_feature(actual)
  let b = svg_feature(expected)
  assert_true(area(b) > 0, msg=expected)
  assert_true(a.bytes == b.bytes, msg=actual)
}

///|
test "SVG style sheets select by type, class, id, attribute, parent and ancestor" {
  let shapes =
    #|<g class="outer wide"><g><rect id="a" class="one two" data-k="x-1" width="8" height="8"/></g></g>
  let red =
    #|<rect width="8" height="8" fill="red"/>
  for
    selector in [
      "rect", "*", ".two", "#a", ".outer rect", "g > g > rect", ".outer > g rect",
      "svg .wide * #a.one", "p, rect", "[data-k]", "[data-k|='x']", "rect[id=a]",
      "g:first-child rect",
    ] {
    same_picture("<style>\{selector} { fill: red }</style>" + shapes, red)
  }
  let black =
    #|<rect width="8" height="8"/>
  for
    selector in [
      "circle", ".on", ".outer > rect", "rect g", "#b rect", "> rect", "rect::after",
      "rect:hover", "@media print { rect",
    ] {
    same_picture("<style>\{selector} { fill: red }</style>" + shapes, black)
  }
}

///|
test "SVG style order: specificity, then the sheet, then style, then !important" {
  let rect = "<rect id='a' class='b' width='8' height='8' fill='blue'"
  let red = "<rect width='8' height='8' fill='red'/>"
  same_picture("<style>rect{fill:red}</style>" + rect + "/>", red)
  same_picture(
    "<style>#a{fill:red}.b{fill:lime}rect{fill:lime}</style>" + rect + "/>",
    red,
  )
  same_picture(
    "<style>.b{fill:lime}/* } */.b{fill:red}</style>" + rect + "/>",
    red,
  )
  same_picture(
    "<style>#a{fill:lime}</style>" + rect + " style='fill:red'/>",
    red,
  )
  same_picture(
    "<style>rect{fill:red !important}</style>" + rect + " style='fill:lime'/>",
    red,
  )
}

///|
test "SVG text holds references, entities and CDATA, and names have namespaces" {
  let red = "<rect width='8' height='8' fill='red'/>"
  same_picture(
    "<style><![CDATA[ g > rect { fill: red } ]]></style><g><rect width='8' height='8'/></g>",
    red,
  )
  same_picture("<rect width='&#56;' height='&#x38;' fill='&#114;ed'/>", red)
  same_picture(
    "<x:rect xmlns:x='urn:other' width='24' height='16'/><s:rect xmlns:s='http://www.w3.org/2000/svg' width='8' height='8' fill='red'/>",
    red,
  )
  let b = svg_feature(
    "&box;<rect x='8' width='8' height='8' fill='&c;'/>",
    prefix="<!DOCTYPE svg [<!ENTITY c 'red'><!ENTITY box '<rect width=\"8\" height=\"8\" fill=\"&c;\"/>'>]>",
  )
  check_color(b, 4, 4, @nb.Color::rgb(255, 0, 0))
  check_color(b, 12, 4, @nb.Color::rgb(255, 0, 0))
}

///|
test "SVG entities cannot grow without end" {
  let s = StringBuilder()
  s.write_string("<!DOCTYPE svg [<!ENTITY a0 'aaaaaaaaaaaaaaaa'>")
  for i in 1..<8 {
    s.write_string("<!ENTITY a\{i} '" + "&a\{i - 1};".repeat(16) + "'>")
  }
  s.write_string("]><svg><title>&a7;</title></svg>")
  expect_limit(s.to_string())
  expect_limit(
    "<!DOCTYPE svg [<!ENTITY a '&b;'><!ENTITY b '&a;'>]><svg><title>&a;</title></svg>",
  )
}

///|
test "SVG lengths have units" {
  let one = "<rect width='12' height='16'/>"
  for w in ["12px", "9pt", ".75pc", ".125in", "3.175mm", ".3175cm", "50%"] {
    same_picture("<rect width='\{w}' height='16'/>", one)
  }
  same_picture(
    "<g font-size='6'><rect width='2em' height='16'/><g font-size='50%'><rect width='4em' height='16'/></g></g>",
    one,
  )
}

///|
test "SVG transform-origin and transform-box follow CSS" {
  let turned = "<rect x='8' y='4' width='8' height='4' transform='rotate(90 12 8)'/>"
  let rect = "<rect x='8' y='4' width='8' height='4' transform='rotate(90)' "
  same_picture(rect + "transform-origin='12 8'/>", turned)
  same_picture(rect + "style='transform-origin: center'/>", turned)
  same_picture(rect + "style='transform-origin: 50% 8px'/>", turned)
}

///|
test "SVG switch draws the first child that fits" {
  same_picture(
    "<switch><rect systemLanguage='fr' width='24' height='16'/><rect systemLanguage='en-US' width='8' height='8'/><rect width='24' height='16'/></switch>",
    "<rect width='8' height='8'/>",
  )
}

///|
test "SVG masks by luminance or by alpha" {
  let red = @nb.Color::rgb(255, 0, 0)
  let body = (kind : String) => {
    "<mask id='m' mask-type='\{kind}'><rect width='8' height='16' fill='white'/><rect x='8' width='8' height='16' fill='black'/></mask>" +
    "<rect width='24' height='16' fill='red' mask='url(#m)'/>"
  }
  let b = svg_feature(body("luminance"))
  check_color(b, 4, 8, red)
  assert_eq(alpha(b, 12, 8), 0)
  assert_eq(alpha(b, 20, 8), 0)
  let b = svg_feature(body("alpha"))
  check_color(b, 4, 8, red)
  check_color(b, 12, 8, red)
  assert_eq(alpha(b, 20, 8), 0)
}

///|
test "SVG patterns repeat their tile in the space of the shape" {
  let b = svg_feature(
    "<pattern id='p' width='8' height='8' patternUnits='userSpaceOnUse'><rect width='4' height='8' fill='red'/></pattern><rect width='24' height='16' fill='url(#p)'/>",
  )
  for x in 0..<24 {
    assert_eq(alpha(b, x, 9), if x % 8 < 4 { 255 } else { 0 }, msg="\{x}")
  }
}

///|
test "SVG markers sit on the vertices, turned and scaled by the stroke" {
  let marker = "<marker id='m' markerWidth='2' markerHeight='2' refX='1' refY='1' overflow='visible'><rect width='2' height='2'/></marker>"
  same_picture(
    marker +
    "<path d='M4 8H12V12' fill='none' stroke-width='2' marker-start='url(#m)' marker-mid='url(#m)' marker-end='url(#m)'/>",
    "<path d='M2 6h4v4h-4z M10 6h4v4h-4z M10 10h4v4h-4z'/>",
  )
}

///|
test "SVG markers at the corner where a path closes point halfway" {
  let marker = "<marker id='m' orient='auto' markerUnits='userSpaceOnUse' markerWidth='6' markerHeight='6' overflow='visible'><path d='M0 -1H6V1H0Z'/></marker>"
  // In from the right and out to the bottom: down and to the left.
  let b = svg_feature(
    marker + "<path d='M12 2V14L20 2Z' fill='none' marker-start='url(#m)'/>",
  )
  assert_true(alpha(b, 9, 4) > 200)
  assert_eq(alpha(b, 12, 6), 0)
}

///|
test "SVG blend modes mix with what is below, inside of their group" {
  let two = "<rect width='24' height='16' fill='#80ff40'/><rect width='24' height='16' fill='#ff8000' style='mix-blend-mode:multiply'/>"
  check_color(svg_feature(two), 9, 9, @nb.Color::rgb(128, 128, 0))
  let b = svg_feature(
    "<rect width='24' height='16' fill='#80ff40'/><g style='isolation:isolate'><rect width='24' height='16' fill='#ff8000' style='mix-blend-mode:multiply'/></g>",
  )
  check_color(b, 9, 9, @nb.Color::rgb(255, 128, 0))
}

///|
test "SVG paint-order puts the stroke below the fill" {
  let rect = "<rect x='4' y='4' width='8' height='8' fill='red' stroke='blue' stroke-width='4'"
  check_color(svg_feature(rect + "/>"), 5, 8, @nb.Color::rgb(0, 0, 255))
  let b = svg_feature(rect + " paint-order='stroke'/>")
  check_color(b, 5, 8, @nb.Color::rgb(255, 0, 0))
  check_color(b, 3, 8, @nb.Color::rgb(0, 0, 255))
}

///|
test "SVG non-scaling strokes keep their width" {
  same_picture(
    "<path d='M0 2H6' transform='scale(4)' stroke='red' stroke-width='2' vector-effect='non-scaling-stroke'/>",
    "<path d='M0 8H24' stroke='red' stroke-width='2'/>",
  )
}

///|
test "SVG images come from the file: a picture of its own, or pixels that the caller decodes" {
  same_picture(
    "<image width='8' height='8' href=\"data:image/svg+xml,%3Csvg viewBox='0 0 1 1'%3E%3Crect width='1' height='1' fill='red'/%3E%3C/svg%3E\"/>",
    "<rect width='8' height='8' fill='red'/>",
  )
  let doc = @vector.parse_svg(
    "<svg viewBox='0 0 4 4'><image width='4' height='4' href='data:image/png;base64,AQID'/></svg>",
  )
  let c = surface(4, 4)
  let d : @vector.VectorRect = { x: 0, y: 0, w: 4, h: 4, }
  let black = @nb.Color::rgb(0, 0, 0)
  doc.render(c, d, black)
  assert_eq(area(c.bitmap), 0.0)
  guard doc.pictures is [picture] else { fail("one picture") }
  assert_eq(picture.mime, "image/png")
  assert_eq(picture.bytes, b"\x01\x02\x03")
  picture.set(@vector.Bitmap::from_bytes(1, 1, [0, 0, 255, 255]))
  doc.render(c, d, black)
  check_color(c.bitmap, 2, 2, @nb.Color::rgb(255, 0, 0))
}

///|
test "SVG runs no script and loads nothing from outside" {
  let doc = @vector.parse_svg(
    (
      #|<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://example.com/svg.dtd" [<!ENTITY file SYSTEM "file:///etc/passwd">]>
      #|<svg viewBox="0 0 24 16" onload="alert(1)">
      #|<?xml-stylesheet href="http://example.com/a.css"?>
      #|<style>@import url(http://example.com/b.css); rect { fill: red }</style>
      #|<script>alert(1)</script>
      #|<image width="24" height="16" href="http://example.com/a.png"/>
      #|<image width="24" height="16" href="file:///etc/a.png"/>
      #|<use href="other.svg#a"/>
      #|<rect width="8" height="8"/>
      #|</svg>
    ),
  )
  let c = surface(24, 16)
  doc.render(c, { x: 0, y: 0, w: 24, h: 16, }, @nb.Color::rgb(0, 0, 0))
  check_color(c.bitmap, 4, 4, @nb.Color::rgb(255, 0, 0))
  assert_eq(area(c.bitmap), 64.0)
  assert_eq(doc.pictures.length(), 0)
  assert_eq(doc.unsupported, [
    "@import", "script", "image: not in the file", "use: not in the file",
  ])
  expect_invalid("<!DOCTYPE svg [<!ENTITY f SYSTEM 'a'>]><svg><g>&f;</g></svg>")
}

///|
test "the size of a file is worked out after its style" {
  // The cases of bench/web/verify_svg_images.mjs, so that a browser agrees.
  for
    item in [
      ("style='width:24px;height:24px'", "", 24.0, 24.0),
      ("viewBox='0 0 30 20' style='width:60px'", "", 60, 40),
      (
        "viewBox='0 0 30 20' width='9' height='9' style='width:auto;height:40px!important'",
        "svg{height:7px}", 60, 40,
      ),
      (
        "viewBox='0 0 30 20' id='i' class='c'", "#i{width:30px}.c{width:40px}svg{width:50px}svg,b{height:20px}",
        30, 20,
      ),
      (
        "viewBox='0 0 30 20'", "@media print{svg{width:9px}}@media screen{svg{width:60px}}svg{width:calc(1px + 1px)}",
        60, 40,
      ),
      ("viewBox='0 0 30 20' font-size='20' width='3em'", "", 60, 40),
      (
        "viewBox='0 0 30 20' width='60'", "svg{min-width:200px;max-height:5px;padding:9px;border:5px solid red;inline-size:9px!important}",
        60, 40,
      ),
      (
        "viewBox='0 0 30 20' width='60' style='inline-size:9px!important;max-width:9px!important;margin:9px'",
        "", 60, 40,
      ),
    ] {
    let (root, sheet, w, h) = item
    let svg = @vector.parse_svg("<svg \{root}><style>\{sheet}</style></svg>")
    assert_eq((svg.width, svg.height), (w, h), msg=root)
  }
}
