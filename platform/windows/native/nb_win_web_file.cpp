#include "nb_win_web.h"
#include <algorithm>
#include <cwctype>

// The downloads of a page. A download is no navigation: the state record does not know them.
struct NbWebFile {
  using W=std::wstring;
  enum Phase { Question, Offer, Asking, Running, Over };
  int id=0, phase=Question, end=-1; // The end is -1 while it runs.
  W url,path;
  bool overwrite=false, told=false, leaving=false;
  INT64 bytes=0;
  ComPtr<ICoreWebView2DownloadStartingEventArgs> args;
  ComPtr<ICoreWebView2DownloadOperation> op;
  ComPtr<ICoreWebView2Deferral> token;
  void refuse() {
    if (!token) return;
    args->put_Cancel(TRUE);
    token->Complete();
    token.Reset(); args.Reset();
  }
  bool save(const W&,bool);
  int place();
  void fail();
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
  // WebView2 makes this file itself, and at the end it replaces whatever has the name by then.
  // So the name must be one that no other file can have. Ours only tells whether there can be one.
  GUID guid{};
  wchar_t own[40];
  if (FAILED(CoCreateGuid(&guid)) || !StringFromGUID2(guid,own,40)) return false;
  const W part=target+L"."+W(own+1,8)+W(own+10,4)+L".nbpart";
  HANDLE file=CreateFileW(part.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_FLAG_DELETE_ON_CLOSE,nullptr);
  if (file==INVALID_HANDLE_VALUE) return false;
  CloseHandle(file);
  if (FAILED(args->put_ResultFilePath(part.c_str())) || FAILED(token->Complete())) return false;
  token.Reset(); args.Reset();
  path=target;
  overwrite=replace;
  phase=Running;
  return true;
}
// The file is complete and has its mark of the web. WebView2 says where it is.
int NbWebFile::place() {
  LPWSTR raw=nullptr;
  op->get_ResultFilePath(&raw);
  op->get_BytesReceived(&bytes);
  const W part=nb_string(raw);
  // Chromium can take a body that ends too early for a whole one.
  if (!path.empty() && total(op.Get())<=bytes &&
      MoveFileExW(part.c_str(),path.c_str(),overwrite ? MOVEFILE_REPLACE_EXISTING : 0)) return 0;
  DeleteFileW(part.c_str());
  return 5;
}
void NbWebFile::fail() {
  phase=Over;
  end=5;
  told=false;
  refuse();
  // Without this WebView2 keeps the bytes and could go on.
  if (auto last=std::exchange(op,{})) last->Cancel();
}

void NbWeb::download(ICoreWebView2DownloadStartingEventArgs* a) {
  auto file=std::make_shared<NbWebFile>();
  LPWSTR raw=nullptr;
  a->put_Handled(TRUE);
  if (SUCCEEDED(a->get_DownloadOperation(&file->op))) file->op->get_Uri(&raw);
  file->url=nb_string(raw);
  // A connection that breaks makes WebView2 start again by itself, and it comes here again.
  for (auto& old : downloads) {
    INT64 n=0;
    if (!old->op || (old->op.Get()!=file->op.Get() && (old->phase!=NbWebFile::Running || old->url!=file->url ||
        FAILED(old->op->get_BytesReceived(&n)) || n>=old->bytes))) continue;
    a->put_Cancel(TRUE);
    old->fail();
    wake();
    return;
  }
  // The address of a main document has its permission already.
  const W at=address(file->url);
  auto known=std::find(reported.begin(),reported.end(),at);
  bool asked=known!=reported.end();
  if (asked) reported.erase(known);
  // It ended without a status, and this comes before its answer.
  if (!asked && !late.empty() && at==late) { asked=true; late.clear(); error=3; changed(); }
  EventRegistrationToken t{};
  auto weak=weak_from_this();
  auto moved=nb_handler<ICoreWebView2BytesReceivedChangedEventHandler>([weak,file](ICoreWebView2DownloadOperation* op,IUnknown*) {
    INT64 n=0;
    op->get_BytesReceived(&n);
    if (n<=file->bytes) return S_OK;
    file->bytes=n;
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
      if (state==COREWEBVIEW2_DOWNLOAD_STATE_COMPLETED && file->op) {
        file->end=file->place();
        file->phase=NbWebFile::Over;
        file->told=false;
      } else file->fail();
      if (p) p->wake();
    } else if (std::exchange(file->leaving,false) && p) --p->parting;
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
  // WebView2 deletes the bytes and then sends its last event.
  if (running) { file.leaving=true; ++parting; }
  if (auto op=std::exchange(file.op,{}); running) op->Cancel();
}
bool NbWeb::command_file(int op,int n,bool flag,const W& text) {
  auto at=std::find_if(downloads.begin(),downloads.end(),[n](auto& f){ return f->id==n; });
  if (at==downloads.end()) return false;
  auto file=*at;
  if (op==12) return file->save(text,flag);
  if (op==11 && flag && file->phase==NbWebFile::Question) { file->phase=NbWebFile::Offer; file->told=false; return true; }
  const bool placed=file->phase==NbWebFile::Over && !file->end;
  downloads.erase(at);
  drop(*file);
  if (op==11) { error=1; changed(); }
  return op==11 || placed;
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
