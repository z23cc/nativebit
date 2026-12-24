#include "../nb_win_hardware.cpp"
#include "../../../common/tests/hardware.h"
int main(){
  queueTest();
  constexpr auto wait=Peripheral::serialWait;
  static_assert(wait.ReadIntervalTimeout==MAXDWORD && wait.ReadTotalTimeoutMultiplier==MAXDWORD &&
                wait.ReadTotalTimeoutConstant==MAXDWORD-1);
  static_assert(wait.WriteTotalTimeoutMultiplier==0 && wait.WriteTotalTimeoutConstant==0);
  Peripheral hid(true);
  hid.caps.OutputReportByteLength=3; hid.caps.FeatureReportByteLength=8;
  assert(!hid.valid(12,2) && hid.valid(12,3));
  assert(!hid.valid(13,1) && hid.valid(13,8));
  assert(!hid.valid(14,8) && hid.valid(14,1));
  hid.close(0);
  auto d=std::make_shared<Midi>();
  d->base=Clock::now()-std::chrono::milliseconds(50);
  Midi::receive(nullptr,MIM_ERROR,(DWORD_PTR)d.get(),0,0);
  Midi::receive(nullptr,MIM_DATA,(DWORD_PTR)d.get(),0x4501B0,12);
  HwLink h=d;
  uint8_t b[65536]; double v[2];
  assert(nb_hw_take(&h,b,v)==3 && v[0]>=37 && v[1]==3 && b[2]==69);
  auto list=(HwLink*)nb_hw_start(0,1);
  assert(list && nb_hw_take(list,b,v)==1);
  nb_hw_close(list,0);
  puts("WIN_HARDWARE_PASS");
}
