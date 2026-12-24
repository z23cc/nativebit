// One context at a time on the compiler thread. GTK and the headless host
// both share EGL objects with it, never a framebuffer or current context.
struct Effects {
  struct Program {
    std::string source,reason;
    EGLDisplay display;
    EGLContext share;
    std::atomic_bool *wake;
    GLuint shader=0;
    GLint uniform=-1;
    std::mutex lock;
    bool closed=false,ready=false,picture=false;
  };
  using Ref=std::shared_ptr<Program>;
  unsigned next=0;
  std::map<unsigned,Ref> items;
  GThreadPool *compiler=nullptr;

  static void compile(void *data,void *) {
    auto p=*std::unique_ptr<Ref>(static_cast<Ref *>(data));
    {
      std::lock_guard<std::mutex> guard(p->lock);
      if (p->closed) return;
    }
    EGLint id=0,count=0;
    EGLConfig config=nullptr;
    auto display=p->display;
    eglBindAPI(EGL_OPENGL_ES_API);
    eglQueryContext(display,p->share,EGL_CONFIG_ID,&id);
    const EGLint filter[]={EGL_CONFIG_ID,id,EGL_NONE},attr[]={EGL_CONTEXT_CLIENT_VERSION,3,EGL_NONE};
    if (id) eglChooseConfig(display,filter,&config,1,&count);
    auto ctx=eglCreateContext(display,config,p->share,attr);
    bool current=ctx && eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,ctx);
    GLuint shader=0;
    if (current) {
      shader=program(R"(#version 300 es
void main() { gl_Position=vec4(gl_VertexID==1 ? 3.0 : -1.0, gl_VertexID==2 ? 3.0 : -1.0,0,1); }
)",p->source.c_str(),&p->reason);
      if (shader) {
        p->uniform=glGetUniformLocation(shader,"i");
        if (p->picture) {
          glUseProgram(shader);
          for (int j=0;j<4;j++) glUniform1i(glGetUniformLocation(shader,("tex"+std::to_string(j)).c_str()),j);
          glUseProgram(0);
        }
        glFinish();
      }
    } else p->reason="EGL compiler context unavailable";
    {
      std::lock_guard<std::mutex> guard(p->lock);
      if (p->closed) {
        if (shader) glDeleteProgram(shader);
      } else {
        p->shader=shader;
        p->ready=true;
        p->wake->store(true);
        g_main_context_wakeup(nullptr);
      }
    }
    if (current) eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);
    if (ctx) eglDestroyContext(display,ctx);
  }
  void close(unsigned id) {
    auto it=items.find(id);
    if (it==items.end()) return;
    auto p=it->second;
    items.erase(it);
    std::lock_guard<std::mutex> guard(p->lock);
    p->closed=true;
    if (p->shader) glDeleteProgram(p->shader);
  }
  void reset(bool current) {
    if (compiler) g_thread_pool_free(compiler,false,true);
    compiler=nullptr;
    if (current) for (auto &[_,p]:items) if (p->shader) glDeleteProgram(p->shader);
    items.clear();
  }
};
