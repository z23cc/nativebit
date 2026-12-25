///|
/// `part / total` as a fraction in `0.0..=1.0`. A missing, non-finite or
/// non-positive total, and a non-finite part, give 0.
fn media_fraction(part : Double, total : Double) -> Double {
  if !part.is_finite() || !total.is_finite() || total <= 0.0 || part <= 0.0 {
    0.0
  } else if part >= total {
    1.0
  } else {
    part / total
  }
}

///|
/// A media clock as `m:ss`, or `h:mm:ss` from one hour. Negative and
/// non-finite values read as zero; fractions are dropped.
fn format_media_time(seconds : Double) -> String {
  let total = if seconds.is_finite() && seconds > 0.0 {
    seconds.floor().to_int64()
  } else {
    0L
  }
  let hours = total / 3600L
  let minutes = total % 3600L / 60L
  let secs = total % 60L
  let pad = (v : Int64) => {
    if v < 10L {
      "0" + v.to_string()
    } else {
      v.to_string()
    }
  }
  if hours > 0L {
    hours.to_string() + ":" + pad(minutes) + ":" + pad(secs)
  } else {
    minutes.to_string() + ":" + pad(secs)
  }
}

///|
/// The next rate of the cycle 0.5, 0.75, 1, 1.25, 1.5, 2, then back to 0.5.
/// A rate outside the cycle, including NaN, restarts at 1.
fn next_media_rate(current : Double) -> Double {
  let rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
  for i, rate in rates {
    if current == rate {
      return rates[(i + 1) % rates.length()]
    }
  }
  1.0
}

///|
/// Whether the controls bar is on screen. It stays while paused or ended,
/// while a screen reader runs, while the pointer or the keyboard focus
/// (which a screen reader follows) is on the bar or the video, and under
/// reduced motion. Only plain playback lets it hide, after `idle_ms`.
fn video_controls_shown(
  playing : Bool,
  hovered : Bool,
  focused : Bool,
  reduced_motion : Bool,
  screen_reader : Bool,
  idle_ms : Int32,
  hide_after_ms~ : Int32 = 2500,
) -> Bool {
  !playing ||
  hovered ||
  focused ||
  reduced_motion ||
  screen_reader ||
  idle_ms < hide_after_ms.max(0)
}

///|
/// A seek track with the slider's look: arrows move 5 s, page keys a tenth
/// of the length, Home and End the ends, at any length.
fn Ui::seek_bar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  media : @signal.Media,
  enabled : () -> Bool,
) -> @signal.NodeHandle {
  let duration = () => {
    let d = media.state().duration
    if d.is_finite() && d > 0.0 {
      d
    } else {
      0.0
    }
  }
  let seek_to = (t : Double) => {
    if enabled() && duration() > 0.0 {
      media.seek(t.clamp(min=0.0, max=duration())) |> ignore
    }
  }
  let seek_by = (delta : Double) => seek_to(media.state().time + delta)
  let fraction = () => media_fraction(media.state().time, duration())
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_h(Pt(self.metrics.get().control_h())),
    direction: Row,
    align_items: Center,
    flex_grow: 1.0,
    flex_shrink: 1.0,
  })
  node.bind_control_flags(() => control_flags(enabled() && duration() > 0.0, 0U))
  self.bind_focus_ring(node)
  let track = self.slider_track(sc, node, false)
  track(p => if enabled() { p.accent } else { p.text_disabled }, () => {
    Float::from_double(fraction())
  })
  let thumb = self.add_box(sc, node, 0UL)
  thumb.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(slider_thumb_pt))
    .with_h(Pt(slider_thumb_pt)),
    flex_shrink: 0.0,
    border_width: 2.0,
  })
  thumb.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if enabled() {
        p.bg_surface
      } else {
        p.bg_input
      },
      border_color: if enabled() {
        p.accent
      } else {
        p.border
      },
      radius: @nb.Corners::all(slider_thumb_pt / 2.0),
    })
  })
  track(p => p.border, () => 1.0 - Float::from_double(fraction()))
  sc.effect(() => {
    self.driver.set_ax_label(node, label()) |> ignore
    self.driver.set_ax_role(node, Some(Slider(Float::from_double(fraction()))))
    |> ignore
    self.driver.set_ax_value(
      node,
      format_media_time(media.state().time) +
      " / " +
      format_media_time(duration()),
    )
    |> ignore
  })
  self.driver.on_ax_step(
    node,
    n => seek_by(5.0 * n.to_double()),
    small=0.05,
    large=0.1,
  )
  |> ignore
  self.driver.on_ax_set_range(node, pos => seek_to(pos.to_double() * duration()))
  |> ignore
  self.driver.on_keys(node, () => {
    if enabled() && duration() > 0.0 {
      [
        (
          @engine.chord_key(0U, self.inline_arrow(sc, false, false)),
          () => seek_by(-5.0),
        ),
        (
          @engine.chord_key(0U, self.inline_arrow(sc, true, false)),
          () => seek_by(5.0),
        ),
        (
          @engine.chord_key(0U, @engine.vk_page_down),
          () => seek_by(-0.1 * duration()),
        ),
        (
          @engine.chord_key(0U, @engine.vk_page_up),
          () => seek_by(0.1 * duration()),
        ),
        (@engine.chord_key(0U, @engine.vk_home), () => seek_to(0.0)),
        (@engine.chord_key(0U, @engine.vk_end), () => seek_to(duration())),
      ]
    } else {
      []
    }
  })
  |> ignore
  self.driver.on_drag(node, ev => {
    guard enabled() && duration() > 0.0 else { return }
    match ev.phase {
      Down | Move | Up => {
        let f = slider_fraction(ev, false)
        let f = if self.driver.direction(sc) is Rtl { 1.0 - f } else { f }
        seek_to(f * duration())
      }
      Cancel => ()
    }
  })
  |> ignore
  node
}

///|
/// A controls bar for `Ui::video`, built from the ordinary controls: a
/// play/pause button, the clock, a seek track with the buffered part drawn
/// over it, volume with mute, a rate button that cycles the rates of
/// `next_media_rate`, and a full-screen button only when the app gives
/// `on_fullscreen`. Pass the node `Ui::video` returned as `video`, so
/// moving the pointer over the picture shows the bar too.
///
/// Everything reads from `media` (the player returned by `Ui::video`) and
/// from `wish`; every change goes back through `on_wish` with one field of
/// the wish replaced, except seek, which is `Media::seek`. `buffered` is
/// the buffered end in seconds; the player reports no buffered range, so
/// without it no buffered part is drawn.
///
/// While the video plays the bar fades after 2500 ms without interaction;
/// it never unmounts, so Tab and any focus inside it bring it back, and it
/// stays while the pointer is over the bar or the video, while focus is
/// inside it, while paused or ended, under reduced motion (which needs
/// `motion`), and while a screen reader runs (`screen_reader`, from the
/// settings window). Names come from `WidgetText`; a non-empty label
/// argument replaces one.
pub fn Ui::video_controls(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  media : @signal.Media,
  wish : () -> @signal.MediaWish,
  on_wish : (@signal.MediaWish) -> Unit,
  video? : @signal.NodeHandle,
  buffered? : () -> Double,
  on_fullscreen? : () -> Unit,
  motion? : @signal.WorkbenchExt,
  screen_reader~ : () -> Bool = () => false,
  enabled~ : () -> Bool = always,
  play_label~ : String = "",
  pause_label~ : String = "",
  seek_label~ : String = "",
  volume_label~ : String = "",
  mute_label~ : String = "",
  unmute_label~ : String = "",
  rate_label~ : String = "",
  fullscreen_label~ : String = "",
) -> @signal.NodeHandle {
  let root = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(self.metrics.peek().control_h())),
    direction: Row,
    align_items: Center,
    gap: 6.0,
    flex_shrink: 0.0,
  })
  let laid_out = self.driver.watch_layout(root)
  let narrow = () => {
    let w = laid_out().w
    w > 0.0 && w < 560.0
  }
  let hover_bar = self.driver.watch_hover(root)
  let hover_video = match video {
    Some(node) => self.driver.watch_hover(node)
    None => () => false
  }
  let hover = () => hover_bar() || hover_video()
  let focus = self.driver.watch_focus(root)
  let reduced = () => motion is Some(ext) && ext.reduced_motion()
  let shown = sc.signal(true)
  let hide = self.driver.timer(sc, () => {
    let playing = !wish().paused && !media.state().ended
    if !video_controls_shown(
        playing,
        hover(),
        focus(),
        reduced(),
        screen_reader(),
        2500,
      ) {
      shown.set(false)
    }
  })
  sc.effect(() => {
    let playing = !wish().paused && !media.state().ended
    if !video_controls_shown(
        playing,
        hover(),
        focus(),
        reduced(),
        screen_reader(),
        2500,
      ) {
      hide.start(2500)
    } else {
      hide.stop()
      shown.set(true)
    }
  })
  root.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: if shown.get() {
        1.0
      } else {
        0.0
      },
    })
  })
  let paused = () => wish().paused || media.state().ended
  self.button(
    sc,
    root,
    part_key(key, 0x504C4159UL),
    () => {
      if paused() {
        self.fallback(play_label, Play, "Play")
      } else {
        self.fallback(pause_label, Pause, "Pause")
      }
    },
    () => {
      let w = wish()
      let ended = media.state().ended
      if ended {
        media.seek(0.0) |> ignore
      }
      on_wish({ ..w, paused: if ended { false } else { !w.paused }, })
    },
    enabled~,
  )
  |> ignore
  let clock = self.add_text(
    sc,
    root,
    part_key(key, 0x54494D45UL),
    () => {
      let state = media.state()
      format_media_time(state.time) + " / " + format_media_time(state.duration)
    },
    size=m => m.label_size_pt,
    color=p => p.text_muted,
  )
  clock.bind_layout(() => {
    if narrow() {
      {
        ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
        overflow: Clip,
        flex_shrink: 1.0,
      }
    } else {
      { ..@engine.LayoutStyle::default(), flex_shrink: 1.0, }
    }
  })
  let seek_area = self.add_box(sc, root, part_key(key, 0x41524541UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 2.0,
    flex_grow: 1.0,
    flex_shrink: 1.0,
  })
  if buffered is Some(read_buffered) {
    let track = self.add_box(sc, seek_area, part_key(key, 0x42554646UL), layout={
      ..@engine.LayoutStyle::default().with_h(Pt(3.0)).with_w(Pct(100.0)),
      direction: Row,
      flex_shrink: 0.0,
    })
    let fill = self.add_box(sc, track, 0UL)
    fill.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(Pt(3.0)),
      flex_grow: Float::from_double(
        media_fraction(read_buffered(), media.state().duration),
      ),
      flex_shrink: 1.0,
    })
    fill.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().text_muted,
        radius: @nb.Corners::all(1.5),
      })
    })
    let rest = self.add_box(sc, track, 0UL)
    rest.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(Pt(3.0)),
      flex_grow: Float::from_double(
        1.0 - media_fraction(read_buffered(), media.state().duration),
      ),
      flex_shrink: 1.0,
    })
    rest.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().border,
        radius: @nb.Corners::all(1.5),
      })
    })
  }
  self.seek_bar(
    sc,
    seek_area,
    part_key(key, 0x5345454BUL),
    () => self.fallback(seek_label, Seek, "Seek"),
    media,
    enabled,
  )
  |> ignore
  self.button(
    sc,
    root,
    part_key(key, 0x4D555445UL),
    () => {
      if wish().muted {
        self.fallback(unmute_label, Unmute, "Unmute")
      } else {
        self.fallback(mute_label, Mute, "Mute")
      }
    },
    () => {
      let w = wish()
      on_wish({ ..w, muted: !w.muted, })
    },
    enabled~,
  )
  |> ignore
  self.slider(
    sc,
    root,
    part_key(key, 0x564F4C55UL),
    self.fallback(volume_label, Volume, "Volume"),
    () => if wish().muted { 0.0 } else { wish().volume },
    v => {
      let w = wish()
      on_wish({ ..w, volume: v, muted: false, })
    },
    min=0.0,
    max=1.0,
    step=0.05,
    enabled~,
    width_pt=48.0,
    format_value=v => (v * 100.0).round().to_int().to_string() + "%",
  )
  |> ignore
  self.glyph_button(
    sc,
    root,
    part_key(key, 0x52415445UL),
    () => {
      let rate = wish().rate
      (if rate == rate.round() {
        rate.to_int().to_string()
      } else {
        rate.to_string()
      }) +
      "×"
    },
    () => self.fallback(rate_label, PlaybackRate, "Playback rate"),
    () => {
      let w = wish()
      on_wish({ ..w, rate: next_media_rate(w.rate), })
    },
    enabled~,
  )
  |> ignore
  if on_fullscreen is Some(full) {
    self.button(
      sc,
      root,
      part_key(key, 0x46554C4CUL),
      () => self.fallback(fullscreen_label, FullScreen, "Full screen"),
      full,
      enabled~,
    )
    |> ignore
  }
  root
}
