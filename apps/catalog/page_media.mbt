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
  if d.open == "rtl" {
    d.ui.driver.bind_direction(sc, () => Rtl, root=page)
  }
  sampling_section(d, sc, page)
  avatar_pictures_section(d, sc, page)
  d.section(
    sc,
    page,
    "Compare",
    "Drag the line, or focus it and use the arrow keys. The second picture is clipped to the end side.",
    body => {
      let pos = sc.signal(0.5)
      d.ui.compare_view(
        sc,
        body,
        304790UL,
        (s, n) => {
          d.ui.image(
            s,
            n,
            () => sceneries[0].source(640, 200),
            alt="Harbour at dawn",
            layout=@engine.LayoutStyle::default()
              .with_w(Pct(100.0))
              .with_h(Pt(200.0)),
          )
          |> ignore
        },
        (s, n) => {
          d.ui.image(
            s,
            n,
            () => sceneries[4].source(640, 200),
            alt="Night ridge",
            layout=@engine.LayoutStyle::default()
              .with_w(Pct(100.0))
              .with_h(Pt(200.0)),
          )
          |> ignore
        },
        () => pos.get(),
        v => pos.set(v),
        mode=() => @widgets.Wipe,
        label="Compare pictures",
        layout=@engine.LayoutStyle::default()
          .with_w(Pct(100.0))
          .with_h(Pt(200.0)),
      )
      |> ignore
    },
  )
  media_viewer_section(d, sc, page)
  zoom_section(d, sc, page)
  pdf_example(d, sc, page)
  d.section(
    sc,
    page,
    "OpenEXR",
    "Compare raw, Reinhard and ACES. Point at a sample to read its linear value.",
    body => {
      let items = sc.signal(([] : Array[@widgets.MediaItem]))
      let open = sc.signal(d.open == "exr")
      let index = sc.signal(0)
      @wide.load_exr(
        d.ui.driver,
        sc,
        @base64.decode_lossy(
          "di8xAQIAAABjaGFubmVscwBjaGxpc3QANwAAAEIAAQAAAAAAAAABAAAAAQAAAEcAAQAAAAAAAAABAAAAAQAAAFIAAQAAAAAAAAABAAAAAQAAAABjb21wcmVzc2lvbgBjb21wcmVzc2lvbgABAAAAA2RhdGFXaW5kb3cAYm94MmkAEAAAAAAAAAAAAAAAfwAAAC8AAABkaXNwbGF5V2luZG93AGJveDJpABAAAAAAAAAAAAAAAH8AAAAvAAAAbGluZU9yZGVyAGxpbmVPcmRlcgABAAAAAHBpeGVsQXNwZWN0UmF0aW8AZmxvYXQABAAAAAAAgD9zY3JlZW5XaW5kb3dDZW50ZXIAdjJmAAgAAAAAAAAAAAAAAHNjcmVlbldpbmRvd1dpZHRoAGZsb2F0AAQAAAAAAIA/AFEBAAAAAAAA5gEAAAAAAAB7AgAAAAAAAAAAAACNAAAAeF7t0rENAkEUQ0GKpARKoAACyqBYYm/ixCLgZrInOdmvvb0AAAAAAIB/8zn6/eN+HN32634e3fbrvh/d9ut2/9T263b/1Pbrdv/U9ut2/9T263b/1Pbrdv/U9ut2/9T263b/1Pbrdv/U9ut2/9T263b/1Pbrvvr7/b/U9ut2/9T263b/1Pbr/gJhhgEhEAAAAI0AAAB4Xu3SsQ0CMBRDQYZkBEZgAArGYFhqp3FjgQR33ZPc5CuXBwAAAAAA8GteRz8/3Pej237d16Pbft23o9t+3e6f2n7d7p/aft3un9p+3e6f2n7d7p/aft3un9p+3f9+/39/v/+X2n7d7p/aft3un9p+3e6f2n7d7p/aft3un9p+3e6f2n7d377/G2GGASEgAAAAjAAAAHhe7dCxCUJBFERRi7QES7AAA8uxSOPZZJLBD3JOdmHgsXt7AQAAAAAA/+Zz9PvHfT+67df9OLrt1/08uu3X7f9T26/b/6e2X7f/T22/7qvf735q+3W7n9p+3e6ntl+3+6nt1+1+avt1u5/aft3up7Zft/up7dftfmr7dbuf2n7d7qe2X/fV978hlQEx",
        ),
        result => {
          if result is Ok(f) {
            items.set(
              [
                ("Raw", @engine.Raw),
                ("Reinhard", @engine.Reinhard),
                ("ACES", @engine.Aces),
              ].map(pair => {
                @widgets.MediaItem::exr(f, alt=pair.0, tone=() => (0, pair.1))
              }),
            )
          }
        },
      )
      d.ui.button(
        sc,
        body,
        304780UL,
        () => "Compare curves",
        () => open.set(true),
        enabled=() => !items.get().is_empty(),
      )
      |> ignore
      d.ui.media_viewer(
        sc,
        304781UL,
        () => open.get(),
        () => items.get(),
        () => index.get(),
        i => index.set(i),
        _ => open.set(false),
      )
      |> ignore
    },
  )
  codes_section(d, sc, page)
}

///|
fn codes_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = d.ui
  d.section(
    sc,
    page,
    "Codes",
    "QR and bar codes drawn from their modules; the reader says the label, not the content.",
    body => {
      let row = d.line(sc, body)
      ui.qr_code(
        sc,
        row,
        () => "https://example.org/nativebit",
        label="Link to the NativeBit page",
      )
      |> ignore
      let bars = @codes.ean13("590123412345") catch {
        _ =>
          @codes.code128("5901234123457") catch {
            _ => abort("known-good code")
          }
      }
      ui.bar_code(
        sc,
        row,
        () => bars,
        label="Article 5901234123457",
        key=91002UL,
      )
      |> ignore
    },
  )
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

///|
/// One 32 by 24 APNG. The two views share a single decoder and surface.
fn sampling_section(
  d : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  d.section(
    sc,
    page,
    "Pixel art",
    "The same animated PNG, enlarged with smoothing and with sharp pixels.",
    body => {
      let source = @signal.ImageSource::Data(
        "catalog/lighthouse", b"\x89\x50\x4e\x47\x0d\x0a\x1a\x0a\x00\x00\x00\x0d\x49\x48\x44\x52\x00\x00\x00\x20\x00\x00\x00\x18\x08\x02\x00\x00\x00\x14\x31\x68\x63\x00\x00\x00\x08\x61\x63\x54\x4c\x00\x00\x00\x03\x00\x00\x00\x00\xce\xed\xba\xc0\x00\x00\x00\x1a\x66\x63\x54\x4c\x00\x00\x00\x00\x00\x00\x00\x20\x00\x00\x00\x18\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0e\x00\x19\x00\x00\x05\x39\xc4\x44\x00\x00\x01\x49\x49\x44\x41\x54\x78\x9c\x63\x4c\xdf\x7c\x8e\x81\x96\x80\x89\xa6\xa6\x33\x10\xb4\xa0\x69\x7e\x26\x75\x2c\xd8\xdb\x58\x0f\x27\xd1\x4c\x6f\xa2\xcc\x0e\x46\x78\x1c\xec\x6d\xac\x77\xae\x6f\x44\x36\x1a\x0d\xd4\x25\x4e\xa7\xc8\x02\x34\x80\xe6\x1b\x67\x98\xdd\x98\x60\x86\xfd\x3b\x08\x23\xe3\xa0\x10\xa6\x2c\x0b\x1e\xcb\x6f\x1f\x9d\x04\x61\xa8\x5a\xe7\x11\x34\x1d\xc2\xc6\xb4\x03\x9f\x05\x78\xcc\xc5\x34\x1d\x97\x1d\x8c\x8b\x6f\xde\x47\x53\xc4\xc0\xc0\xd0\x18\x8d\xc5\xe8\xfa\xa5\x50\x0f\xc1\x41\x8c\xe4\x5d\x4c\x65\x4b\x9e\x2b\x13\xf6\x41\xfd\xd2\x49\x31\x0a\xa8\xda\x1e\x30\x90\x07\x70\x06\xd1\xab\xc8\x08\x14\x7e\xfb\x0a\x4c\x35\x4b\x9e\x2b\xa3\x79\x02\xcd\xf9\x54\xc8\xc9\x4b\x90\x4c\xc4\x34\x1d\xdd\x82\xa6\xf4\x2a\xf2\xec\x58\x02\x46\x58\x65\x19\xff\x5f\x5d\xcd\xc0\xc0\xa0\x96\xbd\x0e\x2e\x74\x6b\x6a\x10\x88\x52\x31\x41\x51\x78\xe7\x0c\x19\x76\x83\x2c\x50\x75\x88\xc4\x2a\x71\x6b\x67\x1b\x55\x2c\x60\x22\x5e\xa9\x1a\x92\x2f\xa9\xe0\x03\x5c\xe0\x16\x24\x00\x89\x06\xf8\x72\x32\x56\xa0\xd4\xff\x82\x81\x81\xe1\x5e\xe0\x57\x84\xc8\x7a\x6e\x6a\xfa\x00\x0d\xfc\x51\xb1\x62\xa0\xae\x0f\xd0\x00\xcb\x9d\x63\x70\x3b\x5c\x02\xac\xe1\xe2\x7b\x36\x1c\x85\x30\x18\x15\x0c\xbd\x18\x88\x00\xac\xfc\xfc\xe4\xf9\x83\x58\x1f\xfc\xc1\x66\x04\x52\x4c\x7c\xc5\x15\x13\x8c\x8a\x29\x93\x89\xb4\x83\x3c\x40\x69\x1c\x60\x02\xb4\x98\x00\x00\xf7\xab\x6c\x9d\xf8\x8d\x0c\xd7\x00\x00\x00\x1a\x66\x63\x54\x4c\x00\x00\x00\x01\x00\x00\x00\x1e\x00\x00\x00\x15\x00\x00\x00\x02\x00\x00\x00\x03\x00\x06\x00\x19\x00\x00\x9a\x0b\xef\x89\x00\x00\x01\x3e\x66\x64\x41\x54\x00\x00\x00\x02\x78\x9c\x63\x4c\xdf\x7c\x6e\x6f\x63\xbd\x73\x7d\x23\x84\x64\x00\x83\xa6\xf9\x99\x10\x46\x5d\xe2\x74\x06\x72\x01\x63\xfa\xe6\x73\x0c\x0c\x0c\x70\x73\x9b\x60\x86\x22\x03\xf2\x2c\x80\x1a\x8d\x0c\xf6\x36\xd6\x23\x73\xe1\x5e\xc1\x04\x33\xec\xdf\x41\x18\x19\x07\x85\x30\x65\x99\xb0\xea\xb9\x7d\xe0\x2a\x04\xe1\x71\x14\xdc\x5c\x34\x36\x1c\xb0\x60\xd5\xa6\xea\xa0\x8d\xc7\x50\xac\x66\xcd\xb0\x7f\x87\xe6\x76\xc6\xc5\x37\xef\x23\xf3\x1b\xa3\xf3\x30\x0d\xaa\x5f\x3a\x09\x4d\x24\x46\xf2\x2e\xa6\xb2\x25\xcf\x95\xf1\xb9\xba\x7e\xe9\xa4\x18\x05\x54\x0d\x0f\x18\xc8\x03\x58\x02\xe4\x55\x64\x04\x0a\xbf\x7d\x05\x56\x07\xa2\x39\x1c\xcd\xc9\x38\xa3\x91\x18\x80\x6c\x16\xa6\xb9\x08\xa3\x9b\xd2\xab\xc8\x33\x7d\x09\x18\x61\x95\x65\x54\x75\x88\x84\x73\x6e\x4d\x0d\x02\x51\x2a\x26\x28\x4a\xee\x9c\xa1\x42\x58\xab\x65\xaf\x03\x59\xb0\x13\xd5\x68\x72\x01\x51\x61\xad\x06\xb6\x92\x54\x80\x12\x20\xf8\x01\x34\xb8\x88\x06\xd8\x73\x23\x56\xa0\xd4\xff\x02\xc2\xb8\x17\xf8\x15\x21\xb8\x9e\x9b\x0a\xae\x46\x03\x7f\x54\xac\x18\xa8\xe5\x6a\x34\xc0\x72\xe7\x18\xb2\xe9\x2e\x01\xd6\x70\xf6\x9e\x0d\x47\x41\xae\x56\x30\xf4\x62\xc0\x0b\x58\xf9\xf9\xc9\x73\x3b\x61\x57\xff\xc1\xa1\x19\x16\xe2\x20\x12\x6b\x88\x33\x2a\xa6\x4c\x26\x68\x3a\x79\x80\xfc\xb0\xc6\x0a\x90\x43\x1c\x00\xa8\x67\x69\xad\x3c\xe1\xb7\xaf\x00\x00\x00\x1a\x66\x63\x54\x4c\x00\x00\x00\x03\x00\x00\x00\x1c\x00\x00\x00\x15\x00\x00\x00\x03\x00\x00\x00\x03\x00\x0e\x00\x19\x00\x00\xf2\xd7\xae\x90\x00\x00\x01\x36\x66\x64\x41\x54\x00\x00\x00\x04\x78\x9c\x63\x4c\xdf\x7c\x6e\x6f\x63\xbd\x73\x7d\x23\x84\x64\x60\x60\x68\x9a\x9f\xc9\x00\x06\x75\x89\xd3\x19\xc8\x02\x8c\xe9\x9b\xcf\x31\x30\x30\x40\x4c\x84\x1b\x87\x0c\xc8\x30\x9a\x11\x62\x28\x1c\xec\x6d\xac\x47\xe6\x42\xdc\x8e\x15\xcc\xb0\x7f\x07\x61\x64\x1c\x14\x42\x93\x62\xc1\x54\x7d\xfb\xe8\x24\x08\x43\xd5\x3a\x8f\xa0\x89\x10\x36\x9a\xb9\x2c\x98\x1a\xf0\x98\x85\x69\x22\x56\x73\x19\x17\xdf\xbc\x0f\xe7\x34\x46\x63\x31\xae\x7e\x29\xd4\xe1\x70\x10\x23\x79\x17\x53\xd9\x92\xe7\xca\xd8\x5d\x5a\xbf\x74\x52\x8c\x02\xaa\xd2\x07\x0c\x64\x00\x16\x34\xfe\xab\xc8\x08\x14\x7e\xfb\x0a\xac\x8e\x42\x73\x2c\xb2\x33\x19\x18\x18\x98\xc8\x71\x09\xaa\x29\x68\x26\x32\x40\x0c\x6d\x4a\xaf\x22\xcf\x5c\x08\xc2\x94\x62\x54\x75\x88\x84\xb0\x6e\x4d\x0d\x02\x51\x2a\x26\x28\xf2\x77\xce\x50\x14\xa6\x6a\xd9\xeb\x40\x46\xef\x44\x35\x94\x2c\xc0\x44\x50\x05\xc4\x32\x92\x00\x23\xdc\xfb\xf8\x01\x34\x70\x88\x03\x2c\x44\xaa\x53\xea\x7f\x01\x67\xdf\x0b\xfc\x8a\x10\x5f\xcf\x4d\xbe\x4b\xd1\xc0\x1f\x15\x2b\x06\xca\x5d\x8a\x06\x58\xee\x1c\x43\x33\xd7\x25\xc0\x1a\xce\x66\x54\x30\xf4\x62\xc0\x0d\x58\xf9\xf9\xc9\x70\x2f\x0b\x1e\x3d\xf8\xbd\x09\x0e\x59\x68\xe0\xa2\x85\x2c\xa3\x62\xca\x64\xfc\xe6\x92\x01\xc8\x0c\x53\x5c\x00\x12\xb2\x00\x97\xa8\x64\xa7\x68\x28\x75\xfb\x00\x00\x00\x00\x49\x45\x4e\x44\xae\x42\x60\x82",
      )
      let row = d.line(sc, body)
      for sharp in [false, true] {
        d.ui.image(
          sc,
          row,
          () => source,
          alt=if sharp { "Pixelated lighthouse" } else { "Smoothed lighthouse" },
          pixelated=sharp,
          radius=6,
          layout=@engine.LayoutStyle::default().with_w(Pt(144)).with_h(Pt(108)),
        )
        |> ignore
      }
      let line = d.line(sc, body)
      for
        (format, name) in [
          (@engine.ImageFormat::Avif, "AVIF"),
          (Jxl, "JPEG XL"),
          (Webp, "WebP"),
        ] {
        let message = sc.signal(name + " …")
        d.ui.driver.supports_image(format, ok => {
          if !sc.is_disposed() {
            message.set(name + (if ok { " ✓" } else { " —" }))
          }
        })
        d.note(sc, line, () => message.get())
      }
    },
  )
}
