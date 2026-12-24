#ifndef UNICODE
#define UNICODE
#endif
#include "../../common/nb_panels.h"
#include <objbase.h>
#include <commdlg.h>
#include <documenttarget.h>
#include <prntvpt.h>
#include <d3d11.h>
#include <d2d1_1.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <sstream>
#include <locale>
#include <memory>
#ifdef _MSC_VER
#pragma comment(lib,"comdlg32.lib")
#pragma comment(lib,"prntvpt.lib")
#endif

using Microsoft::WRL::ComPtr;
namespace {
void check(HRESULT hr) { if (FAILED(hr)) throw hr; }

// Only accepts the private, frozen display list. Never interpret a PDF here.
struct Reader {
  const uint8_t *p;
  size_t left;
  const uint8_t *take(size_t n) {
    if (n>left) throw E_INVALIDARG;
    auto data=p;
    p+=n;
    left-=n;
    return data;
  }
  template<class T> T read() {
    T value;
    memcpy(&value,take(sizeof(T)),sizeof(T));
    return value;
  }
  float number() { return read<float>(); }
  UINT word() { return read<UINT>(); }

  ComPtr<ID2D1PathGeometry> geometry(ID2D1Factory *factory, bool even=false, bool stroke=false) {
    auto n=word();
    if (!n) return {};
    std::istringstream data(std::string(reinterpret_cast<const char *>(take(n)),n));
    data.imbue(std::locale::classic());
    ComPtr<ID2D1PathGeometry> path;
    ComPtr<ID2D1GeometrySink> sink;
    check(factory->CreatePathGeometry(&path));
    check(path->Open(&sink));
    sink->SetFillMode(even ? D2D1_FILL_MODE_ALTERNATE : D2D1_FILL_MODE_WINDING);
    float a[6]{};
    bool open=false;
    auto end=[&] {
      if (open) sink->EndFigure(stroke ? D2D1_FIGURE_END_OPEN : D2D1_FIGURE_END_CLOSED);
      open=false;
    };
    while (data>>std::ws && !data.eof()) {
      int k=0;
      while (k<6 && (data.peek()=='-' || (data.peek()>='0' && data.peek()<='9'))) {
        if (!(data>>a[k++]>>std::ws)) throw E_INVALIDARG;
      }
      switch(data.get()) {
        case 'm': end(); sink->BeginFigure({a[0],a[1]},D2D1_FIGURE_BEGIN_FILLED); open=true; break;
        case 'l': sink->AddLine({a[0],a[1]}); break;
        case 'c': {
          D2D1_BEZIER_SEGMENT segment{{a[0],a[1]},{a[2],a[3]},{a[4],a[5]}};
          sink->AddBezier(&segment);
          break;
        }
        case 'h': end(); break;
        case 'r':
          if (data.get()!='e') throw E_INVALIDARG;
          sink->BeginFigure({a[0],a[1]},D2D1_FIGURE_BEGIN_FILLED);
          sink->AddLine({a[0]+a[2],a[1]});
          sink->AddLine({a[0]+a[2],a[1]+a[3]});
          sink->AddLine({a[0],a[1]+a[3]});
          sink->EndFigure(D2D1_FIGURE_END_CLOSED);
          break;
        default: throw E_INVALIDARG;
      }
    }
    end();
    check(sink->Close());
    return path;
  }
};

void draw(Reader r,IPrintDocumentPackageTarget *target) {
  ComPtr<ID3D11Device> d3d;
  check(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_WARP,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                          nullptr,0,D3D11_SDK_VERSION,&d3d,nullptr,nullptr));
  ComPtr<IDXGIDevice> dxgi;
  check(d3d.As(&dxgi));
  ComPtr<ID2D1Factory1> factory;
  check(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,__uuidof(ID2D1Factory1),nullptr,reinterpret_cast<void **>(factory.GetAddressOf())));
  ComPtr<ID2D1Device> device;
  check(factory->CreateDevice(dxgi.Get(),&device));
  ComPtr<ID2D1DeviceContext> dc;
  check(device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE,&dc));
  ComPtr<IWICImagingFactory> wic;
  check(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&wic)));
  ComPtr<ID2D1PrintControl> print;
  check(device->CreatePrintControl(wic.Get(),target,nullptr,&print));
  struct Glyph { ComPtr<ID2D1PathGeometry> path; float advance; };
  std::vector<Glyph> glyphs;
  auto count=r.word();
  for (UINT i=0;i<count;i++) glyphs.push_back({r.geometry(factory.Get()),r.number()});
  ComPtr<ID2D1SolidColorBrush> brush;
  D2D1_COLOR_F black{0,0,0,1};
  check(dc->CreateSolidColorBrush(&black,nullptr,&brush));
  auto color=[&] {
    auto c=r.take(4);
    D2D1_COLOR_F value{c[0]/255.f,c[1]/255.f,c[2]/255.f,c[3]/255.f};
    brush->SetColor(&value);
  };
  constexpr float dip=96.f/72;
  auto move=[&](float x,float y) {
    D2D1::Matrix3x2F m(dip,0,0,dip,dip*x,dip*y);
    dc->SetTransform(&m);
  };
  while (r.left) {
    D2D_SIZE_F size{r.number()*dip,r.number()*dip};
    ComPtr<ID2D1CommandList> page;
    check(dc->CreateCommandList(&page));
    dc->SetTarget(page.Get());
    dc->BeginDraw();
    move(0,0);
    for (auto op=r.read<char>();op!='0';op=r.read<char>()) {
      switch(op) {
        case '1': case '2': {
          color();
          auto path=r.geometry(factory.Get(),op=='2');
          if (path) dc->FillGeometry(path.Get(),brush.Get());
          break;
        }
        case '7': {
          color();
          auto path=r.geometry(factory.Get(),false,true);
          float width=r.number(), dash=r.number(), gap=r.number(), phase=r.number();
          bool round=r.read<char>()=='1';
          if (width<=0) break;
          D2D1_STROKE_STYLE_PROPERTIES style{};
          style.miterLimit=1;
          if (round) style.startCap=style.endCap=D2D1_CAP_STYLE_ROUND;
          float pattern[]={dash/width,gap/width};
          if (dash>0) {
            style.dashStyle=D2D1_DASH_STYLE_CUSTOM;
            style.dashOffset=phase/width;
          }
          ComPtr<ID2D1StrokeStyle> pen;
          check(factory->CreateStrokeStyle(&style,dash>0 ? pattern : nullptr,dash>0 ? 2u : 0u,&pen));
          dc->DrawGeometry(path.Get(),brush.Get(),width,pen.Get());
          break;
        }
        case '3': {
          auto path=r.geometry(factory.Get());
          D2D1_LAYER_PARAMETERS1 layer{{-1.e8f,-1.e8f,1.e8f,1.e8f},path.Get(),
            D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,D2D1::Matrix3x2F::Identity(),1,nullptr,D2D1_LAYER_OPTIONS1_NONE};
          dc->PushLayer(&layer,nullptr);
          break;
        }
        case '4': dc->PopLayer(); break;
        case '5': {
          float x=r.number(), y=r.number();
          D2D1_RECT_F rect{x,y,x+r.number(),y+r.number()};
          D2D1_SIZE_U pixels{r.word(),r.word()};
          UINT stride=r.word();
          D2D1_BITMAP_PROPERTIES1 props{{DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_PREMULTIPLIED},
                                        96,96,D2D1_BITMAP_OPTIONS_NONE,nullptr};
          ComPtr<ID2D1Bitmap1> image;
          check(dc->CreateBitmap(pixels,r.take(size_t(stride)*pixels.height),stride,&props,&image));
          dc->DrawBitmap(image.Get(),&rect,1,D2D1_INTERPOLATION_MODE_LINEAR,nullptr,nullptr);
          break;
        }
        case '6': {
          color();
          float x=r.number(), y=r.number();
          for (auto n=r.word(); n; --n) {
            auto &glyph=glyphs.at(r.word());
            move(x,y);
            if (glyph.path) dc->FillGeometry(glyph.path.Get(),brush.Get());
            x+=glyph.advance;
          }
          move(0,0);
          break;
        }
        default: throw E_INVALIDARG;
      }
    }
    check(dc->EndDraw());
    dc->SetTarget(nullptr);
    check(page->Close());
    check(print->AddPage(page.Get(),size,nullptr,nullptr,nullptr));
  }
  check(print->Close());
}
}

namespace {
constexpr auto pending=L"NativeBit.PendingPrint";
struct Job {
  HWND owner;
  int64_t queue;
  int ticket;
  std::vector<uint8_t> data;
  bool live() const {return GetPropW(owner,pending)==this && GetWindowLongPtrW(owner,GWLP_USERDATA);}
};

struct Dialog : PRINTDLGEXW {
  Dialog(HWND owner) : PRINTDLGEXW{} {
    lStructSize=sizeof(PRINTDLGEXW);
    hwndOwner=owner;
    Flags=PD_NOPAGENUMS|PD_NOSELECTION|PD_NOCURRENTPAGE|PD_HIDEPRINTTOFILE|PD_USEDEVMODECOPIESANDCOLLATE;
    nCopies=1;
    nStartPage=START_PAGE_GENERAL;
  }
  ~Dialog() {
    if (hDevNames) {GlobalUnlock(hDevNames); GlobalFree(hDevNames);}
    if (hDevMode) {GlobalUnlock(hDevMode); GlobalFree(hDevMode);}
  }
};

int submit(Job &job) {
  if (!job.live()) return -4;
  Dialog d(job.owner);
  check(PrintDlgExW(&d));
  if (d.dwResultAction!=PD_RESULT_PRINT || !job.live()) return -1;
  auto names=static_cast<DEVNAMES *>(GlobalLock(d.hDevNames));
  auto mode=static_cast<DEVMODEW *>(GlobalLock(d.hDevMode));
  if (!names || !mode) return -5;
  auto printer=reinterpret_cast<wchar_t *>(names)+names->wDeviceOffset;
  ComPtr<IStream> ticket;
  check(CreateStreamOnHGlobal(nullptr,TRUE,&ticket));
  HPTPROVIDER provider;
  check(PTOpenProvider(printer,1,&provider));
  HRESULT hr=PTConvertDevModeToPrintTicket(provider,mode->dmSize+mode->dmDriverExtra,mode,kPTJobScope,ticket.Get());
  PTCloseProvider(provider);
  check(hr);
  check(ticket->Seek({},STREAM_SEEK_SET,nullptr));
  ComPtr<IPrintDocumentPackageTargetFactory> factory;
  check(CoCreateInstance(__uuidof(PrintDocumentPackageTargetFactory),nullptr,
                         CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&factory)));
  ComPtr<IPrintDocumentPackageTarget> target;
  check(factory->CreateDocumentPackageTargetForPrintJob(printer,L"Document",nullptr,ticket.Get(),&target));
  try {draw({job.data.data(),job.data.size()},target.Get());}
  catch (...) {target->Cancel(); throw;}
  return 0;
}

DWORD WINAPI run(void *raw) {
  std::unique_ptr<Job> job(static_cast<Job *>(raw));
  HRESULT hr=CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
  int code=int(hr);
  if (SUCCEEDED(hr)) {
    try {code=submit(*job);}
    catch(HRESULT err) {code=int(err);}
    catch(...) {code=int(E_FAIL);}
    CoUninitialize();
  }
  if (job->live()) RemovePropW(job->owner,pending);
  nb_services_done(job->queue,job->ticket,code);
  return 0;
}
}

extern "C" void nb_print(const NbPanel *c,const uint8_t *data) {
  int64_t q=c->queue;
  int t=int(c->ticket);
  nb_services_hold(q);
  HWND owner=panelWindow(c->app,uint32_t(c->window));
  if (!owner) return nb_services_done(q,t,-4);
  if (GetPropW(owner,pending)) return nb_services_done(q,t,-3);
  try {
    auto job=new Job{owner,q,t,{data,data+c->length}};
    if (SetPropW(owner,pending,job)) {
      HANDLE thread=CreateThread(nullptr,0,run,job,0,nullptr);
      if (thread) {CloseHandle(thread);return;}
      RemovePropW(owner,pending);
    }
    delete job;
  } catch (...) {}
  nb_services_done(q,t,int(E_FAIL));
}
