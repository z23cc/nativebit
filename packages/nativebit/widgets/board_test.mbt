///|
/// A small board the app controls: three columns, the move applies at once.
struct BoardApp {
  data : @signal.Signal[Array[Array[UInt64]]]
  moves : @signal.Signal[Array[@widgets.BoardMove]]
  column_moves : @signal.Signal[Array[(Int32, Int32)]]
  mut accept : Bool
  nodes : Map[UInt64, @signal.NodeHandle]
}

///|
fn board_app(
  f : Fx,
  data : Array[Array[UInt64]],
  height~ : Double = 480,
  plain~ : Bool = false,
) -> BoardApp {
  let names = f.scope.signal(
    if data.length() == 3 {
      ["To do", "Doing", "Done"]
    } else {
      Array::makei(data.length(), i => "C\{i}")
    },
  )
  let app : BoardApp = {
    data: f.scope.signal(data),
    moves: f.scope.signal([]),
    column_moves: f.scope.signal([]),
    accept: true,
    nodes: Map([]),
  }
  f.ui.board(
    f.scope,
    f.root,
    42UL,
    () => names.get(),
    col => app.data.get()[col],
    card => "Card \{card}",
    (sc, node, card, _held, _before) => {
      app.nodes[card] = node
      if plain {
        return
      }
      f.ui.text(sc, node, () => "Card \{card}", size=13.0, color=p => {
        p.text_primary
      })
      |> ignore
    },
    mv => {
      app.moves.set(app.moves.get() + [mv])
      if !app.accept {
        return
      }
      let all = app.data.get().map(col => col.copy())
      let card = all[mv.from_column].remove(mv.from_index)
      all[mv.to_column].insert(mv.to_index, card)
      app.data.set(all)
    },
    on_column_move=(from, to) => {
      let cols = app.data.peek().copy()
      let titles = names.peek().copy()
      let rows = cols.remove(from)
      let name = titles.remove(from)
      cols.insert(to, rows)
      titles.insert(to, name)
      names.set(titles)
      app.data.set(cols)
      app.column_moves.set(app.column_moves.get() + [(from, to)])
    },
    viewport_h=height,
    column_w_pt=140.0,
    label="Board",
  )
  |> ignore
  app
}

///|
fn board_status(f : Fx) -> String raise {
  let found = f.ax().filter(r => r.role == 22U)
  if found.length() == 0 {
    ""
  } else {
    found[0].label
  }
}

///|
test "a card moves within its column by keyboard, announced at every step" {
  let f = fx()
  let app = board_app(f, [[1UL, 2UL, 3UL], [], []])
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  f.press(@engine.vk_space) |> ignore
  assert_eq(
    board_status(f),
    "Picked up Card 1. Arrow keys move it, Space drops it, Escape puts it back.",
  )
  f.press(@engine.vk_down) |> ignore
  assert_eq(board_status(f), "Card 1, To do, position 2 of 3.")
  f.press(@engine.vk_space) |> ignore
  assert_eq(app.moves.get().length(), 1)
  let mv = app.moves.get()[0]
  assert_eq(mv.card, 1UL)
  assert_eq(mv.from_index, 0)
  assert_eq(mv.to_index, 1)
  assert_eq(mv.neighbor, Some(3UL))
  assert_eq(app.data.get()[0], [2UL, 1UL, 3UL])
  assert_eq(board_status(f), "Dropped Card 1 in To do, position 2 of 3.")
}

///|
test "a card moves between columns by keyboard and Escape puts one back" {
  let f = fx()
  let app = board_app(f, [[1UL], [2UL], []])
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  f.press(@engine.vk_space) |> ignore
  f.press(@engine.vk_right) |> ignore
  f.frame()
  f.press(@engine.vk_right) |> ignore
  f.frame()
  f.press(@engine.vk_space) |> ignore
  assert_eq(app.moves.get().length(), 1)
  let mv = app.moves.get()[0]
  assert_eq((mv.from_column, mv.to_column, mv.to_index), (0, 2, 0))
  assert_eq(mv.neighbor, None)
  // Escape path: pick the card up again and put it back.
  f.frame()
  f.click(app.nodes[1UL])
  f.frame()
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_escape) |> ignore
  assert_eq(board_status(f), "Put back.")
  assert_eq(app.moves.get().length(), 1)
}

///|
test "removing the held card ends the move without an event" {
  let f = fx()
  let app = board_app(f, [[1UL, 2UL], [3UL], []])
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  f.press(@engine.vk_space) |> ignore
  app.data.set([[2UL], [3UL], []])
  f.frame()
  f.press(@engine.vk_down) |> ignore
  assert_eq(board_status(f), "The card was removed.")
  f.press(@engine.vk_space) |> ignore
  assert_eq(app.moves.get().length(), 0)
}

///|
test "columns move by Alt and the arrows" {
  let f = fx()
  let app = board_app(f, [[1UL], [2UL], []])
  f.frame()
  f.click(app.nodes[2UL])
  f.frame()
  f.press(@engine.vk_left, mods=@engine.mod_alt) |> ignore
  assert_eq(app.column_moves.get(), [(1, 0)])
}

///|
test "many columns and cards stay virtual" {
  let measure = (n : Int32) => {
    let f = fx(w=360, h=264)
    let baseline = f.scene().live_node_count()
    let app = board_app(
      f,
      Array::makei(n, col => {
        Array::makei(2000, i => (col * 2000 + i + 1).to_uint64())
      }),
      height=264,
    )
    f.frame()
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_space)
    f.scene().reset_measure_cache_stats()
    f.step_key(@engine.vk_end)
    assert_true(f.scene().live_node_count() - baseline < 249)
    assert_true(f.scene().is_valid(app.nodes[2000UL].id()))
    f.scene().measure_cache_stats()
  }
  let small = measure(5)
  let large = measure(50)
  assert_true(large.0 + large.1 <= small.0 + small.1)
}

///|
test "a held card reaches the end of a full column" {
  let f = fx()
  let a = board_app(f, [[1UL], [2UL, 3UL], []])
  f.frame()
  for k in [@engine.vk_tab, @engine.vk_tab, @engine.vk_space, @engine.vk_right] {
    f.step_key(k)
  }
  for _ in 0..<5 {
    f.step_key(@engine.vk_down)
  }
  f.step_key(@engine.vk_space)
  assert_eq(a.moves.get()[0].to_index, 2)
  assert_eq(board_status(f), "Dropped Card 1 in Doing, position 3 of 3.")
  assert_true(f.is_focused(a.nodes[1UL]))
}

///|
test "Alt cannot move outside the board, and uses the focused column" {
  let f = fx()
  let a = board_app(f, [[1UL], [2UL], []])
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  ignore(f.press(@engine.vk_left, mods=@engine.mod_alt))
  assert_eq(a.column_moves.get(), [])
  f.step_key(@engine.vk_tab)
  ignore(f.press(@engine.vk_right, mods=@engine.mod_alt))
  assert_eq(a.column_moves.get(), [(1, 2)])
}

///|
test "the landing and its announcement follow the hand across twenty columns" {
  let f = fx()
  let a = board_app(f, Array::makei(21, i => [i.to_uint64() + 1UL]))
  f.frame()
  for k in [@engine.vk_tab, @engine.vk_tab, @engine.vk_space] {
    f.step_key(k)
  }
  for _ in 0..<20 {
    f.step_key(@engine.vk_right)
  }
  assert_eq(board_status(f), "Card 1, C20, position 1 of 2.")
  let r = f.scene().abs_rect(a.nodes[21UL].id()).unwrap()
  assert_true(r.x >= 0 && r.x + r.w <= 480.1)
  f.step_key(@engine.vk_space)
  assert_eq(a.moves.get()[0].to_column, 20)
  assert_true(f.is_focused(a.nodes[1UL]))
}

///|
test "a refused move reveals and focuses the old card even after it was unmounted" {
  let f = fx(w=140)
  let a = board_app(f, Array::makei(12, i => [i.to_uint64() + 1UL]))
  a.accept = false
  f.frame()
  for k in [@engine.vk_tab, @engine.vk_tab, @engine.vk_return] {
    f.step_key(k)
  }
  for _ in 0..<11 {
    f.step_key(@engine.vk_right)
  }
  f.step_key(@engine.vk_return)
  assert_eq(a.moves.get().length(), 1)
  assert_eq(board_status(f), "Put back.")
  assert_true(f.is_focused(a.nodes[1UL]))
}

///|
test "an Alt move preserves the scrolled column and its focused card" {
  let f = fx(w=280)
  let a = board_app(
    f,
    [Array::makei(30, i => i.to_uint64()), [31UL], []],
    height=200,
  )
  f.frame()
  for k in [@engine.vk_tab, @engine.vk_tab, @engine.vk_end] {
    f.step_key(k)
  }
  f.step_key(@engine.vk_up)
  let r = f.scene().abs_rect(a.nodes[28UL].id()).unwrap()
  ignore(f.press(@engine.vk_right, mods=@engine.mod_alt))
  f.frame()
  assert_eq(board_status(f), "To do, column 2 of 3.")
  assert_true(f.is_focused(a.nodes[28UL]))
  let after = f.scene().abs_rect(a.nodes[28UL].id()).unwrap()
  assert_eq(after.y, r.y)
  assert_true(after.x > r.x && after.y >= 32 && after.y + after.h <= 200)
}

///|
test "RTL follows the picture and board messages use WidgetText" {
  let f = fx()
  f.driver.bind_direction(f.scope, () => Rtl, root=f.root)
  let f = {
    ..f,
    ui: f.ui.with_words(@widgets.words_for_language(() => "zh-Hans")),
  }
  let a = board_app(f, [[1UL], [2UL], []])
  f.frame()
  assert_true(
    f.scene().abs_rect(a.nodes[1UL].id()).unwrap().x >
    f.scene().abs_rect(a.nodes[2UL].id()).unwrap().x,
  )
  for
    k in [
      @engine.vk_tab, @engine.vk_tab, @engine.vk_space, @engine.vk_left, @engine.vk_end,
    ] {
    f.step_key(k)
  }
  assert_eq(board_status(f), "Card 1，Doing，第 2 位，共 2 位。")
  f.step_key(@engine.vk_return)
  assert_eq(a.data.get()[1], [2UL, 1UL])
  assert_eq(
    board_status(f),
    "已将Card 1放在Doing，第 2 位，共 2 位。",
  )
  ignore(f.press(@engine.vk_right, mods=@engine.mod_alt))
  f.frame()
  assert_eq(a.column_moves.get(), [(1, 0)])
}

///|
test "a card dropped on a header goes before the first row and a dragged header moves the column" {
  let f = fx()
  let a = board_app(f, [[1UL], [2UL], []])
  f.frame()
  f.driver.push_pointer(50, 55, Down)
  f.driver.push_pointer(185, 15, Move)
  f.frame()
  f.driver.push_pointer(185, 15, Up)
  f.frame()
  assert_eq(a.data.get()[1], [1UL, 2UL])
  assert_true(f.is_focused(a.nodes[1UL]))
  f.driver.push_pointer(185, 15, Down)
  f.driver.push_pointer(325, 15, Move)
  f.driver.push_pointer(325, 15, Up)
  f.frame()
  assert_eq(a.column_moves.get(), [(1, 2)])
  assert_eq(a.data.get()[2], [1UL, 2UL])
}

///|
/// Keep the reference order independent of the app and the board. Only the
/// plain list model removes a card until a drop is accepted by the app.
fn board_sessions(seed : Int32, count : Int32) -> Unit raise {
  let mut state = seed
  let random = (n : Int32) => {
    state = state * 48271 % 44449
    state % n
  }
  for session in 0..<count {
    let f = fx(w=140, h=120)
    let n = random(12) + 1
    let model = Array::makei(n, c => {
      Array::makei(random(31), i => (c * 32 + i).to_uint64())
    })
    let a = board_app(f, model.map(rows => rows.copy()), height=120, plain=true)
    f.frame()
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_home)
    let mut c = 0
    let mut i = 0
    let mut source : (Int32, Int32)? = None
    let mut body = model[0].is_empty()
    let mut drops = 0
    let mut shifts = 0
    for step in 0..<40 {
      let action = random(14)
      let bound = () => {
        let last = model[c].length() -
          (source is None || (source is Some((from, _)) && from == c)).to_int()
        i = i.min(last).max(0)
      }
      if action < 6 {
        let old = c
        match action {
          0 => c = (c - 1).max(0)
          1 => c = (c + 1).min(n - 1)
          2 => i -= 1
          3 => i += 1
          4 => i = 0
          _ => i = 100
        }
        if c != old || action >= 2 {
          body = model[c].is_empty()
        }
        bound()
        f.step_key(
          [
            @engine.vk_left, @engine.vk_right, @engine.vk_up, @engine.vk_down, @engine.vk_home,
            @engine.vk_end,
          ][action],
        )
      } else if action == 6 || action == 7 {
        let at = if random(2) == 0 { c } else { random(n) }
        let rows = model[at]
        if action == 6 && rows.length() < 30 {
          rows.push((1000 + step).to_uint64())
        } else if rows.length() > 0 &&
          (source is Some(_) || c != at || i < rows.length() - 1) {
          ignore(rows.pop())
        }
        a.data.set(model.map(rows => rows.copy()))
        f.frame()
        if source is Some((col, index)) && index >= model[col].length() {
          source = None
          c = 0
          i = 0
          body = model[0].is_empty()
          f.step_key(@engine.vk_home)
        }
        bound()
      } else if action == 8 && source is Some((col, index)) {
        c = col
        i = index
        source = None
        body = false
        f.step_key(@engine.vk_escape)
      } else if (action == 9 || action == 10) && source is None {
        let dest = c + (if action == 9 { -1 } else { 1 })
        ignore(
          f.press(
            if action == 9 {
              @engine.vk_left
            } else {
              @engine.vk_right
            },
            mods=@engine.mod_alt,
          ),
        )
        f.frame()
        if dest >= 0 && dest < n {
          let col = model.remove(c)
          model.insert(dest, col)
          assert_eq(a.column_moves.peek()[shifts], (c, dest))
          shifts += 1
          c = dest
        }
      } else {
        a.accept = action != 11
        f.step_key(
          if action == 12 {
            @engine.vk_space
          } else {
            @engine.vk_return
          },
        )
        if source is Some((col, index)) {
          body = false
          if c != col || i != index {
            let card = model[col].remove(index)
            let m = a.moves.peek()[drops]
            assert_eq((m.card, m.from_column, m.from_index), (card, col, index))
            assert_eq(
              (m.to_column, m.to_index, m.neighbor),
              (c, i, model[c].get(i)),
            )
            drops += 1
            if !a.accept {
              c = col
              i = index
            }
            model[c].insert(i, card)
          }
          source = None
        } else if i < model[c].length() {
          source = Some((c, i))
        }
      }
      assert_eq(a.data.peek(), model)
      assert_eq(a.moves.peek().length(), drops)
      assert_eq(a.column_moves.peek().length(), shifts)
      assert_true(
        f.scene().is_valid(f.focused()),
        msg="seed \{seed} session \{session} step \{step} action \{action}",
      )
      if source is None && !body {
        let id = model[c][i]
        assert_true(
          a.nodes.get(id) is Some(node) && f.is_focused(node),
          msg="seed \{seed} session \{session} step \{step} action \{action} expected \{c}/\{i}",
        )
      }
    }
  }
}

///|
// Split each run at its 25th PRNG state to keep the same 200 sessions on debug Wasm.
test "board sessions 1-25" {
  board_sessions(17, 25)
}

///|
test "board sessions 26-50" {
  board_sessions(5191, 25)
}

///|
test "board sessions 51-75" {
  board_sessions(140, 25)
}

///|
test "board sessions 76-100" {
  board_sessions(24038, 25)
}

///|
test "board sessions 101-125" {
  board_sessions(263, 25)
}

///|
test "board sessions 126-150" {
  board_sessions(22030, 25)
}

///|
test "board sessions 151-175" {
  board_sessions(386, 25)
}

///|
test "board sessions 176-200" {
  board_sessions(8902, 25)
}

///|
test "a stationary pointer at each edge scrolls to a new drop position" {
  let f = fx(w=280, h=196)
  let a = board_app(
    f,
    Array::makei(8, c => Array::makei(16, i => (c * 16 + i).to_uint64())),
    height=196,
  )
  f.driver.set_frame_time_ns(1000000UL)
  f.frame()
  f.driver.push_pointer(46, 50, Down)
  f.driver.push_pointer(279, 100, Move)
  f.frame()
  for n in 1..<55 {
    f.driver.set_frame_time_ns(n.to_uint64() * 30000000UL)
    f.frame()
  }
  f.driver.push_pointer(155, 195, Move)
  for n in 55..<110 {
    f.driver.set_frame_time_ns(n.to_uint64() * 30000000UL)
    f.frame()
  }
  f.driver.push_pointer(155, 195, Up)
  f.frame()
  assert_eq(a.moves.get().length(), 1)
  let m = a.moves.get()[0]
  assert_true(m.to_column > 2 && m.to_index > 4)
  assert_true(f.is_focused(a.nodes[0UL]))
}

///|
test "a pointer can insert after the last card even when the viewport is exactly full" {
  let f = fx(w=280, h=184)
  let a = board_app(f, [[1UL], [2UL, 3UL]], height=184)
  f.frame()
  f.driver.push_pointer(46, 50, Down)
  f.driver.push_pointer(205, 160, Move)
  f.frame()
  f.driver.push_pointer(205, 160, Up)
  f.frame()
  assert_eq(a.data.get()[1], [2UL, 3UL, 1UL])
  assert_true(f.is_focused(a.nodes[1UL]))
}

///|
test "an empty board ignores activation and hostile dimensions" {
  let f = fx()
  let b = f.ui.board(
    f.scope,
    f.root,
    42UL,
    () => [],
    _ => abort("no column"),
    _ => abort("no card"),
    (_, _, _, _, _) => abort("empty"),
    _ => abort("move"),
    viewport_h=0.0 / 0.0,
    column_w_pt=1.0F / 0.0F,
    card_pt=-5,
  )
  f.frame()
  assert_true(f.scene().is_valid(b.id()))
  for
    k in [@engine.vk_tab, @engine.vk_space, @engine.vk_right, @engine.vk_return] {
    f.step_key(k)
  }
  assert_eq(board_status(f), "")
}

///|
test "removing rows clamps a held gap and inserting before the source updates its index" {
  let f = fx()
  let app = board_app(f, [[1UL], [2UL, 3UL], []])
  f.frame()
  for
    k in [
      @engine.vk_tab, @engine.vk_tab, @engine.vk_return, @engine.vk_right, @engine.vk_end,
    ] {
    f.step_key(k)
  }
  app.data.set([[4UL, 1UL], [2UL], []])
  f.frame()
  assert_eq(board_status(f), "Card 1, Doing, position 2 of 2.")
  f.step_key(@engine.vk_return)
  let m = app.moves.peek()[0]
  assert_eq((m.from_index, m.to_index), (1, 1))
  assert_true(f.is_focused(app.nodes[1UL]))
}

///|
test "board accessibility actions move a card without first picking it up" {
  let f = fx()
  let app = board_app(f, [[1UL, 2UL], [3UL], []])
  f.frame()
  let bytes = f.driver.encode_ax_publish_packet_v7(1U).unwrap().bytes
  f.driver.ax_published()
  let rows = ax_view(bytes)
  let card = rows.search_by(n => n.label == "Card 1" && n.role == 2U).unwrap()
  let moves = rows.filter(n => {
    n.parent_idx == card && (n.flags & 0x200000U) != 0U
  })
  assert_eq(moves.map(n => n.label), [
    "To do, position 2 of 2.", "Doing, position 1 of 2.",
  ])
  assert_true(f.driver.push_ax_action_packed(1, moves[1].packed, rev=1U))
  f.frame()
  assert_eq(app.data.peek(), [[2UL], [1UL, 3UL], []])
  assert_true(f.is_focused(app.nodes[1UL]))
}
