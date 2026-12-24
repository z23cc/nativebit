#include <util.h>
#include <cstdio>
static void ptyTest(int batches){
  int master,slave;
  char path[256];
  assert(openpty(&master,&slave,path,nullptr,nullptr)==0);
  termios before{},after{}; assert(tcgetattr(slave,&before)==0);
  auto d=std::make_shared<Serial>();
  d->paths.push_back(path);
  d->app=42;
  HwLink h=d;
  Data buf(65536);
  double meta[2];
  assert(d->send(1025,Data(path,path+strlen(path)),1000000));
  assert(nb_hw_take(&h,buf.data(),meta)==2);
  int extra=open(path,O_RDWR|O_NOCTTY|O_NONBLOCK);
  if(extra>=0) assert(flock(extra,LOCK_EX|LOCK_NB)<0 && errno==EWOULDBLOCK);
  if(extra>=0) ::close(extra);
  for(int i=0;!turns && i<1000;i++) usleep(1000);
  int baseline=turns;
  assert(baseline);
  usleep(1000000);
  if(turns!=baseline || waitMs!=-1){
    fprintf(stderr,"Unexpected idle worker turns=%d timeout=%d\n",turns-baseline,waitMs.load());
    exit(1);
  }
  auto writeStart=Clock::now();
  assert(d->send(11,{42},0));
  uint8_t out;
  pollfd pending{master,POLLIN,0};
  assert(poll(&pending,1,500)>0 && read(master,&out,1)==1 && out==42);
  auto writeUs=std::chrono::duration_cast<std::chrono::microseconds>(Clock::now()-writeStart).count();
  assert(writeUs<500000);
  auto start=Clock::now();
  std::thread producer([=]{
    for(int i=0;i<batches;i++){
      uint8_t block[1000];
      for(int j=0;j<1000;j++)block[j]=uint8_t(i*1000+j);
      assert(write(master,block,sizeof block)==sizeof block);
      std::this_thread::sleep_until(start+std::chrono::milliseconds((i+1)*10));
    }
  });
  bool ack=false;
  int count=0;
  while(count<batches*1000){
    int code=nb_hw_take(&h,buf.data(),meta);
    if(code==3){
      for(int i=0;i<int(meta[1]);i++) assert(buf[i]==uint8_t(count++));
    } else if(code==8) ack=true;
    else { assert(code==0);usleep(1000); }
    assert(Clock::now()<start+std::chrono::milliseconds(batches*10+2000));
  }
  producer.join();
  auto closeStart=Clock::now();
  d->close(0);
  auto closeUs=std::chrono::duration_cast<std::chrono::microseconds>(Clock::now()-closeStart).count();
  assert(closeUs<500000);
  printf("PTY_IDLE turns=0 write_us=%lld close_us=%lld\n",(long long)writeUs,(long long)closeUs);
  // PENDIN is a transient kernel flag set when canonical mode returns.
  assert(ack && tcgetattr(slave,&after)==0 && before.c_cflag==after.c_cflag && (before.c_lflag&~PENDIN)==(after.c_lflag&~PENDIN) && before.c_ospeed==after.c_ospeed);
  assert(!d->send(11,{1},0));
  auto unplug=std::make_shared<Serial>(); unplug->paths.push_back(path);
  assert(unplug->send(1025,Data(path,path+strlen(path)),115200));
  h=unplug;
  assert(nb_hw_take(&h,buf.data(),meta)==2);
  ::close(master);
  int end=0;
  for(int i=0; !end && i<1000;i++){ usleep(1000);end=nb_hw_take(&h,buf.data(),meta); }
  assert(end==-1);
  unplug->close(0);
  ::close(slave);
  printf("PTY_PASS bytes=%d wakes=%d\n",count,wakes.load());
}
