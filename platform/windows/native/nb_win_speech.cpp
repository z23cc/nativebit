#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Media.SpeechSynthesis.h>
#include <winrt/Windows.Storage.Streams.h>
#include <deque>
#include <memory>
#include <mutex>
#pragma comment(lib, "windowsapp.lib")

namespace {
using namespace winrt::Windows::Media;
using namespace winrt::Windows::Media::SpeechSynthesis;
using namespace winrt::Windows::Foundation;
int speechWord(IReference<int32_t> start, IReference<int32_t> end) {
  if (!start || !end) return 1;
  int lo = start.Value(), hi = end.Value();
  return lo >= 0 && lo <= hi && hi < 32767 ? ((hi+1)<<16) | lo : 1;
}
struct Borders {
  std::mutex mutex;
  std::deque<int> values;
  bool watching = false;
  void push(int code) { std::lock_guard lock(mutex); values.push_back(code); }
  void watch(Playback::MediaPlaybackItem const& item, std::shared_ptr<Borders> const& keep) {
    auto tracks = item.TimedMetadataTracks();
    for (uint32_t i = 0; i < tracks.Size(); i++) {
      auto track = tracks.GetAt(i);
      if (track.Label() != L"SpeechWord") continue;
      { std::lock_guard lock(mutex); if (watching) return; watching = true; }
      track.CueEntered([keep](auto const&, Core::MediaCueEventArgs const& e) {
        if (auto cue = e.Cue().try_as<Core::SpeechCue>()) {
          keep->push(speechWord(cue.StartPositionInInput(),cue.EndPositionInInput()));
        }
      });
      tracks.SetPresentationMode(i, Playback::TimedMetadataTrackPresentationMode::ApplicationPresented);
    }
  }
};
struct Speech {
  SpeechSynthesizer synth;
  winrt::Windows::Foundation::IAsyncOperation<SpeechSynthesisStream> render{nullptr};
  Playback::MediaPlayer output{nullptr};
  std::shared_ptr<Borders> words = std::make_shared<Borders>();
  bool paused = false;
  int poll() {
    if (!output) {
      if (render.Status() == winrt::Windows::Foundation::AsyncStatus::Started) return 0;
      auto stream = render.GetResults();
      Playback::MediaPlaybackItem item(Core::MediaSource::CreateFromStream(stream, L""));
      auto q = words;
      item.TimedMetadataTracksChanged([q](Playback::MediaPlaybackItem const& sender, auto const&) { q->watch(sender,q); });
      q->watch(item,q);
      output = Playback::MediaPlayer();
      output.CommandManager().IsEnabled(false);
      output.AutoPlay(false);
      output.MediaEnded([q](auto const&,auto const&) { q->push(-1); });
      output.MediaFailed([q](auto const&,auto const&) { q->push(-2); });
      output.Source(item);
      if (!paused) output.Play();
    }
    std::lock_guard lock(words->mutex);
    if (words->values.empty()) return 0;
    int event = words->values.front();
    words->values.pop_front();
    return event;
  }
};
}

extern "C" int nb_speaker(int i, wchar_t *out) try {
  auto voices = SpeechSynthesizer::AllVoices();
  if (static_cast<uint32_t>(i) >= voices.Size()) return 0;
  auto v = voices.GetAt(static_cast<uint32_t>(i));
  auto row = v.Id() + L"\t" + v.DisplayName() + L"\t" + v.Language();
  if (row.size() > 2048) return 0;
  memcpy(out,row.c_str(),row.size()*sizeof(wchar_t));
  return static_cast<int>(row.size());
} catch (...) { return 0; }

extern "C" int64_t nb_say(const wchar_t *text, int n, const wchar_t *voice, int m, double rate, double pitch, double volume) try {
  auto s = std::make_unique<Speech>();
  if (m) {
    winrt::hstring id(voice,static_cast<uint32_t>(m));
    for (auto v : SpeechSynthesizer::AllVoices()) if (v.Id() == id) s->synth.Voice(v);
    if (s->synth.Voice().Id() != id) return 0;
  }
  auto options = s->synth.Options();
  options.SpeakingRate(rate);
  options.AudioPitch(pitch);
  options.AudioVolume(volume);
  options.IncludeWordBoundaryMetadata(true);
  s->render = s->synth.SynthesizeTextToStreamAsync(winrt::hstring(text,static_cast<uint32_t>(n)));
  return reinterpret_cast<int64_t>(s.release());
} catch (...) { return 0; }

extern "C" int nb_speech_cmd(int64_t h, int cmd) try {
  if (!h) return SpeechSynthesizer::AllVoices().Size() ? 7 : 0;
  auto *s = reinterpret_cast<Speech *>(h);
  if (!cmd) return s->poll();
  if (cmd == 3) {
    std::unique_ptr<Speech> owner(s);
    if (s->output) s->output.Close();
    else s->render.Cancel();
    s->synth.Close();
  } else {
    s->paused = cmd == 1;
    if (s->output) { if (s->paused) s->output.Pause(); else s->output.Play(); }
  }
  return 1;
} catch (...) { return h && !cmd ? -2 : 0; }
