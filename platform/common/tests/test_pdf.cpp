#include "../nb_pdf.h"
#include <cassert>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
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
static std::string example() {
  std::string ops = "1 0 0 rg 10 10 40 30 re f BT /F1 18 Tf 20 90 Td (Map) Tj ET\n";
  std::string obj[] = {
      "<< /Type /Catalog /Pages 2 0 R /Outlines 7 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      ("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 240 120] /Resources << /Font << /F1 5 0 R >> >> "
      "/Contents 4 0 R /Annots [6 0 R] >>"),
      "<< /Length " + std::to_string(ops.size()) + " >>\nstream\n" + ops + "endstream",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      "<< /Type /Annot /Subtype /Link /Rect [20 80 60 110] /A << /S /URI /URI (https://example.org) >> >>",
      "<< /Type /Outlines /Count 1 /First 8 0 R /Last 8 0 R >>",
      "<< /Title (Start) /Parent 7 0 R /Dest [3 0 R /Fit] >>"};
  std::string s = "%PDF-1.5\n", xref = "xref\n0 9\n0000000000 65535 f \n";
  int index = 1;
  for (const auto &entry : obj) {
    char offset[32];
    std::snprintf(offset, sizeof offset, "%010zu 00000 n \n", s.size());
    xref += offset;
    s += std::to_string(index++) + " 0 obj\n" + entry + "\nendobj\n";
  }
  return s + xref + "trailer\n<< /Size 9 /Root 1 0 R >>\nstartxref\n" + std::to_string(s.size()) +
         "\n%%EOF\n";
}
static std::string result(int64_t h) {
  int n = wait_pdf(h);
  assert(n > 0);
  std::string s(size_t(n), ' ');
  nb_pdf_copy(h, reinterpret_cast<uint8_t *>(s.data()));
  return s;
}
#ifdef __APPLE__
#include <CoreGraphics/CoreGraphics.h>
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
#ifdef __APPLE__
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
  puts("PDF_READER_PASS");
}
