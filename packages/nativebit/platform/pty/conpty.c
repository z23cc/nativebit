#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef NTDDI_VERSION
#define NTDDI_VERSION 0x0A000006
#endif
#include <windows.h>
#include <moonbit.h>

typedef struct {
  HANDLE job, process, input, output, reader, writer, waiter;
  HPCON console;
  SRWLOCK lock, resizing;
  CONDITION_VARIABLE changed;
  COORD pending;
  DWORD first, end, queued, failure;
  int closed, stopped, error;
  BYTE out[256 * 1024], in[16384];
} Session;

static void unlock(Session *s) {
  WakeAllConditionVariable(&s->changed);
  ReleaseSRWLockExclusive(&s->lock);
}

// Apply backpressure until the view consumes the buffer. During shutdown keep
// draining instead: before Windows 11 24H2 ClosePseudoConsole waits for EOF.
static DWORD WINAPI receive_output(void *ptr) {
  Session *s = ptr;
  DWORD n;
  BYTE block[16384];
  while (ReadFile(s->output, block, sizeof block, &n, NULL)) {
    AcquireSRWLockExclusive(&s->lock);
    while (!s->closed && s->end + n > sizeof s->out)
      SleepConditionVariableSRW(&s->changed, &s->lock, INFINITE, 0);
    if (!s->closed) {
      memcpy(s->out + s->end, block, n);
      s->end += n;
    }
    unlock(s);
  }
  DWORD error = GetLastError();
  if (error != ERROR_BROKEN_PIPE) {
    AcquireSRWLockExclusive(&s->lock);
    s->failure = error;
    unlock(s);
  }
  return 0;
}

static DWORD WINAPI send_input(void *ptr) {
  Session *s = ptr;
  for (;;) {
    AcquireSRWLockExclusive(&s->lock);
    while (!s->stopped && !s->queued && !s->pending.X)
      SleepConditionVariableSRW(&s->changed, &s->lock, INFINITE, 0);
    if (s->stopped) { unlock(s); return 0; }
    COORD size = s->pending;
    s->pending.X = 0;
    DWORD n = s->queued, sent = 0;
    unlock(s);
    HRESULT hr = S_OK;
    if (size.X) {
      AcquireSRWLockExclusive(&s->resizing);
      if (s->console) hr = ResizePseudoConsole(s->console, size);
      ReleaseSRWLockExclusive(&s->resizing);
    }
    if (n && (!WriteFile(s->input, s->in, n, &sent, NULL) || sent != n)) {
      AcquireSRWLockExclusive(&s->lock);
      if (!s->stopped) s->failure = ERROR_WRITE_FAULT;
      unlock(s);
      return 0;
    }
    AcquireSRWLockExclusive(&s->lock);
    if (FAILED(hr)) s->failure = (DWORD)hr;
    if (n) s->queued = 0;
    unlock(s);
  }
}

static DWORD WINAPI finish_shell(void *ptr) {
  Session *s = ptr;
  if (s->process) WaitForSingleObject(s->process, INFINITE);
  if (s->job) TerminateJobObject(s->job, 1);
  AcquireSRWLockExclusive(&s->lock);
  s->stopped = 1;
  unlock(s);
  AcquireSRWLockExclusive(&s->resizing);
  if (s->writer) CancelSynchronousIo(s->writer);
  if (s->console) ClosePseudoConsole(s->console);
  s->console = NULL;
  ReleaseSRWLockExclusive(&s->resizing);
  return 0;
}

static void close_session(void *ptr) {
  Session *s = ptr;
  if (s->closed) return;
  if (s->job) TerminateJobObject(s->job, 1);
  AcquireSRWLockExclusive(&s->lock);
  s->closed = 1;
  unlock(s);
  if (!s->waiter) finish_shell(s);
  HANDLE threads[] = {s->waiter, s->writer, s->reader};
  for (int i = 0; i < 3; i++) if (threads[i]) {
    WaitForSingleObject(threads[i], INFINITE);
    CloseHandle(threads[i]);
  }
  if (s->input) CloseHandle(s->input);
  if (s->output) CloseHandle(s->output);
  if (s->process) CloseHandle(s->process);
  if (s->job) CloseHandle(s->job);
}

static BOOL launch(Session *s, COORD size) {
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  s->job = CreateJobObjectW(NULL, NULL);
  if (!s->job || !SetInformationJobObject(s->job, JobObjectExtendedLimitInformation,
      &limits, sizeof limits)) return FALSE;
  WCHAR exe[MAX_PATH];
  UINT len = GetSystemDirectoryW(exe, MAX_PATH);
  if (!len || len + 9 > MAX_PATH) return FALSE;
  memcpy(exe + len, L"\\cmd.exe", sizeof L"\\cmd.exe");
  HANDLE in, out;
  if (!CreatePipe(&in, &s->input, NULL, 0)) return FALSE;
  if (!CreatePipe(&s->output, &out, NULL, 0)) { CloseHandle(in); return FALSE; }
  s->reader = CreateThread(NULL, 0, receive_output, s, 0, NULL);
  HRESULT hr = s->reader ? CreatePseudoConsole(size, in, out, 0, &s->console) : E_FAIL;
  CloseHandle(in);
  CloseHandle(out);
  if (FAILED(hr)) { SetLastError((DWORD)hr); return FALSE; }

  STARTUPINFOEXW si = {0};
  si.StartupInfo.cb = sizeof si;
  // Keep all three handles NULL. Otherwise CreateProcess can duplicate a
  // redirected parent's standard streams even with handle inheritance off.
  si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  SIZE_T n = 0;
  InitializeProcThreadAttributeList(NULL, 1, 0, &n);
  si.lpAttributeList = HeapAlloc(GetProcessHeap(), 0, n);
  if (!si.lpAttributeList) return FALSE;
  PROCESS_INFORMATION pi = {0};
  WCHAR command[] = L"cmd.exe /D";
  BOOL ok = InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, &n);
  if (ok) {
    ok = UpdateProcThreadAttribute(si.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
      s->console, sizeof(HPCON), NULL, NULL) &&
      CreateProcessW(exe, command, NULL, NULL, FALSE,
        CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT, NULL, NULL, &si.StartupInfo, &pi);
    DeleteProcThreadAttributeList(si.lpAttributeList);
  }
  HeapFree(GetProcessHeap(), 0, si.lpAttributeList);
  if (!ok) return FALSE;
  s->process = pi.hProcess;
  // No child can escape before the job owns the shell.
  ok = AssignProcessToJobObject(s->job, pi.hProcess);
  if (ok) s->writer = CreateThread(NULL, 0, send_input, s, 0, NULL);
  if (s->writer) s->waiter = CreateThread(NULL, 0, finish_shell, s, 0, NULL);
  ok = s->waiter && ResumeThread(pi.hThread) != (DWORD)-1;
  if (!ok) TerminateProcess(pi.hProcess, 1);
  CloseHandle(pi.hThread);
  return ok;
}

MOONBIT_FFI_EXPORT void *nb_pty_open(int32_t rows, int32_t columns) {
  Session *s = moonbit_make_external_object(close_session, sizeof(Session));
  memset(s, 0, sizeof *s);
  COORD size = {(SHORT)columns, (SHORT)rows};
  if (!launch(s, size)) {
    s->error = (int)GetLastError();
    if (!s->error) s->error = ERROR_OPEN_FAILED;
    close_session(s);
  }
  return s;
}

MOONBIT_FFI_EXPORT int32_t nb_pty_last_error(Session *s) { return s->error; }
MOONBIT_FFI_EXPORT void nb_pty_close(Session *s) { close_session(s); }

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_pty_read(Session *s, int32_t limit) {
  AcquireSRWLockExclusive(&s->lock);
  DWORD n = s->closed ? 0 : s->end - s->first;
  if (n > (DWORD)limit) n = (DWORD)limit;
  s->error = n ? 0 : (int)s->failure;
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)n);
  if (n) memcpy(bytes, s->out + s->first, n);
  s->first += n;
  if (s->first == s->end) s->first = s->end = 0;
  unlock(s);
  return bytes;
}

MOONBIT_FFI_EXPORT int32_t nb_pty_write(Session *s, moonbit_bytes_t bytes, int32_t offset) {
  AcquireSRWLockExclusive(&s->lock);
  int32_t n = (int32_t)Moonbit_array_length(bytes) - offset;
  if (n > 16384) n = 16384;
  if (s->closed || s->stopped || WaitForSingleObject(s->writer, 0) == WAIT_OBJECT_0) n = -1;
  else if (s->queued) n = 0;
  else if (n) { memcpy(s->in, bytes + offset, n); s->queued = n; }
  unlock(s);
  return n;
}

MOONBIT_FFI_EXPORT int32_t nb_pty_resize(Session *s, int32_t rows, int32_t columns) {
  AcquireSRWLockExclusive(&s->lock);
  int err = s->stopped || s->closed ? ERROR_INVALID_HANDLE : 0;
  if (!err) { s->pending.X = (SHORT)columns; s->pending.Y = (SHORT)rows; }
  unlock(s);
  return err;
}

MOONBIT_FFI_EXPORT int64_t nb_pty_status(Session *s) {
  if (s->closed) return -3;
  if (WaitForSingleObject(s->process, 0) != WAIT_OBJECT_0) return -1;
  if (WaitForSingleObject(s->reader, 0) != WAIT_OBJECT_0 || s->first != s->end) return -2;
  DWORD code;
  return GetExitCodeProcess(s->process, &code) ? (int64_t)code : 255;
}
#endif
