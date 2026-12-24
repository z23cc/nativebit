#include "../nb_win_playing.cpp"
#include <cassert>
#include <cstdio>
#include <thread>

int main() {
  requests = std::make_shared<Requests>();
  auto old = requests;
  std::thread worker([old] { for (int i = 0; i < 17; i++) old->push(i); });
  worker.join();
  for (int i = 0; i < 16; i++) assert(nb_panel_poll() == i);
  assert(nb_panel_poll() == -64);
  releasePanel();
  old->push(-1);
  assert(nb_panel_poll() == -64);
  if (GetEnvironmentVariableW(L"NB_TEST_PANEL", nullptr, 0) && GetEnvironmentVariableW(L"GITHUB_ACTIONS", nullptr, 0)) {
    winrt::init_apartment();
    int bits = nb_panel_send(2,L"NB",2,L"",0,nullptr,0,34,1,3,1);
    assert(bits == (34 | 448));
    assert(controls.IsPauseEnabled() && !controls.IsPlayEnabled() && !controls.IsNextEnabled());
    assert(controls.PlaybackStatus() == MediaPlaybackStatus::Playing);
    assert(nb_panel_send(2,L"NB",2,L"",0,nullptr,0,1,1,3,0));
    assert(controls.IsPlayEnabled() && !controls.IsPauseEnabled());
    nb_panel_send(0,nullptr,0,nullptr,0,nullptr,0,0,0,0,0);
    assert(!controls && !session && !requests);
    winrt::uninit_apartment();
  }
  puts("WIN_PANEL_TEST_PASS");
}
