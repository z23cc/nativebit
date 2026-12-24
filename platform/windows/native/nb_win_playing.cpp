#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <shlwapi.h>
#include <shcore.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Storage.Streams.h>
#include <deque>
#include <memory>
#include <mutex>
#pragma comment(lib, "windowsapp.lib")
#pragma comment(lib, "shcore.lib")
#pragma comment(lib, "shlwapi.lib")

namespace {
using namespace winrt::Windows::Media;
using namespace winrt::Windows::Storage::Streams;
struct Requests {
  std::mutex lock;
  std::deque<double> queue;
  void push(double key) {
    std::lock_guard guard(lock);
    if (queue.size() < 16) queue.push_back(key);
  }
};
// Late callbacks can only write to their own generation's queue.
std::shared_ptr<Requests> requests;
Playback::MediaPlayer session{nullptr};
SystemMediaTransportControls controls{nullptr};
winrt::event_token button{}, seek{};
void releasePanel() {
  requests.reset();
  if (controls) {
    if (button.value) controls.ButtonPressed(button);
    if (seek.value) controls.PlaybackPositionChangeRequested(seek);
    button = seek = {};
    controls.IsEnabled(false);
    controls.DisplayUpdater().ClearAll();
    controls = nullptr;
  }
  if (session) { session.Close(); session = nullptr; }
}
}

extern "C" double nb_panel_poll() {
  if (!requests) return -64;
  std::lock_guard guard(requests->lock);
  if (requests->queue.empty()) return -64;
  double key = requests->queue.front();
  requests->queue.pop_front();
  return key;
}

extern "C" int nb_panel_send(int mode, const wchar_t *title, int t, const wchar_t *artist, int a,
    const uint8_t *png, int n, int mask, double pos, double duration, double rate) {
  try {
    if (mode != 1) {
      releasePanel();
      if (!mode) return 0;
      session = Playback::MediaPlayer();
      session.CommandManager().IsEnabled(false);
      controls = session.SystemMediaTransportControls();
      auto q = requests = std::make_shared<Requests>();
      controls.IsPlayEnabled((mask & 1) != 0);
      controls.IsPauseEnabled((mask & 2) != 0);
      controls.IsStopEnabled((mask & 4) != 0);
      controls.IsPreviousEnabled((mask & 8) != 0);
      controls.IsNextEnabled((mask & 16) != 0);
      button = controls.ButtonPressed([q,mask](auto const&, auto const& event) {
        using Key = SystemMediaTransportControlsButton;
        auto k = event.Button();
        int bit = k == Key::Play ? 1 : k == Key::Pause ? 2 : k == Key::Stop ? 4 :
                  k == Key::Previous ? 8 : k == Key::Next ? 16 : 0;
        if (mask & bit) q->push(-bit);
      });
      if (mask & 32) seek = controls.PlaybackPositionChangeRequested([q](auto const&, auto const& event) {
        q->push(static_cast<double>(event.RequestedPlaybackPosition().count()) / 1e7);
      });
      auto display = controls.DisplayUpdater();
      display.Type(MediaPlaybackType::Music);
      display.MusicProperties().Title(winrt::hstring(title, static_cast<uint32_t>(t)));
      display.MusicProperties().Artist(winrt::hstring(artist, static_cast<uint32_t>(a)));
      if (n) {
        winrt::com_ptr<IStream> data;
        data.attach(SHCreateMemStream(png, static_cast<UINT>(n)));
        IRandomAccessStream stream{nullptr};
        winrt::check_hresult(CreateRandomAccessStreamOverStream(data.get(), BSOS_DEFAULT,
            winrt::guid_of<IRandomAccessStream>(), winrt::put_abi(stream)));
        display.Thumbnail(RandomAccessStreamReference::CreateFromStream(stream));
      }
      display.Update();
      controls.IsEnabled(true);
    }
    if (!controls) return 0;
    using Span = winrt::Windows::Foundation::TimeSpan;
    SystemMediaTransportControlsTimelineProperties times;
    times.EndTime(Span(static_cast<int64_t>(duration * 1e7)));
    times.MaxSeekTime((mask & 32) ? times.EndTime() : Span(0));
    times.Position(Span(static_cast<int64_t>(pos * 1e7)));
    controls.UpdateTimelineProperties(times);
    if (rate > 0) controls.PlaybackRate(rate);
    controls.PlaybackStatus(rate > 0 ? MediaPlaybackStatus::Playing : MediaPlaybackStatus::Paused);
    return mask | 64 | 128 | 256;
  } catch (...) {
    try { releasePanel(); } catch (...) {}
    return 0;
  }
}
