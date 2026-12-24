#include <windows.h>
#include <cassert>
#include <string>
#include <random>
extern "C" int nb_secret(int,const wchar_t *,int,BYTE *,int,BYTE *);
int main() {
  wchar_t runner[64]{};
  GetEnvironmentVariableW(L"RUNNER_ENVIRONMENT",runner,64);
  assert(std::wstring(runner)==L"github-hosted");
  GUID id{};
  assert(CoCreateGuid(&id)==S_OK);
  wchar_t name[48];
  assert(StringFromGUID2(id,name,48));
  const std::wstring path = std::wstring(L"org.nativebit.ci/")+name;
  const auto key = path.c_str();
  int n = (int)path.size();
  BYTE value[2560], out[2560]{};
  std::random_device random;
  for (auto &v : value) v=(BYTE)random();
  assert(nb_secret(0,key,n,nullptr,0,out)==-1);
  assert(nb_secret(1,key,n,value,1,out)==-1);
  assert(nb_secret(1,key,n,value,2560,out)==-1);
  assert(nb_secret(0,key,n,nullptr,0,out)==2560 && !memcmp(value,out,2560));
  assert(nb_secret(2,key,n,nullptr,0,out)==-1);
  assert(nb_secret(0,key,n,nullptr,0,out)==-1);
  puts("TEMP_CREDENTIAL_PASS");
}
