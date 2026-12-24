// Exercise the same D2D control, replacing the spooler with an in-memory XPS package.
#include <initguid.h>
#include "../../platform/windows/native/nb_win_print.cpp"
#include <xpsobjectmodel_1.h>
#include <fstream>
#include <iterator>

struct Target final : IPrintDocumentPackageTarget, IXpsDocumentPackageTarget {
  ComPtr<IXpsOMObjectFactory> factory;
  ComPtr<IStream> stream;
  LONG refs=1;

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **out) override {
    if (riid==__uuidof(IXpsDocumentPackageTarget)) *out=static_cast<IXpsDocumentPackageTarget *>(this);
    else if (riid==__uuidof(IUnknown) || riid==__uuidof(IPrintDocumentPackageTarget))
      *out=static_cast<IPrintDocumentPackageTarget *>(this);
    else { *out=nullptr; return E_NOINTERFACE; }
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override {return InterlockedIncrement(&refs);}
  ULONG STDMETHODCALLTYPE Release() override {return InterlockedDecrement(&refs);}
  HRESULT STDMETHODCALLTYPE GetPackageTargetTypes(UINT32 *count, GUID **types) override {
    auto one=static_cast<GUID *>(CoTaskMemAlloc(sizeof(GUID)));
    if (!one) return E_OUTOFMEMORY;
    *one=ID_DOCUMENTPACKAGETARGET_MSXPS;
    *types=one;
    *count=1;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetPackageTarget(REFGUID type, REFIID riid, void **out) override {
    return type==ID_DOCUMENTPACKAGETARGET_MSXPS ? QueryInterface(riid,out) : E_NOINTERFACE;
  }
  HRESULT STDMETHODCALLTYPE Cancel() override {return S_OK;}
  HRESULT STDMETHODCALLTYPE GetXpsOMFactory(IXpsOMObjectFactory **out) override {
    return factory.CopyTo(out);
  }
  HRESULT STDMETHODCALLTYPE GetXpsOMPackageWriter(IOpcPartUri *seq,IOpcPartUri *discard,
                                                 IXpsOMPackageWriter **out) override {
    return factory->CreatePackageWriterOnStream(stream.Get(),FALSE,XPS_INTERLEAVING_OFF,
                                                seq,nullptr,nullptr,nullptr,discard,out);
  }
  HRESULT STDMETHODCALLTYPE GetXpsType(XPS_DOCUMENT_TYPE *type) override {
    *type=XPS_DOCUMENT_TYPE_XPS;
    return S_OK;
  }
};

int main() {
  if (FAILED(CoInitializeEx(nullptr,COINIT_MULTITHREADED))) return 1;
  try {
    Target target;
    check(CreateStreamOnHGlobal(nullptr,TRUE,&target.stream));
    check(CoCreateInstance(__uuidof(XpsOMObjectFactory),nullptr,CLSCTX_INPROC_SERVER,
                           IID_PPV_ARGS(&target.factory)));
    std::ifstream file("pages.bin",std::ios::binary);
    std::vector<uint8_t> data((std::istreambuf_iterator<char>(file)),std::istreambuf_iterator<char>());
    if (data.empty()) return 2;
    draw({data.data(),data.size()},&target);
    STATSTG stat{};
    check(target.stream->Stat(&stat,STATFLAG_NONAME));
    HGLOBAL handle;
    check(GetHGlobalFromStream(target.stream.Get(),&handle));
    std::ofstream out("result.xps",std::ios::binary);
    out.write(static_cast<const char *>(GlobalLock(handle)),stat.cbSize.LowPart);
    GlobalUnlock(handle);
    if (!out) return 3;
  } catch (HRESULT hr) {
    fprintf(stderr,"PrintControl error %08lx\n",static_cast<unsigned long>(hr));
    return 4;
  }
  CoUninitialize();
}
