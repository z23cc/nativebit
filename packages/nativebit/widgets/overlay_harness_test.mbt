///|
fn Fx::at_ms(self : Fx, ms : UInt64) -> Unit raise {
  popover_motion_frame(self, ms * 1_000_000UL)
}

///|
fn Fx::hover_key(self : Fx, key : UInt64) -> Unit {
  let r = self.key_rect(key)
  self.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Move)
}

///|
fn Fx::settle_layout(self : Fx) -> Unit raise {
  for _ in 0..<8 {
    self.frame()
    if !self.driver.needs_frame() {
      return
    }
  }
  fail("layout still requests frames")
}

///|
fn Fx::resize_host(
  self : Fx,
  in_row : Bool,
) -> (@signal.NodeHandle, @signal.Signal[Float]) {
  let width = self.scope.signal((800.0 : Float))
  let outer = self.ui.surface(self.scope, self.root)
  outer.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width.get())),
    direction: Column,
    flex_shrink: 0.0,
  })
  let host = self.ui.surface(self.scope, outer, layout={
    ..@engine.LayoutStyle::default(),
    direction: if in_row {
      Row
    } else {
      Column
    },
    flex_shrink: 0.0,
  })
  if in_row {
    self.ui.surface(self.scope, host, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(10.0)),
      flex_shrink: 0.0,
    })
    |> ignore
  }
  (host, width)
}

///|
fn Fx::menu_rows(self : Fx) -> Array[AxView] raise {
  self.ax().filter(r => r.role is (9U | 43U | 44U))
}

///|
test "navigation widgets can share local ids on one layered root" {
  let f = layered_fx()
  let _ = f.ui.breadcrumb(
    f.scope,
    f.root,
    10UL,
    () => {
      [@widgets.Choice::new(1UL, "Home"), @widgets.Choice::new(2UL, "Files")]
    },
    _ => (),
  )
  let _ = f.ui.tab_strip(
    f.scope,
    f.root,
    20UL,
    "Files",
    () => [@widgets.StripTab::new(1UL, "A"), @widgets.StripTab::new(2UL, "B")],
    () => 1UL,
    _ => (),
  )
  let _ = f.ui.pagination(f.scope, f.root, 30UL, "Results", () => 1, () => 2, _ => {
    ()
  })
  let toasts = @widgets.Toasts::new(f.scope)
  assert_true(f.ui.toast_stack(f.scope, 40UL, toasts))
  toasts.push(@widgets.ToastSpec::new("Saved", duration_ms=0)) |> ignore
  f.settle_layout()
  assert_eq(f.scene().duplicate_key_count(), 0)
}
