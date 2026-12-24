#include "../nb_pdf.h"
#include <cassert>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>
#include <cstdlib>
static int wait_pdf(int64_t h) {
  for (int i = 0; i < 2000; ++i) {
    int n = nb_pdf_poll(h);
    if (n) return n;
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
  }
  return 0;
}
static int64_t load(const std::string &s, const char *password = "") {
  return nb_pdf_open((const uint8_t *)s.data(), int(s.size()), (const uint8_t *)password,
                     int(strlen(password)));
}
static std::string
example(std::string ops = "1 0 0 rg 10 10 40 30 re f BT /F1 18 Tf 20 90 Td (Map) Tj ET\n",
        std::string geometry = "[0 0 240 120]", std::string cmap = "") {
  std::vector<std::string> obj = {
      "<< /Type /Catalog /Pages 2 0 R /Outlines 7 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      ("<< /Type /Page /Parent 2 0 R /MediaBox " + geometry +
       " /Resources << /Font << /F1 5 0 R >> >> "
       "/Contents 4 0 R /Annots [6 0 R] >>"),
      "<< /Length " + std::to_string(ops.size()) + " >>\nstream\n" + ops + "endstream",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      "<< /Type /Annot /Subtype /Link /Rect [20 80 60 110] /A << /S /URI /URI (https://example.org) >> >>",
      "<< /Type /Outlines /Count 1 /First 8 0 R /Last 8 0 R >>",
      "<< /Title (Start) /Parent 7 0 R /Dest [3 0 R /Fit] >>"};
  if (!cmap.empty()) {
    obj[4] = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 9 0 R >>";
    obj.push_back("<< /Length " + std::to_string(cmap.size()) + " >>\nstream\n" + cmap + "endstream");
  }
  auto count = std::to_string(obj.size() + 1);
  std::string s = "%PDF-1.5\n", xref = "xref\n0 " + count + "\n0000000000 65535 f \n";
  int index = 1;
  for (const auto &entry : obj) {
    char offset[32];
    std::snprintf(offset, sizeof offset, "%010zu 00000 n \n", s.size());
    xref += offset;
    s += std::to_string(index++) + " 0 obj\n" + entry + "\nendobj\n";
  }
  return s + xref + "trailer\n<< /Size " + count + " /Root 1 0 R >>\nstartxref\n" +
         std::to_string(s.size()) + "\n%%EOF\n";
}
static std::string result(int64_t h) {
  int n = wait_pdf(h);
  assert(n > 0);
  std::string s(size_t(n), ' ');
  nb_pdf_copy(h, reinterpret_cast<uint8_t *>(s.data()));
  return s;
}
#ifndef _WIN32
struct Glyph {
  std::string text;
  int32_t x, y, w, h;
  bool contains(int px, int py) const {
    return x <= px * 100 && px * 100 <= x + w && y <= py * 100 && py * 100 <= y + h;
  }
};
static std::vector<Glyph> glyphs(int64_t doc) {
  auto job = nb_pdf_request(doc, 1, 0, 0);
  auto data = result(job);
  nb_pdf_drop(job);
  std::vector<Glyph> out;
  for (size_t at = 4; at < data.size();) {
    int32_t record[6];
    assert(at + sizeof record <= data.size());
    memcpy(record, data.data() + at, sizeof record);
    at += sizeof record;
    auto size = size_t(record[5]);
    assert(at + size <= data.size());
    if (record[0] == 0) {
      auto text = data.substr(at, size);
      if (text[0] == '\n') text.erase(0, 1);
      assert(!text.empty() && text.find_first_of("\r\n") == std::string::npos);
      out.push_back({text, record[1], record[2], record[3], record[4]});
    }
    at += size;
  }
  return out;
}

static void multiline(bool rotated) {
  const char *ops =
      "BT /F1 18 Tf 20 160 Td (First line) Tj 0 -30 Td (Second one) Tj 0 -30 Td (Third) Tj ET "
      "BT /F1 18 Tf 200 160 Td (Col B) Tj 0 -30 Td (Low B) Tj ET\n";
  auto doc =
      load(example(ops, rotated ? "[0 0 300 200] /Rotate 90 /CropBox [10 40 280 190]" : "[0 0 300 200]"));
  result(doc);
  auto boxes = glyphs(doc);
  nb_pdf_drop(doc);
  // Points inside the Helvetica advances in PDF coordinates, independent of reading order.
  auto check = [&](const char *letter, int x, int y) {
    int px = rotated ? y - 40 : x, py = rotated ? x - 10 : 200 - y;
    for (const auto &b : boxes)
      if (b.text == letter && b.contains(px, py)) return;
    fprintf(stderr, "No '%s' box at (%d,%d), rotation %d\n", letter, px, py, rotated ? 90 : 0);
    abort();
  };
  check("F", 25, 166);
  check("e", 83, 166);
  check("S", 26, 136);
  check(" ", 57, 166);
  check(" ", 83, 136);
  check("e", 111, 136);
  check("T", 25, 106);
  check("d", 56, 106);
  check("C", 206, 166);
  check(" ", 229, 166);
  check("B", 238, 166);
  check("L", 205, 136);
  check(" ", 235, 136);
  check("B", 244, 136);
  assert(boxes.size() == 35);
}
#endif
#ifdef __APPLE__
#include <CoreGraphics/CoreGraphics.h>
// X is one glyph. Its Unicode mapping need not occupy one UTF-16 code unit.
static void unicode_ranges() {
  for (std::string code : {"000D", "000D000A", "000A000A", "D83DDE00"}) {
    std::string cmap = "/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n"
                       "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
                       "/CMapName /Adobe-Identity-UCS def /CMapType 2 def\n"
                       "1 begincodespacerange <00> <FF> endcodespacerange\n"
                       "1 beginbfrange <00> <FF> <0000> endbfrange\n"
                       "1 beginbfchar <58> <" +
                       code +
                       "> endbfchar\n"
                       "endcmap CMapName currentdict /CMap defineresource pop end end\n";
    auto doc =
        load(example("BT /F1 18 Tf 20 160 Td (AXZ) Tj 0 -30 Td (Good) Tj ET\n", "[0 0 300 200]", cmap));
    result(doc);
    auto boxes = glyphs(doc);
    nb_pdf_drop(doc);
    bool pair = code == "D83DDE00";
    assert(boxes.size() == (pair ? 7u : 6u));
    if (pair) assert(boxes[1].text == "\xF0\x9F\x98\x80" && boxes[1].contains(38, 34));
    const auto &z = boxes[pair ? 2 : 1];
    assert(z.text == "Z" && z.contains(49, 34));
    assert(boxes.back().text == "d" && boxes.back().contains(59, 64));
  }
}

static void password_test() {
  auto bytes = CFDataCreateMutable(nullptr, 0);
  auto sink = CGDataConsumerCreateWithCFData(bytes);
  auto options = CFDictionaryCreateMutable(nullptr, 0, &kCFTypeDictionaryKeyCallBacks,
                                           &kCFTypeDictionaryValueCallBacks);
  CFDictionarySetValue(options, kCGPDFContextUserPassword, CFSTR("fixture"));
  CFDictionarySetValue(options, kCGPDFContextOwnerPassword, CFSTR("owner"));
  auto ctx = CGPDFContextCreate(sink, nullptr, options);
  CGPDFContextBeginPage(ctx, nullptr);
  CGContextFillRect(ctx, CGRectMake(20, 20, 100, 100));
  CGPDFContextEndPage(ctx);
  CGPDFContextClose(ctx);
  CGContextRelease(ctx);
  CGDataConsumerRelease(sink);
  CFRelease(options);
  std::string input(reinterpret_cast<const char *>(CFDataGetBytePtr(bytes)), CFDataGetLength(bytes));
  CFRelease(bytes);
  auto wrong = load(input, "wrong");
  assert(wait_pdf(wrong) == -1);
  nb_pdf_drop(wrong);
  auto unlocked = load(input, "fixture");
  assert(wait_pdf(unlocked) > 0);
  nb_pdf_drop(unlocked);
}
#endif
int main() {
#ifndef _WIN32
  multiline(false);
  multiline(true);
#endif
#ifdef __APPLE__
  unicode_ranges();
  password_test();
#endif
  auto bad = load("not a PDF");
  assert(wait_pdf(bad) < 0);
  nb_pdf_drop(bad);
  auto doc = load(example());
  auto meta = result(doc);
  int32_t info[4];
  assert(meta.size() >= sizeof info);
  memcpy(info, meta.data(), sizeof info);
  assert(info[0] == 1 && info[2] == 24000 && info[3] == 12000);
#ifdef _WIN32
  assert(info[1] == 2);
#else
  assert(info[1] == 7 && meta.size() >= 28 && meta.substr(28) == "Start");
  int32_t entry[3];
  memcpy(entry, meta.data() + sizeof info, sizeof entry);
  assert(entry[0] == 1 && entry[1] == 0 && entry[2] == 5);
  auto text = nb_pdf_request(doc, 1, 0, 0);
  auto data = result(text);
  assert(data.find("https://example.org") != std::string::npos);
  assert(data.find("M") != std::string::npos);
  nb_pdf_drop(text);
#endif
  auto image = nb_pdf_request(doc, 1, 240, 120);
  auto bgra = result(image);
  size_t p = (100 * 240 + 20) * 4;
  assert(bgra.size() == 240 * 120 * 4 && uint8_t(bgra[p + 2]) > 200 && uint8_t(bgra[p]) < 50);
  nb_pdf_drop(image);
  assert(!nb_pdf_request(doc, 1, 4096, 4096));
  for (int i = 0; i < 30; i++) {
    auto zoom = nb_pdf_request(doc, 1, 242 + 2 * i, 121 + i);
    assert(zoom);
    nb_pdf_drop(zoom);
  }
  auto last = nb_pdf_request(doc, 1, 480, 240);
  assert(result(last).size() == 480 * 240 * 4);
  nb_pdf_drop(last);
  auto pending = nb_pdf_request(doc, 1, 2048, 1024);
  nb_pdf_drop(pending);
  nb_pdf_drop(doc);
  // The process exits while a worker draws.
  auto busy = load(example());
  assert(wait_pdf(busy) > 0);
  for (int i = 0; i < 8; i++) assert(nb_pdf_request(busy, 1, 2048, 2048 / 2));
  puts("PDF_READER_PASS");
}
