///|
fn search_dialog(s : Studio, theme : @base.Theme) -> @element.OverlayEntry[Msg] {
  let search = s.search
  let g = search.generation
  let key = 0x5345415243480000UL ^ g
  let n = search.results.length()
  let active = if n == 0 { -1 } else { search.row }
  let width = (s.bounds().w - 24).clamp(min=180, max=648)
  let inner = width - 34
  let list_h = (s.bounds().h - 210).clamp(min=52, max=364).to_double()
  let input = @element.text_input(
      search.edit,
      edit => SearchEdit(edit),
      color=theme.text_primary,
      size_pt=15,
      overlay_style=theme.overlay_style,
    )
    .key(1UL)
    .h_pt(36)
    .flex_grow(1)
    .padding_xy(10, 0)
    .bg(theme.bg_input)
    .radius(theme.radius_pt)
    .focus_outline(2, theme.focus_ring)
    .ax_label("Search project")
    .active_descendant(key, n, active, 52.0, row => SearchMove(g, row), on_activate=row => {
      SearchPick(g, row)
    })
  let results = @element.virtual_list(
      key,
      n,
      52.0,
      list_h,
      search.bucket,
      bucket => SearchScroll(g, bucket),
      row => {
        let result = search.results[row]
        let hit = result.hit
        let label = "\{result.path}  ·  \{hit.line}:\{hit.column}"
        let selected = row == active
        let item = @element.div()
          .w_pt(inner)
          .h_pt(52)
          .padding_xy(10, 5)
          .gap(3)
          .radius(10)
          .bg(if selected { theme.bg_selected } else { theme.bg_elevated })
          .ax(role=Button, label=label + "  " + hit.preview)
          .on_click(SearchPick(g, row))
          .child(
            @element.div()
            .row()
            .gap(8)
            .child(caption(label, theme.text_primary).flex_grow(1))
            .child(
              caption(
                if result.source is Buffer(_, _) {
                  "Open buffer"
                } else {
                  "Disk"
                },
                if selected {
                  theme.text_primary
                } else {
                  theme.text_muted
                },
              ).flex_shrink(0),
            ),
          )
          .child(
            @element.text(
              hit.preview,
              code=[
                {
                  start: hit.preview_offset,
                  end: (hit.preview_offset + search.query.length()).min(
                    hit.preview.length(),
                  ),
                  color: @nb.Color::rgb(255, 213, 111),
                },
              ],
              size_pt=13,
              wrap=false,
              color=theme.text_primary,
            ).overflow(Clip),
          )
        if !selected {
          ignore(item.hover_bg(theme.bg_hover))
        }
        item
      },
      overscan=4,
      active_row=active,
    )
    .w_pt(inner)
    .focusable(enabled=false)
  let info = if search.notice != "" {
    search.notice
  } else if search.edit.has_marked() {
    "Finish composition to search"
  } else if search.query == "" {
    search.status
  } else {
    (if n == 0 {
      "No results"
    } else if n == 1 {
      "1 result"
    } else {
      "\{n} results"
    }) +
    "   ·   " +
    search.status
  }
  let body = @element.div()
    .gap(10)
    .child(
      @element.div()
      .row()
      .gap(8)
      .align_items(Center)
      .child(input)
      .child(
        @base.button(
          "Refresh",
          SearchRefresh,
          theme,
          2UL,
          disabled=search.query == "" || search.edit.has_marked(),
        ),
      )
      .child(@base.button("Close", SearchDismiss, theme, 3UL)),
    )
    .child(
      caption(
        info,
        if search.notice != "" {
          theme.text_error
        } else {
          theme.text_muted
        },
      ),
    )
    .child(
      if n > 0 {
        results
      } else {
        @element.div()
        .h_pt(Float::from_double(list_h))
        .justify_content(Center)
        .align_items(Center)
        .child(
          caption(
            if search.active() {
              "Searching…"
            } else if search.query == "" {
              "Enter a word or phrase"
            } else {
              "No matching lines"
            },
            theme.text_muted,
          ),
        )
      },
    )
    .child(
      caption(
        "Case sensitive    ·    ↑ ↓  Select    ·    Return  Open    ·    Esc  Close",
        theme.text_muted,
      ),
    )
  @base.dialog(
    "Search project",
    body,
    _ => SearchDismiss,
    theme,
    940UL,
    width_pt=width,
  )
}
