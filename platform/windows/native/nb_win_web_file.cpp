#include "nb_win_web.h"
#include <algorithm>
#include <cwctype>

// The downloads of a page. A download is no navigation: the state record does not know them.
struct NbWebFile {
  using W=std::wstring;
  enum Phase { Question, Offer, Asking, Running, Over };
  int id=0, phase=Question, end=-1; // The end is -1 while it runs.
  W url,path,part;
  bool overwrite=false, told=false, leaving=false;
  INT64 bytes=0;
  ComPtr<ICoreWebView2DownloadStartingEventArgs> args;
  ComPtr<ICoreWebView2DownloadOperation> op;
  ComPtr<ICoreWebView2Deferral> token;
  void sweep() { if (!part.empty()) DeleteFileW(part.c_str()); }
  void refuse() {
    if (!token) return;
    args->put_Cancel(TRUE);
    token->Complete();
    token.Reset(); args.Reset();
  }
  bool save(const W&,bool);
  int place();
};
namespace {
using W=std::wstring;
INT64 total(ICoreWebView2DownloadOperation* op) {
  INT64 n=-1;
  op->get_TotalBytesToReceive(&n);
  return n;
}
// A drive or a share. No device, no stream of a file and no path from the current folder.
W absolute(const W& text) {
  wchar_t full[MAX_PATH*4];
  const bool drive=text.size()>3 && iswalpha(text[0]) && text[1]==L':' && (text[2]==L'\\' || text[2]==L'/');
  const bool share=text.size()>4 && text.compare(0,2,L"\\\\")==0 && !wcschr(L"?.\\/",text[2]);
  const DWORD n=drive || share ? GetFullPathNameW(text.c_str(),DWORD(std::size(full)),full,nullptr) : 0;
  if (!n || n>=std::size(full) || full[n-1]==L'\\' || wcschr(full+2,L':') || (full[0]==L'\\')!=share || full[2]==L'.') return {};
  return full;
}
}

bool NbWebFile::save(const W& text,bool replace) {
  const W target=absolute(text);
  if (phase!=Asking || target.empty()) return false;
  const DWORD kind=GetFileAttributesW(target.c_str());
  if (kind!=INVALID_FILE_ATTRIBUTES && (!replace || (kind&FILE_ATTRIBUTE_DIRECTORY))) return false;
  HANDLE file=INVALID_HANDLE_VALUE;
  // One that was left behind by a crash does not block the name.
  for (int i=0;i<10 && file==INVALID_HANDLE_VALUE;++i) {
    part=target+L".nbpart"+(i ? std::to_wstring(i) : W{});
    file=CreateFileW(part.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
    if (file==INVALID_HANDLE_VALUE && GetLastError()!=ERROR_FILE_EXISTS) break;
  }
  if (file==INVALID_HANDLE_VALUE) { part.clear(); return false; }
  CloseHandle(file);
  if (FAILED(args->put_ResultFilePath(part.c_str())) || FAILED(token->Complete())) { sweep(); part.clear(); return false; }
  token.Reset(); args.Reset();
  path=target;
  overwrite=replace;
  phase=Running;
  return true;
}
// The file is complete. WebView2 says where it really is.
int NbWebFile::place() {
  LPWSTR raw=nullptr;
  op->get_ResultFilePath(&raw);
  const W real=nb_string(raw), mark=real+L":Zone.Identifier";
  // Chromium can take a body that ends too early for a whole one.
  if (path.empty() || real.empty() || total(op.Get())>bytes) return 5;
  HANDLE zone=CreateFileW(mark.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
  if (zone!=INVALID_HANDLE_VALUE) {
    std::string text="[ZoneTransfer]\r\nZoneId=3\r\nHostUrl=";
    for (wchar_t c : url) text+=char(c); // An https address is ASCII.
    DWORD n=0;
    WriteFile(zone,(text+"\r\n").data(),DWORD(text.size()+2),&n,nullptr);
    CloseHandle(zone);
  }
  const bool ok=MoveFileExW(real.c_str(),path.c_str(),overwrite ? MOVEFILE_REPLACE_EXISTING : 0)!=0;
  if (!ok) DeleteFileW(real.c_str());
  if (real!=part) sweep();
  return ok ? 0 : 5;
}

void NbWeb::download(ICoreWebView2DownloadStartingEventArgs* a) {
  auto file=std::make_shared<NbWebFile>();
  LPWSTR raw=nullptr;
  a->put_Handled(TRUE);
  if (SUCCEEDED(a->get_DownloadOperation(&file->op))) file->op->get_Uri(&raw);
  file->url=nb_string(raw);
  // The address of a main document has its permission already.
  auto known=std::find(reported.begin(),reported.end(),address(file->url));
  const bool asked=known!=reported.end();
  if (asked) reported.erase(known);
  EventRegistrationToken t{};
  auto weak=weak_from_this();
  auto moved=nb_handler<ICoreWebView2BytesReceivedChangedEventHandler>([weak,file](ICoreWebView2DownloadOperation* op,IUnknown*) {
    op->get_BytesReceived(&file->bytes);
    file->told=false;
    if (auto p=weak.lock()) p->wake();
    return S_OK;
  });
  auto closed=nb_handler<ICoreWebView2StateChangedEventHandler>([weak,file](ICoreWebView2DownloadOperation* op,IUnknown*) {
    COREWEBVIEW2_DOWNLOAD_STATE state{};
    op->get_State(&state);
    if (state==COREWEBVIEW2_DOWNLOAD_STATE_IN_PROGRESS) return S_OK;
    auto p=weak.lock();
    if (file->phase!=NbWebFile::Over) {
      op->get_BytesReceived(&file->bytes);
      file->end=state==COREWEBVIEW2_DOWNLOAD_STATE_COMPLETED ? file->place() : 5;
      file->phase=NbWebFile::Over;
      file->told=false;
      file->refuse();
      // An interrupted one could still go on and keeps its bytes for that.
      if (file->end) op->Cancel();
      if (p) p->wake();
    } else if (std::exchange(file->leaving,false) && p) --p->parting;
    if (file->end) file->sweep();
    file->op.Reset();
    return S_OK;
  });
  if (!(options&16) || closing || (blocked && !asked) || downloads.size()>=4 || file->url.compare(0,8,L"https://")!=0 ||
      FAILED(file->op->add_BytesReceivedChanged(moved.Get(),&t)) || FAILED(file->op->add_StateChanged(closed.Get(),&t)) ||
      FAILED(a->GetDeferral(&file->token))) {
    a->put_Cancel(TRUE);
    file->op.Reset();
    if (!asked) { error=3; changed(); }
    return;
  }
  file->args=a;
  file->id=++numbers;
  file->phase=asked ? NbWebFile::Offer : NbWebFile::Question;
  downloads.push_back(file);
  wake();
}
void NbWeb::drop(NbWebFile& file) {
  const bool running=file.phase==NbWebFile::Running && file.op;
  const bool over=file.phase==NbWebFile::Over;
  file.phase=NbWebFile::Over;
  file.end=file.end<0 ? 6 : file.end;
  if (over) return;
  file.refuse();
  auto op=file.op;
  // Its last event deletes the file once more, when WebView2 has let go of it.
  if (running) { file.leaving=true; ++parting; op->Cancel(); }
  else file.op.Reset();
  file.sweep();
}
bool NbWeb::command_file(int op,int n,bool flag,const W& text) {
  auto at=std::find_if(downloads.begin(),downloads.end(),[n](auto& f){ return f->id==n; });
  if (at==downloads.end()) return false;
  auto file=*at;
  if (op==12) return file->save(text,flag);
  if (op==11 && flag && file->phase==NbWebFile::Question) { file->phase=NbWebFile::Offer; file->told=false; return true; }
  downloads.erase(at);
  drop(*file);
  if (op==11) { error=1; changed(); }
  return true;
}
int NbWeb::next_file(int* m,char* buf) {
  for (size_t i=0;i<downloads.size();++i) {
    auto file=downloads[i];
    m[0]=file->id;
    if (file->phase==NbWebFile::Question) {
      if (std::exchange(file->told,true)) continue;
      m[1]=2;
      m[3]=nb_utf8(file->url,buf);
      return 13;
    }
    if (file->phase==NbWebFile::Offer) {
      LPWSTR raw=nullptr;
      file->args->get_ResultFilePath(&raw);
      const W name=nb_string(raw);
      const INT64 size=total(file->op.Get());
      m[1]=int(size); m[2]=int(size>>32);
      m[3]=nb_utf8(file->url,buf);
      m[4]=nb_utf8(name.substr(name.find_last_of(L"\\/")+1),buf+m[3]);
      file->phase=NbWebFile::Asking;
      return 14;
    }
    const bool over=file->phase==NbWebFile::Over;
    if ((!over && file->phase!=NbWebFile::Running) || std::exchange(file->told,true)) continue;
    m[1]=int(file->bytes); m[2]=int(file->bytes>>32);
    m[3]=m[4]=0;
    m[5]=file->end;
    if (over) downloads.erase(downloads.begin()+ptrdiff_t(i));
    return 15;
  }
  return 0;
}
