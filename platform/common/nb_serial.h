#include <fcntl.h>
#include <dirent.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/file.h>
#include <termios.h>
#include <unistd.h>
#ifdef __APPLE__
#include <IOKit/serial/ioss.h>
#endif
namespace {
struct Serial : Device {
  int fd=-1, modem=0; termios saved{}; bool stop=false, restoreLines=false;
  int signalFd[2]={-1,-1};
  // At most one write in flight and one close, so the pipe cannot fill.
  void notify(){ while(write(signalFd[1],"w",1)<0 && errno==EINTR){} }
  std::thread worker; Data pending; std::vector<std::string> paths;
  std::string list() override {
    std::string result;
    for(auto &path:paths) result+=path+"\t0\t0\t0\t0\n";
    return result;
  }
  bool send(int op,const Data &b,double rate) override {
    if(op==11) { std::lock_guard guard(lock); if(stop||!pending.empty()||fd<0) return false; pending=b; notify(); return true; }
    std::string path(b.begin(),b.end());
    if(fd>=0 || op<1024 || std::find(paths.begin(),paths.end(),path)==paths.end()) return false;
    fd=open(path.c_str(),O_RDWR|O_NOCTTY|O_NONBLOCK|O_CLOEXEC);
    if(fd<0) { push(-2);return true; }
    // Darwin PTYs may still allow a second open after TIOCEXCL.
    if((flock(fd,LOCK_EX|LOCK_NB) && errno!=ENOTSUP) || tcgetattr(fd,&saved) || ioctl(fd,TIOCEXCL)<0){
      ::close(fd);fd=-1;push(-1);return true;
    }
    restoreLines=(op&480) && !ioctl(fd,TIOCMGET,&modem);
    termios t=saved; cfmakeraw(&t);
    t.c_cflag=CREAD|CLOCAL|((op&1)?CS8:CS7)|((op&2)?CSTOPB:0)|((op&12)?PARENB:0)|((op&8)?PARODD:0)|((op&16)?CRTSCTS:0);
    speed_t speed=speed_t(rate);
#ifdef __linux__
    switch(speed){
      case 1200:speed=B1200;break;case 2400:speed=B2400;break;case 4800:speed=B4800;break;
      case 9600:speed=B9600;break;case 19200:speed=B19200;break;case 38400:speed=B38400;break;
      case 57600:speed=B57600;break;case 115200:speed=B115200;break;case 230400:speed=B230400;break;
      case 460800:speed=B460800;break;case 921600:speed=B921600;break;case 1000000:speed=B1000000;break;
      case 2000000:speed=B2000000;break;case 3000000:speed=B3000000;break;case 4000000:speed=B4000000;break;
      default:return false;
    }
#endif
    if(cfsetspeed(&t,speed)||tcsetattr(fd,TCSANOW,&t)){
#ifdef __APPLE__
      if(cfsetspeed(&t,B9600)||tcsetattr(fd,TCSANOW,&t)||ioctl(fd,IOSSIOSPEED,&speed)) return false;
#else
      return false;
#endif
    }
    for(int m:{TIOCM_DTR,TIOCM_RTS}){
      int mode=(op>>(m==TIOCM_DTR?5:7))&3;
      if(mode && ioctl(fd,mode==1?TIOCMBIC:TIOCMBIS,&m)) return false;
    }
    if(pipe(signalFd)) return false;
    for(int end:signalFd) if(fcntl(end,F_SETFD,FD_CLOEXEC)<0) return false;
    push(2); worker=std::thread([this]{
      size_t pos=0; uint8_t buf[16384];
      for(;;){
        std::unique_lock guard(lock); if(stop) return;
        pollfd fds[]={{fd,short(POLLIN|(pending.empty()?0:POLLOUT)),0},{signalFd[0],POLLIN,0}};
        guard.unlock();
        if(poll(fds,2,-1)<0){if(errno==EINTR) continue;break;}
        if(fds[1].revents){char byte; if(read(signalFd[0],&byte,1)<0 && errno!=EINTR) break;continue;}
        auto &p=fds[0];
        if(p.revents&POLLIN){
          auto n=read(fd,buf,sizeof buf);
          if(n>0) push(3,Data(buf,buf+n));
          else if(!n || (errno!=EAGAIN && errno!=EINTR)) break;
        } else if(p.revents&(POLLHUP|POLLERR|POLLNVAL)) break;
        if(p.revents&POLLOUT){
          auto n=write(fd,pending.data()+pos,pending.size()-pos);
          if(n<0){if(errno==EAGAIN||errno==EINTR) continue;break;}
          if((pos+=size_t(n))==pending.size()){guard.lock();pending.clear();pos=0;guard.unlock();push(8);}
        }
      }
      push(-1);
    });
    return true;
  }
  void close(int) override {
    {std::lock_guard guard(lock); stop=true;}
    if(worker.joinable()){notify();worker.join();}
    for(int end:signalFd) if(end>=0) ::close(end);
    if(fd>=0){
      tcsetattr(fd,TCSANOW,&saved);
      if(restoreLines) ioctl(fd,TIOCMSET,&modem);
      ioctl(fd,TIOCNXCL);::close(fd);
    }
  }
};
HwLink serialPorts(){
  auto s=std::make_shared<Serial>();
  if(auto dir=opendir("/dev")){
    while(auto e=readdir(dir)){
      std::string n=e->d_name;
      if(!n.find("cu.")||!n.find("ttyUSB")||!n.find("ttyACM")) s->paths.push_back("/dev/"+n);
    }
    closedir(dir);
  }
  s->push(1);return s;
}
}
