#include <windows.h>
#include <spellcheck.h>
#include <wrl/client.h>
#include <atomic>
#include <string>
#include "../../common/nb_services.h"

using Microsoft::WRL::ComPtr;
struct SpellJob {
  int op;
  std::wstring text, lang, result;
  std::atomic<int> refs{2};
  std::atomic<bool> ready{false};

  void run() {
    wchar_t locale[LOCALE_NAME_MAX_LENGTH]{};
    if (lang.empty()) GetUserDefaultLocaleName(locale, LOCALE_NAME_MAX_LENGTH);
    else ResolveLocaleName(lang.c_str(), locale, LOCALE_NAME_MAX_LENGTH);
    ComPtr<ISpellCheckerFactory> factory;
    ComPtr<ISpellChecker> checker;
    if (FAILED(CoCreateInstance(__uuidof(SpellCheckerFactory), nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&factory))) ||
        factory->CreateSpellChecker(locale, &checker) != S_OK) return;
    if (op == 2) {
      checker->Add(text.c_str());
    } else if (op == 1) {
      ComPtr<IEnumString> words;
      if (checker->Suggest(text.c_str(), &words) != S_OK) return;
      for (int i = 0; i < 6; ++i) {
        LPOLESTR word = nullptr;
        if (words->Next(1, &word, nullptr) != S_OK) break;
        if (i) result += L'\n';
        result += word;
        CoTaskMemFree(word);
      }
    } else {
      ComPtr<IEnumSpellingError> hits;
      if (checker->Check(text.c_str(), &hits) != S_OK) return;
      while (result.size() < 2048) {
        ComPtr<ISpellingError> hit;
        if (hits->Next(&hit) != S_OK) break;
        ULONG a, n;
        if (SUCCEEDED(hit->get_StartIndex(&a)) && SUCCEEDED(hit->get_Length(&n))) {
          result += wchar_t(a);
          result += wchar_t(a + n);
        }
      }
    }
  }
};

void nb_spell_drop(int64_t h) {
  auto job = reinterpret_cast<SpellJob *>(h);
  if (job && --job->refs == 0) delete job;
}

static DWORD WINAPI check_words(void *ctx) {
  auto job = static_cast<SpellJob *>(ctx);
  if (SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
    job->run();
    CoUninitialize();
  }
  job->ready = true;
  nb_spell_drop(reinterpret_cast<int64_t>(job));
  return 0;
}

int64_t nb_spell_start(int32_t op, const uint16_t *p, int32_t n, const uint16_t *l, int32_t m) {
  auto job = new SpellJob{op, std::wstring(p, p+n), std::wstring(l, l+m), {}};
  if (!QueueUserWorkItem(check_words, job, WT_EXECUTEDEFAULT)) { delete job; return 0; }
  return reinterpret_cast<int64_t>(job);
}

int32_t nb_spell_poll(int64_t h, void *out) {
  auto job = reinterpret_cast<SpellJob *>(h);
  if (!job) return 0;
  if (!job->ready) return -1;
  size_t bytes = job->result.size() * 2;
  if (bytes > 4096) return 0;
  memcpy(out, job->result.data(), bytes);
  return static_cast<int32_t>(bytes);
}
