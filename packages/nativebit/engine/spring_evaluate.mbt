///|
fn apply_paint_prop_value(
  base : PaintProps,
  prop : SpringProp,
  scalar_val : Double,
  color_val : @nb.Color,
  is_terminal : Bool,
) -> PaintProps {
  let f = Float::from_double(scalar_val)
  match prop {
    Bg =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        bg: color_val,
      }
    BorderColor =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        border_color: color_val,
      }
    TextColor =>
      {
        ..base,
        has_text_color: if is_terminal {
          base.has_text_color
        } else {
          true
        },
        text_color: color_val,
      }
    OutlineColor => { ..base, outline_color: color_val, }
    ShadowColor =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_color: color_val,
      }
    Opacity =>
      {
        ..base,
        opacity: Float::from_double(clamp_double(scalar_val, 0.0, 1.0)),
      }
    ShadowBlur =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_blur_pt: max_f(0.0, f),
      }
    ShadowOffsetX =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_offset_x_pt: f,
      }
    ShadowOffsetY =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_offset_y_pt: f,
      }
    OutlineWidth => { ..base, outline_width_pt: max_f(0.0, f), }
    OutlineOffset => { ..base, outline_offset_pt: f, }
    _ => base
  }
}

///|
fn apply_xform_prop_value(
  base : TransformStyle,
  prop : SpringProp,
  scalar_val : Double,
) -> TransformStyle {
  match prop {
    TranslateX => { ..base, translate_x_pt: Float::from_double(scalar_val), }
    TranslateY => { ..base, translate_y_pt: Float::from_double(scalar_val), }
    ScaleX =>
      {
        ..base,
        scale_x: Float::from_double(sanitize_local_scale_d(scalar_val)),
      }
    ScaleY =>
      {
        ..base,
        scale_y: Float::from_double(sanitize_local_scale_d(scalar_val)),
      }
    Rotate => { ..base, rotate: Float::from_double(scalar_val), }
    Skew => { ..base, skew: sanitize_skew_f(Float::from_double(scalar_val)), }
    _ => base
  }
}

///|
/// Evaluate all active springs and build sparse candidate paint & local-transform overrides
/// for the current frame at `now_ns` (step 4 of §5.1).
/// Marks `dirty_paint` whenever any `Running` or `TerminalAwaitingAccept` channel exists.
pub fn Scene::evaluate_springs_and_xforms(
  self : Scene,
  now_ns : UInt64,
) -> Bool {
  let st = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(s) => s
        None => return false
      }
    None => return false
  }
  st.candidate_paints.clear()
  st.candidate_local_xforms.clear()
  st.submitted_terminal_keys.clear()

  // 1. Populate static / state-delta non-identity transforms first (supports `.translate` without `.spring`).
  for pk, _ in st.base_xforms {
    let id = unpack_stable_id(pk)
    if self.is_valid(id) {
      let xf = self.effective_logical_xform(st, id.idx, pk)
      if !xf.is_identity() {
        st.candidate_local_xforms[pk] = xf
      }
    }
  }
  for pk, _ in st.xform_deltas {
    if !st.base_xforms.contains(pk) {
      let id = unpack_stable_id(pk)
      if self.is_valid(id) {
        let xf = self.effective_logical_xform(st, id.idx, pk)
        if !xf.is_identity() {
          st.candidate_local_xforms[pk] = xf
        }
      }
    }
  }

  // 2. Evaluate all Running and TerminalAwaitingAccept channels.
  let has_channels = !st.channels.is_empty()
  for ch in st.channels {
    if !self.is_valid(ch.id) {
      continue
    }
    let pk = pack_stable_id(ch.id)
    let tag = spring_prop_tag(ch.prop)
    let dt_ns = if now_ns >= ch.t0_ns { now_ns - ch.t0_ns } else { 0UL }
    let hard_timeout = dt_ns >= 30_000_000_000UL

    let mut is_terminal = ch.phase is TerminalAwaitingAccept
    if !is_terminal {
      if hard_timeout {
        ch.phase = TerminalAwaitingAccept
        is_terminal = true
        let comps = if ch.is_color { 4 } else { 1 }
        for j = 0; j < comps; j = j + 1 {
          ch.buf[12 + j] = ch.buf[8 + j]
          ch.buf[16 + j] = 0.0
        }
      } else {
        sample_channel_raw(ch, now_ns)
        if channel_within_eps(ch) {
          ch.phase = TerminalAwaitingAccept
          is_terminal = true
          let comps = if ch.is_color { 4 } else { 1 }
          for j = 0; j < comps; j = j + 1 {
            ch.buf[12 + j] = ch.buf[8 + j]
            ch.buf[16 + j] = 0.0
          }
        }
      }
    } else {
      sample_channel_raw(ch, now_ns)
    }

    if is_terminal {
      st.submitted_terminal_keys.push((pk, tag))
    }

    if spring_prop_is_transform(ch.prop) {
      let cur_xf = match st.candidate_local_xforms.get(pk) {
        Some(xf) => xf
        None => self.effective_logical_xform(st, ch.id.idx, pk)
      }
      let val = if is_terminal { ch.buf[8] } else { ch.buf[12] }
      // Always retain interim transform (even if temporarily identity) so subsequent channels
      // on the same node accumulate onto it instead of reloading the logical target!
      st.candidate_local_xforms[pk] = apply_xform_prop_value(
        cur_xf,
        ch.prop,
        val,
      )
    } else {
      let cur_p = match st.candidate_paints.get(pk) {
        Some(p) => p
        None => self.resolved_paints[ch.id.idx]
      }
      let out_c = if ch.is_color {
        if is_terminal {
          ch.target_color
        } else if dt_ns == 0UL {
          ch.initial_color
        } else {
          linear_premul_to_color(ch.buf[12], ch.buf[13], ch.buf[14], ch.buf[15])
        }
      } else {
        @nb.Color::transparent()
      }
      let out_s = if is_terminal { ch.buf[8] } else { ch.buf[12] }
      let next_p = apply_paint_prop_value(
        cur_p,
        ch.prop,
        out_s,
        out_c,
        is_terminal,
      )
      st.candidate_paints[pk] = next_p
      // ADR-3: the only writer of an animated paint, which `candidate_paint_for` hands the
      // ext and presented encoders instead of `resolved_paints`, so a shadow or outline
      // growing mid-spring has to widen the cull reach here as well.
      self.grow_cull_reach(paint_reach_pt(next_p))
    }
  }

  // Prune any nodes whose final accumulated candidate transform settled to exact identity.
  let ident_pks : Array[UInt64] = []
  for pk, xf in st.candidate_local_xforms {
    if xf.is_identity() {
      ident_pks.push(pk)
    }
  }
  for pk in ident_pks {
    st.candidate_local_xforms.remove(pk)
  }

  if has_channels {
    self.mark_dirty(dirty_paint)
  }
  has_channels
}
