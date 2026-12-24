///|
/// Pictures the catalog paints itself: a sun over three ridges in the colours of one place.
priv struct Scenery {
  name : String
  caption : String
  sky : UInt32
  land : UInt32
}

///|
let sceneries : Array[Scenery] = [
  {
    name: "Harbour at dawn",
    caption: "First light, before the boats go out.",
    sky: 0xF6B27AU,
    land: 0x23485CU,
  },
  {
    name: "Dunes",
    caption: "Wind from the west moved the crest by a metre overnight. A caption as long as this one wraps under the picture.",
    sky: 0xF2D9A0U,
    land: 0x9A5B2EU,
  },
  { name: "Glacier", caption: "", sky: 0xCFE6F5U, land: 0x3C6E8FU, },
  {
    name: "Forest",
    caption: "Fog holds until noon.",
    sky: 0xD5E3C8U,
    land: 0x234A36U,
  },
  { name: "Night ridge", caption: "", sky: 0x2A2F55U, land: 0x0C0F22U, },
  { name: "Heather", caption: "In August.", sky: 0xE3C7E0U, land: 0x5D3368U, },
]

///|
/// The picture at `w` by `h` as a PNG with a palette and no compression.
fn Scenery::png(self : Scenery, w : Int32, h : Int32) -> Bytes {
  let channel = (c : UInt32, shift : Int32) => ((c >> shift) & 255U).to_double()
  // Colours 0 to 159 go down the sky, then 24 for each ridge and one for the sun.
  let palette : Array[Byte] = []
  let push = (from : UInt32, to : UInt32, t : Double) => {
    for shift in [16, 8, 0] {
      let a = channel(from, shift)
      palette.push((a + (channel(to, shift) - a) * t).to_int().to_byte())
    }
  }
  for i in 0..<160 {
    push(self.sky, 0xFFFFFFU, i.to_double() / 260.0)
  }
  for ridge in 0..<3 {
    for i in 0..<24 {
      push(
        self.sky,
        self.land,
        0.45 + ridge.to_double() * 0.25 + i.to_double() * 0.002,
      )
    }
  }
  push(0xFFFFFFU, 0xFFE9B0U, 0.5)
  let rows : Array[Byte] = []
  let (fw, fh) = (w.to_double(), h.to_double())
  let ridge_at = (ridge : Int32, x : Double) => {
    let r = ridge.to_double()
    0.52 +
    r * 0.14 +
    @math.sin(x * (5.0 + r * 3.0) + r * 1.7 + self.land.to_double() * 0.001) *
    0.06 +
    @math.sin(x * (17.0 - r * 4.0) + r) * 0.018
  }
  for y in 0..<h {
    rows.push(b'\x00')
    let v = y.to_double() / fh
    for x in 0..<w {
      let u = x.to_double() / fw
      let mut color = (v * 159.0).to_int()
      let (dx, dy) = ((u - 0.72) * fw / fh, v - 0.27)
      if dx * dx + dy * dy < 0.0072 {
        color = 232
      }
      for ridge in 0..<3 {
        let top = ridge_at(ridge, u)
        if v > top {
          color = 160 + ridge * 24 + ((v - top) * 60.0).to_int().min(23)
        }
      }
      rows.push(color.to_byte())
    }
  }
  png_file(w, h, palette, rows)
}

///|
fn png_file(
  w : Int32,
  h : Int32,
  palette : Array[Byte],
  rows : Array[Byte],
) -> Bytes {
  let out : Array[Byte] = []
  let word = (to : Array[Byte], v : UInt32) => {
    for shift in [24, 16, 8, 0] {
      to.push((v >> shift).to_byte())
    }
  }
  let chunk = (name : Bytes, body : Array[Byte]) => {
    word(out, body.length().reinterpret_as_uint())
    let mut crc = 0xFFFFFFFFU
    let put = (b : Byte) => {
      out.push(b)
      crc = crc ^ b.to_uint()
      for _ in 0..<8 {
        crc = if (crc & 1U) != 0U { (crc >> 1) ^ 0xEDB88320U } else { crc >> 1 }
      }
    }
    for b in name {
      put(b)
    }
    for b in body {
      put(b)
    }
    word(out, crc ^ 0xFFFFFFFFU)
  }
  for b in b"\x89PNG\x0d\x0a\x1a\x0a" {
    out.push(b)
  }
  let head = []
  word(head, w.reinterpret_as_uint())
  word(head, h.reinterpret_as_uint())
  for b in b"\x08\x03\x00\x00\x00" {
    head.push(b)
  }
  chunk(b"IHDR", head)
  chunk(b"PLTE", palette)
  let data : Array[Byte] = [b'\x78', b'\x01']
  let mut at = 0
  while at < rows.length() {
    let n = (rows.length() - at).min(65535)
    data.push(if at + n == rows.length() { b'\x01' } else { b'\x00' })
    for v in [n, n ^ 65535] {
      data.push(v.to_byte())
      data.push((v >> 8).to_byte())
    }
    for i in at..<(at + n) {
      data.push(rows[i])
    }
    at = at + n
  }
  let mut a = 1U
  let mut b = 0U
  for x in rows {
    a = (a + x.to_uint()) % 65521U
    b = (b + a) % 65521U
  }
  word(data, (b << 16) | a)
  chunk(b"IDAT", data)
  chunk(b"IEND", [])
  Bytes::from_array(out)
}

///|
/// Painted when it is first asked for.
fn Scenery::source(self : Scenery, w : Int32, h : Int32) -> @signal.ImageSource {
  Load("catalog/\{self.name}/\{w}", done => done(Ok(self.png(w, h))))
}

///|
fn media_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  avatar_pictures_section(d, sc, page)
  media_viewer_section(d, sc, page)
  zoom_section(d, sc, page)
}

///|
fn avatar_pictures_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Avatar with a picture",
    "Initials show while it loads and when it cannot be shown.",
    body => {
      let broken = @signal.ImageSource::Load("catalog/none", done => {
        done(Err("offline"))
      })
      let row = d.line(sc, body)
      ui.avatar(sc, row, () => "Ada Lovelace", size_pt=56.0, image=() => {
        sceneries[0].source(160, 112)
      })
      |> ignore
      ui.avatar(sc, row, () => "Alan Turing", size_pt=40.0, image=() => {
        sceneries[3].source(160, 112)
      })
      |> ignore
      ui.avatar(sc, row, () => "Grace Hopper", size_pt=40.0, image=() => broken)
      |> ignore
      ui.avatar_group(
        sc,
        row,
        "Reviewers",
        () => ["Barbara Liskov", "Tony Hoare", "Donald Knuth", "Ken Thompson"],
        max=3,
        images=() => {
          [
            Some(sceneries[1].source(160, 112)),
            None,
            Some(sceneries[5].source(160, 112)),
          ]
        },
      )
      |> ignore
      d.note(sc, body, () => "The third picture cannot be loaded.")
    },
  )
}

///|
fn media_viewer_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Media viewer",
    "Arrows change the picture, + and - zoom, Escape closes.",
    body => {
      let items = sceneries.map(s => {
        @widgets.MediaItem::new(
          s.source(960, 640),
          alt=s.name,
          caption=s.caption,
          thumb=s.source(96, 64),
        )
      })
      items.insert(
        3,
        @widgets.MediaItem::new(
          Load("catalog/none", done => done(Err("offline"))),
          alt="A lake that is offline",
          caption="This one cannot be loaded.",
        ),
      )
      let open = sc.signal(d.open == "viewer")
      let at = sc.signal(0)
      let row = d.line(sc, body)
      for i in 0..<3 {
        let s = sceneries[i]
        ui.button(sc, row, 304010UL + i.to_uint64(), () => s.name, () => {
          at.set(i)
          open.set(true)
        })
        |> ignore
      }
      ui.media_viewer(
        sc,
        304001UL,
        () => open.get(),
        () => items,
        () => at.get(),
        i => at.set(i),
        _ => open.set(false),
      )
      |> ignore
    },
  )
}

///|
fn zoom_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Zoom and pan",
    "Drag or scroll to move. Ctrl or Command with the wheel zooms.",
    body => {
      let view = @widgets.ZoomPan::new(sc)
      ui.zoom_controls(sc, body, 304100UL, view) |> ignore
      let presses = sc.signal(0)
      let note = @signal.TextBuffer::new(sc, initial="Edit me at any scale")
      let zoomed = ui.zoom_pan(
        sc,
        body,
        304101UL,
        () => "Floor plan",
        view,
        (s, plan) => {
          let sheet = ui.surface(
            s,
            plan,
            layout={
              ..@engine.LayoutStyle::default()
              .with_w(Pct(100.0))
              .with_h(Pct(100.0)),
              direction: Column,
              align_items: Start,
              gap: 12.0,
              pad_l: 20.0,
              pad_r: 20.0,
              pad_t: 20.0,
              pad_b: 20.0,
            },
            paint=p => { ..@engine.PaintStyle::default(), bg: p.bg_elevated, },
          )
          ui.text(s, sheet, () => "Ground floor", size=22.0, color=p => {
            p.text_primary
          })
          |> ignore
          ui.text(
            s,
            sheet,
            () => "Text is drawn at the size it is shown at.",
            size=13.0,
            color=p => p.text_muted,
          )
          |> ignore
          ui.button(s, sheet, 304110UL, () => "Pressed \{presses.get()}", () => {
            presses.update(n => n + 1)
          })
          |> ignore
          ui.text_input(s, sheet, 304111UL, note, label="Note", width=220.0)
          |> ignore
          let picture = ui.image(
            s,
            sheet,
            () => sceneries[2].source(480, 320),
            matrix=() => @engine.PictureMatrix::new(contrast=1.2, grayscale=0.6),
            alt="Glacier",
            radius=8.0,
            layout=@engine.LayoutStyle::default()
              .with_w(Pt(330.0))
              .with_h(Pt(220.0)),
          )
          ui.driver
          .surface_ext()
          .bind_group(picture, () => {
            @engine.Group::new(bottom_pt=48, opacity=0.9)
          })
          |> ignore
        },
        size=() => (640.0, 480.0),
        layout={
          ..@engine.LayoutStyle::default().with_h(Pt(320.0)),
          flex_shrink: 0.0,
        },
      )
      if d.open == "zoom" {
        // Once there is a size to zoom in.
        let timer = ui.driver.timer(sc, () => {
          view.zoom_to(1.6, center=(40.0, 40.0))
          ui.driver.focus_id(zoomed.id()) |> ignore
        })
        timer.start(1)
      }
      zoomed.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: ui.palette.get().bg_input,
          radius: @nb.Corners::all(8.0),
        })
      })
      d.note(sc, body, () => {
        let r = view.visible_rect()
        "In view: \{r.w.round().to_int()} × \{r.h.round().to_int()} pt from \{r.x.round().to_int()}, \{r.y.round().to_int()}"
      })
    },
  )
}
