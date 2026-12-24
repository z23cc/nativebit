#pragma once
// Include inside the decoder's private namespace. APNG/WebP offsets and single-frame files.
using Data = std::vector<uint8_t>;
struct Part {
  uint32_t x, y, w, h, disposal;
  bool over;
  size_t begin, end;
};
struct Animation {
  bool png = false;
  uint32_t w = 0, h = 0;
  std::vector<Part> frames;
  Data shared;
};

uint32_t be(const uint8_t *p) {
  return uint32_t{p[0]} << 24 | uint32_t{p[1]} << 16 | uint32_t{p[2]} << 8 | p[3];
}
uint32_t le24(const uint8_t *p) { return p[0] | uint32_t{p[1]} << 8 | uint32_t{p[2]} << 16; }
void put(Data &out, uint32_t v) {
  for (int i = 24; i >= 0; i -= 8)
    out.push_back(static_cast<uint8_t>(v >> i));
}
uint32_t checksum(const uint8_t *p, size_t n) {
  uint32_t crc = ~0U;
  for (; n; --n) {
    crc ^= *p++;
    for (int i = 0; i < 8; ++i)
      crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320U : 0U);
  }
  return ~crc;
}

// Only offsets are kept per frame. Reading a patch never copies any other frame's pixels.
bool index_frames(const Data &b, Animation &a) {
  if (b.size() < 33) return true;
  a.png = !memcmp(b.data(), "\x89PNG\r\n\x1a\n", 8);
  if (a.png) {
    a.w = be(&b[16]);
    a.h = be(&b[20]);
  } else {
    if (memcmp(b.data(), "RIFF", 4) || memcmp(&b[8], "WEBPVP8X", 8) || !(b[20] & 2)) return true;
    a.w = le24(&b[24]) + 1;
    a.h = le24(&b[27]) + 1;
  }
  size_t at = a.png ? 33 : 30;
  bool active = !a.png;
  size_t end = b.size();
  if (!a.png) {
    end = 8ULL + (le24(&b[4]) | (uint32_t{b[7]} << 24));
    if (end < at || end > b.size()) return false;
  }
  uint32_t count = 0, sequence = 0;
  while (end - at >= 8) {
    const uint8_t *tag = &b[at] + (a.png ? 4 : 0);
    const uint32_t n = a.png ? be(&b[at]) : le24(tag + 4) | (uint32_t{tag[7]} << 24);
    const size_t next = at + 8 + size_t{n} + (a.png ? 4 : n & 1U);
    if (next > end) return false;
    const uint8_t *p = b.data() + at + 8;
    if (a.png && !memcmp(tag, "IDAT", 4) && !active) return true;
    if (a.png && !memcmp(tag, "IEND", 4)) {
      end = at;
      if (n || a.frames.size() != count) return false;
      break;
    }
    if (a.png && !memcmp(tag, "acTL", 4)) {
      if (n != 8 || active) return false;
      active = true;
      count = be(p);
    }
    if (a.png && (!memcmp(tag, "fcTL", 4) || !memcmp(tag, "fdAT", 4)) &&
        (n < 4 || be(p) != sequence++)) return false;
    if (a.png && active && checksum(tag, n + 4) != be(p + n)) return false;
    if (a.png && !memcmp(tag, "fcTL", 4)) {
      if (!active || n != 26 || p[24] > 2 || p[25] > 1) return false;
      a.frames.push_back(
          {be(p + 12), be(p + 16), be(p + 4), be(p + 8), p[24] + 1U, p[25] != 0, next, next});
    } else if (!a.png && !memcmp(tag, "ANMF", 4)) {
      if (n < 24) return false;
      a.frames.push_back({2 * le24(p), 2 * le24(p + 3), le24(p + 6) + 1, le24(p + 9) + 1,
                          1U + (p[15] & 1U), !(p[15] & 2), at + 24, at + 8 + n});
    } else if (a.png && (!memcmp(tag, "IDAT", 4) || !memcmp(tag, "fdAT", 4))) {
      if (!a.frames.empty()) a.frames.back().end = next;
    } else if (a.png &&
               (!memcmp(tag, "PLTE", 4) || !memcmp(tag, "tRNS", 4) || !memcmp(tag, "iCCP", 4))) {
      a.shared.insert(a.shared.end(), b.data() + at, b.data() + next);
    }
    if (a.frames.size() > 10000) return false;
    at = next;
  }
  if (!active) return true;
  for (const auto &f : a.frames) {
    if (!f.w || !f.h || f.w > a.w || f.h > a.h || f.x > a.w - f.w || f.y > a.h - f.h ||
        f.end <= f.begin)
      return false;
  }
  return !a.frames.empty() && at == end && uint64_t{a.w} * a.h <= 67108864;
}

Data patch(const Data &b, const Animation &a, const Part &f) {
  if (!a.png) {
    Data out{'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'E', 'B', 'P'};
    if (!memcmp(&b[f.begin], "ALPH", 4)) {
      out.insert(out.end(), {'V', 'P', '8', 'X', 10, 0, 0, 0, 16, 0, 0, 0});
      for (uint32_t side : {f.w, f.h})
        for (int i = 0; i < 24; i += 8)
          out.push_back(static_cast<uint8_t>((side - 1) >> i));
    }
    out.insert(out.end(), b.data() + f.begin, b.data() + f.end);
    const auto size = static_cast<uint32_t>(out.size() - 8);
    memcpy(out.data() + 4, &size, 4);
    return out;
  }
  Data out(b.begin(), b.begin() + 16);
  put(out, f.w);
  put(out, f.h);
  out.insert(out.end(), b.begin() + 24, b.begin() + 29);
  put(out, checksum(&out[12], 17));
  out.insert(out.end(), a.shared.begin(), a.shared.end());
  for (size_t i = f.begin; i < f.end;) {
    const uint32_t n = be(&b[i]);
    const uint8_t *tag = &b[i + 4];
    if (!memcmp(tag, "IDAT", 4)) out.insert(out.end(), b.data() + i, b.data() + i + n + 12);
    if (!memcmp(tag, "fdAT", 4)) {
      if (n < 4) return {};
      put(out, n - 4);
      out.insert(out.end(), {'I', 'D', 'A', 'T'});
      out.insert(out.end(), tag + 8, tag + 4 + n);
      put(out, checksum(out.data() + out.size() - n, n));
    }
    i += n + 12;
  }
  put(out, 0);
  put(out, 0x49454e44);
  put(out, 0xae426082);
  return out;
}
