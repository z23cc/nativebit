///|
/// How far a page moves as it comes in.
let nav_slide_pt : Float = 64.0

///|
/// `pages` with `page` on top. A page is in a stack once: one that is already there comes back to
/// the top, and what was above it goes.
pub fn nav_push(pages : Array[UInt64], page : UInt64) -> Array[UInt64] {
  match pages.search_by(p => p == page) {
    Some(i) => pages[0:i + 1].to_owned()
    None => [..pages, page]
  }
}

///|
/// `pages` without the top one. The first page stays.
pub fn nav_pop(pages : Array[UInt64]) -> Array[UInt64] {
  if pages.length() > 1 {
    pages[0:pages.length() - 1].to_owned()
  } else {
    pages
  }
}

///|
/// `pages` with `page` in place of the top one, or on it when there is none.
pub fn nav_replace(pages : Array[UInt64], page : UInt64) -> Array[UInt64] {
  if pages.is_empty() {
    [page]
  } else {
    nav_push(pages[0:pages.length() - 1].to_owned(), page)
  }
}

///|
/// Shows the last of `pages` and keeps the ones below it. The caller owns the array, outermost page
/// first, and changes it with `nav_push`, `nav_pop` and `nav_replace`; `on_change` gets the array
/// without its last page when the user goes back. `build` fills a page once, in a scope that lives
/// until the page leaves the array, so a covered page keeps its state and scroll position, though it
/// takes no input and AX does not see it. Menus, sheets and other layers a page declares go while it
/// is covered and are built again when it comes back, if the app still wants them open.
///
/// Each page has a bar with its `title` and, above the first page, a back button; `header=false`
/// leaves both to the page. Alt+Left and the primary modifier with `[` also go back, while focus
/// is in the stack. A page that comes in takes focus to its first control if focus was in the
/// stack, and going back returns it to what opened the page. AX reads a page as a group named by
/// its title.
///
/// The stack fills its parent, and a page taller than that scrolls. Pass the installed extension as
/// `motion` to slide a page in, from the end when it is new and from the start when it comes back;
/// reduced motion makes it jump. Page ids are unique in the stack. Returns the stack's node.
pub fn Ui::nav_stack(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  pages : () -> Array[UInt64],
  on_change : (Array[UInt64]) -> Unit,
  title : (UInt64) -> String,
  build : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
  header~ : Bool = true,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let root = self.nav_root(sc, parent, key)
  self.nav_pages(
    sc,
    root,
    key,
    pages,
    on_change,
    title,
    build,
    header,
    _ => 0.0,
    motion,
  )
  root
}

///|
/// The id of the first page of a `Ui::master_detail`.
let master_page : UInt64 = 0xFFFF_FFFF_FFFF_FFFFUL

///|
/// A list beside what is picked in it: two panes in a parent at least `split_at` wide, and in a
/// narrower one a `Ui::nav_stack` where the pick covers the list. The caller owns `detail`, `0` for
/// none; `on_back` is asked for when the user goes back from it, which only the narrow form offers.
///
/// `master` fills the first pane once. `build` fills the second for the picked id, and `empty` says
/// what to do there while nothing is picked. Both keep their state when the width changes from one
/// form to the other. The bars, keys, focus and `motion` are those of the stack.
pub fn Ui::master_detail(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  detail : () -> UInt64,
  on_back : () -> Unit,
  title : (UInt64) -> String,
  master : (@signal.Scope, @signal.NodeHandle) -> Unit,
  build : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
  master_title~ : () -> String = () => "",
  empty? : (@signal.Scope, @signal.NodeHandle) -> Unit,
  split_at~ : Float = 640.0,
  master_width~ : Float = 260.0,
  header~ : Bool = true,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let root = self.nav_root(sc, parent, key)
  let split = (width : Float) => {
    if width >= split_at {
      master_width.min(width * 0.5)
    } else {
      0.0
    }
  }
  self.nav_pages(
    sc,
    root,
    key,
    () => {
      let id = detail()
      if id == 0UL || id == master_page {
        [master_page]
      } else {
        [master_page, id]
      }
    },
    _ => on_back(),
    id => if id == master_page { master_title() } else { title(id) },
    (s, body, id) => {
      if id == master_page {
        master(s, body)
      } else {
        build(s, body, id)
      }
    },
    header,
    split,
    motion,
  )
  if empty is Some(build) {
    let room = self.driver.watch_layout(root)
    @signal.show_in(sc, root, () => detail() == 0UL && split(room().w) > 0.0, s => {
      let pane = self.new_box(s, part_key(key, 0x4D44454DUL), layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        justify_content: Center,
        flex_grow: 1.0,
        flex_shrink: 1.0,
      })
      build(s, pane)
      pane
    })
  }
  root
}

///|
fn Ui::nav_root(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
) -> @signal.NodeHandle {
  self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_grow: 1.0,
    flex_shrink: 1.0,
    overflow: Clip,
  })
}

///|
/// The pages of a stack in `root`. `split` gives the width the first page keeps beside the top one
/// in a root of this width, `0` when only the top one shows.
fn Ui::nav_pages(
  self : Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  key : UInt64,
  pages : () -> Array[UInt64],
  on_change : (Array[UInt64]) -> Unit,
  title : (UInt64) -> String,
  build : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
  header : Bool,
  split : (Float) -> Float,
  motion : @signal.WorkbenchExt?,
) -> Unit {
  let scene = self.scene()
  let stack = sc.memo(pages)
  let room = self.driver.watch_layout(root)
  let first_w = sc.memo(() => split(room().w))
  let top = sc.memo(() => {
    let all = stack.get()
    if all.is_empty() {
      0UL
    } else {
      all[all.length() - 1]
    }
  })
  let is_first = (page : UInt64) => {
    stack.get().get(0) is Some(first) && first == page
  }
  let shows = (page : UInt64) => {
    top.get() == page || (first_w.get() > 0.0 && is_first(page))
  }
  let can_go_back = () => first_w.get() <= 0.0 && stack.get().length() > 1
  let back = () => {
    if sc.graph().untrack(can_go_back) {
      on_change(nav_pop(stack.peek()))
    }
  }
  self.driver.on_keys(root, () => {
    if can_go_back() {
      [
        (@engine.chord_key(@engine.mod_alt, @engine.vk_left), back),
        (@engine.chord_char(self.driver.primary_mod(), '['), back),
      ]
    } else {
      []
    }
  })
  |> ignore
  let within = self.driver.watch_focus(root)
  // The sheet of each page, bar included, and its body.
  let holders : Map[UInt64, (@signal.NodeHandle, @signal.NodeHandle)] = Map([])
  let page_keys = part_key(key, 0x4E565047UL)
  let mut started = false
  @signal.for_each_in(
    sc,
    root,
    () => stack.get().map(page => part_key(page_keys, page)),
    (s, k) => {
      let page = match
        stack.peek().search_by(page => part_key(page_keys, page) == k) {
        Some(i) => stack.peek()[i]
        None => 0UL
      }
      let shown = s.memo(() => shows(page))
      s.show_while(() => shown.get())
      let slot = self.new_box(s, k)
      slot.bind_layout(() => {
        let base = {
          ..@engine.LayoutStyle::default(),
          direction: Row,
          overflow: Clip,
        }
        if !shown.get() {
          { ..base.with_w(Pt(0.0)), flex_shrink: 0.0, }
        } else if top.get() == page && !(is_first(page) && first_w.get() > 0.0) {
          { ..base, flex_grow: 1.0, flex_shrink: 1.0, }
        } else {
          { ..base.with_w(Pt(first_w.get())), flex_shrink: 0.0, }
        }
      })
      s.effect(() => self.driver.set_hidden(slot, !shown.get()) |> ignore)
      let sheet = self.add_box(s, slot, part_key(k, 0x50414745UL))
      sheet.bind_layout(() => {
        let beside = first_w.get()
        let all = room().w
        let base = {
          ..@engine.LayoutStyle::default(),
          direction: Column,
          flex_shrink: 0.0,
        }
        if all <= 0.0 {
          { ..base.with_w(Pct(100.0)), flex_shrink: 1.0, }
        } else if beside <= 0.0 {
          // A covered page keeps this width too, so it is neither laid out nor scrolled anew.
          base.with_w(Pt(all))
        } else if is_first(page) {
          base.with_w(Pt(beside - 1.0))
        } else {
          base.with_w(Pt(all - beside))
        }
      })
      @signal.show_in(s, slot, () => first_w.get() > 0.0 && is_first(page), ds => {
        let line = self.new_box(ds, part_key(k, 0x4C494E45UL), layout={
          ..@engine.LayoutStyle::default().with_w(Pt(1.0)),
          flex_shrink: 0.0,
        })
        line.bind_paint(() => {
          Some({
            ..@engine.PaintStyle::default(),
            bg: self.palette.get().border,
          })
        })
        line
      })
      if motion is Some(ext) {
        let off = if started { 1.0 } else { 0.0 }
        self.transition(sheet, ext, [
          @engine.SpringSpec::new(
            TranslateX,
            @engine.SpringConfig::snappy(),
            initial=Scalar(off * self.inline_delta(s, nav_slide_pt).to_double()),
          ),
          @engine.SpringSpec::new(
            Opacity,
            @engine.SpringConfig::snappy(),
            initial=Scalar(1.0 - off),
          ),
        ])
        |> ignore
        // A covered page waits on the side it will come back from.
        ext.bind_transform(sheet, () => {
          ..@engine.TransformStyle::default(),
          translate_x_pt: if shown.get() {
            0.0
          } else {
            self.inline_delta(s, -nav_slide_pt)
          },
        })
        sheet.bind_paint(() => {
          Some({
            ..@engine.PaintStyle::default(),
            opacity: if shown.get() {
              1.0
            } else {
              0.0
            },
          })
        })
      }
      self.driver.set_ax_role(sheet, Some(Group)) |> ignore
      self.bind_ax_label(s, sheet, () => title(page))
      if header {
        self.nav_header(
          s,
          sheet,
          k,
          () => title(page),
          () => can_go_back() && top.get() == page,
          () => {
            let all = stack.get()
            if all.length() > 1 {
              title(all[all.length() - 2])
            } else {
              ""
            }
          },
          back,
        )
      }
      let body = self.add_box(s, sheet, part_key(k, 0x424F4459UL), layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_grow: 1.0,
        flex_shrink: 1.0,
        overflow: Clip,
      })
      holders[page] = (sheet, body)
      s.on_cleanup(() => holders.remove(page))
      // The page a window opens on leaves focus alone, and so does one put there from elsewhere.
      let takes = started && sc.graph().untrack(within)
      body.bind_focus_scope(() => {
        @engine.scope_restore |
        (if takes { @engine.scope_autofocus } else { 0U })
      })
      build(s, body, page)
      slot
    },
  )
  started = true
  // What the focus scopes could not settle: a page without a control, or one whose opener went
  // with the page it replaced.
  let lost = () => {
    let on = scene.focused_id()
    !scene.is_valid(on) || self.driver.is_hidden(on)
  }
  // Whether focus was last somewhere else in the window. In a menu or sheet it is in neither place:
  // when that goes with the page that opened it, focus is still the stack's to put somewhere.
  let mut elsewhere = false
  let in_window = match self.driver.root() {
    Some(main) => self.driver.watch_focus(main)
    None => within
  }
  sc.effect(() => {
    if within() {
      elsewhere = false
    } else if in_window() {
      elsewhere = true
    }
  })
  let settle_bar = self.driver.timer(sc, () => {
    if lost() && holders.get(top.peek()) is Some((sheet, _)) {
      self.focus_soon(sheet)
    }
  })
  let settle = self.driver.timer(sc, () => {
    if lost() && holders.get(top.peek()) is Some((_, body)) {
      // As `focus_soon`, which would forget what the page gives focus back to.
      scene.set_focus_scope(body.id(), @engine.scope_restore) |> ignore
      if scene.set_focus_scope(
          body.id(),
          @engine.scope_restore | @engine.scope_autofocus,
        ) {
        scene.mark_dirty(@engine.dirty_hit | @engine.dirty_paint)
      }
      settle_bar.start(0)
    }
  })
  let mut last = top.peek()
  sc.effect(() => {
    let turned = top.get() != last
    last = top.get()
    first_w.get() |> ignore
    if (turned && !elsewhere) || sc.graph().untrack(within) {
      settle.start(0)
    }
  })
}

///|
/// The bar of one page: a back button named by where it goes, and the title.
fn Ui::nav_header(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  title : () -> String,
  can_go_back : () -> Bool,
  previous : () -> String,
  back : () -> Unit,
) -> Unit {
  let needed = sc.memo(() => can_go_back() || !title().is_empty())
  @signal.show_in(sc, parent, () => needed.get(), s => {
    let bar = self.new_box(s, part_key(key, 0x48454144UL))
    bar.bind_layout(() => {
      let m = self.metrics.get()
      {
        ..@engine.LayoutStyle::default().with_h(Pt(m.control_h() + m.space(Sm))),
        direction: Row,
        align_items: Center,
        flex_shrink: 0.0,
        gap: m.space(Xs),
        pad_l: m.space(Sm),
        pad_r: m.space(Sm),
      }
    })
    @signal.show_in(s, bar, can_go_back, bs => {
      let host = self.new_box(bs, part_key(key, 0x42414348UL), layout={
        ..@engine.LayoutStyle::default(),
        direction: Row,
        flex_shrink: 0.0,
      })
      self.glyph_button(
        bs,
        host,
        part_key(key, 0x4241434BUL),
        () => "‹",
        () => {
          let to = previous()
          if to.is_empty() {
            self.word(Back, "Back")
          } else {
            self.word(BackTo(to), "Back to \{to}")
          }
        },
        back,
      )
      |> ignore
      host
    })
    let text = self.add_text(
      s,
      bar,
      part_key(key, 0x5449544CUL),
      title,
      size=m => m.font_size_pt + 2.0,
      color=p => p.text_primary,
      layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
        overflow: Clip,
        margin_l: 4.0,
      },
    )
    self.driver.set_ax_role(text, Some(Heading(1))) |> ignore
    s.effect(() => self.driver.set_ax_hidden(text, title().is_empty()) |> ignore)
    bar
  })
}
