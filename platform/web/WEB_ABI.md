# NativeBit Web Production Host ABI (`platform/web/WEB_ABI.md`)

Frozen Wasm-GC ↔ JS contract for `platform/web`, `examples/web_workbench` and generated `web/` entries (`docs/phase4-spec.md` §4.1 & `docs/probes/p40c-web-probe-report.md`).
Both `platform/web` and `examples/web_workbench` compile with `supported_targets = "wasm-gc"` and `link: { "wasm-gc": { "use-js-builtin-string": true } }`.
JS compiles the module with:
```js
WebAssembly.compile(bytes, { builtins: ["js-string"], importedStringConstants: "_" })
```

## 1. Bulk Binary Packing over JS String Builtins (UTF-16 Code Units)

Any byte buffer of length `byte_len` crosses the Wasm ↔ JS boundary as `(packed_str: String, byte_len: Int32)` where code unit `i` packs little-endian bytes `(b[2*i] | (b[2*i+1] << 8))` (trailing odd byte has high byte `0`).
- Wasm → JS: `pack_bytes_u16(FixedArray[Byte]) -> String` using `%string.unsafe_from_uint16_fixedarray`.
- JS → Wasm (for packed line metrics): JS builds a string with `String.fromCharCode(...)` of `Uint16Array` view over `ArrayBuffer`; Wasm reads `s.code_unit_at(i)`.

## 2. JS Host Imports (`module = "host"`)

### 2.1 Synchronous `TextLayoutPort` (Canvas2D)
- `host.shape_paragraph(text: String, font_size_pt: Float, max_w_pt: Float, font_epoch: UInt32) -> UInt32`
  Shapes full paragraph synchronously with currently ready font (hard `\n` breaks + soft wrap when `max_w_pt > 0`). Returns monotonic non-zero `shape_id`. Live `shape_id` is strictly immutable once created.
- `host.shape_read_metrics_u16(shape_id: UInt32) -> String`
  Returns packed little-endian binary record as UTF-16 string:
  - Bytes `0..4`: `f32 para_width_pt`
  - Bytes `4..8`: `f32 para_height_pt`
  - Bytes `8..12`: `i32 line_count`
  - Followed by `line_count` records of 44 bytes each:
    `[i32 utf16_start, i32 utf16_len, f32 width_pt, f32 ascent_pt, f32 descent_pt, f32 leading_pt, f32 baseline_y_pt, f32 ink_left_pt, f32 ink_top_pt, f32 ink_right_pt, f32 ink_bottom_pt]`.
- `host.shape_caret_x(shape_id: UInt32, line_idx: Int32, abs_utf16: Int32) -> Float` (returns `NaN` on invalid id/line).
- `host.shape_utf16_for_x(shape_id: UInt32, line_idx: Int32, x_pt: Float) -> Int32` (returns `-1` on invalid).
- `host.shape_glyph_utf16_for_x(shape_id: UInt32, line_idx: Int32, x_pt: Float) -> Int32` (returns `-1` on invalid / outside ink).
- `host.release_shape(shape_id: UInt32, expected_epoch: UInt32) -> Unit` (JS keeps shapes referenced by last `Accepted` frame alive until replaced).

### 2.2 `IconPort` (`RawR8`) & `SurfacePort` (External Canvas Lookup)
- `host.register_r8_icon(width_px: Int32, height_px: Int32, packed_alpha_u16: String, alpha_len: Int32, icon_epoch: UInt32) -> UInt32`
  Uploads straight R8 alpha mask to Canvas2D R8 icon atlas; returns non-zero `icon_id`.
- `host.release_icon(icon_id: UInt32, expected_epoch: UInt32) -> Unit`
- `host.surface_is_alive(surface_id: UInt32, surface_gen: UInt32) -> Int32` (`1` if registered external canvas alive, else `0`).
- `host.surface_size_w(surface_id: UInt32, surface_gen: UInt32) -> Int32`
- `host.surface_size_h(surface_id: UInt32, surface_gen: UInt32) -> Int32`
- `host.surface_revision(surface_id: UInt32, surface_gen: UInt32) -> UInt32` (monotonic 32-bit revision; Wasm widens to `UInt64`).

### 2.3 Frame Submit & Outbound Host Ports
- `host.submit_frame_ext(nbfp_u16: String, nbfp_len: Int32, nbex_u16: String, nbex_len: Int32) -> Int32`
  Returns `NB_SUBMIT_*` (`0=Accepted`, `1=Retry`, `2=NeedFull`, `3=NeedReshape`, `4=UnsupportedFeature`, `5=NeedIconRefresh`).
  JS renders NBFP v1 + NBEX v1 on Canvas2D (if `Retry` is returned, JS MUST NOT commit candidate geometry/ARIA/IME bounds).
- `host.sync_ime_model(active: Int32, session_id: UInt32, confirmed_seq: Int32, text: String, sel_start: Int32, sel_len: Int32, marked_start: Int32, marked_len: Int32) -> Unit`
- `host.sync_ime_geometry(session_id: UInt32, caret_utf16: Int32, x_pt: Float, y_pt: Float, w_pt: Float, h_pt: Float, visible: Int32) -> Unit`
- `host.discard_ime(session_id: UInt32) -> Unit`
- `host.set_cursor(cursor_kind: Int32) -> Unit`
- `host.clipboard_write(text: String) -> Unit` (async fire-and-forget `navigator.clipboard.writeText`; `NB_SHELLCAP_SYNC_CLIPBOARD == 0`).
- `host.publish_ax_snapshot(nbax_u16: String, nbax_len: Int32) -> Unit` (materializes/updates lightweight sibling ARIA mirror on `Accepted`; see §4).
- `host.ax_stage_value(rev: UInt32, packed_id_lo: UInt32, packed_id_hi: UInt32, value: String) -> Unit` (stages >64KB external value string before `publish_ax_snapshot`).

## 3. Wasm Exports

Every Web entry package (a `wasm-gc` `foreign_library`) owns one `@web.WebDriver[State, Msg]` and forwards these exports to it. `#export_name` is only accepted in the entry package, so each entry declares the one-line wrappers itself. The `nb_wb_` prefix is kept from the workbench ABI.
All entries export `nb_wb_protocol_version`, `nb_wb_init`, `nb_wb_step`, `nb_wb_needs_frame`, `nb_wb_dispose`, `nb_wb_push_*`, `nb_wb_font_ready` and `nb_wb_debug_stat` (kinds `0–5` and `9–15`).
Workbench only: the two demo surface arguments of `nb_wb_init`, `nb_wb_surface_dirty`, `nb_wb_debug_stat` kinds `6–8`, `nb_wb_debug_last_clipboard` and `nb_wb_run_script`. See `templates/counter/web/main.mbt.in` for a minimal entry.

JS loads an entry with `startApp(canvas, mirror, wasmURL, { forceTextarea, initArgs, setup, debugGlobal })` from `js/nb_web_host.mjs`. It resolves after the first `Accepted` frame with a frozen handle (`exports`, `disposed`, `stat`, `rafCount`, `pendingFrame`, `acceptedFrames`, `copyCount`, `axActionCount`, `p95`, `pixel`, `dispose`).
`dispose()` is idempotent. It cancels the pending rAF, the ResizeObserver, the DPR media query and the font listener, calls `nb_wb_dispose`, disposes input and the ARIA mirror, and removes `debugGlobal`. After disposal, late input such as an asynchronous paste is dropped. A failed start disposes before it rejects.

- `nb_wb_protocol_version(idx: Int32) -> Int32` (`idx` `0..5` -> `[NBFP, NBEX, event ring, dispatch ledger, NBAX, wire ABI]`; others `0`).
  Legacy entries forward `@web.protocol_version(idx)` (all `1`). An entry built with `WebDriver::new(nbax_v2=true)` forwards `driver.protocol_version(idx)`, which reports `2` at index `4` only. The same flag selects NBAX v2 packets. JS rejects any other value before `nb_wb_init`.
- `nb_wb_init(vw_pt: Float, vh_pt: Float, dpr: Float, primary_mod: Int32, shell_caps: Int32, ...) -> Int32`
  Creates the entry's `Runtime` (`set_host_caps(NB_CAP_ALL)`, `set_shell_caps(shell_caps)`, `set_primary_mod(primary_mod)`), disposes any previous session, renders the first frame synchronously via `host.submit_frame_ext`, and returns `NB_SUBMIT_*` (`-1` if reentered). JS sets `NB_SHELLCAP_NBAX_V2` (`1 << 11`) in `shell_caps` only when index `4` reported `2`. A v2 driver returns `4` (`UnsupportedFeature`) without creating a `Runtime` when the bit is missing. A v1 driver whose first accepted view uses roles `11..14` (`Runtime::requires_nbax_v2()`) publishes no NBAX and also returns `4`. The workbench appends `demo_surface_id: Int32, demo_surface_gen: Int32` and builds `WorkbenchState`.
- `nb_wb_dispose() -> Int32`
  Releases the session's shapes and icons through the host and drops queued input. Repeated calls return `0`. A call made during a step returns `-1`.
- `nb_wb_step(now_ms: Double, vw_pt: Float, vh_pt: Float, dpr: Float) -> Int32`
  Drains queued input, IME, AX and paste events, updates scrolling and springs, then calls `frame_with_host_ext`. After an accepted frame the driver publishes NBAX at the negotiated version. The return value is `0` when idle and `1` to request another animation frame. A reentrant call returns `-1`. If a v1 driver's accepted view requires v2, the driver withholds the packet and returns `-2`. The JS host disposes the session and throws an error.
- `nb_wb_needs_frame() -> Int32` (`0` or `1`).
- `nb_wb_push_pointer(x_pt: Float, y_pt: Float, phase: Int32, btn: Int32, mods: Int32, seq_id: Int32) -> Unit`
  (`phase`: `0=Down, 1=Move, 2=Up, 3=Cancel`; `btn`: `0=Primary, 1=Aux, 2=Secondary`).
- `nb_wb_push_scroll(x_pt: Float, y_pt: Float, dx_pt: Float, dy_pt: Float, precise: Int32, scroll_phase: Int32, momentum_phase: Int32, mods: Int32) -> Unit`
  (`phase`: `0=None, 1=MayBegin, 2=Began, 3=Changed, 4=Ended, 5=Cancelled`).
- `nb_wb_push_key(vk: Int32, mods: Int32, phase: Int32, composing: Int32, unmod_text: String, insert_text: String) -> Unit`
  (`vk`: NB Virtual Key Table v1 `NB_VK_*`; `phase`: `0=Down, 1=Up, 2=Repeat`).
- `nb_wb_push_ime_marked(text: String, sel_start: Int32, sel_len: Int32, clause_start: Int32, clause_len: Int32, clause_style: Int32) -> Unit`
  Enqueues synthetic IME `Key` (`NB_KEY_CODE_SYNTHETIC_IME`, `SetMarkedText`).
- `nb_wb_push_ime_commit(text: String) -> Unit`
  Enqueues synthetic IME `Key` (`InsertText` + clears active composition).
- `nb_wb_push_ime_unmark() -> Unit`
  Enqueues synthetic IME `Key` (`UnmarkText`).
- `nb_wb_push_paste(text: String) -> Unit`
  JS checks the session when an asynchronous clipboard read resolves. Wasm captures the current IME session when it queues a paste, marked text, commit, or unmark. If an earlier event in the same frame transfers focus, the runtime discards stale input before editing the new field.
- `nb_wb_push_ax_action(action_kind: Int32, ax_rev: Int32, packed_id_lo: Int32, packed_id_hi: Int32, value_text: String) -> Unit`
  (`action_kind`: `1=Press, 2=SetFocus, 3=SetValue`).
- `nb_wb_font_ready() -> Unit`
  The JS host waits for `document.fonts.ready` after each `loading` event and reports newly loaded faces once per batch. A pending `font_epoch` change waits for the next non-reentrant `nb_wb_step` after `UnmarkText` if composition is active.
- `nb_wb_surface_dirty() -> Unit`
  Notifies Wasm that an external canvas surface updated its revision.
- `nb_wb_debug_stat(kind: Int32) -> Int32`
  Inspection counters for E2E & telemetry:
  `0=accepted_frames, 1=font_epoch, 2=discard_ime_count, 3=ax_rev, 4=ax_node_count, 5=active_ime_marked(0/1), 6=dark_theme(0/1), 7=palette_open(0/1), 8=vl_scroll_y_x10, 9=last_nbfp_bytes, 10=last_nbex_bytes, 11=last_nbax_bytes, 12=ime_session_id, 13=shell_caps, 14=primary_mod, 15=nbax_v2_required(0/1)` (set while a v1 driver withholds NBAX because the accepted view uses roles `11..14`).
- `nb_wb_debug_last_clipboard() -> String` (returns last text passed to `clipboard_write` for E2E assertions).
- `nb_wb_run_script(name: String) -> String` (placeholder in the browser production bundle so headless SVG/audit script harnesses do not inflate cold download; all 13 `--script` gates run via `examples/workbench_app` / desktop hosts).

## 4. NBAX Versions and ARIA Mirror

JS rejects packets that do not match the version negotiated at startup. NBFP and NBEX stay at version `1`. Both NBAX versions use the same record layout and sizes.

- v1 accepts roles `1..10` with a node flag mask of `0x3f`.
- v2 accepts roles `1..14` with a node flag mask of `0x27f`. Only roles `11`, `13` and `14` can set `CHECKED` (`0x40`). Only enabled nodes with roles `11..14` can set `FOCUSABLE` (`0x200`), independently of `PRESS`. Bits 7 and 8 remain reserved.

| Role | ARIA role | `aria-checked` |
| --- | --- | --- |
| 11 CheckBox | `checkbox` | `true`/`false` from `CHECKED` |
| 12 RadioGroup | `radiogroup` | — |
| 13 RadioButton | `radio` | `true`/`false` from `CHECKED` |
| 14 Switch | `switch` | `true`/`false` from `CHECKED` |

`aria-checked` is removed when a reused element changes to a non-checkable role. Clicking an enabled node with `PRESS` sends a `Press` action. Disabled nodes send nothing. A v1 driver withholds packets using roles `11..14` and reports the error through `nb_wb_init` or `nb_wb_step` as described in §3.
