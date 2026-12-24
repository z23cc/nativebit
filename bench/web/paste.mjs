// Run in the page to count what has reached the real clipboard, which is a moment after the key.
export function countClipboardWrites() {
  const clipboard = navigator.clipboard, write = clipboard.writeText;
  window.__clipboardWrites = 0;
  clipboard.writeText = async text => {
    await write.call(clipboard, text);
    window.__clipboardWrites++;
  };
}

// Run in the page so focus and the late clipboard result land in the same rAF batch. The event is
// made up: a real one carries its text, and only one without text makes the host read it late.
export async function pasteDuringFocusChange({ x, y, marker }) {
  const target = document.activeElement;
  const canvas = document.getElementById("workbench");
  const clipboard = navigator.clipboard;
  const saved = Object.getOwnPropertyDescriptor(clipboard, "readText");
  try {
    let finish;
    Object.defineProperty(clipboard, "readText", {
      configurable: true, value: () => new Promise(resolve => { finish = resolve; }),
    });
    target.dispatchEvent(new ClipboardEvent("paste", { cancelable: true }));
    for (const type of ["pointerdown", "pointerup"]) {
      canvas.dispatchEvent(new PointerEvent(type, {
        pointerId: 42, pointerType: "mouse", isPrimary: true, button: 0,
        clientX: x, clientY: y, cancelable: true,
      }));
    }
    finish(marker);
    await Promise.resolve();
  } finally {
    if (saved) Object.defineProperty(clipboard, "readText", saved);
    else delete clipboard.readText;
  }
}
