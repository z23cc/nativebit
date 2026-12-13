#include <android/font.h>
#include <android/font_matcher.h>
#include <android/system_fonts.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <jni.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <type_traits>
#include <vector>

namespace {
struct FontApi {
#define FONT_API(name, signature) \
  using name##_fn = signature; \
  name##_fn name = nullptr;
#include "font_api.inc"
#undef FONT_API
};

#if __ANDROID_API__ >= 29
#define FONT_API(name, signature) static_assert(std::is_same_v<decltype(&::name), signature>);
#include "font_api.inc"
#undef FONT_API
#endif

uint64_t now_ns() {
  timespec time{};
  clock_gettime(CLOCK_MONOTONIC, &time);
  return static_cast<uint64_t>(time.tv_sec) * 1000000000 + time.tv_nsec;
}

std::string micros(double nanos) {
  char number[48];
  std::snprintf(number, sizeof(number), "%.3f", nanos / 1000.0);
  return number;
}

std::string timing(std::vector<uint64_t> samples) {
  if (samples.empty()) {
    return "null";
  }
  std::sort(samples.begin(), samples.end());
  const size_t n = samples.size();
  const double median = (static_cast<double>(samples[(n - 1) / 2]) + samples[n / 2]) / 2;
  const size_t p95 = (95 * n + 99) / 100 - 1;
  return "{\"samples\":" + std::to_string(n) + ",\"p50_us\":" + micros(median)
      + ",\"p95_us\":" + micros(samples[p95]) + "}";
}

std::string quoted(const char* input) {
  if (input == nullptr) {
    return "null";
  }
  std::string output = "\"";
  for (const unsigned char* p = reinterpret_cast<const unsigned char*>(input); *p; ++p) {
    if (*p == '"' || *p == '\\') {
      output += '\\';
    }
    if (*p < 32) {
      char escape[7];
      std::snprintf(escape, sizeof(escape), "\\u%04x", static_cast<unsigned>(*p));
      output += escape;
    } else {
      output += static_cast<char>(*p);
    }
  }
  return output + '"';
}

void append(std::string& list, const std::string& item) {
  if (!list.empty()) {
    list += ',';
  }
  list += item;
}

constexpr uint16_t be16(const uint8_t* data) {
  return static_cast<uint16_t>(data[0] << 8 | data[1]);
}

constexpr uint32_t be32(const uint8_t* data) {
  return static_cast<uint32_t>(be16(data)) << 16 | be16(data + 2);
}

// A v1 table can also contain v0 definitions. Only a matching BaseGlyphPaintRecord
// identifies a v1 paint graph. Return 0 for no match and -1 for a malformed lookup.
constexpr int colr_v1_paint(const uint8_t* table, size_t bytes, int glyph) {
  if (bytes < 34) return -1;
  const size_t offset = be32(table + 14);
  if (!offset) return 0;
  if (offset < 34 || offset > bytes - 4) return -1;
  const uint8_t* list = table + offset;
  const size_t size = bytes - offset;
  const size_t count = be32(list);
  if (count > (size - 4) / 6) return -1;
  size_t lo = 0, hi = count;
  while (lo < hi) {
    const size_t mid = lo + (hi - lo) / 2;
    const uint8_t* record = list + 4 + mid * 6;
    const int id = be16(record);
    if (id == glyph) {
      // Paint offsets are relative to BaseGlyphList, not the record or COLR.
      const size_t paint = be32(record + 2);
      if (paint < 4 + 6 * count || paint >= size) return -1;
      return list[paint] >= 1 && list[paint] <= 32 ? list[paint] : -1;
    }
    if (id < glyph) lo = mid + 1;
    else hi = mid;
  }
  return 0;
}

// The dual-ABI build runs these lookup checks even when no Android font is available.
static_assert([] {
  uint8_t table[52]{};
  table[17] = 34; // BaseGlyphList follows the v1 header.
  table[37] = 2;
  table[39] = 7;
  table[43] = 16; // 4-byte count + two 6-byte records.
  table[45] = 11;
  table[49] = 17;
  table[50] = 1;
  table[51] = 10;
  return colr_v1_paint(table, sizeof(table), 7) == 1 &&
         colr_v1_paint(table, sizeof(table), 11) == 10 &&
         colr_v1_paint(table, sizeof(table), 9) == 0 &&
         colr_v1_paint(table, 51, 11) == -1 &&
         colr_v1_paint(table, 49, 7) == -1;
}(), "COLR v1 glyph offsets and bounds");

std::string sfnt(const uint8_t* file, size_t size, size_t face, int glyph = -1) {
  constexpr const char* kTags[] = {
      "glyf", "CFF ", "CFF2", "CBDT", "CBLC", "COLR", "CPAL", "sbix", "SVG ", "GSUB", "GPOS"};
  size_t offset = 0;
  if (size >= 12 && std::memcmp(file, "ttcf", 4) == 0) {
    const size_t faces = be32(file + 8);
    if (face >= faces || faces > (size - 12) / 4) {
      return "{\"error\":\"invalid TTC face directory\"}";
    }
    offset = be32(file + 12 + face * 4);
  } else if (face != 0) {
    return "{\"error\":\"unexpected face index for standalone SFNT\"}";
  }
  if (offset > size || size - offset < 12) {
    return "{\"error\":\"truncated SFNT header\"}";
  }
  const uint8_t* header = file + offset;
  if (be32(header) != 0x00010000 && std::memcmp(header, "OTTO", 4) != 0
      && std::memcmp(header, "true", 4) != 0) {
    return "{\"error\":\"unrecognized SFNT version\"}";
  }
  const size_t tables = be16(header + 4);
  if (tables > (size - offset - 12) / 16) {
    return "{\"error\":\"truncated SFNT table directory\"}";
  }
  std::string tags;
  int colr_version = -1;
  int paint = 0;
  for (size_t i = 0; i < tables; ++i) {
    const uint8_t* record = header + 12 + 16 * i;
    const size_t start = be32(record + 8);
    const size_t bytes = be32(record + 12);
    if (start > size || bytes > size - start) {
      return "{\"error\":\"SFNT table extends past file\"}";
    }
    for (const char* tag : kTags) {
      if (std::memcmp(record, tag, 4) == 0) {
        append(tags, quoted(tag));
      }
    }
    if (std::memcmp(record, "COLR", 4) == 0) {
      if (bytes < 2) {
        return "{\"error\":\"truncated COLR version\"}";
      }
      colr_version = be16(file + start);
      if (glyph >= 0 && colr_version == 1) {
        paint = colr_v1_paint(file + start, bytes, glyph);
        if (paint < 0) return "{\"error\":\"invalid COLR base glyph or paint offset\"}";
      }
    }
  }
  return "{\"table_count\":" + std::to_string(tables) + ",\"tags\":[" + tags
      + "],\"colr_version\":" + (colr_version < 0 ? "null" : std::to_string(colr_version))
      + (glyph < 0 ? "" : ",\"paint_format\":" + std::to_string(paint)) + '}';
}

std::string probe_file(const char* path, size_t face) {
  constexpr int kSamples = 31;
  std::vector<uint64_t> opens;
  std::vector<uint64_t> maps;
  opens.reserve(kSamples);
  maps.reserve(kSamples);
  std::string table_report = "null";
  int error = 0;
  const char* failure = nullptr;
  size_t size = 0;
  bool readable = false;
  uint64_t first_touch_and_parse = 0;
  for (int sample = 0; sample < kSamples; ++sample) {
    const uint64_t open_start = now_ns();
    const int fd = open(path, O_RDONLY | O_CLOEXEC);
    const uint64_t open_end = now_ns();
    if (fd < 0) {
      error = errno;
      failure = "open";
      break;
    }
    opens.push_back(open_end - open_start);
    struct stat stat_buffer{};
    const int stat_result = fstat(fd, &stat_buffer);
    if (stat_result != 0 || stat_buffer.st_size <= 0) {
      error = stat_result != 0 ? errno : EINVAL;
      failure = "fstat";
      close(fd);
      break;
    }
    size = static_cast<size_t>(stat_buffer.st_size);
    const uint64_t map_start = now_ns();
    void* data = mmap(nullptr, size, PROT_READ, MAP_PRIVATE, fd, 0);
    const uint64_t map_end = now_ns();
    if (data == MAP_FAILED) {
      error = errno;
      failure = "mmap";
      close(fd);
      break;
    }
    maps.push_back(map_end - map_start);
    if (sample == 0) {
      const uint64_t parse_start = now_ns();
      table_report = sfnt(static_cast<const uint8_t*>(data), size, face);
      first_touch_and_parse = now_ns() - parse_start;
      readable = true;
    }
    munmap(data, size);
    close(fd);
  }
  return "{\"readable\":" + std::string(readable ? "true" : "false")
      + ",\"bytes\":" + std::to_string(size)
      + ",\"first_open_us\":" + (opens.empty() ? "null" : micros(opens.front()))
      + ",\"first_mmap_us\":" + (maps.empty() ? "null" : micros(maps.front()))
      + ",\"open\":" + timing(opens) + ",\"mmap\":" + timing(maps)
      + ",\"first_touch_and_parse_us\":" + (readable ? micros(first_touch_and_parse) : "null")
      + ",\"sfnt\":" + table_report + ",\"failure\":" + quoted(failure)
      + ",\"errno\":" + std::to_string(error) + '}';
}

struct FontResults {
  const FontApi& api;
  std::map<std::pair<std::string, size_t>, size_t> file_ids;
  std::string files;

  std::string describe(const AFont* font) {
    const char* path = api.AFont_getFontFilePath(font);
    const size_t face = api.AFont_getCollectionIndex(font);
    auto [entry, inserted] = file_ids.try_emplace({path, face}, file_ids.size());
    const std::string id = std::to_string(entry->second);
    if (inserted) {
      append(files, "{\"id\":" + id + ",\"path\":" + quoted(path)
          + ",\"collection_index\":" + std::to_string(face)
          + ",\"access\":" + probe_file(path, face) + '}');
    }
    return "{\"file_id\":" + id + ",\"locale\":" + quoted(api.AFont_getLocale(font))
        + ",\"weight\":" + std::to_string(api.AFont_getWeight(font)) + '}';
  }
};

std::string enumerate(const FontApi& api, FontResults& result) {
  ASystemFontIterator* iterator = api.ASystemFontIterator_open();
  if (iterator == nullptr) {
    return "{\"status\":\"iterator_open_failed\"}";
  }
  constexpr const char* kCjkNames[] = {"CJK", "NotoSansSC", "NotoSansJP", "NotoSansTC"};
  size_t fonts = 0;
  size_t cjk = 0;
  size_t emoji = 0;
  std::string candidates;
  while (AFont* font = api.ASystemFontIterator_next(iterator)) {
    ++fonts;
    const char* path = api.AFont_getFontFilePath(font);
    const char* locale = api.AFont_getLocale(font);
    bool is_cjk = locale != nullptr && (std::strstr(locale, "zh") != nullptr || std::strstr(locale, "ja") != nullptr);
    for (const char* name : kCjkNames) {
      is_cjk |= std::strstr(path, name) != nullptr;
    }
    const bool is_emoji = std::strstr(path, "Emoji") != nullptr;
    cjk += is_cjk;
    emoji += is_emoji;
    if (is_cjk || is_emoji) {
      append(candidates, "{\"kind\":\"" + std::string(is_emoji ? "emoji" : "cjk")
          + "\",\"font\":" + result.describe(font) + '}');
    }
    api.AFont_close(font);
  }
  api.ASystemFontIterator_close(iterator);
  return "{\"status\":\"ok\",\"total_faces\":" + std::to_string(fonts)
      + ",\"cjk_candidate_faces\":" + std::to_string(cjk)
      + ",\"emoji_candidate_faces\":" + std::to_string(emoji)
      + ",\"candidates\":[" + candidates + "]}";
}

bool splits_surrogate(const std::vector<uint16_t>& text, uint32_t offset) {
  return offset > 0 && offset < text.size()
      && text[offset - 1] >= 0xD800 && text[offset - 1] <= 0xDBFF
      && text[offset] >= 0xDC00 && text[offset] <= 0xDFFF;
}

std::string match_case(const FontApi& api, AFontMatcher* matcher, FontResults& result,
                       const char* name, const char* locales, const char* family, const char16_t* source) {
  constexpr int kIterations = 100;
  const std::vector<uint16_t> text(source, source + std::char_traits<char16_t>::length(source));
  const uint32_t length = static_cast<uint32_t>(text.size());
  api.AFontMatcher_setLocales(matcher, locales);
  std::vector<uint64_t> warm_calls;
  warm_calls.reserve(kIterations * length);
  uint64_t first_match = 0;
  std::string first_runs;
  int failed_paragraphs = 0;
  for (int iteration = 0; iteration <= kIterations; ++iteration) {
    uint32_t offset = 0;
    while (offset < length) {
      uint32_t run = 0;
      const uint64_t start = now_ns();
      AFont* font = api.AFontMatcher_match(matcher, family, text.data() + offset, length - offset, &run);
      const uint64_t elapsed = now_ns() - start;
      if (iteration == 0 && offset == 0) {
        first_match = elapsed;
      }
      if (font == nullptr || run == 0 || run > length - offset || splits_surrogate(text, offset + run)) {
        api.AFont_close(font);
        ++failed_paragraphs;
        break;
      }
      if (iteration == 0) {
        append(first_runs, "{\"start\":" + std::to_string(offset) + ",\"length\":" + std::to_string(run)
            + ",\"font\":" + result.describe(font) + '}');
      } else {
        warm_calls.push_back(elapsed);
      }
      api.AFont_close(font);
      offset += run;
    }
  }
  return "{\"case\":" + quoted(name) + ",\"locales\":" + quoted(locales) + ",\"family\":" + quoted(family)
      + ",\"utf16_length\":" + std::to_string(length) + ",\"first_match_us\":" + micros(first_match)
      + ",\"warm_iterations\":" + std::to_string(kIterations) + ",\"warm_call\":" + timing(warm_calls)
      + ",\"failed_iterations_including_first\":" + std::to_string(failed_paragraphs)
      + ",\"first_runs\":[" + first_runs + "]}";
}

std::string probe(int sdk) {
  void* library = dlopen("libandroid.so", RTLD_NOW | RTLD_LOCAL);
  if (library == nullptr) {
    return "{\"status\":\"dlopen_failed\",\"error\":" + quoted(dlerror()) + '}';
  }
  FontApi api;
  std::string missing;
#define FONT_API(name, signature) \
  api.name = reinterpret_cast<decltype(api.name)>(dlsym(library, #name)); \
  if (api.name == nullptr) append(missing, quoted(#name));
#include "font_api.inc"
#undef FONT_API
  if (sdk < 29 || !missing.empty()) {
    dlclose(library);
    return "{\"status\":\"" + std::string(sdk < 29 ? "below_api_29" : "missing_exports")
        + "\",\"missing_symbols\":[" + missing + "]}";
  }

  FontResults results{api, {}, {}};
  const std::string enumeration = enumerate(api, results);
  std::string matches;
  AFontMatcher* matcher = api.AFontMatcher_create();
  if (matcher != nullptr) {
    append(matches, match_case(api, matcher, results, "ascii", "en-US", "monospace", u"fn office(file)"));
    append(matches, match_case(api, matcher, results, "zh_hans", "zh-Hans,ja", "sans-serif", u"骨编辑器"));
    append(matches, match_case(api, matcher, results, "ja", "ja,zh-Hans", "sans-serif", u"骨編集候補"));
    append(matches, match_case(api, matcher, results, "bidi", "ar,he,en-US", "sans-serif", u"السَّلَامُ 123 עברית"));
    append(matches, match_case(api, matcher, results, "emoji", "en-US", "sans-serif", u"👨‍👩‍👧‍👦 👩🏽‍💻 👍🏽 🏳️‍🌈 🇨🇳"));
    append(matches, match_case(api, matcher, results, "mixed", "zh-Hans,en-US", "sans-serif", u"work 编辑 👩🏽‍💻"));
    api.AFontMatcher_destroy(matcher);
  }
  dlclose(library);
  return "{\"status\":\"" + std::string(matcher == nullptr ? "matcher_create_failed" : "ok")
      + "\",\"enumeration\":" + enumeration + ",\"matches\":[" + matches + "],\"files\":["
      + results.files + "]}";
}

std::string font_tables(const char* path, size_t face, int glyph) {
  const int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) {
    return "{\"error\":\"open\",\"errno\":" + std::to_string(errno) + '}';
  }
  struct stat stat_buffer{};
  std::string result;
  if (fstat(fd, &stat_buffer) != 0 || stat_buffer.st_size <= 0) {
    result = "{\"error\":\"fstat\"}";
  } else {
    const auto size = static_cast<size_t>(stat_buffer.st_size);
    void* data = mmap(nullptr, size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (data == MAP_FAILED) {
      result = "{\"error\":\"mmap\",\"errno\":" + std::to_string(errno) + '}';
    } else {
      result = sfnt(static_cast<const uint8_t*>(data), size, face, glyph);
      munmap(data, size);
    }
  }
  close(fd);
  return result;
}

jbyteArray utf8_bytes(JNIEnv* env, const std::string& result) {
  const auto size = static_cast<jsize>(result.size());
  jbyteArray bytes = env->NewByteArray(size);
  if (bytes != nullptr) {
    env->SetByteArrayRegion(bytes, 0, size, reinterpret_cast<const jbyte*>(result.data()));
  }
  return bytes;
}
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_dev_nativebit_textspike_NativeBench_fontTables(JNIEnv* env, jclass, jstring path, jint face,
                                                   jint glyph) {
  const char* chars = path == nullptr || face < 0 ? nullptr : env->GetStringUTFChars(path, nullptr);
  if (chars == nullptr) {
    return utf8_bytes(env, "{\"error\":\"invalid argument\"}");
  }
  const std::string result = font_tables(chars, static_cast<size_t>(face), glyph);
  env->ReleaseStringUTFChars(path, chars);
  return utf8_bytes(env, result);
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_dev_nativebit_textspike_NativeBench_systemFonts(JNIEnv* env, jclass, jint sdk) {
  return utf8_bytes(env, probe(sdk));
}
