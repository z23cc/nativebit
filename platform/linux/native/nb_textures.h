#pragma once
struct Surface {
  int w, h;
  GLuint texture;
  bool privateStorage, floating = false;
  uint64_t revision = 1;

  bool resize(int width, int height) {
    GLuint next = 0;
    glGenTextures(1, &next);
    glBindTexture(GL_TEXTURE_2D, next);
    glTexStorage2D(GL_TEXTURE_2D, 1, floating ? GL_RGBA16F : GL_SRGB8_ALPHA8, width, height);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    if (glGetError() != GL_NO_ERROR) {
      glDeleteTextures(1, &next);
      return false;
    }
    GLuint fb;
    glGenFramebuffers(1, &fb);
    glBindFramebuffer(GL_FRAMEBUFFER, fb);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, next, 0);
    glDisable(GL_SCISSOR_TEST);
    glClearColor(0, 0, 0, 0);
    glClear(GL_COLOR_BUFFER_BIT);
    glDeleteFramebuffers(1, &fb);
    if (glGetError() != GL_NO_ERROR) {
      glDeleteTextures(1, &next);
      return false;
    }
    if (texture) {
      glDeleteTextures(1, &texture);
      ++revision;
    }
    texture = next;
    w = width;
    h = height;
    return true;
  }
};

struct Icon {
  int w, h;
  std::vector<uint8_t> mask;
  float x = 0, y = 0;
};

struct Textures {
  uint32_t next = 1, epoch = 1;
  std::unordered_map<uint32_t, Surface> surfaces;
  std::unordered_map<uint32_t, Icon> icons;
  GLuint atlas = 0;
  bool dirty = false;

  bool pack() {
    if (!dirty && atlas) return true;
    GLint maxSize = 0;
    glGetIntegerv(GL_MAX_TEXTURE_SIZE, &maxSize);
    int size = 256;
    for (; size <= maxSize; size *= 2) {
      int x = 0, y = 0, bottom = 0;
      for (auto &[id, icon] : icons) {
        if (x + icon.w + 2 > size) { x = 0; y = bottom; }
        bottom = std::max(bottom, y + icon.h + 2);
        if (icon.w + 2 > size) bottom = size + 1;
        if (bottom > size) break;
        icon.x = x + 1;
        icon.y = y + 1;
        x += icon.w + 2;
      }
      if (bottom <= size) break;
    }
    if (size > maxSize) return false;
    std::vector<uint8_t> data(size_t(size) * size);
    for (const auto &[id, icon] : icons)
      for (int row = 0; row < icon.h; ++row)
        std::memcpy(data.data() + (int(icon.y) + row) * size + int(icon.x),
                    icon.mask.data() + row * icon.w, icon.w);
    if (!atlas) glGenTextures(1, &atlas);
    glBindTexture(GL_TEXTURE_2D, atlas);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_R8, size, size, 0, GL_RED, GL_UNSIGNED_BYTE, data.data());
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    dirty = glGetError() != GL_NO_ERROR;
    return !dirty;
  }
};
