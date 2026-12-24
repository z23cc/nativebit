#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include "moonbit.h"
#ifdef _WIN32
#include <windows.h>
#define STORE_PATH wchar_t path[32768]; if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,(char*)raw,-1,path,32768)) return -2
static int failed(void) {
  DWORD e = GetLastError();
  return e == ERROR_DISK_FULL || e == ERROR_HANDLE_DISK_FULL ? 1 : 2;
}
#else
#include <unistd.h>
#define STORE_PATH const char *path = (const char*)raw
static int failed(void) { return errno == ENOSPC || errno == EDQUOT ? 1 : 2; }
#endif

MOONBIT_FFI_EXPORT int32_t nb_store_read(moonbit_bytes_t raw, uint8_t *buffer) {
  STORE_PATH;
#ifdef _WIN32
  FILE *file = _wfopen(path,L"rb");
#else
  FILE *file = fopen(path,"rb");
#endif
  if (!file) return errno == ENOENT ? -1 : -2;
  int n = (int)fread(buffer,1,65537,file);
  int error = ferror(file);
  fclose(file);
  return error ? -2 : n;
}

MOONBIT_FFI_EXPORT int32_t nb_store_save(moonbit_bytes_t raw, moonbit_bytes_t data, int32_t n) {
  STORE_PATH;
#ifdef _WIN32
  wchar_t temp[32768];
  if (wcslen(path) > 32720) return 2;
  if (n < 0) {
    for (int i=0; i<1000; ++i) {
      swprintf(temp,32768,L"%ls.broken.%d",path,i);
      if (MoveFileW(path,temp)) return 0;
      if (GetLastError()!=ERROR_ALREADY_EXISTS) return failed();
    }
    return 2;
  }
  swprintf(temp,32768,L"%ls.%lu.%llu.tmp",path,GetCurrentProcessId(),GetTickCount64());
  HANDLE file = CreateFileW(temp,GENERIC_WRITE,0,NULL,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,NULL);
  if (file == INVALID_HANDLE_VALUE) return failed();
  DWORD count;
  int result = WriteFile(file,data,n,&count,NULL) && count==(DWORD)n && FlushFileBuffers(file) ? 0 : failed();
  if (!CloseHandle(file) && !result) result=failed();
  if (!result && !MoveFileExW(temp,path,MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH)) result=failed();
  if (result) DeleteFileW(temp);
#else
  char temp[4096];
  if (snprintf(temp,sizeof temp,"%s.%s.XXXXXX",path,n<0?"broken":"tmp") >= (int)sizeof temp) return 2;
  int fd = mkstemp(temp);
  if (fd<0) return failed();
  int result = 0;
  if (n>=0 && (write(fd,data,n)!=n || fsync(fd))) result=failed();
  if (close(fd) && !result) result=failed();
  if (!result && (n<0 ? rename(path,temp) : rename(temp,path))) result=failed();
  if (result) unlink(temp);
#endif
  return result;
}
