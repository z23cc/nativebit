constexpr UINT kPromiseReady=WM_APP+142;

struct NbPromise : std::enable_shared_from_this<NbPromise> {
  struct Item {
    std::wstring name,path;
    int64_t size=-1;
    std::atomic<int> status{0};
  } items[128];
  int count=0;
  uint64_t left=0;
  HWND hwnd=nullptr;
  std::shared_ptr<NbPromise> ticket;
  std::atomic<bool> ready{false}, stopped{false};
  std::atomic<uint64_t> bytes{0}, completed{0};
  std::wstring root;

  static std::shared_ptr<NbPromise> describe(IDataObject *data) {
    FORMATETC fmt{static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"FileGroupDescriptorW")),
                  nullptr,DVASPECT_CONTENT,-1,TYMED_HGLOBAL};
    STGMEDIUM m{};
    if (FAILED(data->GetData(&fmt,&m))) return {};
    if (m.tymed!=TYMED_HGLOBAL || !m.hGlobal) { ReleaseStgMedium(&m); return {}; }
    auto p=std::make_shared<NbPromise>();
    const auto len=GlobalSize(m.hGlobal);
    if (auto g=static_cast<FILEGROUPDESCRIPTORW *>(GlobalLock(m.hGlobal))) {
      if (len>=sizeof(*g) && g->cItems<=128 && len>=offsetof(FILEGROUPDESCRIPTORW,fgd)+g->cItems*sizeof(FILEDESCRIPTORW)) {
        for (UINT i=0;i<g->cItems;i++) {
          const auto &f=g->fgd[i];
          auto &item=p->items[p->count++];
          std::wstring name(f.cFileName,wcsnlen(f.cFileName,MAX_PATH));
          auto pos=name.find_last_of(L"/\\");
          if (pos!=std::wstring::npos) name.erase(0,pos+1);
          for (auto &c:name) if (c<32 || wcschr(L"<>:\"|?*",c)) c=L'_';
          while (!name.empty() && (name.back()==L'.' || name.back()==L' ')) name.pop_back();
          item.name=name.empty() ? L"file" : name;
          if (f.dwFlags&FD_FILESIZE) item.size=static_cast<int64_t>((uint64_t(f.nFileSizeHigh)<<32)|f.nFileSizeLow);
        }
      }
      GlobalUnlock(m.hGlobal);
    }
    ReleaseStgMedium(&m);
    return p;
  }
  int extract(IDataObject *data,int i) {
    auto &item=items[i];
    if (item.size>=0 && uint64_t(item.size)>left) return -2;
    FORMATETC fmt{static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"FileContents")),
                  nullptr,DVASPECT_CONTENT,i,TYMED_ISTREAM};
    STGMEDIUM m{};
    if (FAILED(data->GetData(&fmt,&m))) {
      fmt.tymed=TYMED_HGLOBAL;
      if (FAILED(data->GetData(&fmt,&m))) return -1;
    }
    int status=-1;
    HANDLE file=stopped ? INVALID_HANDLE_VALUE : CreateFileW(item.path.c_str(),GENERIC_WRITE,
        FILE_SHARE_DELETE,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
    if (file!=INVALID_HANDLE_VALUE) {
      auto write=[&](const void *ptr,DWORD n) {
        DWORD done=0;
        if (n>left) { status=-2; return false; }
        if (stopped || !WriteFile(file,ptr,n,&done,nullptr) || done!=n) return false;
        bytes+=n;
        left-=n;
        return true;
      };
      if (m.tymed==TYMED_ISTREAM && m.pstm) {
        uint8_t buf[65536];
        while (!stopped) {
          ULONG n=0;
          HRESULT hr=m.pstm->Read(buf,sizeof(buf),&n);
          if (FAILED(hr) || n>sizeof(buf) || (n && !write(buf,n))) break;
          if (!n || hr==S_FALSE) { status=1; break; }
        }
      } else if (m.tymed==TYMED_HGLOBAL && m.hGlobal) {
        const auto ptr=static_cast<const BYTE *>(GlobalLock(m.hGlobal));
        auto n=GlobalSize(m.hGlobal);
        if (item.size>=0) n=std::min(n,static_cast<size_t>(item.size));
        if (n>left) status=-2;
        else if (ptr || !n) {
          size_t k=0;
          while (k<n) {
            DWORD part=static_cast<DWORD>(std::min<size_t>(65536,n-k));
            if (!write(ptr+k,part)) break;
            k+=part;
          }
          if (k==n) status=1;
        }
        if (ptr) GlobalUnlock(m.hGlobal);
      }
      if (!CloseHandle(file)) status=-1;
      if (status!=1 || stopped) DeleteFileW(item.path.c_str());
    }
    ReleaseStgMedium(&m);
    return status;
  }
  void fail(int code) {
    stopped=true;
    for (int i=0;i<count;i++) { int pending=0; items[i].status.compare_exchange_strong(pending,code); }
    PostMessageW(hwnd,kPromiseReady,0,0);
  }
  void run(IDataObject *data) {
    GUID id{};
    wchar_t tmp[MAX_PATH]{}, guid[40]{};
    DWORD n=GetTempPathW(MAX_PATH,tmp);
    if (!n || n>=MAX_PATH || FAILED(CoCreateGuid(&id)) || !StringFromGUID2(id,guid,40)) return fail(-1);
    root=std::wstring(tmp)+guid;
    if (!CreateDirectoryW(root.c_str(),nullptr)) { root.clear(); return fail(-1); }
    for (int i=0;i<count;i++) items[i].path=root+L"\\"+std::to_wstring(i)+L"-"+items[i].name;
    ready=true;
    if (stopped) { RemoveDirectoryW(root.c_str()); return; }
    std::thread([p=shared_from_this()] {
      NbIdle idle{GetTickCount64(),0,0};
      while (!p->stopped && p->completed<static_cast<uint64_t>(p->count)) {
        Sleep(500);
        if (nb_stalled(&idle,GetTickCount64(),p->bytes,p->completed)) {
          p->fail(-3);
          for (int i=0;i<p->count;i++) if (p->items[i].status!=1) DeleteFileW(p->items[i].path.c_str());
        }
      }
    }).detach();
    for (int i=0;i<count && !stopped;i++) {
      int pending=0;
      const auto before=bytes.load();
      int result=extract(data,i);
      if (result==1 && items[i].size>=0 && bytes-before!=uint64_t(items[i].size)) {
        DeleteFileW(items[i].path.c_str());
        result=-1;
      }
      items[i].status.compare_exchange_strong(pending,result);
      completed++;
      PostMessageW(hwnd,kPromiseReady,0,0);
    }
    if (stopped) RemoveDirectoryW(root.c_str());
  }
  void start(IDataObject *data,HWND window) {
    hwnd=window;
    IStream *stream=nullptr;
    if (FAILED(CoMarshalInterThreadInterfaceInStream(IID_IDataObject,data,&stream))) return fail(-1);
    Microsoft::WRL::ComPtr<IDataObjectAsyncCapability> async;
    BOOL mode=FALSE;
    bool begun=SUCCEEDED(data->QueryInterface(IID_PPV_ARGS(&async))) &&
        SUCCEEDED(async->GetAsyncMode(&mode)) && mode && SUCCEEDED(async->StartOperation(nullptr));
    std::thread([p=shared_from_this(),stream,begun] {
      HRESULT init=CoInitializeEx(nullptr,COINIT_MULTITHREADED);
      IDataObject *obj=nullptr;
      if (SUCCEEDED(CoGetInterfaceAndReleaseStream(stream,IID_PPV_ARGS(&obj)))) {
        p->run(obj);
        Microsoft::WRL::ComPtr<IDataObjectAsyncCapability> finish;
        if (begun && SUCCEEDED(obj->QueryInterface(IID_PPV_ARGS(&finish))))
          finish->EndOperation(p->stopped ? E_ABORT : S_OK,nullptr,p->stopped ? 0 : DROPEFFECT_COPY);
        obj->Release();
      } else p->fail(-1);
      if (SUCCEEDED(init)) CoUninitialize();
    }).detach();
  }
};
