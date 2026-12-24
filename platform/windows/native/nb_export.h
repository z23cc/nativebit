struct NbExportObject final : Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, IDataObject, IDataObjectAsyncCapability> {
  std::shared_ptr<NbDrag> state;
  FORMATETC formats[2]{
    {static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"FileGroupDescriptorW")),nullptr,DVASPECT_CONTENT,-1,TYMED_HGLOBAL},
    {static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"FileContents")),nullptr,DVASPECT_CONTENT,0,TYMED_ISTREAM}
  };
  BOOL mode=TRUE,active=FALSE;
  bool delivered=false,failed=false;

  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC *f) override {
    if (!(f->dwAspect&DVASPECT_CONTENT)) return DV_E_DVASPECT;
    for (auto &fmt:formats) if (fmt.cfFormat==f->cfFormat) {
      if (fmt.lindex!=f->lindex && f->lindex!=-1) return DV_E_LINDEX;
      return (fmt.tymed&f->tymed) ? S_OK : DV_E_TYMED;
    }
    return DV_E_FORMATETC;
  }
  HRESULT STDMETHODCALLTYPE GetData(FORMATETC *f,STGMEDIUM *out) override {
    *out={};
    HRESULT hr=QueryGetData(f);
    if (FAILED(hr)) return hr;
    auto &file=*state->file;
    if (f->cfFormat==formats[0].cfFormat) {
      HGLOBAL h=GlobalAlloc(GHND,sizeof(FILEGROUPDESCRIPTORW));
      auto g=static_cast<FILEGROUPDESCRIPTORW *>(GlobalLock(h));
      if (!g) { GlobalFree(h); return E_OUTOFMEMORY; }
      g->cItems=1;
      auto &d=g->fgd[0];
      d.dwFlags=FD_PROGRESSUI|FD_ATTRIBUTES;
      d.dwFileAttributes=FILE_ATTRIBUTE_NORMAL;
      if (file.size>=0) {
        d.dwFlags|=FD_FILESIZE;
        d.nFileSizeHigh=static_cast<DWORD>(file.size>>32);
        d.nFileSizeLow=static_cast<DWORD>(file.size);
      }
      wcscpy_s(d.cFileName,file.name.c_str());
      GlobalUnlock(h);
      out->tymed=TYMED_HGLOBAL;
      out->hGlobal=h;
      return S_OK;
    }
    if (!file.released || state->cancelled) return E_ABORT;
    if (!file.asked.exchange(true)) PostMessageW(file.window,kPromiseReady,0,0);
    // GetData runs on the OLE worker STA. The UI continues to submit frames.
    while (!file.replied && !state->cancelled) WaitForSingleObject(file.event,100);
    if (state->cancelled) return E_ABORT;
    hr=PathIsRelativeW(file.path.c_str()) ? E_INVALIDARG :
        SHCreateStreamOnFileEx(file.path.c_str(),STGM_READ|STGM_SHARE_DENY_WRITE,
        FILE_ATTRIBUTE_NORMAL,FALSE,nullptr,&out->pstm);
    if (SUCCEEDED(hr)) { out->tymed=TYMED_ISTREAM; delivered=true; }
    else failed=true;
    return hr;
  }
  HRESULT STDMETHODCALLTYPE SetAsyncMode(BOOL enabled) override {mode=enabled;return S_OK;}
  HRESULT STDMETHODCALLTYPE GetAsyncMode(BOOL *v) override {*v=mode;return S_OK;}
  HRESULT STDMETHODCALLTYPE StartOperation(IBindCtx *) override {active=TRUE;return S_OK;}
  HRESULT STDMETHODCALLTYPE InOperation(BOOL *v) override {*v=active;return S_OK;}
  HRESULT STDMETHODCALLTYPE EndOperation(HRESULT hr,IBindCtx *,DWORD) override {
    active=FALSE;
    if (FAILED(hr)) failed=true;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD dir,IEnumFORMATETC **out) override {
    return dir==DATADIR_GET ? SHCreateStdEnumFmtEtc(2,formats,out) : E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC *,STGMEDIUM *) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC *,FORMATETC *) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE SetData(FORMATETC *,STGMEDIUM *,BOOL) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC *,DWORD,IAdviseSink *,DWORD *) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA **) override {return E_NOTIMPL;}

  int finish(bool copied) {
    // Explorer can fetch the stream after DoDragDrop returns. Keep its STA pumping
    // through EndOperation. Only an unclaimed ticket may expire.
    ULONGLONG start=GetTickCount64();
    while (copied && active && !state->cancelled && !failed) {
      if (!state->file->asked && GetTickCount64()-start>=60000) return -2;
      MsgWaitForMultipleObjects(0,nullptr,FALSE,100,QS_ALLINPUT);
      MSG msg{};
      while (PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
      }
    }
    if (state->cancelled) return -2;
    if (failed) return -1;
    return copied && delivered && !state->cancelled ? 2 : -2;
  }
};
