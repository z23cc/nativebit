const pngPrefix = "data:image/png;base64,";
const pngSignature = Buffer.from("89504e470d0a1a0a", "hex");
const actionableRoles = new Set([
  "button", "checkbox", "combobox", "link", "menuitem", "menuitemcheckbox",
  "menuitemradio", "option", "radio", "scrollbar", "searchbox", "slider",
  "spinbutton", "switch", "tab", "textbox", "treeitem",
]);

function pngBuffer(dataUrl, source) {
  if (!dataUrl.startsWith(pngPrefix)) {
    throw new Error(`Could not encode ${source} as PNG. Check the canvas dimensions.`);
  }
  return Buffer.from(dataUrl.slice(pngPrefix.length), "base64");
}

function pngDataUrl(buffer, source) {
  if (!Buffer.isBuffer(buffer) || !buffer.subarray(0, 8).equals(pngSignature)) {
    throw new Error(`Invalid ${source} PNG. Provide a valid PNG file.`);
  }
  return pngPrefix + buffer.toString("base64");
}

export async function capture(page) {
  const dataUrl = await page.evaluate(() => {
    const canvas = document.querySelector("#app");
    if (!(canvas instanceof HTMLCanvasElement) || !canvas.width || !canvas.height) {
      throw new Error("Cannot capture #app. Wait for the app canvas to render with nonzero dimensions.");
    }
    try {
      return canvas.toDataURL("image/png");
    } catch (error) {
      throw new Error(`Cannot capture #app as PNG: ${error.message}`);
    }
  });
  return pngBuffer(dataUrl, "#app");
}

export async function compare(page, actualBuffer, baselineBuffer) {
  const actual = pngDataUrl(actualBuffer, "actual");
  const baseline = pngDataUrl(baselineBuffer, "baseline");
  const result = await page.evaluate(async ({ actual, baseline }) => {
    async function decode(url, source) {
      const image = new Image();
      image.src = url;
      try {
        await image.decode();
      } catch {
        throw new Error(`Could not decode ${source} PNG. Replace it with a valid PNG file.`);
      }
      return image;
    }

    const actualImage = await decode(actual, "actual");
    const baselineImage = await decode(baseline, "baseline");
    const { naturalWidth: width, naturalHeight: height } = actualImage;
    const { naturalWidth: baselineWidth, naturalHeight: baselineHeight } = baselineImage;
    if (width !== baselineWidth || height !== baselineHeight) {
      throw new Error(
        `PNG dimensions differ: actual ${width}×${height}, baseline ${baselineWidth}×${baselineHeight}. ` +
        "Use the same viewport and canvas scale as the baseline.",
      );
    }

    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    if (!ctx) throw new Error("Could not create a 2D canvas context for PNG comparison.");
    ctx.globalCompositeOperation = "copy";
    ctx.drawImage(baselineImage, 0, 0);
    const { data: expected } = ctx.getImageData(0, 0, width, height);
    ctx.drawImage(actualImage, 0, 0);
    const pixels = ctx.getImageData(0, 0, width, height);
    const { data } = pixels;

    let differentPixels = 0;
    for (let i = 0; i < data.length; i += 4) {
      if (data[i] !== expected[i] || data[i + 1] !== expected[i + 1] ||
          data[i + 2] !== expected[i + 2] || data[i + 3] !== expected[i + 3]) {
        differentPixels++;
        data[i] = 255;
        data[i + 1] = 0;
        data[i + 2] = 255;
      } else {
        const gray = 32 + (data[i] + data[i + 1] + data[i + 2]) / 12;
        data[i] = gray;
        data[i + 1] = gray;
        data[i + 2] = gray;
      }
      data[i + 3] = 255;
    }

    let diff = null;
    if (differentPixels) {
      ctx.putImageData(pixels, 0, 0);
      diff = canvas.toDataURL("image/png");
    }
    return { width, height, differentPixels, totalPixels: width * height, diff };
  }, { actual, baseline });
  return { ...result, diff: result.diff === null ? null : pngBuffer(result.diff, "visual diff") };
}

export function auditLayout(tree, surface) {
  const { x: left = 0, y: top = 0, width, height } = surface ?? { width: 0, height: 0 };
  const warnings = [];
  for (const { id, role, disabled, bounds } of tree.nodes) {
    if (disabled || !actionableRoles.has(role)) continue;
    const { x, y, width: w, height: h } = bounds ?? {};
    const right = x + w;
    const bottom = y + h;
    let kind;
    if (![x, y, w, h, right, bottom].every(Number.isFinite) || w <= 0 || h <= 0) {
      kind = "invalid";
    } else if (!width || !height || right <= left || bottom <= top ||
               x >= left + width || y >= top + height) {
      kind = "offscreen";
    } else if (x < left || y < top || right > left + width || bottom > top + height) {
      kind = "clipped";
    }
    if (kind) warnings.push({ id, kind, role, bounds });
  }
  return warnings;
}
