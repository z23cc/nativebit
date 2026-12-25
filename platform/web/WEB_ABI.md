# NativeBit Web Production Host ABI (`platform/web/WEB_ABI.md`)

This document covers the Wasm-GC ↔ JS contract for `platform/web_signal`, `apps/web_workbench` and generated `web/` entries. See the [platform specification](../../docs/phase4-spec.md), [bridge measurements](../../docs/probes/p40c-web-probe-report.md) and [deployment instructions](../../docs/package-app.md#deployment-contents).

The [Signal driver](../../packages/nativebit/platform/web_signal/signal_driver.mbt) uses [web_core](../../packages/nativebit/platform/web_core/) for browser ports, packing and input translation. The JS host remains in [platform/web/js](js/).

| Generated entry | NBAX | Copy command completion | Additional entry requirements |
|---|---:|---|---|
| Counter | v7 | — | Shared host |
| Gallery | v7 | — | Shared host |
| Logviewer | v7 | `nb_wb_finish_copy` | Command bindings |
| Explorer | v7 | `nb_wb_finish_copy` | Command bindings and [template exports](#5-explorer-template) |

The Web packages and `apps/web_workbench` compile with `supported_targets = "wasm-gc"` and `link: { "wasm-gc": { "use-js-builtin-string": true } }`.
JS compiles the module with:
```js
WebAssembly.compile(bytes, { builtins: ["js-string"], importedStringConstants: "_" })
```

Use [`SignalWebEntry::post`](../../packages/nativebit/platform/web_signal/post.mbt) for asynchronous JS callbacks. Wake the host when it returns `1`. The callback runs in input order and only for the session that accepted it.



## 1. Bulk Binary Packing over JS String Builtins (UTF-16 Code Units)

Any byte buffer of length `byte_len` crosses the Wasm ↔ JS boundary as `(packed_str: String, byte_len: Int32)` where code unit `i` packs little-endian bytes `(b[2*i] | (b[2*i+1] << 8))` (trailing odd byte has high byte `0`).
- Wasm → JS: `pack_bytes_u16(FixedArray[Byte]) -> String` using `%string.unsafe_from_uint16_fixedarray`.
- JS → Wasm (for packed line metrics): JS builds a string with `String.fromCharCode(...)` of `Uint16Array` view over `ArrayBuffer`; Wasm reads `s.code_unit_at(i)`.

## 2. JS Host Imports (`module = "host"`)

### 2.1 Synchronous `TextLayoutPort` (Canvas2D)
- `host.shape_paragraph(text: String, font_size_pt: Float, max_w_pt: Float, font_epoch: UInt32) -> UInt32`
  Shapes full paragraph synchronously with currently ready font (hard `\n` breaks + soft wrap). A negative `max_w_pt` never wraps, and `0` is the narrowest box, with one grapheme on each line. Returns monotonic non-zero `shape_id`. Live `shape_id` is strictly immutable once created.
- `host.shape_styled(text: String, font_size_pt: Float, max_w_pt: Float, font_epoch: UInt32, style_u16: String, reuse_shape: UInt32) -> UInt32`
  Shapes a paragraph with a format or runs. Its shape IDs, metrics and hit testing are those of `shape_paragraph`. `style_u16` packs little-endian `u32` words, two code units each:
  - Word `0`: bits `0..1` weight (`0` regular, `1` medium, `2` semibold, `3` bold), bit `2` italic, bit `3` monospace, bit `4` no wrapping, bit `5` ellipsis.
  - Word `1`: the most visual lines to keep, `0` for all.
  - Then five words per run: `start`, `end`, the face (bits `0..3` as above, bit `4` when the run has a color, bit `5` when it is an inline box), an `f32` font size factor, and the color as the packed RGBA of the DrawShape tint. Runs are sorted and disjoint, in paragraph-relative UTF-16 units with exclusive ends.

  When bit `6` of word `0` is set, the header and each run end in one additional `f32` word. These are the paragraph letter spacing and the resolved, scaled run spacing in points. A nonzero spacing splits that run into graphemes and adds the spacing to each advance, including the final one.

  An inline box is one letter that stands for a box in the line. The host draws nothing for it and makes it exactly as wide as its spacing word, whatever the letter's own width. A spacing word that is no finite number counts as `0`, and without bit `6` of word `0` there is no box. Lines break around it as around a letter, and the whole box counts as its glyph in hit tests. A `…` right after it takes the font, spacing and color of the paragraph.

  A nonzero `reuse_shape` names a live shape that differs in run colors alone. The host returns a new ID that shares its lines, and Wasm releases the old ID itself. Alignment, line height, backgrounds and lines through or under the text stay in Wasm.
  Unspaced runs of one face are drawn in one call, so shaping and color glyphs survive a color change. Each grapheme takes the face and color at its starting offset, with the DrawShape tint filling gaps. A line with runs of several sizes sits on the baseline of its largest ascent.
  A line that hides text because of the line limit, or because it does not fit without wrapping, is cut when bit `5` is set. It keeps the longest start that fits `max_w_pt` together with a `…` in the font of its last grapheme, minus the blanks before the `…`, which goes at the reading end of the line. When not even one grapheme fits beside a `…`, the line keeps what fits without one, and at least one grapheme. Its `utf16_len` counts the visible text and its `width_pt` includes the `…`.
  Positions come from Canvas prefix advances, so a caret inside a ligature, and on long monospace lines a color edge, is approximate. The frame format stays NBFP v1.
- `host.shape_line_spans_u16(shape_id: UInt32, line_idx: Int32, start: Int32, end: Int32) -> String`
  The visual stretches of `[start, end)` on a line, as packed `f32` pairs `left, right` from the start of the line, sorted left to right. Empty for an unknown shape or line. Mixed-direction text has several.
  Canvas does not report the order it draws text in. Every paragraph with right-to-left letters is therefore split by direction in JS, following the levels of UAX #9 for letters, numbers and their signs. Two cases differ from the native hosts, and their spans and carets are approximate: a paragraph that contains Unicode bidi control characters keeps its base direction as one stretch, and Arabic-Indic digits next to European ones form one number.
- `host.shape_read_metrics_u16(shape_id: UInt32) -> String`
  Returns packed little-endian binary record as UTF-16 string:
  - Bytes `0..4`: `f32 para_width_pt`
  - Bytes `4..8`: `f32 para_height_pt`
  - Bytes `8..12`: `i32 line_count`
  - Followed by `line_count` records of 48 bytes each:
    `[i32 utf16_start, i32 utf16_len, f32 width_pt, f32 ascent_pt, f32 descent_pt, f32 leading_pt, f32 baseline_y_pt, f32 ink_left_pt, f32 ink_top_pt, f32 ink_right_pt, f32 ink_bottom_pt, i32 cut]`. `cut` is `0` for a whole line, `1` when the line hides text without a `…`, and `2` when a `…` stands for the hidden text.
- `host.shape_caret_x(shape_id: UInt32, line_idx: Int32, abs_utf16: Int32) -> Float` (returns `NaN` on invalid id/line).
- `host.shape_utf16_for_x(shape_id: UInt32, line_idx: Int32, x_pt: Float) -> Int32` (the offset whose `shape_caret_x` is nearest; returns `-1` on invalid).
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

Entries made with `SignalWebEntry::with_surfaces` or `SignalWebExtEntry::with_surfaces` also create canvases of their own ([`WebPixelPort`](../../packages/nativebit/platform/web_core/pixel_port.mbt)). Other entries link none of these imports.

- `host.surface_device() -> UInt32` returns the generation new surfaces get. It moves when the output canvas is restored after a lost context, and every surface the app created is dropped then.
- `host.surface_create(width_px: Int32, height_px: Int32) -> UInt32` returns the ID of a transparent canvas of the current generation. IDs start at `0x80000000`; a page numbers its own `registerSurface` calls below that. `0` means the browser gave the canvas no 2D context. A canvas that loses only its own context is dropped when it is restored, and the page requests a frame.
- `host.surface_resize(surface_id: UInt32, surface_gen: UInt32, width_px: Int32, height_px: Int32) -> Int32` keeps the ID and drops the pixels.
- `host.surface_upload(surface_id: UInt32, surface_gen: UInt32, x: Int32, y: Int32, w: Int32, h: Int32, packed_bgra_u16: String) -> Int32`
  Replaces a rectangle with `w * h` premultiplied BGRA8 pixels, packed without row padding. JS converts them to straight RGBA for `putImageData`. The caller has checked the rectangle.
- `host.surface_release(surface_id: UInt32, surface_gen: UInt32) -> Unit`
- `host.device_scale() -> Double` reads `devicePixelRatio`, and `host.reduced_motion() -> Int32` whether `prefers-reduced-motion` asks for less. `host.reduced_transparency() -> Int32` says the same of `prefers-reduced-transparency`, and `0` where the browser does not know that query. The host asks for a frame when the first changes, and when the second does and the app has asked for it since the last change, as it does before every frame with a blur.
- `host.wake_after(ms: Int32) -> Unit` asks for a frame after `ms` milliseconds. Of several requests the earliest one counts, and disposing the host cancels it.
- `host.frame_cost() -> Double` is how many milliseconds the page lately took to draw a frame, averaged over about five. A canvas that moves by itself redraws less often when that is long.

An `NB_EXT_SURFACE_QUAD` with fit `2` in the low byte of `p3` repeats the surface from the top left of the box, one of its pixels for one of the output. It needs capability bit `32` (`host_cap_surface_tile`, `NB_CAP_SURFACE_TILE`) next to `4`. A host without the bit is sent the background alone.

A write to a surface the app created repaints the boxes that show it. A frame that shows a surface the page registered is repainted whole, because the page may draw on that at any time.

`surface_resize` and `surface_upload` return `1` and move the revision, or return `0` when nothing was written. They and `surface_release` ignore surfaces the page registered.

### 2.3 Frame Submit & Outbound Host Ports

- `host.monotonic_ms() -> Double` timestamps scroll events in Signal entries and lets Explorer budget work within a frame. The host reads `performance.now()` on every call. Ship the JavaScript host with its matching Wasm.
- `host.submit_frame_ext(nbfp_u16: String, nbfp_len: Int32, nbex_u16: String, nbex_len: Int32) -> Int32`
  Returns `NB_SUBMIT_*` (`0=Accepted`, `1=Retry`, `2=NeedFull`, `3=NeedReshape`, `4=UnsupportedFeature`, `5=NeedIconRefresh`).
  JS renders NBFP v1 + NBEX v1 on Canvas2D (if `Retry` is returned, JS MUST NOT commit candidate geometry/ARIA/IME bounds). A DrawShape's zoom multiplies the frame's scale for its text. The font keeps its size in points and the canvas scales the glyphs, so text is as wide at every scale as the shaper measured it.
- `host.sync_ime_model(active: Int32, session_id: UInt32, confirmed_seq: Int32, text: String, sel_start: Int32, sel_len: Int32, id_lo: Int32, id_hi: Int32) -> Unit`
  Describes the text field with the focus. The packed ID is its node in the NBAX packets, `0, 0` for no field. `active` is `0` with a nonzero session for a field that takes no text from the browser, a secret or a read-only one.
- `host.sync_ime_geometry(session_id: UInt32, caret_utf16: Int32, x_pt: Float, y_pt: Float, w_pt: Float, h_pt: Float, visible: Int32) -> Unit`
- `host.discard_ime(session_id: UInt32) -> Unit`
- `host.set_cursor(cursor_kind: Int32) -> Unit`
  Sets the CSS cursor by `CursorKind::code`: `0` default, `1` text, `2` pointer, `3` crosshair, `4` grab, `5` grabbing, `6` ew-resize, `7` ns-resize, `8` nwse-resize, `9` nesw-resize, `10` col-resize, `11` row-resize, `12` not-allowed, `13` copy, `14` alias, `15` context-menu. Any other number is the default.
- `host.clipboard_write(text: String, html: String) -> Unit` (fire-and-forget; `NB_SHELLCAP_SYNC_CLIPBOARD == 0`). Without `html` (`""`) it is `navigator.clipboard.writeText`. With it the host fills the data of a `copy` event that it asks for with `document.execCommand("copy")`, because a browser rewrites the HTML of a `ClipboardItem`. When no such event comes, only the text is written.
- `host.command_copy(id_lo: Int32, id_hi: Int32, text: String, generation: Int32) -> Int32`
  Copies the text of an app `Copy` command `id` (UInt64 split into two 32-bit halves). Signal entries call it for `FrameWork` copy commands. The JS host always provides it, so entries that do not import it keep working. It returns `-1` while `navigator.clipboard.writeText` is pending and later calls `nb_wb_finish_copy(id_lo, id_hi, result, generation)` exactly once. Then it requests a frame. A fulfilled write reports `0` (Done), a `NotAllowedError` reports `1` (Denied) and any other failure reports `2` (Unavailable). It returns `2` immediately when `writeText` or the `nb_wb_finish_copy` export is missing or the session is disposed, and `1` or `2` when `writeText` throws synchronously. After disposal a late result is dropped, so a remounted instance never receives it. Edit-shortcut copies keep using `clipboard_write`.
- `host.publish_ax_snapshot(nbax_u16: String, nbax_len: Int32) -> Unit` (materializes/updates lightweight sibling ARIA mirror on `Accepted`; see §4).
- `host.ax_stage_value(rev: UInt32, packed_id_lo: UInt32, packed_id_hi: UInt32, value: String) -> Unit` (stages >64KB external value string before `publish_ax_snapshot`).

## 3. Wasm Exports

Each Web entry is a `wasm-gc` foreign library. It declares its own `#export_name` wrappers and keeps the workbench ABI's `nb_wb_` prefix. All entries export `nb_wb_protocol_version`, `nb_wb_init`, `nb_wb_step`, `nb_wb_needs_frame`, `nb_wb_dispose`, `nb_wb_push_*`, `nb_wb_font_ready` and `nb_wb_debug_stat`.

Only the workbench uses the two demo surface arguments of `nb_wb_init`, `nb_wb_surface_dirty`, debug kinds `6–8`, `nb_wb_debug_last_clipboard` and `nb_wb_run_script`.

A Signal entry owns one `@web_signal.SignalWebEntry[A]`. Its `nb_wb_input_settled() -> Int32` export identifies the entry and returns `1` unless a `Retry` holds a frame in flight. It reports NBAX `7` at index `4`. If the shell lacks the NBAX v7 capability, `nb_wb_init` returns `4` without disturbing the active session. The key handler `nb_wb_push_key` returns the tier that took the key. Signal reports debug kinds `0–3`, `5`, `11`, `12` and `18–23`. See `templates/counter/web/main.mbt.in`.

Signal apps that request a copy export `nb_wb_finish_copy`. The Signal Log viewer starts the write during the input event and forwards the result to `driver.finish_copy(...)`. It puts the session in `id_hi` so replies from an earlier session are ignored.

JS loads an entry with `startApp(canvas, mirror, wasmURL, { forceTextarea, initArgs, setup, debugGlobal })` from `js/nb_web_host.mjs`. It resolves after the first `Accepted` frame with a frozen handle (`exports`, `disposed`, `stat`, `rafCount`, `pendingFrame`, `acceptedFrames`, `copyCount`, `commandCopyCount`, `axActionCount`, `p95`, `pixel`, `dispose`). `copyCount` counts `clipboard_write` calls and `commandCopyCount` counts `command_copy` calls. The host retains no copy of the text.
`setup(context)` may return `imports`, functions added to the `host` module for an optional adapter. They never replace the host's own.
`dispose()` is idempotent. It cancels the pending rAF, the ResizeObserver, the DPR media query and the font listener, calls `nb_wb_dispose`, disposes input and the ARIA mirror, and removes `debugGlobal`. After disposal, late input such as an asynchronous paste is dropped. A failed start disposes before it rejects.

- `nb_wb_protocol_version(idx: Int32) -> Int32` (`idx` `0..5` -> `[NBFP, NBEX, event ring, dispatch ledger, NBAX, wire ABI]`; others `0`).
  The required values are `[1, 1, 1, 1, 7, 1]`. The JS host rejects a mismatched version or a missing `nb_wb_input_settled` export before initialization.
- `nb_wb_init(vw_pt: Float, vh_pt: Float, dpr: Float, primary_mod: Int32, shell_caps: Int32, ...) -> Int32`
  The host sets the NBAX v7 capability bit (16) and passes the viewport, primary keyboard modifier and shell capabilities. A nonzero result fails initialization.
- `nb_wb_dispose() -> Int32`
  Releases the session's shapes and icons through the host and drops queued input. Repeated calls return `0`. A call made during a step returns `-1`.
- `nb_wb_sync_input(now_ms: Double) -> Int32` (optional)
  Forward to `SignalWebEntry::sync_input`. After pointer down, Tab or AX focus, drain input and publish the new IME owner without drawing (`0`, or `-1` on reentry). The host waits for any active composition to end. Without this export only plain keystrokes can follow a focus change immediately.
- `nb_wb_step(now_ms: Double, vw_pt: Float, vh_pt: Float, dpr: Float) -> Int32`
  Drains input and updates the scene. The driver publishes NBAX v7 after an accepted frame. Zero means idle and a positive result requests another frame. Negative step results terminate the session.
- `nb_wb_needs_frame() -> Int32` (`0` or `1`).
- `nb_wb_push_window_focus(focused: Int32) -> Unit`（Signal 可选，1 为获得焦点，0 为失去焦点）。画布、输入法文本框和无障碍镜像属于同一个窗口；在三者间移动焦点不发事件。
- `nb_wb_push_pointer(x_pt: Float, y_pt: Float, phase: Int32, btn: Int32, mods: Int32, seq_id: Int32) -> Int32`
  Return SignalWebEntry::try_pointer. Only 1 on Back/Forward Down suppresses browser navigation.
  (`phase`: `0=Down, 1=Move, 2=Up, 3=Cancel`; `btn`: `0=Primary, 1=Aux, 2=Secondary, 3=Back, 4=Forward`).
- `nb_wb_touch_axes(x_pt: Float, y_pt: Float) -> Int32`（可选）。触摸按下时查询共享驱动，位 0 为横轴，位 1 为纵轴，缺省两轴都滚动。双指沿用滚轮记录，mods 为 0x8000 时 dy 是缩放倍率，0x2000 时是逆时针角度增量。见 [Web 触摸](../../docs/images.md#web-触摸)。
- `nb_wb_push_scroll(x_pt: Float, y_pt: Float, dx_pt: Float, dy_pt: Float, precise: Int32, scroll_phase: Int32, momentum_phase: Int32, mods: Int32) -> Int32`
  Return SignalWebEntry::try_scroll (0 yields to the page, 1 consumes). Older void exports consume unconditionally.
  (`phase`: `0=None, 1=MayBegin, 2=Began, 3=Changed, 4=Ended, 5=Cancelled`).
- `nb_wb_push_key(vk: Int32, mods: Int32, phase: Int32, composing: Int32, unmod_text: String, insert_text: String, id_lo: Int32, id_hi: Int32) -> Int32`
  (`vk`: NB Virtual Key Table v1 `NB_VK_*`; `phase`: `0=Down, 1=Up, 2=Repeat, 3=Tab entering from the page`). The packed ID names the only node that may take the key. A canvas key leaves it out, which reads as `0, 0`, and goes to the focused node. The result is the tier that took the key: `0`–`6` handled, `7` nobody took it, `8` queued behind a frame in flight, `9` queued and matched by the keymap or by a chord of the focused rich editor. The browser acts only on a key nobody took. At the edge of the root Tab order return 7 so the browser can leave the app. Modal traps still wrap. In a text field the browser also gets no unhandled editing key, because it would edit its own copy of the text.
- `nb_wb_push_ime_marked(text: String, sel_start: Int32, sel_len: Int32, clause_start: Int32, clause_len: Int32, clause_style: Int32) -> Unit`
  Enqueues synthetic IME `Key` (`NB_KEY_CODE_SYNTHETIC_IME`, `SetMarkedText`).
- `nb_wb_push_ime_commit(text: String) -> Unit`
  Enqueues synthetic IME `Key` (`InsertText` + clears active composition).
- `nb_wb_push_ime_unmark() -> Unit`
  Enqueues synthetic IME `Key` (`UnmarkText`).
- Optional `nb_wb_takes_png() -> Int32` and `nb_wb_push_png(data: String, size: Int32) -> Unit`
  With the `pastePng` option on `startApp`, a focused field returning 1 can take one PNG from paste event files or a ClipboardItem. The data is packed by `packBytesU16` with the exact byte length in `size`, up to 64 MiB. A changed IME session drops the result. No file paths are exposed.
- Optional `nb_wb_push_files(json: String) -> Unit` receives rows of [name, MIME type, byte length, key] when no PNG is present. Call `handle.takePasteFile(key)` once for each File. The page holds up to 4096 files until taken or disposed.
- With `enable_data_copy`, the `copy_png(lo, hi, generation, data, size, text)` import writes a ClipboardItem in the gesture. Packed bytes use the PNG paste convention. The result uses the same codes and `nb_wb_finish_copy` as `command_copy`.
- `nb_wb_push_paste(text: String) -> Unit`
  JS checks the session when an asynchronous clipboard read resolves. Wasm captures the current IME session when it queues a paste, marked text, commit, or unmark. If an earlier event in the same frame transfers focus, the runtime discards stale input before editing the new field.
- `nb_wb_push_clip(text: String, html: String, bare: Int32) -> Unit` (optional)
  A paste with HTML, or with `bare = 1` one for which the user asked for the text without its formatting (Shift+Mod+V). The HTML is what the clipboard has, from any page, and at most 2,000,000 UTF-16 units: a longer one is left out. Every other paste comes through `nb_wb_push_paste`. WebKit sends no `paste` event for Shift+Mod+V, so the host reads the clipboard itself when a field took that key, or will once the frame in flight settles.
- `nb_wb_takes_html() -> Int32` (optional, together with `nb_wb_push_clip`)
  Whether the field with the focus is a rich editor. The host asks at each paste, and reads HTML and calls `nb_wb_push_clip` only for `1`. Without this export every paste is text through `nb_wb_push_paste`.
- `nb_wb_push_ax_action(action_kind: Int32, ax_rev: Int32, packed_id_lo: Int32, packed_id_hi: Int32, value_text: String) -> Unit`
  (`action_kind`: `1=Press, 2=SetFocus, 3=SetValue, 4=Expand, 5=Collapse, 6=Increment, 7=Decrement, 8=SetRange`; all but `3` and `8` carry empty `value_text`). `ax_rev` is the revision of the packet the action was read from, `0` for the last one published. The action runs only if the node was bound to the same record and action in that packet as it is now, and could and still can do what is asked. The mirror sends `1`–`5`. It steps a slider with its keys. The Web entry refuses `8`, because browsers report no value set on a `slider` element.
- `nb_wb_font_ready() -> Unit`
  The JS host waits for `document.fonts.ready` after each `loading` event and reports newly loaded faces once per batch. A pending `font_epoch` change waits for the next non-reentrant `nb_wb_step` after `UnmarkText` if composition is active.
- `nb_wb_finish_copy(id_lo: Int32, id_hi: Int32, result: Int32, generation: Int32) -> Unit` (command entries only)
  Completes a copy that `host.command_copy` left pending (`0=Done, 1=Denied, 2=Unavailable`; other codes are ignored). The result is queued with input and reaches the runtime at the next `nb_wb_step`, which renders. The driver checks the echoed generation so a late write cannot confirm a reused ID after reinitialization. The runtime ignores unknown, repeated or already completed IDs. With no session the call does nothing.
- `nb_wb_surface_dirty() -> Unit`
  Notifies Wasm that an external canvas surface updated its revision.
- `nb_wb_debug_stat(kind: Int32) -> Int32`
  Signal reports accepted frames (0), font epoch (1), discarded compositions (2), AX revision (3),
  active composition (5), AX packet bytes (11), IME session (12), live nodes (18), layout passes (19),
  submit attempts (20), computed and reused layout nodes (21 and 22), and layout counter availability (23).
  Other indices return zero. The workbench snapshots indices 5 through 8 at frame acceptance to expose
  composition, dark theme, palette visibility and list scroll offset multiplied by ten.
- `nb_wb_debug_last_clipboard() -> String` (returns last text passed to `clipboard_write` for E2E assertions).
- `nb_wb_run_script(name: String) -> String` (placeholder in the browser production bundle so headless SVG/audit script harnesses do not inflate cold download; all 13 `--script` gates run via `apps/workbench_app` / desktop hosts).

## 4. NBAX Versions and ARIA Mirror

宿主仅接受 NBAX v7，启动时检查版本和能力位，解码时再次检查包头。NBFP 和 NBEX 仍为版本 1。固定包头为 32 字节，每个节点记录为 72 字节。按节点顺序把定长扩展紧接在所有记录后面，再接 UTF-16 字符串池。解码前累加各角色的扩展长度，所得终点必须等于 `str_pool_off`。没有扩展的 1,000 个节点仍占 72,032 字节，另计字符串。

记录偏移 56 的 `0x1c000` 为当前项，右移 14 位得到 0（无）、1（page）、2（step）、3（date）、4（true）。仅按钮、文本、链接、标签页和选项可用。偏移 60 和 64 为两个小端有符号整数。列表项、菜单项、标签页、选项用它们表示从 1 开始的序号与总数，均为 0 表示未知。树项在偏移 60 保留层级，在扩展中增加 8 字节序号与总数。对应属性为 `aria-current`、`aria-posinset` 和 `aria-setsize`。

| 编号与角色 | 偏移 60、64 | 扩展 | ARIA |
|---|---|---|---|
| 37 Grid、38 Table | 总行数、总列数 | 无 | grid、table，aria-rowcount、aria-colcount |
| 39 TableRow | 行号、0 | 无 | row，aria-rowindex，活动行由 grid 的 aria-activedescendant 引用 |
| 40 ColumnHeader | 行号、列号 | 12 字节，行跨度、列跨度、排序（0 无、1 升、2 降） | columnheader，aria-sort |
| 41 RowHeader、42 Cell | 行号、列号 | 8 字节，行跨度、列跨度 | rowheader、cell 或 gridcell |
| 43 MenuCheck、44 MenuRadio | 序号、总数 | 无 | menuitemcheckbox、menuitemradio，aria-checked。复选框（11）和复选菜单项（43）允许 0x20000 表示 mixed |
| 45 SpinButton | -1、缺省掩码（位 0 无下限，位 1 无上限，缺省处用当前值占位） | 32 字节，小端双精度当前值、下限、上限、步长 | spinbutton，aria-valuenow、aria-valuemin、aria-valuemax、aria-valuetext |

标题和单元格均报告 `aria-rowindex`、`aria-colindex`、`aria-rowspan`、`aria-colspan`。坐标从 1 开始，跨度须大于零且不得越界。数值必须有限，当前值在上下限内，步长为正。

| Role | ARIA role | `aria-checked` |
| --- | --- | --- |
| 11 CheckBox | `checkbox` | `true`/`false` from `CHECKED` |
| 12 RadioGroup | `radiogroup` | — |
| 13 RadioButton | `radio` | `true`/`false` from `CHECKED` |
| 14 Switch | `switch` | `true`/`false` from `CHECKED` |

- Roles `17` and `19` use `row_index` as a relation, not a position: `-1` means none; otherwise it must name an earlier node in the same snapshot, a `SELECTED` Tab (`16`) for a TabPanel and an `EXPANDED` ComboBox (`18`) or a text field (`3`, `4`) for a ListBox. A field keeps the DOM focus, names the active option in `aria-activedescendant` and passes the arrow keys and Enter on while it has one. `decodeAx` reports it as `relation` and gives those nodes `rowIndex` `-1`. The wire adds no other topology rules; the app keeps options under their ListBox, tabs under their TabList and a single active option.

| Role | ARIA role | State attribute |
| --- | --- | --- |
| 15 TabList | `tablist` | — |
| 16 Tab | `tab` | `aria-selected` from `SELECTED` |
| 17 TabPanel | `tabpanel` | — |
| 18 ComboBox | `combobox` | `aria-expanded` from `EXPANDED` |
| 19 ListBox | `listbox` | — |
| 20 ListOption | `option` | `aria-selected` from `SELECTED` |

Each mirror assigns a unique DOM `id` to each node. The following attributes link related nodes.

- A Tab uses `aria-controls` for its TabPanel. The panel uses `aria-labelledby` for the selected Tab.
- A ComboBox uses `aria-controls` for its ListBox and `aria-activedescendant` for the active option. The ListBox uses `aria-labelledby` for its ComboBox. The ComboBox label provides its accessible name and its text content holds the committed value.
- A ListBox without a ComboBox holds the focus itself, so `aria-activedescendant` goes on the ListBox.

The mirror removes obsolete attributes when a node changes role, state or relations. The bridge compares accepted focusable IDs as well as snapshot nodes because `FOCUSABLE` comes from the runtime bindings. For roles 15–20, `focusin` sends `SetFocus` only when the node can receive focus. The packet has no `FOCUSABLE` for a ListBox, so one without a ComboBox always asks and the runtime refuses what cannot hold the focus. Disabled nodes send no actions.

Clicking an enabled node with `PRESS` sends `Press`. A ComboBox instead requests the explicit target state through `Expand` or `Collapse`. Repeated clicks against one snapshot request the same state. With DOM focus on the ComboBox, ArrowDown opens the popup. Escape and Alt+ArrowUp close it. Tab closes the popup and leaves browser focus traversal intact. Composition events do not operate the popup.

An assistive technology puts DOM focus on a mirror element instead of the canvas. A key pressed
there goes through the canvas's own keydown handler, so it reaches the same runtime bindings with
the same modifiers and is claimed from the browser by the same rules:

- This covers every enabled node with `FOCUSABLE` or `FOCUSED`. Roles `1..10` have no `FOCUSABLE` bit, so their keys count once the `SetFocus` that DOM focus sent shows up as `FOCUSED`. Keys on passive or disabled nodes stay with the browser, as do Tab outside a dialog and IME processing keys.
- Such a key names its node. DOM focus and the runtime's focus can differ, because the runtime may refuse a `SetFocus` (the node is scrolled out of view) or still hold it behind a frame. Then nothing takes the key and the browser acts on it.
- A node with `PRESS` but without `FOCUSABLE` may not hold the runtime's focus. There, plain Enter or Space sends one `Press` to that node instead and a held key does not repeat it. On a check box, radio button or switch only Space does this. Legacy buttons (role 2) always take this path outside dialogs. The other keys of such a node name the list, menu, tree or ComboBox it belongs to, while that has the runtime's focus.
- The text field with the focus is not among them. Its keys belong to the input layer, see below.
- Tab and Escape in a dialog, and Escape beside an open popover, address the layer and name no node.
- When a key moves the runtime's focus, DOM focus follows to the newly focused element after the frame is accepted.

### Typing

There is one way to type. The mirrored node of the field with the runtime's focus has the DOM focus and takes the text, whether the focus came from the canvas or from an assistive technology. `nb_input_ime.mjs` holds this node and alone writes its text and selection. The mirror writes all other texts.

- With `EditContext` the node is a `div` that has the context. Elsewhere, and on phones, a mirrored text is a `textarea`, also where it has one line, and a secret a password input without a `role`. Its text takes no space, and its padding puts the browser's caret on the caret of the canvas, for the candidate window and the keyboard of a phone.
- Every key goes to the runtime once, Tab included, and names no node. Text arrives as `push_ime_commit`, a composition as `push_ime_marked`. After each frame the node shows what the runtime made of it.
- The flag `0x40000` (`SECURE`) marks a TextField whose value is a mask, and no other role has it. The page never holds the secret: the node shows the mask, the browser's edits are cancelled, and what they would insert goes to the runtime as a key with text. A text that contains the mask character is never sent as `SetValue`.
- `SetValue` carries only a text that nobody typed, as a password manager or an assistive technology sets it.
- When the field loses the runtime's focus, the DOM focus goes back to the canvas, or for a user who came through the mirror to the node that has the focus next.
- Before the first frame, and for a field that the last snapshot does not have, the canvas takes the text, or one hidden `textarea[data-nb-ime]` where there is no `EditContext`.
- A frame never moves the node that has the DOM focus, because that would end a composition. The others move around it.

### 表单、链接和粘贴按钮

在页面入口从 `platform/web/page_input.mjs` 导入 `connectPage`，传入 `setup: connectPage`。已有适配器可用 `setup: ctx => connectPage(ctx, {setup: other})`。共享视图接收 `signal_page.Port`。Web 应用为每个驱动创建一个 `@web_signal.page_input(driver)`，桌面应用传 `@signal_page.desktop(driver)`，不需要服务时传 `@signal_page.Port::new()`。

- 在第一次发布镜像前，给单行输入框返回的节点调用 `port.field_purpose(node, "login", @signal_page.username_field)`。同一画布共用一个禁止提交的表单。标注过的字段使用真实的 `input`，即使浏览器支持 EditContext。字段类型同时决定自动填充用途和键盘，例如 `email_field`、`tel_field`、`url_field`、`postal_code_field`、`address_level2_field`。数字验证码用 `one_time_code_field`，含字母的用 `alphanumeric_code_field`。
- 给安全输入框用 `current_password_field` 或 `new_password_field`。密码管理器写入的值通过 SetValue 送给应用，随即清掉，镜像只显示掩码。macOS 画布是自绘的 NSTextInputClient，没有系统表单字段。嵌入原生 NSTextField 的应用可直接设置其 contentType。
- 挂载链接时调用 `port.link_address(node, "/docs")`，再次调用会替换地址。仅当场景确认鼠标悬停时，链接才接收指针。普通点击触发应用回调。手指始终由画布处理，能从链接处开始滚动，不提供浏览器的长按链接菜单。浏览器处理组合键点击、中键、右键菜单和拖出地址。相对地址按页面解析，只允许 HTTP、HTTPS、mailto 和 tel。拒绝时返回 false，链接仍可由应用处理。
- 在用户点击时调用 `port.read_paste(scope, done)`。结果是文本，或 Empty（没有文本）、Denied（读取失败或拒绝）、Unsupported（没有读取接口）。销毁作用域后不再回调。桌面使用当前窗口的文本读取器。窗口只返回字符串，无法区分拒绝和空文本时统一返回 Empty。

### Modal dialogs, tooltips and status messages

Roles `21..23` allow only the `ENABLED` flag. They carry their text in the label and have no actions.

| Role | ARIA role | Mirror behavior |
| --- | --- | --- |
| 21 Tooltip | `tooltip` | The trigger gets `aria-describedby` while the tip is visible. |
| 22 Status | — | The live region announces the label. |
| 23 ModalDialog | `dialog` | The container sets `aria-modal="true"`. Legacy Dialog (role 10) keeps its existing semantics. |

A Tooltip's `row_index` points to an earlier node with role `1..20`, or is `-1` for no relation. `decodeAx` exposes this index as `relation` and returns `rowIndex` of `-1`. When several tips name the same trigger, the first supplies its description.

When DOM focus is inside a mirrored modal, the mirror forwards Tab, Shift+Tab and Escape to the runtime. It also forwards Enter and Space on pressable controls. During composition it leaves these keys to the IME. For users already focused in the mirror, DOM focus follows the accepted focus through modal entry, traversal and restoration. Canvas users keep their input path.

Status 在偏移 64 存放窗口内递增的 31 位播报序号。首次同步为 0，重试沿用原序号。宿主只记最后一个序号，按模 2³¹ 的前半圈判断新消息。协商时创建一个隐藏的 `role="status"`、`aria-live="polite"` 区域。每批先清空，在下一任务中按树顺序用换行符连接并写入。

### Invalid controls and error messages

An invalid control
sets `0x800`, which the mirror maps to `aria-invalid="true"`. Role 24 (`ErrorMessage`)
is passive and allows only the enabled bit. Its `row_index` identifies the invalid owner.
The mirror links the owner to the message using `aria-errormessage`.

### Links, sliders, headings and trees

Roles `25..36` use
the flags `EXPANDABLE` (`0x1000`) and `STEPPABLE` (`0x2000`), and the actions Increment, Decrement
and SetRange. Each new role has its own flag mask and `row_index` range:

| Role | ARIA role | Flags | `row_index` | State attributes |
|---|---|---:|---|---|
| 25 Link | `link` | `0x237` | `-1` | — |
| 26 ToggleButton | `button` | `0x277` | `-1` | `aria-pressed` from `CHECKED` |
| 27 Disclosure | `button` | `0x337` | `-1` | `aria-expanded` from `EXPANDED` |
| 28 Slider | `slider` | `0x223b` | `0..10000` | `aria-valuemin`, `-max`, `-now` and `-text` |
| 29 ProgressBar | `progressbar` | `0x031` | `-1..10000` | The same, without `-now` at `-1` |
| 30 Separator | `separator` | `0x001` | `-1` | — |
| 31 Toolbar | `toolbar` | `0x001` | `-1` | — |
| 32 MenuBar | `menubar` | `0x001` | `-1` | — |
| 33 Image | `img` | `0x001` | `-1` | — |
| 34 Heading | `heading` | `0x001` | level, from `1` | `aria-level` |
| 35 Tree | `tree` | `0x233` | `-1` | `aria-activedescendant` names the `ACTIVE` item below it |
| 36 TreeItem | `treeitem` | `0x17b7` | level, from `1` | `aria-level`, `aria-selected`, `aria-expanded` |

- On these roles `FOCUSABLE`, `ACTIVE`, `SETTABLE` and `STEPPABLE` need an enabled node. A TreeItem sets `EXPANDED` only with `EXPANDABLE`. A leaf has neither and gets no `aria-expanded`. `EXPANDABLE` is set only when the app handles `on_ax_expand`.
- A Disclosure works with `on_ax_expand`, `on_action` or both, and sets `PRESS` with either. Press asks for the opposite state. Expand and Collapse do nothing in the state they ask for.
- A Slider sets `STEPPABLE` when it takes Increment and Decrement (`on_ax_step`), and `SETTABLE` when it takes SetRange (`on_ax_set_range`). SetRange carries the target position as decimal basis points. Its `row_count` holds the small step in the low 16 bits and the large step in the high 16, each `0..10000` basis points, `0` for unknown.
- A Slider or ProgressBar position is in basis points. The mirror reports it as a percentage and puts the packet's value string in `aria-valuetext`.
- A Tooltip may also describe a node of roles `25..36`.

Clicking an enabled node with `PRESS` sends `Press`, for a Disclosure too. `readMirrorTree` adds
`pressed`, `level` and `position` (a percentage, or `null` when unknown) to these nodes, and the
actions `expand`, `collapse`, `increment`, `decrement` and `setRange`.

A page that mounts the mirror itself calls `createMirror(container, input)` with what its
`createInput` returned, then `negotiate(AX_VERSION)` with the constant from `nb_wire.mjs`.
`createMirror` throws without it, and `check_wire_abi_parity.py` rejects a page that names a fixed
version.

## 5. Explorer template

The [generated Explorer entry](../../templates/explorer/web/files.mbt.in)
adds six exports. The first four return `Int32`. A return value of `1` means
the message was queued and the caller must wake the host. A return value of
`0` means there is no session. Queue acceptance does not imply that the
application has committed a batch.

| Export | Meaning |
|---|---|
| `nb_explorer_begin_import(ticket: Int32, count: Int32)` | Start a batch. Use a fresh ticket for each selection. |
| `nb_explorer_import_file(ticket: Int32, name: String, content: String)` | Deliver one basename and decoded text in selection order. |
| `nb_explorer_import_error(ticket: Int32, reason: String)` | Fail or cancel the batch. Previously displayed documents stay available. |
| `nb_explorer_preferences(dark: Int32, width: Float)` | Restore theme and sidebar width in logical points. |
| `nb_explorer_is_dark() -> Int32` | Read the current theme. Dark returns `1`, light `0`, no session `-1`. |
| `nb_explorer_sidebar_width() -> Float` | Read the sidebar width, or `0` without a session. |

[`app.mjs`](../../templates/explorer/web/app.mjs.in) creates a module worker
for each accepted selection. The [importer](../../templates/explorer/web/files.mjs.in)
can fall back to FileReader if the worker fails to start. After the worker
signals readiness, a read or decode failure ends the batch without replaying
earlier files. Cancelling, replacing or disposing the import terminates its
worker. The main thread passes decoded strings to Wasm. The application
splits large inputs across frames and ignores results with stale tickets.

The template stores only `{ dark, width }` in `localStorage` under
`nativebit.explorer.preferences`. File contents and desktop Recent entries
are outside this storage contract. Use the [browser replay](../../bench/web/README.md#explorer-replay)
to check worker use, fallback and input ordering.

## 6. Optional HTTP transport

Import `connectHttp` from `./js/http_client.mjs` and pass `setup: connectHttp` to startApp.
Only sites referencing this path ship the [module](http_client.mjs). Use
`@web_http.port()` in the Wasm entry and bind it to the window's FrameWork.
The [shared port](../../docs/phase7.md#71-http) owns tickets, admission and cancellation.
Remove the former request exports and snapshot hooks.

The optional host imports are `http_start` (returns a session-local handle), `http_take`
(consumes one status, chunk tag or terminal code), `http_value`, `http_length`,
`http_ack` and `http_cancel`. Uploads use packed little-endian UTF-16 words with
an explicit byte count. A negative count encodes the negated size of the UTF-8
[upload descriptor](../../packages/nativebit/http/upload.mbt). The adapter resolves
the keys with the supplied `takeFile(key)` callback and sends Blob slices directly.
Each download chunk uses one code unit per byte.
Each request reads ahead up to 1 MiB plus one pending browser read. Ack releases
up to 256 KiB and immediately exposes the next buffered chunk. Drain until empty
on each wake. Idle applies during reads. Errors follow all accepted bytes.
The final two arguments of `http_start` are the picture cache flag and the upload byte limit. Fetch defaults to `no-store`.
Fetch handles positive redirect limits itself. Set zero to reject redirects. A limit of -1 stops at the first response. A redirect then posts code 3 (opaque head, acknowledge once) followed by 2 (success), without exposing status, headers or body.
A nonempty upload has no observable progress or idle timer until headers arrive.
Use a total timeout to bound that interval. Dispose aborts all handles.
The SSE adapter uses the same imports with a cumulative limit of -1. MoonBit
caps individual events and lines. A non-ASCII resume ID fails before Fetch.
On a cut 307,200-byte loopback response WebKit sometimes returned only the
first 16,232 bytes. The adapter must deliver every byte returned by the reader
before reporting the network error.

## 7. Optional action inspection

An app may export `nb_actions_json() -> String` returning the JSON array from
`ActionCatalog::json()`. Each entry contains a unique nonempty string `id`, strings
`title`, `shortcut` and `context`, and a boolean `enabled`. Keep message payloads private.
The separate export `nb_invoke_action(id : String) -> Int32` checks current availability,
posts a message for the current owner and returns 1 on acceptance, 0 otherwise.
Validate again in the reducer. Acceptance does not imply completion of asynchronous work.

Call `inspectActions(canvas)` before `startApp` to opt in. Its handle reads the current
catalog via `read()` or returns null when unavailable. The CLI maps absence to an empty
list. The handle's `invoke(id)` requires both exports, checks the current metadata and
wakes the app on acceptance. Disposal detaches the session. No NBFP or NBAX change.

## 8. Optional view counters

An app may independently export `nb_view_updates_json() -> String`. The handle
from `inspectActions(canvas)` reads this export only on `updates()` and returns
null when unavailable. The CLI includes the resulting array on `inspect --updates`
and uses an empty array for missing instrumentation. Each row contains a unique,
nonblank string `id`, nonnegative safe integers `builds` and `reuses`, and `last`
set to `"cold"`, `"inputsChanged"`, `"reused"` or null. Use stable names and stats from the current session.
These are counts of calls to memoized view builders and cache hits. A single
accepted frame can involve several such calls. The action exports are optional.

## 9. Layout inspection

The handle returned by `inspectActions(canvas)` also exposes `layout()`.
Kind 23 returns 1 when the live session supports placement statistics.
The handle returns null for an older driver or a detached session.
With `inspect --layout`, the CLI reports `passes` (19), `computed` (21) and
`reused` (22) as unsigned low 32-bit counters since initialization.
A reused container contributes its entire subtree once. A constrained
overlay can add placement work without starting another top-level pass.
These counters are independent of the optional action and view exports.

## 10. Canvas damage inspection

The host still validates a complete NBFP v1 frame and its optional NBEX v1
extensions before each submit. It owns the output canvas while mounted.
External drawing, resizing or resetting its context can invalidate retained
pixels. A lost context invalidates the baseline. A failed render forces a
full redraw on the next attempt. A frame with no pixel changes still follows
the accepted frame lifecycle, including resource retirement and AX updates.

Call `inspectFrames(canvas)` before mounting to observe `damage`. The CLI
exposes the same object with `inspect --damage`. The counts `full`, `partial`
and `unchanged` sum to the accepted frame count. `totalPixels` sums each
accepted canvas area and `paintedPixels` sums the destination rectangles.
`last` is null before the first accepted frame, then holds `kind`, a diagnostic
`reason` and a physical pixel `rect` with integer `x`, `y`, `w`, `h`. The
rectangle is null for unchanged frames. These counters require no Wasm exports.

## 11. Optional image decoder

An entry that links [`WebImagePort`](../../packages/nativebit/platform/web_core/image_port.mbt)
needs the [image decoder](image_decoder.mjs). Import `connectImages` from
`./js/image_decoder.mjs` in `web/app.mjs`, so that `run` and `package` include the
file, and pass it to `startApp` as `setup`. A `setup` that does more returns the
decoder's `imports` and calls its `dispose()`. Without the adapter such a module
does not instantiate, because its imports are missing.

| Import | Contract |
|---|---|
| `image_open(file_u16: String, len: Int32, mime: String) -> Int32` | Keep a copy of the file and return a ticket above zero. |
| `image_decode(ticket: Int32, frame: Int32, max_side: Int32) -> Unit` | Decode one frame off the main thread, upright, with neither side over `max_side`. A decode still running for the ticket is given up. |
| `image_state(ticket: Int32) -> Int32` | `0` pending, `1` ready, `2` corrupt, `3` unsupported. |
| `image_w(ticket: Int32) -> Int32`, `image_h(ticket: Int32) -> Int32` | The size of the finished picture. |
| `image_full_w(ticket: Int32) -> Int32`, `image_full_h(ticket: Int32) -> Int32` | Its upright size before it was scaled down to `max_side`. |
| `image_place(ticket: Int32, surface_id: UInt32, surface_gen: UInt32) -> Int32` | Draw the finished picture on a surface the app created. Return `0` when it is gone. |
| `image_pixels(ticket: Int32) -> String` | The finished picture as premultiplied BGRA8, two code units to a pixel as in `surface_upload`. Empty when it is gone. |
| `image_close(ticket: Int32) -> Unit` | Cancel and free the ticket. |

The adapter knows nothing of SVG. `@graphics.install_svg` draws those files in the module and asks
for `image_pixels` only when one has a PNG, JPEG or other picture inside.

A finished decode requests a frame. `createImageBitmap` decodes still pictures.
GIF frames after the first need `ImageDecoder`; a browser without it reports them
as unsupported and shows the first frame.

### Smaller pictures

An entry that links [`web_services/shrink`](../../packages/nativebit/platform/web_services/shrink/shrink.mbt)
needs `connectShrink` from `./js/shrink.mjs`, in the same way as the image decoder.

| Import | Contract |
|---|---|
| `nb_shrink_start(file_u16: String, len: Int32, mime: String, max_side: Int32, quality: Int32, done) -> Int32` | Encode the first frame as a JPEG, or as a PNG for quality 0, and return an id. `done(id, code, file_u16)` comes once and later: minus the length of the file, `2` corrupt, `3` unsupported, `4` out of memory, `6` no `OffscreenCanvas`. |
| `nb_shrink_cancel(id: Int32) -> Unit` | Stop the worker. `done` still comes, with code `2`, or when a decode on the page has ended. |
| `nb_shrink_read(key: String, max_bytes: Int32, done) -> Int32` | Take the `File` of a key through the `takeFile` option. `done(id, len, file_u16)` comes once and later, with length -1 when there is none. |

### Node export

An entry that links `node_reader` needs `connectNodeReader` from `./js/node_reader.mjs`.

| Import | Contract |
|---|---|
| `nb_capture(base_u16: String, base_len: Int32, ext_u16: String, ext_len: Int32) -> String` | Draw a packet with the resources of the window, beside it, and return straight RGBA8, two code units to a pixel. Empty when it cannot be drawn or read. |

## 12. Box fills

A box with `PaintStyle.fill` sends one NBEX v1 entry of kind `4` and its colour
stops. All three hosts read this format. It needs capability bit `8`
(`host_cap_box_fill`, `NB_CAP_BOX_FILL`), so a host without it is sent the flat
`bg` alone. A sidecar without a fill keeps the bytes it had before kind `4`.

A fill on a border or on text is the same entry and needs bit `16` too
(`host_cap_ink_fill`, `NB_CAP_INK_FILL`). A host that knows only bit `8` refuses
such a packet: the bit is unknown to it, and so are `p7 = 1` and an entry that
points at a `DRAW_SHAPE`. It never draws the fill over the wrong thing.

| Part | Bytes | Content |
|---|---|---|
| Header | 32 | `u32` at 28 is `stop_count`. It is `0` unless `required_caps` has bit `8` or `256` (section 14). |
| Entries | 48 each | As before, in command order. |
| Stops | 8 each | `f32` offset, `u32` colour as RGBA8 with red in the low byte. |

`total_bytes` is `32 + 48 * entry_count + 8 * stop_count + 32 * visual_count`. The entry points at a
`DRAW_QUAD_RANGE` of one quad with a width and a height above zero, or at a
`DRAW_SHAPE`. `required_caps` has bit `16` exactly when an entry lies on a border
or on text.

| Word | Content |
|---|---|
| `p0` | Shape in the low byte (`0` linear, `1` radial, `2` conic, `3` stripes), number of stops above it. |
| `p1` | First stop. Entries use the table in order and use all of it. |
| `p2`..`p6` | `f0`..`f4`, `f32`. A number the shape does not use is `0`. |
| `p7` | What of a quad it colours: `0` the inside, `1` the border. `0` on a `DRAW_SHAPE`. |
| `p8`, `p9` | `0`. |

With `p` the distance in physical pixels from the centre of the quad, or from the
origin of the `DRAW_SHAPE`, to the centre of a pixel, its place `t` along the
stops is:

| Shape | `t` | Limits |
|---|---|---|
| Linear | `f0 + p.x * f1 + p.y * f2` | `f1` or `f2` is not zero |
| Radial | `f0 + length((p - (f1, f2)) * (f3, f4))` | `f3` and `f4` above zero |
| Conic | `fract(f0 + turn(p - (f1, f2)))`, `turn` is `0` at the top and grows clockwise | |
| Stripes | the share of `[u - 0.5, u + 0.5]` inside the lines `[k * f2, k * f2 + f1]`, `u = f0 + (p.x + p.y) / sqrt(2)` | `0 < f1 <= f2` |

- The colour at `t` is interpolated between the stops around it in premultiplied
  sRGB. Where several stops share an offset, the last one at or before `t` wins.
  Before the first and after the last stop, that stop's colour holds.
- That colour replaces the fill colour of the quad. The stops already include
  `bg` and the opacity of the node. Corners, border and shadow stay as they are.
  With `p7 = 1` it replaces the border colour instead, and the inside stays flat.
- On a `DRAW_SHAPE` it replaces the tint of the glyphs. The stops include that
  tint but not the opacity, which stays in the command. A range with a colour of
  its own keeps that colour, and a colour glyph keeps its own and only takes the
  opacity. The engine sends one entry for each command, and so for each line,
  with its numbers counted from that command's origin.
- Canvas cannot fill a run and leave its emoji alone, because WebKit pours a
  gradient into those too. The renderer draws such a run once in black and once
  in white, takes what does not change as the emoji, and caches both parts.
- A run too wide for a glyph atlas is drawn on canvases as large as the part that
  shows, so its length cannot exceed what a browser gives a canvas. If a canvas
  is lost all the same, the frame is answered with `Retry`.
- An entry has two to eight stops. Offsets are finite and never fall. Two stops
  at one offset are a jump, also when they are the first or the last two.
- Stripes have exactly two stops, at `0` and `1`: the colour between the lines
  and the colour of the lines.
- A host checks every rule before it draws and reads nothing beyond
  `total_bytes`. It answers `UnsupportedFeature` to a kind `4` entry that breaks
  one, and to stops that no entry uses. The window then sends the flat box, and
  from then on does without every capability that packet used, icons and rounded
  clips too. The answer is not `Retry` or `NeedFull`, because those would bring
  the same fill again every frame. A wrong header or entry order is answered as
  for the other kinds.
- The pixel exactly at the centre of a conic has no angle. Any colour of the
  gradient is right there.
- A changed stop or number is a changed picture for damage tracking. Canvas
  repaints the box. The optional Metal and D3D11 damage paths repaint the window
  when the sidecar changes.

## 13. Optional video player

Entries using `web_video()` supply [connectVideo](video.mjs) through `setup`
and enable surfaces. The following `host` imports are absent from other entries.
A positive ticket owns one video element for one source generation.

| Import | Contract |
|---|---|
| `video_open(src: String) -> i32` | Create a ticket or return zero when unavailable. |
| `video_control(ticket: i32, play: i32, volume: f64, rate: f64)` | Apply playback settings, including audio without a frame. |
| `video_seek(ticket: i32, request: i32, seconds: f64)` | Replace any pending seek. |
| `video_changed(ticket: i32, delay_ms: i32) -> i32` | Report a pending notification and arm the timeout for a paused seek. A negative delay cancels the wake. |
| `video_read(ticket: i32, field: i32) -> f64` | Fields 0–8 are width, height, current seconds, duration, completed request, picture, buffering, ended and error. Picture codes 0–2 mean absent, new and already shown. Buffering is 0 when ready, 1 when waiting locally, 2 when waiting for the network. Errors 0–5 mean none, format, network, autoplay blocked, unavailable and load failed. Read field 8 first to consume the notification. |
| `video_place(ticket: i32, id: u32, gen: u32) -> i32` | Copy the settled frame to a surface. Zero keeps the frame pending. |
| `video_close(ticket: i32)` | Stop playback, detach callbacks and discard the ticket. |

Entries using `web_stills()` need the same adapter for single pictures.

| Import | Contract |
|---|---|
| `stills_open(src: String, side: i32, exact: i32) -> i32` | Open a muted element outside the page, or return zero for a refused address. |
| `stills_ask(ticket: i32, seconds: f64)` | Ask for one picture. The next one waits for its answer. |
| `stills_poll(ticket: i32) -> i32` | -1 while busy, 0 with a picture, else an error as in `video_read`. |
| `stills_read(ticket: i32, field: i32) -> f64` | Fields 0–3 are width, height, seconds and duration. |
| `stills_pixels(ticket: i32) -> String` | BGRA8 rows, two bytes in each code unit. |
| `stills_close(ticket: i32)` | Discard the element. |

## 14. Strokes

A node with strokes (`SceneDriver::bind_strokes`, `Ui::strokes`) sends NBEX v1
entries of kind `7`. It needs capability bit `256` (`host_cap_strokes`,
`NB_CAP_STROKES`). A host without it is sent boxes and round dots along the
lines in the base packet instead. The records lie in the table of section 12, in
entry order with the stops: one record takes eight of its 8 byte slots, and
`stop_count` counts slots, whatever they hold.

The entry points at a `DRAW_QUAD_RANGE` of one quad with a width and a height
above zero. The quad says where the strokes are, for damage tracking and for the
clip. It is transparent and not drawn.

| Word | Content |
|---|---|
| `p0` | Number of strokes, `1` to `65536`. A longer list is sent as several entries. All entries of a packet have at most `262144`. |
| `p1` | First slot. Entries use the table in order and use all of it. |
| `p2`, `p3` | `f32` origin of the strokes in physical pixels. |
| `p4`, `p5` | `f32` pixels per unit across and down, above zero. |
| `p6` | Opacity, `0` to `65535`. |
| `p7`..`p9` | `0`. |

| Record byte | Content |
|---|---|
| 0 | `x0 y0 x1 y1 x2 y2 x3 y3`, `f32`: a cubic, in units. A straight line is one too. |
| 32 | Width at the start and at the end, `f32`, in units, not negative. |
| 40 | Dash, gap and phase, `f32`: lengths along the curve in units, before `p4` and `p5`. |
| 52 | Colour as RGBA8 with red in the low byte. |
| 56 | Bit `0`: the start joins the stroke before. Bit `1`: the end joins the one after. Or `4` alone: both ends are round. |
| 60 | `0`. |

- Every number is finite and at most `1e9` in size. Dash and gap are both `0`,
  with phase `0`, for a solid line. Otherwise both are above zero and the phase
  is between `0` and their sum. A stroke with two widths has no dashes.
  Round ends are for a solid stroke with one width.
- A stroke with one width is drawn `max(width * min(p4, p5), 1)` pixels wide.
  One with two is not widened, so it can end in a point.
- A round end is half a circle as wide as the line, beyond the end of the curve.
  Other ends are flat. The sides, the ends that do not join and both ends of a dash are
  smoothed over one pixel. An end that joins is cut exactly there, so the two
  strokes cover each pixel between them once. A stroke with flat ends and no
  length covers nothing.
- Dashes are transformed with the line: where `p4` and `p5` differ, a dash along
  the stretched axis is longer in pixels.
- The colour is multiplied by the opacity. Strokes are drawn in order, each over
  the ones before.
- A renderer that draws straight pieces uses `n = ceil(sqrt(3 * (m + w)))`,
  from 1 to 128, even in the parameter of the cubic. `m` is the larger of
  `|p0 - 2 p1 + p2|` and `|p1 - 2 p2 + p3|` and `w` the width, both in physical
  pixels. Where `m` is below `0.01`, one piece is enough. The error is at most
  0.25 pixel while `m + w` is below 5,461 pixels, and `m / 21845` pixels above.
  A side is smoothed across the piece it belongs to. Nothing is coloured more
  than 2 pixels outside the pieces, and the quad has that margin.
- A host checks every rule before it draws and reads nothing beyond
  `total_bytes`. It answers `UnsupportedFeature` to an entry that breaks one, as
  for a fill. The window then sends boxes.

## 15. Optional DOM views

Use [connectHostViews](host_views.mjs) in `startApp` setup with a map of synchronous element factories. Only an entry that uses [the Web adapter](../../packages/nativebit/platform/web_signal/host_views.mbt) imports these functions. Each identity is the triple of session, window and instance (Wasm i64). Keep those values as BigInt.

- `view_create(name, session, window, instance, packed)` returns −1 for unsupported, 0 for a passive element or 1 for an element with a native tab stop. The last argument is the NBAX v7 identity of its Group.
- `view_action(session, window, instance, action)` destroys (0), retires (1), suspends (2), resumes (3), enters forward (4) or backward (5), yields focus (6), or restores the last focused child (7). Retirement blocks events immediately. Destruction waits for the covering frame or teardown.
- `view_begin(frame, scale)` replaces only the staged table. Scale zero clears it. Placement returns the current presence of a tab stop (0 or 1). For each `view_place(session, window, instance, command, inert, x, y, w, h, opacity, zoom)`, send a `view_clip(x, y, w, h)` with zero or more `view_round(x, y, w, h, tl, tr, br, bl)` shapes. Geometry uses device pixels. The first region is visible. Later regions subtract from input only.

Export `nb_wb_view_input(instance: i64, kind: i32, x: f32, y: f32)` and forward it to the current session’s `HostViews::native_input`. Kind 0 observes a primary press in canvas-relative CSS pixels. Kind 1 notifies focus without replaying it.

The renderer checks the frame id, scale and isolated quad before painting. It applies the accepted coverage with destination-out in command order. Only a successful canvas commit publishes placement and hit regions. The real element stays in the mirror and the named Group owns it via `aria-owns`. Without this adapter the existing damage planner remains active.

## 16. Backdrop blur

A box with `PaintStyle.backdrop_blur_pt` sends one NBEX v1 entry of kind `5`. It
needs capability bit `64` (`host_cap_backdrop_blur`, `NB_CAP_BACKDROP_BLUR`). A
host without it is sent the flat `bg` alone, and so is one while the system asks
for less transparency.

The entry points at a `DRAW_QUAD_RANGE` of one quad with a width and a height
above zero. The fill of that quad is `bg`, which a blur replaces.

| Word | Content |
|---|---|
| `p0` | `f32` standard deviation in physical pixels, above `0` and at most `128`. |
| `p1`..`p4` | Source: `x`, `y`, `w`, `h` in whole physical pixels, inside the viewport. |
| `p5` | Step in the low half: `1`, `2`, `4`, `8` or `16`. Opacity above it, `0` to `65535`. |
| `p6` | Tint, straight RGBA8 with red in the low byte. |
| `p7`, `p8` | Key, low word first. |
| `p9` | `0`. |

- The inside of the quad shows what the packet drew up to this command, blurred
  with a Gaussian, the tint over it, and both at the opacity. Corners, border,
  shadow and clips stay as they are.
- A host reads nothing outside the source. It averages the source to texels of
  `step` by `step` pixels, blurs those and stretches them back. A texel is the
  mean of the pixels it covers, also in the last column and row, which may be
  cut off. Past the edges of the source the outermost texel repeats, before the
  blur and after it.
- `x` and `y` are multiples of `step`. The deviation is at most `8 * step`, and
  at least half of `step` where that is above `1`, for averaging and stretching
  blur that much by themselves.
- The averages are taken over sRGB values, as CSS does.
- The clear colour of the packet is opaque. A window that shows through has no
  ground to blur, and its panels are sent flat.
- Two entries with the same key, deviation, source and step show the same
  pixels, in one packet or in two that follow each other. The host then keeps
  the last result, also when the tint, the opacity or the quad changed.
- A packet has at most four entries and two viewport areas of source. A host
  checks every rule before it draws and answers `UnsupportedFeature` to an entry
  that breaks one, as for a fill.
- Canvas repaints the whole source of a blur it draws again. It blurs at most
  160,000 texels, and doubles the step for a source with more while the
  deviation allows it.
- A blur that cannot be made leaves the quad its fill, and the packet is
  accepted. That is one with too many texels, one on a canvas that cannot be
  read because the page drew an image of another origin on it, and one the
  browser has no canvas or memory for.
- No entry is sent for a panel whose source touches a view of section 15: the
  packet holds a hole there and not what the view shows.

## 17. Optional effects

An entry that links [`WebEffectPort`](../../packages/nativebit/platform/web_core/effect_port.mbt)
needs the [effect adapter](effects.mjs): `connectEffects` from `./js/effects.mjs`,
passed to `startApp` as the decoder of section 11 is. It draws with one WebGL 2
context into canvases the app created, so a packet shows an effect as any other
surface. Programs that sample pictures use the group context instead. Install
`boxEffects` as well as `connectEffects` for these.

A group may have one op 7 between its filters and its optional perspective pair.
The six payload words hold a device program id, node id low and high words,
flags, f32 progress and a uniform count (4 to 64, multiple of four). Flags bits
0–4 request content, backdrop, previous, outgoing page and progress. Nibbles
at bits 8, 12 and 16 select previous, outgoing and destination slots. Zero
means no history, 2 is temporary, 6–8 and 9–11 are separate history sets.
Read slots must belong to the destination set and differ from the destination.
The following op 8 rows on the same command hold six f32 values each, with
zero padding. Programs are compiled by the port. Packets contain no code.

| Import | Contract |
|---|---|
| `effect_device() -> UInt32` | Another number once WebGL is lost and once it is back; both request a frame. The app then closes its programs, opens them again and shows a surface only if it still holds a picture. |
| `effect_open(source: String) -> UInt32` | Start to compile what [`Effect::source`](../../packages/nativebit/effect/effect.mbt) answers and return an id above zero. `0` without WebGL 2 and while it is lost. |
| `effect_state(id: UInt32) -> Int32` | `0` compiling, `1` ready, `2` refused. A change requests a frame. |
| `effect_reason(id: UInt32) -> String` | What the compiler said about a refused program, at most 500 code units. |
| `effect_draw(id: UInt32, surface_id: UInt32, surface_gen: UInt32, block_u16: String) -> Int32` | Fill the surface. `block_u16` packs the `f32` values of `Effect::block`, at most 64. Return `0` when nothing was drawn: the surface keeps what it had. |
| `effect_close(id: UInt32) -> Unit` | Free the program, also while it compiles. |

## 18. Turned nodes

A node with `TransformStyle.rotate` or `skew` sends one NBEX v1 entry of kind `8`
on a `PUSH_CLIP`, whose `POP_CLIP` ends the group. It needs capability bit `512`
(`host_cap_turn`, `NB_CAP_TURN`). For a host without it the node stays upright, in
the packet and for the pointer and accessibility. A packet without such a node has
the bytes it had before kind `8`.

Up to the `POP_CLIP` boxes, glyphs, strokes, clips and rounded clips are in flat
pixels, as if nothing were turned.

| Word | Content |
|---|---|
| `p0`..`p3` | `f32` `xx xy yx yy`, at most `64` in size. |
| `p4`, `p5` | `f32` `tx ty`, at most `1e9` in size. |
| `p6`..`p9` | `f32` clip the group begins with, `x y w h` in flat pixels. `x` and `y` are at most `2^24` in size, `w` and `h` from `0` to `2^25`. |

- `x * xx + y * yx + tx` and `x * xy + y * yy + ty` make a window pixel of a flat
  one, also for a group in a group. The determinant is `1`: a reader accepts
  `0.99` to `1.01`. A quarter turn has only `0`, `1` and `-1` in it and moves by
  whole pixels.
- `w1..w4` of the command are the scissor in the window, as for any `PUSH_CLIP`.
  In the group a `PUSH_CLIP` is cut with the clips before it, back to `p6..p9`,
  and may lie outside the viewport. Rounded clips from outside go on cutting the
  group, each in the pixels of its own group.
- Groups are at most `4` deep, and hold no blur of section 16: such a panel is sent
  with its flat `bg`.
- A frame with a turned group is repainted in full, and so is the one after it.
- The Canvas host blurs a shadow alike in all directions also where the group is
  skewed. The shape it is thrown from is skewed.
- A host checks every rule before it draws and answers `UnsupportedFeature` to an
  entry that breaks one. `check_wire_abi_parity.py` puts the entries of
  `turn_test.mbt` through `nb_wire_turn`.

## 19. Optional text outlines

An entry that is given [`web_outlines`](../../packages/nativebit/platform/web_core/outline_port.mbt)
needs the [outline adapter](text_outlines.mjs): `connectOutlines` from
`./js/text_outlines.mjs`, passed to `startApp` as the decoder of section 11 is. It
answers for text in SVG pictures what CoreText and DirectWrite answer on the
desktops, described in [`nb_outline.h`](../common/nb_outline.h).

| Import | Contract |
|---|---|
| `text_outline(text: String, families: String, spans_u16: String, rtl: Bool) -> String` | Lay out one line and return the outlines of its letters. Both number lists are packed `f32`. Without text the answer is the work that a new letter costs, in units of 10 ns, or empty when the family is not installed. |

- A browser gives no outlines, so the adapter draws each new letter once at 128
  pixels to the em on a hidden 1024 by 1024 canvas and traces it. No other canvas
  is made. Outlines are kept until a web font loads, about two million numbers.
- Places come from a line of hidden text in the page, in a shadow root that the
  styles of the page do not reach.
- Arabic, Syriac, Mongolian and N'Ko letters join, so a word is traced as one.
- A glyph with colors of its own is reported as such and has no outline.
- A browser does not tell where underlines and raised letters go. The adapter
  answers what most fonts have.

### Box shadows

Capability 1024 (NB_CAP_SHADOW) enables NBEX kind 9 (NB_EXT_SHADOW). Each
entry targets DRAW_QUAD_RANGE(first, 1) with positive width and height. Its
quad supplies the box, radii, border width, offset, blur and shadow RGBA.
Ignore fill and border colors. p0 is signed f32 spread in physical pixels,
within ±2²⁴. p1 is 0 for an outer layer or 1 for inset. p2..p9 are zero.
Outer layers exclude the body. Inset layers clip the inverse caster to
the inside of the border. The engine emits back layers first. The packet
and the quad's reserved word stay unchanged for a single plain shadow.

### Composited groups

Capability 2048 (NB_CAP_GROUP) enables kind 10 (NB_EXT_GROUP) on PUSH_CLIP.
Its matching POP_CLIP draws the isolated layer once. p0..3 are the original
pixel box x,y,w,h (finite f32, magnitude at most 2^24, w,h positive),
p4..7 are left, top, right and bottom fades (f32 in 0..half that extent),
p8 is opacity (f32 in 0..1) and p9 is zero. Multiply both linear edge ramps
and opacity into premultiplied RGBA. A packet has up to 64 groups, nested up to two deep.
No group inside a turn and no backdrop blur within a group.
The boxEffects option on startApp enables compositing in Canvas.

### Picture matrix

Capability 4096 (NB_CAP_PICTURE_MATRIX) allows a SURFACE_QUAD with p4 = 1.
Its compressed matrix has f32 brightness b and contrast c (p5, p6 in 0..8)
and grayscale g (p7 in 0..1). p8 and p9 are zero. For straight sRGB x, apply
`clamp((b * mix(x, dot(x, [0.2126, 0.7152, 0.0722]), g) - 0.5) * c + 0.5, 0, 1)`
and keep alpha. Ordinary surfaces still have p4..9 zero.

### Visual records

Bit 8192 (`NB_CAP_VISUAL`) is set exactly when the u16 at byte 6 of NBEX
is nonzero. It counts up to 4096 records of 32 bytes after the stop table,
ordered by command ordinal. Absent records leave the packet unchanged.
The first two u32 words are command ordinal and operation.

Operation 1 requires DRAW_SHAPE. The other words are u32 UTF-16 start and
exclusive end, packed RGBA8, then f32 sigma, x offset and y offset in pixels.
Ranges are nonempty, ordered and disjoint except for up to four consecutive
copies of one range in front-to-back order. Sigma is in [0,100] and offsets
in [-16384,16384]. Check every field even when the optional Web hook is absent.

Operation 2 applies to DRAW_QUAD_RANGE or PUSH_CLIP, at most once per
command. Word 5 is the f32 corner smoothing in (0,1]. All other payload
words are zero. The Web hook samples the same implicit curve as
`nbCurve` in `platform/common/nb_visual.h`. Without the hook, corners
stay circular.


Operation 3 supplies a program for a GROUP or a color transform for a
SURFACE_QUAD, after any operation 2. Words 2–7 hold filter number,
blend number, packed RGBA8, f32 value, f32 dx and f32 dy. The blend
is identical across up to eight consecutive records, in W3C order
(normal, multiply, screen, overlay, darken, lighten, color-dodge,
color-burn, hard-light, soft-light, difference, exclusion, hue,
saturation, color, luminosity). Filter ids 0–10 mean identity, opacity,
brightness, contrast, saturation, grayscale, hue rotation in degrees,
invert, sepia, blur and drop shadow. Values are in [0,1], except 2–4
in [0,8], hue in [-360,360] and blur or shadow sigma in [0,100] px.
Only drop shadow uses color and offsets in [-16384,16384] px. Other
filters require these three words to be zero. A surface accepts only
ids 0–8 and normal blending. The host validates even without boxEffects.

For a surface the order is optional smoothing (2), optional tone (9), then
up to eight filters (3). Inside a group these records belong to the surface
command, never to the opening group command.

For one group the order is an optional curve (2), filters (3), path (4), picture (7 and its 8 rows), then projection (5 and 6). The path cuts the resolved picture in local coordinates and follows the projection.

Opcode 4 follows the filters on a group. Each vertex is
`[ordinal, 4, move, evenOdd, 0, 0, x, y]`, with finite normalized coordinates
of magnitude at most 16. The first vertex starts a contour. Each move closes
the last one. At most 512 vertices per group share one winding rule.
The group dimensions cannot exceed 8192 pixels. Without the optional hook
the whole masked subtree is hidden.

Perspective groups end the opening command's visual records with ops 5 and 6.
The twelve floats are a row-major homography from normalized local UV to
physical window pixels followed by three zeroes. All four corner denominators
must be positive. Capture in the flat box and apply ancestor clips on resolve.

Operation 9 sets exposure on a single-quad surface draw. It may follow
operation 2 for that command. Word 2 is the curve (0 raw, 1 Reinhard, 2
ACES approximation), word 5 the finite f32 exposure in [-24,24] stops.
Other payload words are zero. The optional wide renderer samples linear
premultiplied RGBA16F, applies gain and the curve on straight channels
before picture adjustments, and leaves the source texture unchanged.
