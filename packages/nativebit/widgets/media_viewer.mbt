///|
/// One picture of a `Ui::media_viewer`. `alt` says what it shows and names it for assistive
/// technology; the viewer shows it where the picture cannot be. `caption` is read by everyone.
/// `thumb` is a small copy for the strip, which draws the picture's number without one: the full
/// pictures are not loaded for it.
struct MediaItem {
  linear : (@wide.Frame, () -> (Float, @engine.Tone))?
  source : @signal.ImageSource
  alt : String
  caption : String
  thumb : @signal.ImageSource?
}

///|
pub fn MediaItem::new(
  source : @signal.ImageSource,
  alt~ : String,
  caption~ : String = "",
  thumb? : @signal.ImageSource,
) -> MediaItem {
  { source, alt, caption, thumb, linear: None, }
}

///|
pub fn MediaItem::exr(
  frame : @wide.Frame,
  alt~ : String,
  tone~ : () -> (Float, @engine.Tone) = () => (0, Raw),
) -> MediaItem {
  { ..MediaItem::new(Key(""), alt~, caption=alt), linear: Some((frame, tone)), }
}

///|
/// The side of a thumbnail and the space it takes in the strip.
let media_thumb_pt : Float = 52.0

///|
let media_thumb_step_pt : Float = 60.0

///|
/// Windows narrower than this show no thumbnails.
let media_strip_from_pt : Float = 720.0

///|
/// Lower ones show none either: the picture needs the room.
let media_strip_high_pt : Float = 400.0

///|
/// The first of `fit` tiles in a strip over `count` pictures that keeps `index` in its middle as
/// far as the ends allow.
fn media_strip_start(index : Int32, count : Int32, fit : Int32) -> Int32 {
  (index - fit / 2).clamp(min=0, max=(count - fit).max(0))
}

///|
/// A modal viewer over the pictures of `items`, keyed `key` and open while `when()` holds. It fills
/// the window but for a margin. The caller owns `index`, counted from 0; `on_change` gets the
/// picture asked for. Escape (`Cancel`), the close button (`Cancel`) and a press outside
/// (`OutsideClick`) call `on_dismiss`; the caller closes it by making `when()` false, and focus
/// returns to the opener.
///
/// Left, Right, Home and End change the picture, + and - zoom, 0 fits, 1 shows 100 % and Shift with
/// an arrow pans; wheel, drag and double click are those of `Ui::zoom_pan`. Every picture starts
/// fitted, also one that takes the place of another at the same index. A window at least 720 pt wide
/// and 400 pt high also shows a strip of thumbnails, for the pointer. A caption has three lines and
/// ends in an ellipsis when it is longer; assistive technology gets all of it. Without any items the
/// viewer says so.
///
/// The picture shown is loaded and one on each side of it, no others. One that cannot be shown has
/// its `alt` text in its place. `cache` and `max_side`, the longest side a picture is decoded at,
/// are those of `Ui::image`; what is zoomed past that gets no sharper.
///
/// AX reads a `ModalDialog` named by the picture, and the position as a `Status`, announced each
/// time it changes. Returns `false` where `SceneDriver::show_layer` would.
pub fn Ui::media_viewer(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  when : () -> Bool,
  items : () -> Array[MediaItem],
  index : () -> Int32,
  on_change : (Int32) -> Unit,
  on_dismiss : (@signal.DismissReason) -> Unit,
  dismiss_on_outside~ : Bool = true,
  cache? : @signal.ImageCache,
  max_side? : Int32,
  pixelated~ : Bool = false,
) -> Bool {
  let driver = self.driver
  let margin : Float = 12.0
  let spec = @signal.LayerSpec::new(
    key,
    modal=true,
    autofocus=true,
    restore_focus=true,
    dismiss_on_outside~,
    margin_pt=margin,
  )
  driver.show_layer(
    sc,
    when,
    spec,
    (s, mount) => {
      let count = s.memo(() => items().length())
      let current = s.memo(() => {
        index().clamp(min=0, max=(count.get() - 1).max(0))
      })
      let item = (at : Int32) => items().get(at)
      let go = (to : Int32) => {
        if to != current.peek() && to >= 0 && to < count.peek() {
          on_change(to)
        }
      }
      let view = ZoomPan::new(s)
      let panel = self.add_box(s, mount, part_key(key, 0x4D564E4CUL))
      panel.bind_layout(() => {
        let (w, h) = driver.watch_viewport()
        // Wide windows keep more of what is behind in sight.
        let inset : Float = if w >= media_strip_from_pt { 32.0 } else { margin }
        {
          ..@engine.LayoutStyle::default()
          .with_w(Pt((w - inset * 2.0).max(0.0)))
          .with_h(Pt((h - inset * 2.0).max(0.0))),
          direction: Column,
          border_width: 1.0,
          overflow: Clip,
        }
      })
      panel.bind_paint(() => Some(self.overlay_paint(96, 24.0, 8.0)))
      // It takes the first focus itself, so that arrows change the picture at once and assistive
      // technology begins with its name.
      panel.bind_control_flags(() => control_flags(true, 0U))
      self.bind_focus_ring(panel)
      // Zoom has nothing to do until a picture is there, and either arrow can run out: a control
      // that is disabled lets go of focus, and the keys would go with it.
      let inside = driver.watch_focus(panel)
      let mut had = false
      s.effect(() => {
        let has = inside()
        if had && !has {
          driver.focus_id(panel.id()) |> ignore
        }
        had = has
      })
      driver.set_ax_role(panel, Some(ModalDialog)) |> ignore
      let name = s.memo(() => {
        match item(current.get()) {
          None => self.word(NoPictures, "No pictures")
          Some({ alt, .. }) if alt != "" => alt
          _ =>
            self.word(
              PictureNumber(current.get() + 1),
              "Picture \{current.get() + 1}",
            )
        }
      })
      self.bind_ax_label(s, panel, () => name.get())
      let bar = (salt : UInt64) => {
        let row = self.add_box(s, panel, part_key(key, salt))
        row.bind_layout(() => {
          let pad = self.metrics.get().space(Sm)
          {
            ..@engine.LayoutStyle::default(),
            direction: Row,
            align_items: Center,
            justify_content: Center,
            flex_shrink: 0.0,
            pad_l: pad,
            pad_r: pad,
            pad_t: pad,
            pad_b: pad,
          }
        })
        row
      }
      let head = bar(0x4D564844UL)
      let loaded = s.signal(false)
      let zoomable = () => loaded.get()
      self.zoom_controls(
        s,
        head,
        part_key(key, 0x4D565A43UL),
        view,
        enabled=zoomable,
      )
      |> ignore
      self.add_box(s, head, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
      })
      |> ignore
      self.glyph_button(
        s,
        head,
        part_key(key, 0x4D56434CUL),
        () => "✕",
        () => self.word(Close, "Close"),
        () => on_dismiss(Cancel),
      )
      |> ignore
      let frame = self.add_box(s, panel, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_grow: 1.0,
        flex_shrink: 1.0,
        // Room for the focus ring.
        pad_l: 4.0,
        pad_r: 4.0,
      })
      let sample = s.signal("")
      @signal.show_in(s, frame, () => count.get() > 0, t => {
        self.media_stage(
          t, frame, key, view, item, current, name, loaded, cache, max_side, pixelated,
          sample,
        )
      })
      @signal.show_in(s, frame, () => count.get() == 0, t => {
        self.media_nothing(t, part_key(key, 0x4D564E4FUL))
      })
      self.media_caption(s, panel, key, () => {
        match item(current.get()) {
          Some(i) =>
            if i.linear is Some(_) && sample.get() != "" {
              sample.get()
            } else {
              i.caption
            }
          None => ""
        }
      })
      self.media_strip(
        s, panel, key, item, current, count, go, cache, pixelated,
      )
      self.media_footer(s, bar(0x4D564654UL), key, current, count, go)
      driver.on_keys(
        panel,
        () => {
          let chord = (code : UInt32) => @engine.chord_key(0U, code)
          [
            (chord(@engine.vk_left), () => go(current.peek() - 1)),
            (chord(@engine.vk_right), () => go(current.peek() + 1)),
            (chord(@engine.vk_home), () => go(0)),
            (chord(@engine.vk_end), () => go(count.peek() - 1)),
            ..if loaded.peek() {
              view.keys(false)
            } else {
              []
            },
          ]
        },
        repeat=zoom_repeats,
      )
      |> ignore
      self.media_ahead(s, panel, key, item, current, count, cache, max_side)
    },
    on_dismiss~,
  )
}

///|
/// The picture in its viewport, or what stands for it. `loaded` is told whether it shows.
fn Ui::media_stage(
  self : Ui,
  sc : @signal.Scope,
  frame : @signal.NodeHandle,
  key : UInt64,
  view : ZoomPan,
  item : (Int32) -> MediaItem?,
  current : @signal.Memo[Int32],
  name : @signal.Memo[String],
  loaded : @signal.Signal[Bool],
  cache : @signal.ImageCache?,
  max_side : Int32?,
  pixelated : Bool,
  sample : @signal.Signal[String],
) -> @signal.NodeHandle {
  let driver = self.driver
  let natural : @signal.Signal[(Float, Float)?] = sc.signal(None)
  let stage = self.zoom_pan(
    sc,
    frame,
    part_key(key, 0x4D565354UL),
    () => self.word(Picture, "Picture"),
    view,
    (s, page) => {
      let picture = self.add_box(s, page, part_key(key, 0x4D565043UL), layout={
        ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
        direction: Column,
        align_items: Center,
        justify_content: Center,
        flex_shrink: 0.0,
      })
      let linear = () => item(current.get()).bind(i => i.linear)
      @signal.show_in(s, picture, () => linear() is Some(_), t => {
        let node = self.new_box(
          t,
          0UL,
          layout=@engine.LayoutStyle::default()
            .with_w(Pct(100))
            .with_h(Pct(100)),
        )
        @wide.bind(driver, node, () => linear().map(p => p.0.pixels))
        let pointer = driver.watch_pointer(node)
        t.effect(() => {
          guard linear() is Some((_, tone)) else { return }
          let (ev, curve) = tone()
          driver.scene().set_tone(node.id(), ev, curve) |> ignore
        })
        t.effect(() => {
          let value = if linear() is Some((f, _)) && pointer() is Some((u, v)) {
            let x = f.image.x + u.to_int()
            let y = f.image.y + v.to_int()
            match f.image.pixel(x, y) {
              Some((r, g, b, a)) => "(\{x}, \{y})  RGBA  \{r}  \{g}  \{b}  \{a}"
              None => ""
            }
          } else {
            ""
          }
          sample.set_if_changed(value) |> ignore
        })
        node
      })
      let status = driver.bind_image(
        picture,
        () => {
          match item(current.get()) {
            Some(i) => i.source
            None => Key("")
          }
        },
        cache?,
        pixelated~,
        max_side?,
      )
      s.effect(() => {
        let size = (match (linear(), status()) {
          (Some((f, _)), _) => Some((f.image.width, f.image.height))
          (_, Shown(info)) => Some((info.width_px, info.height_px))
          _ => None
        }).map(s => (Float::from_int(s.0), Float::from_int(s.1)))
        natural.set_if_changed(size) |> ignore
        loaded.set_if_changed(size is Some(_)) |> ignore
      })
      driver.set_ax_role(picture, Some(Image)) |> ignore
      self.bind_ax_label(s, picture, () => name.get())
      let words = s.memo(() => {
        if linear() is Some(_) {
          return ""
        }
        match status() {
          Shown(_) => ""
          Loading(_) => self.word(LoadingPicture, "Loading…")
          Failed(_) => name.get()
        }
      })
      @signal.show_in(s, picture, () => words.get() != "", t => {
        let text = self.new_text(
          t,
          0UL,
          () => words.get(),
          size=m => m.font_size_pt,
          color=p => p.text_muted,
          wrap=true,
        )
        driver.set_ax_hidden(text, true) |> ignore
        text
      })
    },
    size=() => {
      match natural.get() {
        Some(size) => size
        None => {
          // As large as the viewport, for the text in its place.
          let (w, h) = view.view.get()
          (Float::from_double(w), Float::from_double(h))
        }
      }
    },
    navigation_keys=false,
    enabled=() => loaded.get(),
    layout={
      ..@engine.LayoutStyle::default(),
      flex_grow: 1.0,
      flex_shrink: 1.0,
    },
  )
  stage.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().bg_input, })
  })
  // By picture, not only by index: another one can come to the same place.
  let picture = sc.memo(() => {
    (current.get(), item(current.get()).map(i => i.source.key()))
  })
  sc.effect(() => {
    picture.get() |> ignore
    view.fit()
  })
  sc.on_cleanup(() => loaded.set_if_changed(false) |> ignore)
  stage
}

///|
/// In place of the stage while there are no items.
fn Ui::media_nothing(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    align_items: Center,
    justify_content: Center,
    flex_grow: 1.0,
    flex_shrink: 1.0,
  })
  self.driver.set_ax_role(node, Some(Status)) |> ignore
  self.bind_ax_label(sc, node, () => self.word(NoPictures, "No pictures"))
  let text = self.add_text(
    sc,
    node,
    0UL,
    () => self.word(NoPictures, "No pictures"),
    size=m => m.font_size_pt,
    color=p => p.text_muted,
  )
  self.driver.set_ax_hidden(text, true) |> ignore
  node
}

///|
fn Ui::media_caption(
  self : Ui,
  sc : @signal.Scope,
  panel : @signal.NodeHandle,
  key : UInt64,
  caption : () -> String,
) -> Unit {
  let words = sc.memo(caption)
  @signal.show_in(sc, panel, () => words.get() != "", s => {
    let row = self.new_box(s, part_key(key, 0x4D564350UL))
    row.bind_layout(() => {
      let m = self.metrics.get()
      {
        ..@engine.LayoutStyle::default(),
        direction: Row,
        justify_content: Center,
        flex_shrink: 0.0,
        pad_l: m.space(Lg),
        pad_r: m.space(Lg),
        pad_t: m.space(Sm),
      }
    })
    self.add_text(
      s,
      row,
      0UL,
      () => words.get(),
      size=m => m.font_size_pt,
      color=p => p.text_primary,
      wrap=true,
      format=@engine.TextFormat::new(max_lines=3, ellipsis=true),
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 1.0, },
    )
    |> ignore
    row
  })
}

///|
/// Previous, the position and next.
fn Ui::media_footer(
  self : Ui,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  key : UInt64,
  current : @signal.Memo[Int32],
  count : @signal.Memo[Int32],
  go : (Int32) -> Unit,
) -> Unit {
  let back = sc.memo(() => current.get() > 0)
  let on = sc.memo(() => current.get() < count.get() - 1)
  let previous = self.glyph_button(
    sc,
    row,
    part_key(key, 0x4D565052UL),
    () => "‹",
    () => self.word(PreviousPicture, "Previous picture"),
    () => go(current.peek() - 1),
    enabled=() => back.get(),
  )
  let place = self.add_box(sc, row, part_key(key, 0x4D56504FUL))
  place.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_min_w(
      Pt(self.metrics.get().font_size_pt * 6.0),
    ),
    direction: Row,
    justify_content: Center,
    flex_shrink: 0.0,
  })
  // A new node each time: assistive technology announces a status when it appears.
  let keys = part_key(key, 0x4D564E52UL)
  @signal.for_each_in(
    sc,
    place,
    () => {
      if count.get() == 0 {
        []
      } else {
        [part_key(keys, current.get().to_uint64())]
      }
    },
    (s, k) => {
      let status = self.new_box(s, k)
      self.driver.set_ax_role(status, Some(Status)) |> ignore
      let at = current.peek() + 1
      self.bind_ax_label(s, status, () => {
        self.word(PicturePosition(at, count.get()), "\{at} of \{count.get()}")
      })
      let text = self.add_text(
        s,
        status,
        0UL,
        () => "\{at} / \{count.get()}",
        size=m => m.label_size_pt,
        color=p => p.text_muted,
      )
      self.driver.set_ax_hidden(text, true) |> ignore
      status
    },
  )
  let next = self.glyph_button(
    sc,
    row,
    part_key(key, 0x4D564E58UL),
    () => "›",
    () => self.word(NextPicture, "Next picture"),
    () => go(current.peek() + 1),
    enabled=() => on.get(),
  )
  let on_previous = self.driver.watch_focus(previous)
  let on_next = self.driver.watch_focus(next)
  sc.effect(() => {
    // The arrow a press just disabled would drop focus with it.
    if !back.get() && on.get() && on_previous() {
      self.driver.focus_id(next.id()) |> ignore
    } else if !on.get() && back.get() && on_next() {
      self.driver.focus_id(previous.id()) |> ignore
    }
  })
}

///|
/// The thumbnails around the current picture, as many as there is room for.
fn Ui::media_strip(
  self : Ui,
  sc : @signal.Scope,
  panel : @signal.NodeHandle,
  key : UInt64,
  item : (Int32) -> MediaItem?,
  current : @signal.Memo[Int32],
  count : @signal.Memo[Int32],
  go : (Int32) -> Unit,
  cache : @signal.ImageCache?,
  pixelated : Bool,
) -> Unit {
  let wide = sc.memo(() => {
    let (w, h) = self.driver.watch_viewport()
    w >= media_strip_from_pt && h >= media_strip_high_pt && count.get() > 1
  })
  let keys = part_key(key, 0x4D565448UL)
  @signal.show_in(sc, panel, () => wide.get(), s => {
    let row = self.new_box(s, part_key(key, 0x4D565352UL))
    row.bind_layout(() => {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      justify_content: Center,
      flex_shrink: 0.0,
      gap: media_thumb_step_pt - media_thumb_pt,
      pad_t: self.metrics.get().space(Sm),
    })
    let shown = s.memo(() => {
      let room = self.driver.watch_viewport().0 - 96.0
      let fit = (room / media_thumb_step_pt)
        .to_int()
        .clamp(min=1, max=count.get())
      (media_strip_start(current.get(), count.get(), fit), fit)
    })
    @signal.for_each_in(
      s,
      row,
      () => {
        let (from, n) = shown.get()
        Array::makei(n, i => keys + (from + i).to_uint64())
      },
      (t, k) => {
        let at = (k - keys).to_int()
        self.media_thumb(
          t,
          k,
          at,
          () => item(at),
          () => current.get() == at,
          () => go(at),
          cache,
          pixelated,
        )
      },
    )
    row
  })
}

///|
/// For the pointer and assistive technology; the keyboard has the arrows.
fn Ui::media_thumb(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  at : Int32,
  item : () -> MediaItem?,
  current : () -> Bool,
  on_press : () -> Unit,
  cache : @signal.ImageCache?,
  pixelated : Bool,
) -> @signal.NodeHandle {
  let side = media_thumb_pt
  let node = self.new_box(sc, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(side)).with_h(Pt(side)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
    border_width: 2.0,
  })
  node.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      border_color: if current() {
        p.accent
      } else {
        @nb.Color::transparent()
      },
      radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
    })
  })
  node.bind_control_flags(() => control_flags(true, 0U, focusable=false))
  let inner = side - 8.0
  let thumb = () => {
    match item() {
      Some(i) => i.thumb
      None => None
    }
  }
  let has = sc.memo(() => thumb() is Some(_))
  @signal.show_in(sc, node, () => has.get(), s => {
    let holder = self.new_box(s, 0UL)
    self.image(
      s,
      holder,
      () => thumb().unwrap_or(Key("")),
      alt="",
      fit=Cover,
      radius=2.0,
      max_side=128,
      pixelated~,
      cache?,
      layout=@engine.LayoutStyle::default().with_w(Pt(inner)).with_h(Pt(inner)),
    )
    |> ignore
    holder
  })
  @signal.show_in(sc, node, () => !has.get(), s => {
    self.new_text(s, 0UL, () => "\{at + 1}", size=m => m.label_size_pt, color=p => {
      p.text_muted
    })
  })
  self.driver.on_action(node, on_press) |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, () => {
    let alt = match item() {
      Some(i) if i.alt != "" => ", \{i.alt}"
      _ => ""
    }
    let title = self.word(PictureNumber(at + 1), "Picture \{at + 1}") + alt
    if current() {
      self.word(CurrentPicture(title), title + ", current")
    } else {
      title
    }
  })
  node
}

///|
/// Holds the current picture and the one on each side, out of sight. A picture keeps its node while
/// it is one of them, so going on neither drops a load that is under way nor asks for it again.
fn Ui::media_ahead(
  self : Ui,
  sc : @signal.Scope,
  panel : @signal.NodeHandle,
  key : UInt64,
  item : (Int32) -> MediaItem?,
  current : @signal.Memo[Int32],
  count : @signal.Memo[Int32],
  cache : @signal.ImageCache?,
  max_side : Int32?,
) -> Unit {
  let box = self.add_box(sc, panel, 0UL)
  let keys = part_key(key, 0x4D564148UL)
  @signal.for_each_in(
    sc,
    box,
    () => {
      let at = current.get()
      [at - 1, at, at + 1]
      .filter(i => i >= 0 && i < count.get())
      .map(i => keys + i.to_uint64())
    },
    (s, k) => {
      let at = (k - keys).to_int()
      let node = self.new_box(s, k)
      self.driver.bind_image(
        node,
        () => {
          match item(at) {
            Some(i) => i.source
            None => Key("")
          }
        },
        cache?,
        max_side?,
        ahead=true,
      )
      |> ignore
      node
    },
  )
}
