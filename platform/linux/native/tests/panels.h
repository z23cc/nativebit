#include "../../../common/nb_panels.h"
extern "C" void nb_alert(const NbPanel *,const char16_t *);
extern "C" void nb_share(const NbPanel *,const char16_t *);
extern "C" void nb_print(const NbPanel *,const void *);

static void spelling() {
  auto ask=[](int op,std::u16string text) {
    auto job=nb_spell_start(op,reinterpret_cast<const uint16_t *>(text.data()),text.size(),
                           reinterpret_cast<const uint16_t *>(u"en_US"),5);
    assert(job);
    char16_t result[2048];
    int n;
    while ((n=nb_spell_poll(job,result))<0) g_usleep(1000);
    nb_spell_drop(job);
    return std::u16string(result,n/2);
  };
  assert(ask(0,u"😀 hello wrold")==std::u16string({9,14}));
  auto suggestions=ask(1,u"wrold");
  assert(suggestions.find(u"world")!=suggestions.npos);
  assert(!ask(0,u"xyzzyzzyxy").empty());
  ask(2,u"xyzzyzzyxy");
  assert(ask(0,u"xyzzyzzyxy").empty());
  puts("LINUX_SPELLING_PASS");
}

static bool hasLabel(GtkWidget *w,const char *s) {
  if (GTK_IS_LABEL(w) && !strcmp(s,gtk_label_get_text(GTK_LABEL(w)))) return true;
  for (auto c=gtk_widget_get_first_child(w);c;c=gtk_widget_get_next_sibling(c))
    if (hasLabel(c,s)) return true;
  return false;
}

static void panels(int64_t app,int64_t win) {
  auto q=nb_services_new(app);
  auto wait=[&](int ticket) {
    int code=0,id;
    while (!(id=nb_services_take(q,&code))) g_main_context_iteration(nullptr,true);
    assert(ticket==id);
    return code;
  };
  const char16_t alert[]=u"1\0" u"0\0" u"1\0Close?\0Unsaved changes\0Discard\0Cancel";
  NbPanel c{q,1,app,nb_host_window_id(win),std::size(alert)-1};
  nb_alert(&c,alert);
  c.ticket=2;
  nb_alert(&c,alert);
  assert(wait(2)==-3);
  auto close=[](void *)->gboolean {
    auto list=gtk_window_get_toplevels();
    for (unsigned i=0;i<g_list_model_get_n_items(list);++i) {
      g_autoptr(GtkWindow) w=GTK_WINDOW(g_list_model_get_item(list,i));
      if (gtk_window_get_transient_for(w) && gtk_widget_get_mapped(GTK_WIDGET(w))) {
        assert(hasLabel(GTK_WIDGET(w),"⚠ Close?"));
        gtk_window_close(w);
        return G_SOURCE_REMOVE;
      }
    }
    return G_SOURCE_CONTINUE;
  };
  g_timeout_add(100,close,nullptr);
  assert(wait(1)==1);
  c.ticket=3; c.length=3;
  nb_print(&c,"bad");
  assert(wait(3)==-5);
  const char16_t text[]=u"x\0y\0w\0h\0t\0draft";
  c.ticket=4; c.length=std::size(text)-1;
  nb_share(&c,text);
  assert(wait(4)==0);
  auto path=std::u16string(u"x\0y\0w\0h\0f\0/etc/hostname",23);
  c.ticket=5; c.length=path.size();
  nb_share(&c,path.c_str());
  assert(wait(5)==0);
  c.ticket=6; c.length=9;
  nb_print(&c,"%PDF-1.7\n");
  assert(wait(6)==-1);
  nb_services_close(q);
  puts("LINUX_PANELS_PASS");
}
