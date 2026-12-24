///|
/// Provide this once when mounting the shared app. Address accepts Pictures::source.
/// Browser uses the host views of this window and web_signal.web_image_factory.
pub(all) enum WebImages {
  Address((String) -> @signal.ImageSource)
  Browser(
    @signal.HostViews,
    (
      @signal.Scope,
      String,
      String,
      String,
      String,
      Bool,
      (Int32, Int32) -> Unit,
    ) -> @signal.HostViewFactory,
  )
}

///|
/// Display a remote picture without reading pixels on Web. Rebuild to change the URL.
pub fn Ui::web_image(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  images : WebImages,
  url : String,
  alt~ : String,
  fit~ : ImageFit = Contain,
  radius~ : Float = 0,
  referrer_policy~ : String = "no-referrer",
  lazy_load~ : Bool = true,
  placeholder? : (@signal.Scope, @signal.ImageStatus) -> @signal.NodeHandle,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let (views, make) = match images {
    Browser(v, f) => (v, f)
    Address(source) => {
      let src = source(url)
      return self.image(
        sc,
        parent,
        () => src,
        alt~,
        fit~,
        radius~,
        placeholder?,
        key~,
        layout~,
      )
    }
  }
  let frame = self.add_box(sc, parent, key, layout~)
  let state : @signal.Signal[@signal.ImageStatus] = sc.signal(Loading(None))
  let ready = (w : Int32, h : Int32) => {
    self.driver.push_app_input(sc, () => {
      state.set(
        if w > 0 && h > 0 {
          Shown({ width_px: w, height_px: h, frames: 1, })
        } else {
          Failed(Unavailable)
        },
      )
    })
    |> ignore
  }
  let css = match fit {
    Contain => "contain"
    Cover => "cover"
    Fill => "fill"
    Natural => "none"
  }
  let factory = make(sc, url, alt, css, referrer_policy, lazy_load, ready)
  let (_, id) = views.host_view(
    sc,
    frame,
    self.next_key(),
    factory,
    label="",
    radius~,
    layout=@engine.LayoutStyle::default().with_absolute(
      top=Pt(0),
      bottom=Pt(0),
      left=Pt(0),
      right=Pt(0),
    ),
  )
  let status = () => {
    match id {
      Some(id) =>
        match views.state(id) {
          Some(Failed(_)) | None => @signal.ImageStatus::Failed(Unavailable)
          _ => state.get()
        }
      None => Failed(Unavailable)
    }
  }
  let box = self.driver.watch_node_size(frame)
  // Lazy images need a visible box before their intrinsic ratio is known.
  bind_picture_layout(frame, layout, box, () => {
    match status() {
      Shown(info) =>
        (Float::from_int(info.width_px), Float::from_int(info.height_px))
      Loading(_) | Failed(_) => (1, 1)
    }
  })
  self.picture_placeholder(sc, frame, status, alt, placeholder)
  frame
}
