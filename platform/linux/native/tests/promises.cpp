// Two processes, one drag. scripts/test_linux_promises.sh moves the pointer.
#include "../nb_linux.h"
#include <gtk/gtk.h>
#include <sys/stat.h>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <string>

extern "C" int64_t nb_offer(int64_t,int32_t,uint32_t,const uint16_t *,int32_t,const uint16_t *,int32_t,int64_t);
extern "C" int32_t nb_promise(int64_t,int32_t,int32_t,int64_t,uint8_t *,int64_t *);
extern "C" int64_t nb_win_window_create_standard(int64_t,const uint8_t *,int,int,int);
extern "C" int nb_host_window_set_file_drop(int64_t,int);
extern "C" void nb_host_file_hover(int64_t,int (*)(int64_t,float,float,int64_t,int));
extern "C" uint32_t nb_host_window_id(int64_t);

template<class F> void wait_for(F condition) {
  auto until=g_get_monotonic_time()+15000000;
  while (!condition()) {
    assert(g_get_monotonic_time()<until);
    g_main_context_iteration(nullptr,FALSE);
    g_usleep(1000);
  }
}

static std::string mode;
static int64_t limit=1000,claimed=0;
static int entered=0,left=0;

static std::string text(int64_t key,int op,int64_t *size) {
  static uint8_t buf[32768];
  int n=nb_promise(key,op,0,0,buf,size);
  assert(n>=0);
  return std::string(reinterpret_cast<char *>(buf),n);
}

static int hover(int64_t,float x,float y,int64_t key,int n) {
  if (n>=0) return 1;
  if (mode=="plain") return 0;
  printf("%d at %.0f %.0f\n",n,x,y);
  assert(n==-3 || (x>0 && y>0));
  if (n==-3) {
    ++left;
    puts("LEFT");
    return 1;
  }
  int64_t size;
  assert(nb_promise(key,1,0,0,nullptr,nullptr)==1);
  auto name=text(key,2,&size),type=text(key,3,&size);
  if (mode=="hostile") {
    assert(name==".._.._evil_x" && type.empty() && size==-1);
  } else {
    assert(name=="报告 1.pdf" && type=="application/pdf" && size==7);
  }
  if (!entered++) puts("ENTERED");
  if (n==-2) {
    puts("DROPPED");
    assert(!claimed && nb_promise(key,4,0,limit,nullptr,nullptr)==1);
    claimed=key;
  }
  return 1;
}

static int receive(int64_t app,int64_t window,GtkWindow *top) {
  if (mode=="foreign") {
    static bool read=false;
    auto target=gtk_drop_target_new(GDK_TYPE_FILE_LIST,GDK_ACTION_COPY);
    g_signal_connect(target,"drop",G_CALLBACK(+[](GtkDropTarget *,const GValue *v,double,double,void *)->gboolean {
      auto files=gdk_file_list_get_files(static_cast<GdkFileList *>(g_value_get_boxed(v)));
      g_autofree char *bytes=nullptr;
      g_autofree char *name=g_file_get_basename(G_FILE(files->data));
      assert(!files->next && !strcmp(name,"报告 1.pdf"));
      assert(g_file_load_contents(G_FILE(files->data),nullptr,&bytes,nullptr,nullptr,nullptr) && !strcmp(bytes,"dragged"));
      read=true;
      return TRUE;
    }),nullptr);
    gtk_widget_add_controller(GTK_WIDGET(top),GTK_EVENT_CONTROLLER(target));
    puts("READY");
    wait_for([&] { return read; });
    return 0;
  }
  if (mode=="limit") limit=6;
  assert(nb_host_window_set_file_drop(window,1));
  nb_host_file_hover(window,hover);
  puts("READY");
  if (mode=="plain") {
    // No zone wants the promise, so the app gets a path like from any other file.
    wait_for([&] {
      NbDispatchEntry e[64];
      int n=nb_host_peek_dispatch(app,0,e,64);
      for (int i=0;i<n;++i) if (e[i].channel==NB_DISPATCH_CHAN_HOST_CMD) {
        uint32_t meta[4];
        uint64_t number;
        float xy[2];
        uint8_t bytes[4096];
        int size;
        assert(nb_host_take_host_command(app,e[i].payload_handle,meta,&number,xy,bytes,sizeof bytes,&size)==1);
        assert(meta[0]==NB_HOST_CMD_FILES_DROPPED && !meta[2] && meta[3]==1);
        std::string path(reinterpret_cast<char *>(bytes)+4,size-4);
        assert(path.substr(path.rfind('/'))=="/报告 1.pdf");
        return true;
      }
      return false;
    });
    return 0;
  }
  wait_for([&] { return claimed!=0; });
  puts("CLAIMED");
  if (mode=="abandon") {
    nb_promise(claimed,6,0,0,nullptr,nullptr);
    return 0;
  }
  static uint8_t path[32768];
  int n=0;
  wait_for([&] { return (n=nb_promise(claimed,5,0,0,path,nullptr))!=0; });
  if (mode=="limit") assert(n==-2);
  else if (mode=="refuse") assert(n==-1);
  else {
    assert(n>0 && entered && left==(mode=="ok"));
    std::string file(reinterpret_cast<char *>(path),n);
    auto folder=file.substr(0,file.rfind('/'));
    struct stat st;
    assert(file.substr(folder.size())==(mode=="hostile" ? "/0-.._.._evil_x" : "/0-报告 1.pdf"));
    assert(!lstat(file.c_str(),&st) && S_ISREG(st.st_mode) && (st.st_mode&0777)==0600);
    assert(!stat(folder.c_str(),&st) && (st.st_mode&0777)==0700);
    g_autofree char *bytes=nullptr;
    assert(g_file_get_contents(file.c_str(),&bytes,nullptr,nullptr) && !strcmp(bytes,"dragged"));
    nb_promise(claimed,6,0,0,nullptr,nullptr);
    wait_for([&] { return access(folder.c_str(),F_OK)!=0; });
    return 0;
  }
  nb_promise(claimed,6,0,0,nullptr,nullptr);
  return 0;
}

static void press(int64_t app) {
  wait_for([&] {
    NbDispatchEntry events[32];
    int n=nb_host_peek_dispatch(app,0,events,32);
    for (int i=0;i<n;++i) {
      uint32_t words[64];
      int len=nb_host_take_event_group(app,events[i].payload_handle,reinterpret_cast<uint8_t *>(words),sizeof words,nullptr);
      nb_host_consume_dispatch_entry(app,events[i].channel,events[i].payload_handle);
      nb_host_ack_barrier(app,events[i].barrier_serial);
      if (len>0 && (words[0]&65535)==1 && !words[5]) return true;
    }
    return false;
  });
}

// A program that lies about the name and the size of its file.
static void hostile(GtkWindow *top,const char *path) {
  const char marker[]="../../evil\nx\0\xff\0-5";
  auto bytes=g_bytes_new_static(marker,sizeof marker-1);
  auto file=g_file_new_for_path(path);
  auto list=gdk_file_list_new_from_array(&file,1);
  GdkContentProvider *both[]={
    gdk_content_provider_new_for_bytes("application/x-nativebit-file-promise",bytes),
    gdk_content_provider_new_typed(GDK_TYPE_FILE_LIST,list)};
  auto seat=gdk_display_get_default_seat(gdk_display_get_default());
  auto drag=gdk_drag_begin(gtk_native_get_surface(GTK_NATIVE(top)),gdk_seat_get_pointer(seat),
                          gdk_content_provider_new_union(both,2),GDK_ACTION_COPY,0,0);
  assert(drag);
  static bool done=false;
  g_signal_connect(drag,"dnd-finished",G_CALLBACK(+[](GdkDrag *,void *) { done=true; }),nullptr);
  puts("DRAG");
  wait_for([&] { return done; });
}

static int send(int64_t app,int64_t window,GtkWindow *top,const char *path) {
  auto name=reinterpret_cast<const uint16_t *>(u"报告 1.pdf");
  auto type=reinterpret_cast<const uint16_t *>(u"application/pdf");
  auto bad=reinterpret_cast<const uint16_t *>(u"a/b");
  auto wid=nb_host_window_id(window);
  assert(!nb_offer(app,2,wid,name,8,type,15,7));
  puts("READY");
  press(app);
  if (mode=="hostile") {
    hostile(top,path);
    return 0;
  }
  assert(!nb_offer(app,2,wid,bad,3,type,15,7));
  auto key=nb_offer(app,2,wid,name,8,type,15,7);
  assert(key && !nb_offer(app,2,wid,name,8,type,15,7));
  puts("DRAG");
  if (mode=="withdraw") {
    // The script makes this file while the pointer is over the other window.
    wait_for([] { return !access("withdraw",F_OK); });
    assert(!nb_offer(key,0,0,nullptr,0,nullptr,0,-1));
    nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
    puts("WITHDRAWN");
    press(app);
    key=nb_offer(app,2,wid,name,8,type,15,7);
    assert(key);
    nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
    return 0;
  }
  int state=0;
  wait_for([&] { return (state=nb_offer(key,0,0,nullptr,0,nullptr,0,-1))!=0; });
  if (mode=="cancel") {
    assert(state==-2);
  } else {
    assert(state==1);
    puts("WANTED");
    if (mode!="refuse" && mode!="abandon") {
      auto units=g_utf8_to_utf16(path,-1,nullptr,nullptr,nullptr);
      int n=0;
      while (units[n]) ++n;
      assert(nb_offer(key,1,0,units,n,nullptr,0,-1)>=0);
      g_free(units);
    }
    if (mode!="refuse") {
      wait_for([&] { return (state=nb_offer(key,0,0,nullptr,0,nullptr,0,-1))!=0 && state!=1; });
      // GDK does not pass on that an X11 target turned the content down after it read it.
      bool x11=!strcmp(g_getenv("GDK_BACKEND"),"x11");
      assert(state==(mode=="abandon" || (mode=="limit" && !x11) ? -2 : 2));
    }
  }
  nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
  return 0;
}

int main(int argc,char **argv) {
  assert(argc==4);
  setbuf(stdout,nullptr);
  std::string side=argv[1];
  mode=argv[2];
  auto app=nb_host_app_create();
  auto window=nb_win_window_create_standard(app,reinterpret_cast<const uint8_t *>(argv[1]),side.size(),400,300);
  assert(window);
  auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  gtk_window_set_decorated(top,false);
  nb_host_window_show(window);
  wait_for([&] { return gtk_widget_get_mapped(GTK_WIDGET(top)) && gtk_widget_get_width(GTK_WIDGET(top))>0; });
  int code=side=="sender" ? send(app,window,top,argv[3]) : receive(app,window,top);
  // The last answer to the other side leaves through the main loop.
  auto until=g_get_monotonic_time()+1000000;
  wait_for([&] { return g_get_monotonic_time()>until; });
  puts("PASS");
  g_object_unref(top);
  nb_host_app_destroy(app);
  return code;
}
