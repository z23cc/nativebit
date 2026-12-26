///|
/// A fault code in words, for whoever has to repair the app.
pub struct Explanation {
  /// The code as it is printed and searched for, `NB0101`.
  name : String
  what : String
  cause : String
  fix : String
}

///|
pub fn explain(code : @signal.FaultCode) -> Explanation {
  let (what, cause, fix) = match code {
    EffectNeverEnds =>
      (
        "An effect keeps triggering itself. It is stopped until something else changes what it reads.",
        "It writes a signal that it also reads, directly or through another effect or a memo, or it creates its own successor each time it runs.",
        "Derive the value with `memo` instead of writing it, read with `peek` what must not run the effect again, or write only when the value really differs.",
      )
    LayoutNeverEnds =>
      (
        "The layout never comes to rest. What follows it keeps changing it, so the last layout is shown.",
        "A reader of `watch_layout` or `watch_window_rect` sets a size, a text or a condition that moves the watched node again.",
        "Watch a node whose size does not depend on the value read from it, or round the value before it is written.",
      )
    TurnNeverEnds =>
      (
        "The window does not come to rest. Every round of effects, layers and focus moves caused another one, 256 times.",
        "The content of a layer opens a new layer each time it is built, or a callback of a change makes the same change again.",
        "Declare a layer once, next to what owns it, and let a signal decide when it shows. Open it, or move the focus, where the event is handled.",
      )
    FrameInsideFrame =>
      (
        "A frame was asked for inside a frame. The inner one did nothing.", "`frame` or `frame_ext` was called from an effect, a frame hook or `submit`.",
        "Ask for the frame after the outer call has returned. A signal write is enough to make the window draw again.",
      )
    ChangedInSubmit =>
      (
        "The tree was changed while the window was taking a frame. What it changed is drawn by the next frame. Until then a click or a key may find it in a state the window does not show yet.",
        "`submit` disposed a scope, added a node or a binding, or wrote to a node directly.",
        "Do it after the frame has returned, write a signal, or wrap it in `driver.invoke_app`, which waits for the end of the frame.",
      )
  }
  {
    name: "NB" + code.number().to_string().pad_start(4, '0'),
    what,
    cause,
    fix,
  }
}

///|
/// The whole message for one mistake, on a few lines. `node` says which node it is about in words the
/// app gave it, when the caller knows some.
pub fn text(fault : @signal.Fault, node? : String) -> String {
  let { name, what, cause, fix, } = explain(fault.code)
  let at = match (node, fault.node) {
    (Some(words), _) => "\n  Node: \{words}"
    (None, Some(id)) => "\n  Node: slot \{id.idx}, generation \{id.gen}"
    (None, None) => ""
  }
  "\{name} \{what}\n  Cause: \{cause}\n  Fix: \{fix}\{at}\n  More: docs/faults.md#\{name.to_lower()}"
}
