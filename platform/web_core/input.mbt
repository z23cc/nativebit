///|
pub fn frame_time(now_ms : Double) -> UInt64 {
  if now_ms > 0.0 && !now_ms.is_inf() {
    (now_ms * 1_000_000.0).to_uint64()
  } else {
    0UL
  }
}

///|
pub fn dpr_or_one(dpr : Float) -> Float {
  if dpr > 0.0 && !dpr.is_inf() {
    dpr
  } else {
    1.0
  }
}

///|
pub fn submit_code(result : @engine.SubmitResult?) -> Int32 {
  match result {
    Some(Accepted) => 0
    Some(NeedFull) => 2
    Some(NeedReshape) => 3
    Some(UnsupportedFeature) => 4
    Some(NeedIconRefresh) => 5
    Some(Retry) | None => 1
  }
}

///|
pub fn key_selector(vk : UInt32, mods : UInt32) -> UInt32 {
  let shift = (mods & @engine.mod_shift) != 0U
  let ctrl = (mods & @engine.mod_ctrl) != 0U
  let alt = (mods & @engine.mod_alt) != 0U
  let meta = (mods & @engine.mod_meta) != 0U
  let word = ctrl || alt
  if vk == @engine.vk_left {
    if meta {
      if shift {
        @engine.sel_move_to_beginning_of_line_and_modify_selection
      } else {
        @engine.sel_move_to_beginning_of_line
      }
    } else if shift {
      @engine.sel_move_left_and_modify_selection
    } else if word {
      @engine.sel_move_word_left
    } else {
      @engine.sel_move_left
    }
  } else if vk == @engine.vk_right {
    if meta {
      if shift {
        @engine.sel_move_to_end_of_line_and_modify_selection
      } else {
        @engine.sel_move_to_end_of_line
      }
    } else if shift {
      @engine.sel_move_right_and_modify_selection
    } else if word {
      @engine.sel_move_word_right
    } else {
      @engine.sel_move_right
    }
  } else if vk == @engine.vk_up {
    if shift {
      @engine.sel_move_up_and_modify_selection
    } else {
      @engine.sel_move_up
    }
  } else if vk == @engine.vk_down {
    if shift {
      @engine.sel_move_down_and_modify_selection
    } else {
      @engine.sel_move_down
    }
  } else if vk == @engine.vk_home {
    if shift {
      @engine.sel_move_to_beginning_of_line_and_modify_selection
    } else {
      @engine.sel_move_to_beginning_of_line
    }
  } else if vk == @engine.vk_end {
    if shift {
      @engine.sel_move_to_end_of_line_and_modify_selection
    } else {
      @engine.sel_move_to_end_of_line
    }
  } else if vk == @engine.vk_backspace {
    if meta {
      @engine.sel_delete_to_beginning_of_line
    } else if word {
      @engine.sel_delete_word_backward
    } else {
      @engine.sel_delete_backward
    }
  } else if vk == @engine.vk_forward_delete {
    if word {
      @engine.sel_delete_word_forward
    } else {
      @engine.sel_delete_forward
    }
  } else if (vk == @engine.vk_return || vk == @engine.vk_keypad_enter) &&
    !ctrl &&
    !meta {
    @engine.sel_insert_newline
  } else if vk == @engine.vk_tab && !ctrl && !meta {
    if shift {
      @engine.sel_insert_backtab
    } else {
      @engine.sel_insert_tab
    }
  } else if vk == @engine.vk_escape {
    @engine.sel_cancel_operation
  } else {
    0U
  }
}
