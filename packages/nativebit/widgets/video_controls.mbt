///|
/// `part / total` as a fraction in `0.0..=1.0`. A missing, non-finite or
/// non-positive total, and a non-finite part, give 0.
pub fn media_fraction(part : Double, total : Double) -> Double {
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
pub fn format_media_time(seconds : Double) -> String {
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
pub fn next_media_rate(current : Double) -> Double {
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
/// while the pointer or the keyboard focus (which a screen reader follows)
/// is on it, and under reduced motion. Only plain playback lets it hide,
/// after `idle_ms` without interaction; the caller owns that clock.
pub fn video_controls_shown(
  playing : Bool,
  hovered : Bool,
  focused : Bool,
  reduced_motion : Bool,
  idle_ms : Int32,
  hide_after_ms~ : Int32 = 2500,
) -> Bool {
  !playing ||
  hovered ||
  focused ||
  reduced_motion ||
  idle_ms < hide_after_ms.max(0)
}

///|
/// A controls bar for `Ui::video`, built from the ordinary controls: a
/// play/pause button, the clock, a seek slider with the buffered part drawn
/// under it, volume with mute, a rate button that cycles the rates of
/// `next_media_rate`, and a full-screen button only when the app gives
/// `on_fullscreen`.
///
/// Everything reads from `media` (the player returned by `Ui::video`) and
/// from `wish`; every change goes back through `on_wish` with one field of
/// the wish replaced, except seek, which is `Media::seek`. `buffered` is
/// the buffered end in seconds; the player reports no buffered range, so
/// without it no buffered part is drawn.
///
/// While the video plays the bar hides after 2500 ms; it stays while the
/// pointer is over it, while focus is inside it, while paused or ended,
/// and under reduced motion (which needs `motion`). Labels are plain
/// strings the app may localize, as with `Ui::slider`.
pub fn Ui::video_controls(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  media : @signal.Media,
  wish : () -> @signal.MediaWish,
  on_wish : (@signal.MediaWish) -> Unit,
  buffered? : () -> Double,
  on_fullscreen? : () -> Unit,
  motion? : @signal.WorkbenchExt,
  enabled~ : () -> Bool = always,
  play_label~ : String = "Play",
  pause_label~ : String = "Pause",
  seek_label~ : String = "Seek",
  volume_label~ : String = "Volume",
  mute_label~ : String = "Mute",
  unmute_label~ : String = "Unmute",
  rate_label~ : String = "Playback rate",
  fullscreen_label~ : String = "Full screen",
) -> @signal.NodeHandle {
  let root = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(self.metrics.peek().control_h())),
    direction: Row,
    align_items: Center,
    gap: 6.0,
    flex_shrink: 0.0,
  })
  let hover = self.driver.watch_hover(root)
  let focus = self.driver.watch_focus(root)
  let reduced = () => motion is Some(ext) && ext.reduced_motion()
  let shown = sc.signal(true)
  let hide = self.driver.timer(sc, () => {
    let playing = !wish().paused && !media.state().ended
    if !video_controls_shown(playing, hover(), focus(), reduced(), 2500) {
      shown.set(false)
    }
  })
  sc.effect(() => {
    let playing = !wish().paused && !media.state().ended
    if !video_controls_shown(playing, hover(), focus(), reduced(), 2500) {
      hide.start(2500)
    } else {
      hide.stop()
      shown.set(true)
    }
  })
  @signal.show_in(sc, root, () => shown.get(), s => {
    let bar = self.new_box(s, 0UL, layout={
      ..@engine.LayoutStyle::default().with_h(
        Pt(self.metrics.peek().control_h()),
      ),
      direction: Row,
      align_items: Center,
      gap: 6.0,
      flex_grow: 1.0,
    })
    let paused = () => wish().paused || media.state().ended
    self.glyph_button(
      s,
      bar,
      part_key(key, 0x504C4159UL),
      () => if paused() { "▶" } else { "❚❚" },
      () => if paused() { play_label } else { pause_label },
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
    self.add_text(
      s,
      bar,
      part_key(key, 0x54494D45UL),
      () => {
        let state = media.state()
        format_media_time(state.time) +
        " / " +
        format_media_time(state.duration)
      },
      size=m => m.label_size_pt,
      color=p => p.text_muted,
    )
    |> ignore
    let seek_area = self.add_box(s, bar, part_key(key, 0x41524541UL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      gap: 2.0,
      flex_grow: 1.0,
      flex_shrink: 1.0,
    })
    if buffered is Some(read_buffered) {
      let track = self.add_box(s, seek_area, part_key(key, 0x42554646UL), layout={
        ..@engine.LayoutStyle::default().with_h(Pt(3.0)).with_w(Pct(100.0)),
        direction: Row,
        flex_shrink: 0.0,
      })
      let fill = self.add_box(s, track, 0UL)
      fill.bind_layout(() => {
        let state = media.state()
        {
          ..@engine.LayoutStyle::default().with_h(Pt(3.0)),
          flex_grow: Float::from_double(
            media_fraction(read_buffered(), state.duration),
          ),
          flex_shrink: 1.0,
        }
      })
      fill.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: self.palette.get().text_muted,
          radius: @nb.Corners::all(1.5),
        })
      })
      let rest = self.add_box(s, track, 0UL)
      rest.bind_layout(() => {
        let state = media.state()
        {
          ..@engine.LayoutStyle::default().with_h(Pt(3.0)),
          flex_grow: Float::from_double(
            1.0 - media_fraction(read_buffered(), state.duration),
          ),
          flex_shrink: 1.0,
        }
      })
      rest.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: self.palette.get().border,
          radius: @nb.Corners::all(1.5),
        })
      })
    }
    self.slider(
      s,
      seek_area,
      part_key(key, 0x5345454BUL),
      seek_label,
      () => media_fraction(media.state().time, media.state().duration),
      f => media.seek(f * media.state().duration) |> ignore,
      min=0.0,
      max=1.0,
      step=0.001,
      enabled=() => enabled() && media.state().duration > 0.0,
      width_pt=120.0,
      format_value=f => format_media_time(f * media.state().duration),
    )
    |> ignore
    self.glyph_button(
      s,
      bar,
      part_key(key, 0x4D555445UL),
      () => if wish().muted { "🔇" } else { "🔊" },
      () => if wish().muted { unmute_label } else { mute_label },
      () => {
        let w = wish()
        on_wish({ ..w, muted: !w.muted, })
      },
      enabled~,
    )
    |> ignore
    self.slider(
      s,
      bar,
      part_key(key, 0x564F4C55UL),
      volume_label,
      () => if wish().muted { 0.0 } else { wish().volume },
      v => {
        let w = wish()
        on_wish({ ..w, volume: v, muted: false, })
      },
      min=0.0,
      max=1.0,
      step=0.05,
      enabled~,
      width_pt=64.0,
      format_value=v => (v * 100.0).round().to_int().to_string() + "%",
    )
    |> ignore
    self.glyph_button(
      s,
      bar,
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
      () => rate_label,
      () => {
        let w = wish()
        on_wish({ ..w, rate: next_media_rate(w.rate), })
      },
      enabled~,
    )
    |> ignore
    if on_fullscreen is Some(full) {
      self.glyph_button(
        s,
        bar,
        part_key(key, 0x46554C4CUL),
        () => "⛶",
        () => fullscreen_label,
        full,
        enabled~,
      )
      |> ignore
    }
    bar
  })
  root
}
