///|
fn named(s : String) -> Int32 {
  match s {
    "aliceblue" => 0xf0f8ff
    "antiquewhite" => 0xfaebd7
    "aqua" => 0x00ffff
    "aquamarine" => 0x7fffd4
    "azure" => 0xf0ffff
    "beige" => 0xf5f5dc
    "bisque" => 0xffe4c4
    "black" => 0x000000
    "blanchedalmond" => 0xffebcd
    "blue" => 0x0000ff
    "blueviolet" => 0x8a2be2
    "brown" => 0xa52a2a
    "burlywood" => 0xdeb887
    "cadetblue" => 0x5f9ea0
    "chartreuse" => 0x7fff00
    "chocolate" => 0xd2691e
    "coral" => 0xff7f50
    "cornflowerblue" => 0x6495ed
    "cornsilk" => 0xfff8dc
    "crimson" => 0xdc143c
    "cyan" => 0x00ffff
    "darkblue" => 0x00008b
    "darkcyan" => 0x008b8b
    "darkgoldenrod" => 0xb8860b
    "darkgray" => 0xa9a9a9
    "darkgrey" => 0xa9a9a9
    "darkgreen" => 0x006400
    "darkkhaki" => 0xbdb76b
    "darkmagenta" => 0x8b008b
    "darkolivegreen" => 0x556b2f
    "darkorange" => 0xff8c00
    "darkorchid" => 0x9932cc
    "darkred" => 0x8b0000
    "darksalmon" => 0xe9967a
    "darkseagreen" => 0x8fbc8f
    "darkslateblue" => 0x483d8b
    "darkslategray" => 0x2f4f4f
    "darkslategrey" => 0x2f4f4f
    "darkturquoise" => 0x00ced1
    "darkviolet" => 0x9400d3
    "deeppink" => 0xff1493
    "deepskyblue" => 0x00bfff
    "dimgray" => 0x696969
    "dimgrey" => 0x696969
    "dodgerblue" => 0x1e90ff
    "firebrick" => 0xb22222
    "floralwhite" => 0xfffaf0
    "forestgreen" => 0x228b22
    "fuchsia" => 0xff00ff
    "gainsboro" => 0xdcdcdc
    "ghostwhite" => 0xf8f8ff
    "gold" => 0xffd700
    "goldenrod" => 0xdaa520
    "gray" => 0x808080
    "grey" => 0x808080
    "green" => 0x008000
    "greenyellow" => 0xadff2f
    "honeydew" => 0xf0fff0
    "hotpink" => 0xff69b4
    "indianred" => 0xcd5c5c
    "indigo" => 0x4b0082
    "ivory" => 0xfffff0
    "khaki" => 0xf0e68c
    "lavender" => 0xe6e6fa
    "lavenderblush" => 0xfff0f5
    "lawngreen" => 0x7cfc00
    "lemonchiffon" => 0xfffacd
    "lightblue" => 0xadd8e6
    "lightcoral" => 0xf08080
    "lightcyan" => 0xe0ffff
    "lightgoldenrodyellow" => 0xfafad2
    "lightgreen" => 0x90ee90
    "lightgray" => 0xd3d3d3
    "lightgrey" => 0xd3d3d3
    "lightpink" => 0xffb6c1
    "lightsalmon" => 0xffa07a
    "lightseagreen" => 0x20b2aa
    "lightskyblue" => 0x87cefa
    "lightslategray" => 0x778899
    "lightslategrey" => 0x778899
    "lightsteelblue" => 0xb0c4de
    "lightyellow" => 0xffffe0
    "lime" => 0x00ff00
    "limegreen" => 0x32cd32
    "linen" => 0xfaf0e6
    "magenta" => 0xff00ff
    "maroon" => 0x800000
    "mediumaquamarine" => 0x66cdaa
    "mediumblue" => 0x0000cd
    "mediumorchid" => 0xba55d3
    "mediumpurple" => 0x9370db
    "mediumseagreen" => 0x3cb371
    "mediumslateblue" => 0x7b68ee
    "mediumspringgreen" => 0x00fa9a
    "mediumturquoise" => 0x48d1cc
    "mediumvioletred" => 0xc71585
    "midnightblue" => 0x191970
    "mintcream" => 0xf5fffa
    "mistyrose" => 0xffe4e1
    "moccasin" => 0xffe4b5
    "navajowhite" => 0xffdead
    "navy" => 0x000080
    "oldlace" => 0xfdf5e6
    "olive" => 0x808000
    "olivedrab" => 0x6b8e23
    "orange" => 0xffa500
    "orangered" => 0xff4500
    "orchid" => 0xda70d6
    "palegoldenrod" => 0xeee8aa
    "palegreen" => 0x98fb98
    "paleturquoise" => 0xafeeee
    "palevioletred" => 0xdb7093
    "papayawhip" => 0xffefd5
    "peachpuff" => 0xffdab9
    "peru" => 0xcd853f
    "pink" => 0xffc0cb
    "plum" => 0xdda0dd
    "powderblue" => 0xb0e0e6
    "purple" => 0x800080
    "rebeccapurple" => 0x663399
    "red" => 0xff0000
    "rosybrown" => 0xbc8f8f
    "royalblue" => 0x4169e1
    "saddlebrown" => 0x8b4513
    "salmon" => 0xfa8072
    "sandybrown" => 0xf4a460
    "seagreen" => 0x2e8b57
    "seashell" => 0xfff5ee
    "sienna" => 0xa0522d
    "silver" => 0xc0c0c0
    "skyblue" => 0x87ceeb
    "slateblue" => 0x6a5acd
    "slategray" => 0x708090
    "slategrey" => 0x708090
    "snow" => 0xfffafa
    "springgreen" => 0x00ff7f
    "steelblue" => 0x4682b4
    "tan" => 0xd2b48c
    "teal" => 0x008080
    "thistle" => 0xd8bfd8
    "tomato" => 0xff6347
    "turquoise" => 0x40e0d0
    "violet" => 0xee82ee
    "wheat" => 0xf5deb3
    "white" => 0xffffff
    "whitesmoke" => 0xf5f5f5
    "yellow" => 0xffff00
    "yellowgreen" => 0x9acd32
    _ => 0
  }
}

///|
fn color(s : String, current : @nb.Color) -> @nb.Color {
  let name = s.trim().to_owned().to_lower()
  if name == "currentcolor" {
    return current
  }
  if name == "transparent" {
    return @nb.Color::transparent()
  }
  if name.strip_prefix("#") is Some(h) {
    let n = h.length()
    if n == 3 || n == 4 || n == 6 || n == 8 {
      let k = if n < 5 { 1 } else { 2 }
      let part = fn(i : Int32) -> Int32 {
        if i * k >= n {
          return 255
        }
        let v = @string.parse_int(h[i * k:i * k + k], radix=16) catch { _ => 0 }
        if k == 1 {
          v * 17
        } else {
          v
        }
      }
      return @nb.Color::rgba(part(0), part(1), part(2), part(3))
    }
  }
  if name.has_prefix("hsl(") || name.has_prefix("hsla(") {
    let t = scan(name)
    t.i = if name.has_prefix("hsl(") { 4 } else { 5 }
    let h = (t.num() catch { _ => 0.0 }) / 30
    if name[t.i:].has_prefix("deg") {
      t.i += 3
    }
    let sat = unit((t.num() catch { _ => 0.0 }) / 100)
    ignore(t.take(37))
    let l = unit((t.num() catch { _ => 0.0 }) / 100)
    ignore(t.take(37))
    t.space()
    ignore(t.take(47))
    let alpha = t.num() catch { _ => 1.0 }
    let channel = fn(n : Double) {
      let k = n + h - 12.0 * ((n + h) / 12).floor()
      byte(
        255.0 *
        (l - sat * l.min(1 - l) * (k - 3).min(9 - k).clamp(min=-1, max=1)),
      ).to_int()
    }
    return @nb.Color::rgba(
      channel(0),
      channel(8),
      channel(4),
      byte(unit(if t.take(37) { alpha / 100 } else { alpha }) * 255).to_int(),
    )
  }
  if name.has_prefix("rgb(") || name.has_prefix("rgba(") {
    let t = scan(name)
    t.i = if name.has_prefix("rgb(") { 4 } else { 5 }
    let v = []
    for i in 0..<4 {
      t.space()
      if t.peek() == 41 {
        break
      }
      ignore(t.take(47))
      let x = t.num() catch { _ => 0.0 }
      let f = if t.take(37) { x / 100 } else if i == 3 { x } else { x / 255 }
      v.push(byte(unit(f) * 255).to_int())
    }
    if v.length() >= 3 {
      return @nb.Color::rgba(
        v[0],
        v[1],
        v[2],
        if v.length() == 4 {
          v[3]
        } else {
          255
        },
      )
    }
  }
  let n = named(name)
  @nb.Color::rgb(n >> 16, (n >> 8) & 255, n & 255)
}
