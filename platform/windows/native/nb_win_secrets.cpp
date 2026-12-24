#include <windows.h>
#include <wincred.h>
#include <string>
#pragma comment(lib, "advapi32.lib")

extern "C" int nb_secret(int op, const wchar_t *key, int n, BYTE *data, int size, BYTE *out) {
  std::wstring path(key,n);
  if (op == 0) {
    PCREDENTIALW entry = nullptr;
    if (CredReadW(path.c_str(), CRED_TYPE_GENERIC, 0, &entry)) {
      DWORD len = entry->CredentialBlobSize;
      if (len && len <= 2560) memcpy(out,entry->CredentialBlob,len);
      if (len) SecureZeroMemory(entry->CredentialBlob,len);
      CredFree(entry);
      return len <= 2560 ? (int)len : -5;
    }
  } else if (op == 1) {
    CREDENTIALW entry{};
    entry.Type = CRED_TYPE_GENERIC;
    entry.TargetName = path.data();
    entry.CredentialBlob = data;
    entry.CredentialBlobSize = size;
    entry.Persist = CRED_PERSIST_LOCAL_MACHINE;
    if (CredWriteW(&entry,0)) return -1;
  } else if (CredDeleteW(path.c_str(),CRED_TYPE_GENERIC,0)) return -1;
  DWORD err = GetLastError();
  if (err == ERROR_NOT_FOUND && op != 1) return -1;
  if (err == ERROR_NO_SUCH_LOGON_SESSION || err == ERROR_ACCOUNT_LOCKED_OUT) return -2;
  if (err == ERROR_ACCESS_DENIED) return -3;
  return err == ERROR_CANCELLED ? -4 : (int)HRESULT_FROM_WIN32(err);
}
