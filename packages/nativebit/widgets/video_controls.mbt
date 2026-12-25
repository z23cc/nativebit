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
/// The seek track: the ordinary slider in fraction space, with its keys
/// and assistive steps replaced by seconds - arrows move 5 s, page keys
/// a tenth of the length, at any length.
fn Ui::seek_bar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  media : @signal.Media,
  buffered : (() -> Double)?,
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
  let node = self.slider(
    sc,
    parent,
    key,
    label(),
    () => media_fraction(media.state().time, duration()),
    f => seek_to(f * duration()),
    min=0.0,
    max=1.0,
    step=0.001,
    enabled=() => enabled() && duration() > 0.0,
    stretch=true,
    buffered?=buffered.map(read => () => media_fraction(read(), duration())),
    format_value=f => {
      format_media_time(f * duration()) + " / " + format_media_time(duration())
    },
  )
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
  self.driver.on_ax_step(
    node,
    n => seek_by(5.0 * n.to_double()),
    small=0.05,
    large=0.1,
  )
  |> ignore
  self.driver.on_ax_set_range(node, pos => seek_to(pos.to_double() * duration()))
  |> ignore
  node
}

///|
/// A controls bar for `Ui::video`, built from the ordinary controls: a
/// play/pause button, the clock, a seek track with the buffered part drawn
/// inside it, volume with mute, a rate button that cycles the rates of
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
/// While the video plays the bar hides after 2500 ms without interaction;
/// it never unmounts, so Tab and any focus inside it bring it back, and it
/// stays while the pointer is over the bar, while focus is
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
  let wide = () => laid_out().w >= 560
  let hover = self.driver.watch_hover(root)
  let focus = self.driver.watch_focus(root)
  let point = video.map(node => self.driver.watch_pointer(node))
  let presses = self.driver.watch_presses()
  // Clock reports during playback must not restart the idle timeout.
  let paused = () => {
    wish().paused || media.state().ended || media.state().error is Some(_)
  }
  let reduced = () => motion is Some(ext) && ext.reduced_motion()
  let pinned = sc.memo(() => paused() || hover() || focus() || screen_reader())
  let shown = sc.signal(true)
  let hide = self.driver.timer(sc, () => {
    if !reduced() && !pinned.get() {
      shown.set(false)
    }
  })
  sc.effect(() => {
    presses() |> ignore
    if point is Some(read) {
      read() |> ignore
    }
    shown.set_if_changed(true) |> ignore
    if pinned.get() {
      hide.stop()
    } else {
      hide.start(2500)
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
      let start = paused()
      if media.state().error is Some(_) {
        media.retry() |> ignore
      } else if media.state().ended {
        media.seek(0.0) |> ignore
      }
      on_wish({ ..w, paused: !start, })
    },
    enabled~,
  )
  |> ignore
  @signal.show_in(sc, root, wide, s => {
    self.new_text(
      s,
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
  })
  self.seek_bar(
    sc,
    root,
    part_key(key, 0x5345454BUL),
    () => self.fallback(seek_label, Seek, "Seek"),
    media,
    buffered,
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
  @signal.show_in(sc, root, wide, s => {
    let volume_area = self.new_box(s, part_key(key, 0x564F4152UL))
    self.slider(
      s,
      volume_area,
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
    volume_area
  })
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
    @signal.show_in(sc, root, () => laid_out().w >= 400, s => {
      let fs_area = self.new_box(s, part_key(key, 0x46534152UL))
      self.button(
        s,
        fs_area,
        part_key(key, 0x46554C4CUL),
        () => self.fallback(fullscreen_label, FullScreen, "Full screen"),
        full,
        enabled~,
      )
      |> ignore
      fs_area
    })
  }
  root
}
