#include <gdk-pixbuf/gdk-pixbuf.h>

static void effects(int64_t app) {
  uint8_t reason[500];
  auto compile=[&](const char *code,int expected) {
    auto id=nb_host_effect_open(app,reinterpret_cast<const uint8_t *>(code),strlen(code));
    assert(id);
    int result=0;
    for (int i=0;i<5000 && !result;++i) {
      result=nb_host_effect_state(app,id,reason,sizeof reason);
      if (!result) g_usleep(1000);
    }
    if (result<0 && expected>0) fprintf(stderr,"%.*s\n",-result-1,reason);
    assert(expected==1 ? result==1 : result<-1);
    return id;
  };
  auto bad=compile("broken",-1);
  nb_host_effect_close(app,bad);
  auto id=compile(R"(
float4 shade(SHADE_INPUTS float x,float y) {
  return float4(x,y,i[0][2],1.);
})",1);
  uint32_t ref[2];
  const int w=nb_bt_w,h=nb_bt_h;
  assert(nb_host_surface_create(app,w,h,NB_SURFACE_STORAGE_PRIVATE,ref));
  auto target=nb_host_offscreen_create(app,w,h);
  NbBlurTest t{};
  auto e=nb_bt_entry(&t,NB_EXT_SURFACE_QUAD,NB_CAP_OFFSCREEN_SURFACE);
  e->p[0]=ref[0]; e->p[1]=ref[1]; e->p[2]=65535; e->p[3]=0x100;
  nb_bt_quad(&t,0,0,w,h,0);
  NbBlurShot shot;
  for (float time:{0.f,0.7f}) {
    float input[]={float(w),float(h),time,1};
    assert(nb_host_effect_draw(app,id,ref[0],ref[1],input,4));
    assert(nb_bt_draw(&t,target,&shot));
    for (int y=1;y<h-1;++y) for (int x=1;x<w-1;++x) {
      auto p=shot.px+4*(y*w+x);
      assert(std::abs(p[0]-255*(x+.5)/w)<2 && std::abs(p[1]-255*(y+.5)/h)<2);
      assert(std::abs(p[2]-255*time)<2 && p[3]==255);
    }
  }
  if (auto file=g_getenv("NB_EFFECT_PNG")) {
    g_autoptr(GdkPixbuf) img=gdk_pixbuf_new_from_data(shot.px,GDK_COLORSPACE_RGB,true,8,w,h,4*w,nullptr,nullptr);
    assert(gdk_pixbuf_save(img,file,"png",nullptr,nullptr));
  }
  nb_host_effect_close(app,id);
  assert(nb_host_effect_state(app,id,reason,sizeof reason)<0);
  nb_host_offscreen_destroy(target);
  nb_host_surface_destroy(app,ref[0],ref[1]);
  puts("LINUX_EFFECT_PASS");
}
