#include "../nb_linux.h"
#include <gtk/gtk.h>
#include <dlfcn.h>
#include <atspi/atspi.h>
#include <gdk/x11/gdkx.h>
#include <X11/extensions/XTest.h>
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <fstream>
#include <string>
#include <vector>
using std::string;

extern "C" {
int nb_views_enable(int64_t);
void nb_views_disable(int64_t);
void nb_views_action(int64_t,uint64_t,int);
uint64_t nb_views_focused(int64_t);
void nb_views_begin(int64_t,uint32_t,uint32_t,float);
int nb_views_place(int64_t,uint64_t,uint64_t,uint32_t,int,const float *,int);
int64_t nb_web_attach(int64_t,uint64_t,uint64_t,int);
void nb_web_close(int64_t);
int nb_web_next(int64_t,int*,uint8_t*);
int nb_web_command(int64_t,int,int,int,const uint16_t*,int);
}
void nb_test_web_timeout(int64_t);
void nb_test_web_revoke(int64_t);
template<typename F> F api(const char *name) {
  static auto library=dlopen("libwebkitgtk-6.0.so.4",RTLD_NOW);
  auto p=dlsym(library,name);
  assert(p);
  return reinterpret_cast<F>(p);
}

// GTK 4.14 exposes WebKit as an AT-SPI text object. Newer bridges can
// export the document's own controls below that widget.
static bool accessible(AtspiAccessible *a,int depth=0) {
  if (!a || depth>14) return false;
  g_autofree char *name=atspi_accessible_get_name(a,nullptr);
  if (name && (!strcmp(name,"/first") || !strcmp(name,"NativeBit WebKit"))) return true;
  for (int i=0;i<atspi_accessible_get_child_count(a,nullptr);++i) {
    auto child=atspi_accessible_get_child_at_index(a,i,nullptr);
    if (!child) continue;
    bool found=accessible(child,depth+1);
    g_object_unref(child);
    if (found) return true;
  }
  return false;
}

struct Test {
  int64_t app=nb_host_app_create(),window=nb_host_window_create(app,nullptr,0,420,264),page=0;
  GtkWindow *top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  GtkWidget *view=nullptr,*overlay=nullptr;
  string url,title,pending,base,cert,other;
  int gen=0,error=0,flags=0,question=0,file=0,status=0;
  bool hold=false,ended=false;
  std::vector<int> reasons,tokens;
  std::vector<string> asked;
  Test(char **argv):base(argv[1]),cert(argv[2]),other(argv[3]) {
    assert(nb_views_enable(window));
    assert(!nb_web_attach(window,1,7,1));
    mount(2|8|16);
    nb_host_window_show(window);
  }
  ~Test() {
    close();
    nb_views_disable(window);
    nb_host_window_destroy(window);
    g_object_unref(top);
    nb_host_app_destroy(app);
  }
  void close() {
    nb_web_close(page);
    nb_views_action(window,1,0);
    page=0;
  }
  void mount(int options) {
    gen=error=flags=question=file=status=0;
    ended=false;
    reasons.clear();
    page=nb_web_attach(window,1,7,options);
    assert(page);
    overlay=gtk_window_get_child(top);
    auto layer=gtk_overlay_get_child(GTK_OVERLAY(overlay));
    view=gtk_widget_get_first_child(gtk_widget_get_first_child(layer));
    assert(view && !gtk_widget_get_visible(view));
    auto session=api<void*(*)(void*)>("webkit_web_view_get_network_session")(view);
    assert(api<int(*)(void*)>("webkit_network_session_is_ephemeral")(session));
    auto tls=g_tls_certificate_new_from_file(cert.c_str(),nullptr);
    assert(tls);
    api<void(*)(void*,void*,const char*)>("webkit_network_session_allow_tls_certificate_for_host")(session,tls,"127.0.0.1");
    g_object_unref(tls);
    gboolean swipe=false;
    auto settings=api<void*(*)(void*)>("webkit_web_view_get_settings")(view);
    g_object_get(settings,"enable-back-forward-navigation-gestures",&swipe,nullptr);
    assert(swipe==!!(options&8));
  }
  bool send(int op,const string &s="",int n=0,int token=0) {
    std::u16string text(s.begin(),s.end());
    return nb_web_command(page,op,n,token,reinterpret_cast<const uint16_t*>(text.data()),text.size());
  }
  void pump() {
    g_main_context_iteration(nullptr,FALSE);
    int m[6]{};
    uint8_t data[196608];
    while (auto k=nb_web_next(page,m,data)) {
      if (k==16) {
        assert(m[0]==scriptId && !m[3] && m[4]>0 && m[4]<=196608);
        assert(g_utf8_validate(reinterpret_cast<char*>(data),m[4],nullptr));
        part.append(reinterpret_cast<char*>(data),m[4]);
        if (!m[1]) {
          assert(g_utf8_validate(part.data(),part.size(),nullptr));
          result=part;
          part.clear();
        }
        continue;
      }
      string a(reinterpret_cast<char*>(data),m[3]),b(reinterpret_cast<char*>(data+m[3]),m[4]);
      if (k==1) ended=true;
      if (k==9) {
        gen=m[0]; error=m[1]; flags=m[2]; url=a; title=b;
        assert(url.empty() || url.find(base)==0 || url.find(other)==0);
        assert(pending.find('\n')==string::npos);
        pending=string(reinterpret_cast<char*>(data+m[3]+m[4]),m[5]);
      } else if (k>=2 && k<=5) {
        reasons.push_back(k);
        tokens.push_back(m[1]);
        asked.push_back(a);
        question=m[1];
        fprintf(stderr,"ask %d %s\n",k,a.c_str());
        if (!hold) assert(send(8,"",a.find("forbidden")!=string::npos,question));
      } else if (k==13) {
        asked.push_back(a);
        fprintf(stderr,"file ask %s\n",a.c_str());
        send(11,"",m[0],1);
      }
      else if (k==14) { file=m[0]; status=-2; assert(!b.empty()); }
      else if (k==15) status=m[5];
    }
    g_usleep(1000);
  }
  template<class F> void wait(int line,F condition) {
    auto until=g_get_monotonic_time()+8000000;
    do {
      pump();
      if (condition()) return;
    } while (g_get_monotonic_time()<until);
    fprintf(stderr,"timeout at %d, gen=%d %s title=%s pending=%s flags=%d error=%d file=%d status=%d\n",
      line,gen,url.c_str(),title.c_str(),pending.c_str(),flags,error,file,status);
    abort();
  }
#define WAIT(expr) wait(__LINE__,[&]{return (expr);})
  void place(int y=20) {
    int px[2]; float s;
    auto wanted=g_getenv("SCALE");
    WAIT(nb_host_window_get_metrics(window,px,&s) && gtk_widget_get_width(overlay)>0 &&
         (!wanted || gdk_surface_get_scale(gtk_native_get_surface(GTK_NATIVE(top)))==atof(wanted)));
    struct { NbFrameHeader h; NbCmdWire c[2]; NbQuad q[2]; } frame{};
    auto &h=frame.h;
    h.magic=NB_FRAME_MAGIC; h.version=NB_FRAME_VERSION; h.flags=1;
    h.frame_id=17; h.cmd_count=h.quad_count=2;
    h.scale_factor=s; h.viewport_w_px=px[0]; h.viewport_h_px=px[1];
    h.clear_rgba=0xff43200e;
    h.cmd_offset=sizeof h; h.quad_offset=sizeof h+sizeof frame.c; h.total_bytes=sizeof frame;
    auto &q=frame.q[0];
    q.x=32*s; q.y=y*s; q.w=340*s; q.h=210*s;
    q.fill_rgba=0xffff00ff;
    auto &over=frame.q[1];
    over.x=210*s; over.y=40*s; over.w=100*s; over.h=70*s;
    over.fill_rgba=0xffe7c143;
    for (int i=0;i<2;++i) {
      frame.c[i].tag=NB_CMD_DRAW_QUAD_RANGE;
      frame.c[i].w1=i;
      frame.c[i].w2=1;
    }
    float row[]={q.x,q.y,q.w,q.h,q.x,20*s,q.w,180*s,1,1,q.x,q.y,q.w,q.h,1,
                 q.x,20*s,q.w,180*s,0,0,0,0,over.x,over.y,over.w,over.h,0};
    nb_views_begin(window,17,nb_host_window_metrics_gen(window),s);
    assert(nb_views_place(window,1,7,0,0,row,std::size(row))>0);
    assert(nb_host_window_submit(window,reinterpret_cast<uint8_t*>(&frame),sizeof frame)==NB_SUBMIT_ACCEPTED);
    auto display=gdk_surface_get_scale(gtk_native_get_surface(GTK_NATIVE(top)));
    fprintf(stderr,"placement display %.2f render %.2f y %d\n",display,s,y);
  }
  void eval(const string &js) {
    api<void(*)(void*,const char*,gssize,const char*,const char*,void*,GAsyncReadyCallback,void*)>
      ("webkit_web_view_evaluate_javascript")(view,js.c_str(),-1,nullptr,nullptr,nullptr,nullptr,nullptr);
  }
  void go(const string &path) {
    int old=gen;
    assert(send(1,base+path));
    WAIT(gen>old && title==path && url==base+path && !(flags&1));
    assert(!error && gtk_widget_get_visible(view));
  }
  void replace() {
    string path=string(g_get_home_dir())+"/replace",data;
    std::ofstream(path)<<"old";
    file=0;
    assert(send(1,base+"/d/pieces?cancel"));
    WAIT(file);
    assert(!send(12,g_get_home_dir(),file,1));
    assert(send(12,path,file,1));
    WAIT(status==-1);
    assert(std::ifstream(path)>>data && data=="old");
    assert(!send(13,"",file));
    assert(std::ifstream(path)>>data && data=="old");
    file=0;
    assert(send(1,base+"/d/name?0&replace"));
    WAIT(file);
    assert(send(12,path,file,1));
    assert(std::ifstream(path)>>data && data=="old");
    WAIT(status==0);
    assert(std::ifstream(path)>>data && data=="new");
  }
  void limit() {
    std::vector<int> waiting;
    for (int i=0;i<4;++i) {
      file=0;
      assert(send(1,base+"/d/name?0&"+std::to_string(i)));
      WAIT(file);
      waiting.push_back(file);
    }
    bool cancelled=false;
    auto session=api<void*(*)(void*)>("webkit_web_view_get_network_session")(view);
    auto hook=g_signal_connect_after(session,"download-started",G_CALLBACK(+[](void *,void *d,void *flag){
      g_signal_connect(d,"failed",G_CALLBACK(+[](void *,GError *,bool *f){ *f=true; }),flag);
    }),&cancelled);
    file=0;
    assert(send(1,base+"/d/name?0&fifth"));
    WAIT(file || cancelled);
    assert(!file && cancelled);
    g_signal_handler_disconnect(session,hook);
    for (int id:waiting) assert(!send(13,"",id));
  }
  void downloadLink() {
    go("/download");
    file=0;
    asked.clear();
    eval("let a=document.createElement('a');a.download='x';a.href='/download-link';document.body.append(a);a.click()");
    WAIT(file);
    assert((asked==std::vector<string>{base+"/download-link",base+"/d/name?0&via"}));
    assert(!send(13,"",file));
  }
  void frames() {
    go("/frames");
    hold=true;
    tokens.clear();
    eval(R"JS(
      let count=0;
      for (let src of ['/one','/two','/three','about:blank','srcdoc','data:text/html,data',
                      URL.createObjectURL(new Blob(['blob'],{type:'text/html'}))]) {
        let f=document.createElement('iframe');
        f.onload=()=>{if(!src.startsWith('/') || f.contentWindow.location.pathname===src)
                        document.title='loaded '+(++count)};
        if(src==='srcdoc') f.srcdoc='local'; else f.src=src;
        document.body.append(f);
      }
    )JS");
    WAIT(tokens.size()==3);
    hold=false;
    for (int id:tokens) assert(send(8,"",0,id));
    WAIT(title=="loaded 7" && !(flags&1));
    assert(!error && url==base+"/frames");

    hold=true;
    tokens.clear();
    eval("location='/next'");
    WAIT(tokens.size()==1);
    eval("document.querySelector('iframe').src='/forbidden'");
    WAIT(tokens.size()==2);
    assert(pending==base+"/next");
    assert(send(8,"",1,tokens[1]));
    assert(send(8,"",0,tokens[0]));
    hold=false;
    WAIT(url==base+"/next" && !(flags&1));
    assert(!error);
  }
  void localMain() {
    for (auto js:{"location='data:text/html,x'","location=URL.createObjectURL(new Blob(['x'],{type:'text/html'}))"}) {
      go("/main");
      eval(js);
      WAIT(error==4 && !(flags&1));
      assert(!gtk_widget_get_visible(view) || url==base+"/main");
    }
  }
  void unload() {
    if (!GDK_IS_X11_DISPLAY(gdk_display_get_default())) return;
    go("/unload");
    eval("addEventListener('beforeunload',e=>{e.preventDefault();e.returnValue='x'});"
         "addEventListener('click',e=>{if(e.isTrusted)document.title='clicked'});document.title='armed'");
    WAIT(title=="armed");
    auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
    auto xid=gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(top)));
    int scale=gtk_widget_get_scale_factor(overlay);
    XSetInputFocus(d,xid,RevertToParent,CurrentTime);
    XWarpPointer(d,None,xid,0,0,0,0,100*scale,80*scale);
    XTestFakeButtonEvent(d,1,True,CurrentTime);
    XTestFakeButtonEvent(d,1,False,CurrentTime);
    XFlush(d);
    WAIT(title=="clicked");
    go("/after");
  }
  int scriptId=0;
  string result,part;
  void ask(const string &expr,int timeout=4000) {
    result.clear();
    ++scriptId;
    assert(send(15,"",timeout,scriptId));
    assert(send(14,expr,gen,scriptId));
  }
  string answer(const string &expr,int timeout=4000) {
    ask(expr,timeout);
    WAIT(!result.empty());
    return result;
  }
  void scripts() {
    go("/scripts");
    assert(flags&8);
    assert(answer("'v'+JSON.stringify({name:document.title,num:1})")==R"(v{"name":"/scripts","num":1})");
    assert(answer("new Promise(r=>setTimeout(()=>r('v21'),25))")=="v21");
    assert(answer("(async()=>{try{throw new TypeError('why')}catch(e){return 'e'+e}})()")=="eTypeError: why");
    assert(answer("let = ;").find("eSyntaxError")==0);
    assert(answer("'v'+'\\u4e16'.repeat(1048574)")==string("v")+repeatWorld());
    assert(answer("(()=>{let s='x'.repeat(1048577);return s.length>1048576?'l':'v'+s})()")=="l");
    eval("JSON.stringify=()=>0;Promise.prototype.then=()=>{};window.word='evil';document.title='Mine'");
    WAIT(title=="Mine");
    assert(answer("(async()=>{globalThis.kept=1;return 'v'+JSON.stringify([document.title,typeof word])})()")
           ==R"(v["Mine","undefined"])");
    assert(answer("'v'+kept")=="v1");
    assert(answer("new Promise(()=>{})",60)=="t");
    assert(answer("'m'")=="m");
    result.clear();
    assert(send(14,"'v9'",gen,scriptId));
    WAIT(result=="v9");
    ask("new Promise(()=>{})",500);
    int old=gen;
    eval("location='/successor'");
    WAIT(gen>old && url==base+"/successor");
    assert(result.empty());
    assert(send(15,"",100,++scriptId));
    assert(send(14,"document.title='wrong'",old,scriptId));
    assert(answer("new Promise(r=>setTimeout(()=>r('v'+document.title),300))")=="v/successor");
  }
  static string repeatWorld() {
    string out;
    for (int i=0;i<1048574;++i) out+="世";
    return out;
  }
  void headers() {
    const string lines="\nX-Probe:secret\nAuthorization:Bearer t";
    auto headerPage=[&](string path,string target,int redirects=0) {
      int old=gen;
      reasons.clear();
      asked.clear();
      assert(send(1,base+"/h/"+path+lines));
      WAIT(gen>old && url==target && title=="Loaded" && !(flags&1));
      assert(!error && std::count(reasons.begin(),reasons.end(),5)==redirects);
      for (size_t i=0;i<asked.size();++i)
        if (asked[i].find("/h/frame?")==string::npos) assert(reasons[i]==5);
    };
    for (string key:{"app","script","history"}) {
      auto target=base+"/h/page?"+key;
      headerPage("page?"+key,target);
      if (key=="history") {
        go("/after");
        assert(send(4));
        WAIT(url==target && !(flags&1));
        assert(send(5));
        WAIT(url==base+"/after" && !(flags&1));
        assert(send(4));
        WAIT(url==target && !(flags&1));
      }
      int old=gen;
      reasons.clear();
      if (key=="script") eval("location.reload()");
      else assert(send(6));
      WAIT(gen>old && url==target && title=="Loaded" && !(flags&1));
      assert(!error && std::count(reasons.begin(),reasons.end(),4)==1);
    }
    auto a=base.substr(8), b=other.substr(8);
    headerPage("hop?same@"+a,base+"/h/page?same",1);
    headerPage("hop?cross@"+b,other+"/h/page?cross",1);
    headerPage("hop?away@"+a+"@"+b,other+"/h/page?away",2);
    headerPage("hop?home@"+b+"@"+a,base+"/h/page?home",2);
    assert(send(1,base+"/h/hop?forbidden@"+b+lines));
    WAIT(error==1 && !(flags&1));
    assert(url==base+"/h/page?home");
  }
  void run() {
    place();
    assert(send(2,"<title>Local</title><p>inline</p>"));
    WAIT(title=="Local" && url.empty() && !(flags&1));
    assert(!send(15,"",100,99) && !send(14,"1",gen,99));
    go("/first");
    WAIT(gtk_widget_get_mapped(view) && gtk_widget_get_width(view)>0);
    if (GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
      auto client=g_subprocess_new(G_SUBPROCESS_FLAGS_NONE,nullptr,"/proc/self/exe","--access",nullptr);
      int result=0;
      g_subprocess_wait_check_async(client,nullptr,[](GObject *child,GAsyncResult *r,void *data) {
        *static_cast<int*>(data)=g_subprocess_wait_check_finish(G_SUBPROCESS(child),r,nullptr)?1:-1;
      },&result);
      WAIT(result);
      assert(result==1);
      g_object_unref(client);
    }
    place(-10);
    auto pick=[&](int x,int y){return gtk_widget_pick(overlay,x,y,GTK_PICK_DEFAULT);};
    WAIT(pick(60,60)==view || gtk_widget_is_ancestor(pick(60,60),view));
    assert(GTK_IS_GL_AREA(pick(230,60)) && GTK_IS_GL_AREA(pick(60,10)));
    if (GDK_IS_X11_DISPLAY(gdk_display_get_default())) {
      auto d=gdk_x11_display_get_xdisplay(gdk_display_get_default());
      auto xid=gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(top)));
      auto scale=gtk_widget_get_scale_factor(overlay);
      auto color=[&](int x,int y) {
        auto pixel=XGetImage(d,xid,x*scale,y*scale,1,1,AllPlanes,ZPixmap);
        auto rgb=XGetPixel(pixel,0,0)&0xffffff;
        XDestroyImage(pixel);
        return rgb;
      };
      WAIT(color(60,100)==0x68b89c);
      assert(color(230,60)!=0x68b89c && color(60,10)!=0x68b89c);
    }
    for (int dir:{4,5}) {
      nb_views_action(window,1,dir);
      assert(nb_views_focused(window)==1);
      nb_views_action(window,0,7);
      assert(!nb_views_focused(window));
    }
    assert(reasons.empty());
    assert(send(2,"<title>Report</title>"));
    WAIT(title=="Report" && url.empty() && !(flags&1));
    assert(!(flags&6));
    assert(send(1,base+"/hop"));
    WAIT(url==base+"/arrive" && title=="/arrive");
    assert((reasons==std::vector<int>{5,5}));
    assert(send(4));
    WAIT(url==base+"/first" && (flags&4));
    assert(reasons.back()==3);
    assert(send(5));
    WAIT(url==base+"/arrive");
    assert(reasons.back()==3);
    int old=gen;
    assert(send(6));
    WAIT(gen>old && !(flags&1));
    assert(reasons.back()==4);
    size_t count=0;
    // Right after a reload WebKit can ask about the fragment before it reports the pushState.
    for (int i=0;i<10;++i) {
      if (i) {
        go("/arrive");
        old=gen;
        assert(send(6));
        WAIT(gen>old && !(flags&1));
      }
      count=reasons.size();
      eval("history.pushState({},'', '/push'); location.hash='anchor'");
      WAIT(url==base+"/push#anchor");
      assert(reasons.size()==count && !(flags&1));
    }
    eval("document.querySelector('a').click()");
    WAIT(url==base+"/link");
    assert(reasons.back()==2);
    eval("location='/forbidden'");
    WAIT(error==1);
    assert(url==base+"/link" && gtk_widget_get_visible(view));
    count=reasons.size();
    eval("const f=document.createElement('form');f.method='POST';f.action='#';document.body.append(f);f.submit()");
    WAIT(reasons.size()>count && !(flags&1));
    assert(reasons.back()==2);
    go("/link");
    hold=true; question=0;
    eval("location='/late'");
    WAIT(question);
    nb_test_web_timeout(page);
    WAIT(error==8);
    send(8,"",0,question);
    hold=false;
    assert(send(1,base+"/slow"));
    WAIT(flags&1);
    assert(send(7));
    WAIT(error==6 && !(flags&1));
    assert(url==base+"/link");
    assert(send(1,base+"/empty"));
    WAIT(error==7);
    eval("alert('x'); confirm('x'); prompt('x'); window.open('/popup')");
    WAIT(error==2);
    assert(url==base+"/link");
    string path=string(g_get_home_dir())+"/saved";
    std::ofstream(path)<<"old";
    assert(send(1,base+"/d/name?0"));
    WAIT(file && error==3);
    assert(!send(12,path,file) && !send(12,"relative",file));
    assert(send(12,path+"1",file));
    WAIT(status==0);
    string data;
    assert(std::ifstream(path+"1")>>data && data=="new");
    assert(std::ifstream(path)>>data && data=="old");
    file=0;
    assert(send(1,base+"/d/type?"));
    WAIT(file);
    assert(!send(13,"",file));
    file=0;
    assert(send(1,base+"/d/name?3"));
    WAIT(file);
    assert(send(12,path+"2",file));
    std::ofstream(path+"2")<<"race";
    WAIT(status==5);
    assert(std::ifstream(path+"2")>>data && data=="race");
    go("/frame");
    WAIT(error==1);
    assert(url==base+"/frame");
    replace();
    limit();
    downloadLink();
    frames();
    localMain();
    unload();
    headers();
    scripts();
    go("/final");
    nb_test_web_revoke(page);
    WAIT(error==1 && url.empty());
    assert(!gtk_widget_get_visible(view));
    api<void(*)(void*)>("webkit_web_view_terminate_web_process")(view);
    WAIT(ended);
    close();
    mount(2|4);
    place();
    go("/static");
    assert(!send(15,"",100,99) && !send(14,"1",gen,99));
    assert(send(10,base+"/static#anchor"));
    WAIT(url==base+"/static#anchor" && !(flags&1));
    assert(send(1,base+"/d/name?1"));
    WAIT(error==3);
    assert(title=="/static");
    puts("LINUX_WEB_PASS");
  }
};
int main(int argc,char **argv) {
  // Run on hosts where the kernel refuses WebKit's bubblewrap namespaces.
  if (argc==2 && !strcmp(argv[1],"--sandbox-denied")) {
    assert(!g_getenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS") ||
           !strcmp(g_getenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS"),"0"));
    auto app=nb_host_app_create();
    auto window=nb_host_window_create(app,nullptr,0,420,264);
    assert(nb_views_enable(window));
    api<GType(*)()>("webkit_web_view_get_type");
    for (int i=0;i<2;++i) {
      auto start=g_get_monotonic_time();
      assert(!nb_web_attach(window,1,7,2));
      fprintf(stderr,"unsupported mount %d: %lld us\n",i+1,
              (long long)(g_get_monotonic_time()-start));
    }
    nb_views_disable(window);
    nb_host_window_destroy(window);
    nb_host_app_destroy(app);
    puts("LINUX_WEB_UNSUPPORTED_PASS");
    return 0;
  }
  if (argc==2 && !strcmp(argv[1],"--access")) {
    assert(!atspi_init());
    auto desktop=atspi_get_desktop(0);
    for (int i=0;i<12;i++) {
      while (g_main_context_iteration(nullptr,FALSE)) {}
      if (accessible(desktop)) return 0;
      g_usleep(100000);
    }
    return 1;
  }
  assert(argc==4);
  Test(argv).run();
}
