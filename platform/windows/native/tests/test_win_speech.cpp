#include "../nb_win_speech.cpp"
#include <cstdio>
#include <cassert>

int main() {
  winrt::init_apartment();
  assert(nb_speech_cmd(0,0) == 7);
  auto position = [](int32_t x) { return winrt::box_value(x).as<IReference<int32_t>>(); };
  assert(speechWord(position(7),position(10)) == ((11<<16)|7));
  assert(speechWord(nullptr,nullptr) == 1);
  wchar_t row[2048];
  assert(nb_speaker(0,row) > 0);
  int64_t h = nb_say(L"Red blue sky.",13,L"",0,1,1.25,.5);
  auto *s = reinterpret_cast<Speech *>(h);
  assert(s && !s->output);
  assert(nb_speech_cmd(h,1) && s->paused);
  {
    auto stream = s->render.get();
    assert(stream.Size() > 44);
    printf("WIN_SPEECH_BUFFER %llu\n",static_cast<unsigned long long>(stream.Size()));
  }
  assert(nb_speech_cmd(h,2) && !s->output);
  nb_speech_cmd(h,3);
  winrt::uninit_apartment();
  puts("WIN_SPEECH_TEST_PASS");
}
