#include "../nb_linux.h"
#include "../../../common/nb_http.h"
#include "../../../windows/native/tests/image_fixtures.h"
#include <libsoup/soup.h>
#include <cassert>
#include <cstring>
#include <cstdio>

extern int nb_test_image_parses(int64_t,int);
extern "C" int64_t nb_win_image_kept(int64_t,int);
static std::vector<uint8_t> fetch() {
  auto server=soup_server_new(nullptr,nullptr);
  soup_server_add_handler(server,"/blue",[](SoupServer *,SoupServerMessage *msg,const char *,GHashTable *,void *) {
    soup_server_message_set_status(msg,200,nullptr);
    soup_server_message_set_response(msg,"image/png",SOUP_MEMORY_STATIC,
      reinterpret_cast<const char *>(kAlphaPng.data()),kAlphaPng.size());
  },nullptr,nullptr);
  assert(soup_server_listen_local(server,0,SOUP_SERVER_LISTEN_IPV4_ONLY,nullptr));
  auto uris=soup_server_get_uris(server);
  auto wire=g_strdup_printf("GET\nhttp://127.0.0.1:%d/blue\n",g_uri_get_port(static_cast<GUri *>(uris->data)));
  auto p=nb_http_new();
  auto r=nb_http_start(p,reinterpret_cast<uint8_t *>(wire),strlen(wire),nullptr,0,4096,4096,2000,4000,0,0);
  assert(p && r);
  std::vector<uint8_t> bytes;
  for (;;) {
    int64_t info[4];
    int code=nb_http_take(r,info);
    if (!code) g_main_context_iteration(nullptr,true);
    else if (code==HTTP_DONE) break;
    else if (code==HTTP_CHUNK) {
      size_t offset=bytes.size();
      bytes.resize(offset+info[0]);
      nb_http_copy(r,bytes.data()+offset);
      nb_http_ack(r);
    } else if (code==200) nb_http_ack(r);
    else assert(code==HTTP_PROGRESS);
  }
  nb_http_cancel(r);
  nb_http_close(p);
  g_free(wire);
  g_slist_free_full(uris,[](void *uri){g_uri_unref(static_cast<GUri *>(uri));});
  g_object_unref(server);
  assert(bytes==kAlphaPng);
  return bytes;
}

int main() {
  auto app=nb_host_app_create();
  assert(app);
  auto open=[&](const std::vector<uint8_t> &bytes) {
    int ticket=nb_host_image_open(app,bytes.data(),bytes.size());
    assert(ticket);
    return ticket;
  };
  int wh[4];
  auto decode=[&](int id,int frame=0,int side=2048) {
    nb_host_image_decode(app,id,frame,side);
    assert(nb_host_image_poll(app,id,wh)==NB_IMAGE_PENDING);
    while (!nb_host_image_poll(app,id,wh)) g_main_context_iteration(nullptr,true);
    return nb_host_image_poll(app,id,wh);
  };
  auto pixel=[&](int id,int x,int y,int b,int g,int r,int a=255,int epsilon=0) {
    std::vector<uint8_t> out(wh[0]*wh[1]*4);
    assert(nb_host_image_read(app,id,out.data(),out.size()));
    int i=(y*wh[0]+x)*4;
    for (auto want:{b,g,r,a}) assert(abs(out.at(i++)-want)<=epsilon);
  };
  auto png=open(fetch());
  assert(decode(png)==NB_IMAGE_READY && wh[0]==2 && wh[1]==1);
  pixel(png,0,0,255,0,0);
  pixel(png,1,0,0,0,128,128,1);
  uint32_t ref[2];
  assert(nb_host_surface_create(app,2,1,0,ref));
  assert(nb_host_image_place(app,png,ref[0],ref[1]));
  assert(nb_host_surface_revision(app,ref[0],ref[1])>1);
  nb_host_surface_destroy(app,ref[0],ref[1]);
  assert(!nb_host_image_place(app,png,ref[0],ref[1]));
  puts("LINUX_FETCHED_PNG_PASS");
  auto jpeg=open(kTurnedJpeg);
  nb_host_image_decode(app,jpeg,0,2048);
  assert(decode(jpeg,0,16)==NB_IMAGE_READY && wh[0]==16 && wh[1]==8 && wh[2]==32 && wh[3]==16);
  pixel(jpeg,2,4,0,0,255,255,8);
  pixel(jpeg,13,4,255,0,0,255,8);
  auto gif=open(kPartialGif);
  assert(!nb_win_image_kept(app,jpeg));
  assert(decode(gif)==NB_IMAGE_READY && nb_win_image_kept(app,gif)>=8*8*4);
  assert(decode(gif,1)==NB_IMAGE_READY && wh[0]==8 && wh[1]==8);
  pixel(gif,1,1,0,0,255);
  pixel(gif,6,6,0,255,0);
  assert(decode(gif)==NB_IMAGE_READY);
  pixel(gif,6,6,0,0,255);
  assert(nb_test_image_parses(app,gif)==1);
  assert(decode(gif,1,4)==NB_IMAGE_READY && wh[0]==4 && wh[1]==4 && wh[2]==8);
  assert(nb_test_image_parses(app,gif)==2);
  int webp=open(kGreenWebp),state=decode(webp);
  assert(state==NB_IMAGE_UNSUPPORTED || (state==NB_IMAGE_READY && wh[0]==8 && wh[1]==4));
  if (state==NB_IMAGE_READY) pixel(webp,3,2,0,255,0,255,8);
  for (auto bytes:{&kApng,&kAnimatedWebp}) {
    auto padded=*bytes;
    padded.insert(padded.end(),10,255);
    int anim=open(padded);
    assert(decode(anim,2)==NB_IMAGE_READY && wh[0]==6 && wh[1]==2);
    assert(nb_win_image_kept(app,anim)>=48);
    pixel(anim,0,0,0,0,255);
    pixel(anim,2,0,0,0,0,0);
    pixel(anim,5,0,255,0,0);
    assert(decode(anim,0)==NB_IMAGE_READY);
    pixel(anim,0,0,255,0,0);
    assert(decode(anim,1,3)==NB_IMAGE_READY && wh[0]==3 && wh[1]==1 && wh[2]==6);
    nb_host_image_close(app,anim);
  }
  auto damaged=kApng;
  damaged[44]=9;
  int still=open(damaged);
  assert(decode(still)==NB_IMAGE_READY);
  pixel(still,0,0,255,0,0);
  nb_host_image_close(app,still);
  int avif=open(kTinyAvif);
  assert(decode(avif,0,1)==NB_IMAGE_READY && wh[0]==1 && wh[1]==1);
  nb_host_image_close(app,avif);
  puts("LINUX_APNG_WEBP_AVIF_PASS");
  int broken=open({kAlphaPng.begin(),kAlphaPng.begin()+30});
  assert(decode(broken)==NB_IMAGE_CORRUPT);
  assert(nb_host_image_open_count(app)==5);
  for (int i=0;i<32;i++) {
    int pending=open(kTurnedJpeg);
    nb_host_image_decode(app,pending,0,16);
    if (i%2) nb_host_image_close(app,pending);
  }
  // The eight ways a camera is held. Stored 16 by 32: red below, blue above.
  auto shrink=[&](const std::vector<uint8_t> &file,int side,int quality,int64_t most=1000000) {
    uint8_t *out=nullptr;
    int info[3]{};
    int code=nb_host_image_shrink(file.data(),file.size(),side,quality,most,&out,info);
    std::vector<uint8_t> made(out,out+info[0]);
    nb_host_image_shrink_free(out);
    assert((code==NB_IMAGE_READY)==!made.empty());
    wh[0]=info[1];
    wh[1]=info[2];
    return std::pair(code,made);
  };
  const int red[8][2]={{4,12},{4,12},{4,3},{4,3},{12,4},{3,4},{3,4},{12,4}};
  for (int turn=0;turn<8;turn++) {
    auto file=kTurnedJpeg;
    file.at(49)=turn+1;
    auto [code,made]=shrink(file,16,85);
    assert(code==NB_IMAGE_READY);
    int id=open(made);
    assert(decode(id)==NB_IMAGE_READY && wh[0]==(turn<4 ? 8 : 16) && wh[1]==(turn<4 ? 16 : 8));
    pixel(id,red[turn][0],red[turn][1],0,0,255,255,24);
    pixel(id,wh[0]-1-red[turn][0],wh[1]-1-red[turn][1],255,0,0,255,24);
    nb_host_image_close(app,id);
  }
  int clear=open(shrink(kAlphaPng,500,0).second);
  assert(decode(clear)==NB_IMAGE_READY && wh[0]==2 && wh[1]==1);
  pixel(clear,1,0,0,0,128,128,1);
  nb_host_image_close(app,clear);
  int white=open(shrink(kAlphaPng,500,100).second);
  assert(decode(white)==NB_IMAGE_READY && wh[0]==2 && wh[1]==1);
  uint8_t light[8];
  assert(nb_host_image_read(app,white,light,8) && light[5]>0x50);
  nb_host_image_close(app,white);
  // An APNG, whose poster is no frame here: the first frame is blue on the left, the poster is red.
  auto look=[&](const std::vector<uint8_t> &file,int side,int w,int h) {
    auto [code,made]=shrink(file,side,0);
    assert(code==NB_IMAGE_READY);
    int id=open(made);
    assert(decode(id)==NB_IMAGE_READY && wh[0]==w && wh[1]==h);
    return id;
  };
  int first=look(kApng,500,6,2);
  pixel(first,0,0,255,0,0);
  nb_host_image_close(app,first);
  auto chunk=[](const char *tag,std::vector<uint8_t> data) {
    std::vector<uint8_t> out{0,0,uint8_t(data.size()>>8),uint8_t(data.size())};
    out.insert(out.end(),tag,tag+4);
    out.insert(out.end(),data.begin(),data.end());
    uint32_t crc=~0u;
    for (size_t i=4;i<out.size();i++) {
      crc^=out[i];
      for (int k=0;k<8;k++) crc=crc>>1^(crc&1 ? 0xedb88320u : 0);
    }
    for (int s=24;s>=0;s-=8) out.push_back(uint8_t(~crc>>s));
    return out;
  };
  auto join=[](std::vector<std::vector<uint8_t>> parts) {
    std::vector<uint8_t> all;
    for (auto &p:parts) all.insert(all.end(),p.begin(),p.end());
    return all;
  };
  auto stored=[](std::vector<uint8_t> raw) {
    uint32_t a=1,b=0;
    for (auto c:raw) { a=(a+c)%65521; b=(b+a)%65521; }
    uint8_t n=uint8_t(raw.size());
    std::vector<uint8_t> out{0x78,1,1,n,0,uint8_t(~n),255};
    out.insert(out.end(),raw.begin(),raw.end());
    for (auto v:{b>>8,b,a>>8,a}) out.push_back(uint8_t(v));
    return out;
  };
  // 2 by 1, all red as a poster, then a frame of blue.
  std::vector<uint8_t> sign(kAlphaPng.begin(),kAlphaPng.begin()+8);
  auto header=chunk("IHDR",{0,0,0,2,0,0,0,1,8,2,0,0,0}), end=chunk("IEND",{});
  auto poster=join({sign,header,chunk("acTL",{0,0,0,1,0,0,0,0}),chunk("IDAT",stored({0,255,0,0,255,0,0})),
    chunk("fcTL",{0,0,0,0,0,0,0,2,0,0,0,1,0,0,0,0,0,0,0,0,0,1,0,10,0,0}),
    chunk("fdAT",join({{0,0,0,1},stored({0,0,0,255,0,0,255})})),end});
  int frame=look(poster,500,2,1);
  pixel(frame,0,0,255,0,0);
  nb_host_image_close(app,frame);
  // Blue left, red right, and an EXIF note that says to turn it by a quarter: blue is above.
  for (bool big:{true,false}) {
    std::vector<uint8_t> tiff=big ?
      std::vector<uint8_t>{'M','M',0,42,0,0,0,8,0,1,1,0x12,0,3,0,0,0,1,0,6,0,0,0,0,0,0} :
      std::vector<uint8_t>{'I','I',42,0,8,0,0,0,1,0,0x12,1,3,0,1,0,0,0,6,0,0,0,0,0,0,0};
    auto noted=join({sign,header,chunk("eXIf",tiff),chunk("IDAT",stored({0,0,0,255,255,0,0})),end});
    int turned=look(noted,500,1,2);
    pixel(turned,0,0,255,0,0);
    pixel(turned,0,1,0,0,255);
    nb_host_image_close(app,turned);
    int shown=open(noted);
    assert(decode(shown)==NB_IMAGE_READY && wh[0]==1 && wh[1]==2 && wh[2]==1 && wh[3]==2);
    nb_host_image_close(app,shown);
    noted.resize(53);
    assert(shrink(noted,500,0).first!=NB_IMAGE_READY);
  }
  // A BMP of 30000 by 30000 without pixels.
  std::vector<uint8_t> bmp(70);
  const uint8_t head[]={'B','M',70,0,0,0,0,0,0,0,54,0,0,0,40,0,0,0,0x30,0x75,0,0,0x30,0x75,0,0,1,0,24};
  memcpy(bmp.data(),head,sizeof head);
  assert(shrink(bmp,64,85).first==NB_IMAGE_TOO_LARGE && wh[0]==30000 && wh[1]==30000);
  assert(shrink(kTurnedJpeg,64,85,511).first==NB_IMAGE_TOO_LARGE);
  assert(shrink({'n','o',' ','p','i','c','t','u','r','e',' ','a','t',' ','a','l','l'},64,85).first==NB_IMAGE_UNSUPPORTED);
  assert(shrink({kAlphaPng.begin(),kAlphaPng.begin()+30},64,85).first==NB_IMAGE_CORRUPT);
  puts("LINUX_SHRINK_PASS");
  nb_host_app_destroy(app);
  for (int i=0;i<100;++i) {
    while (g_main_context_iteration(nullptr,false)) {}
    g_usleep(1000);
  }
  printf("LINUX_IMAGE_PASS webp=%d\n",state);
}
