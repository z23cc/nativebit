#include <stdio.h>
#include <assert.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#ifndef _WIN32
#include <unistd.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
int64_t nb_pcm_open(const uint8_t *,int);
int64_t nb_pcm_info(int64_t,int);
int nb_pcm_read(int64_t,uint8_t *,int);
#ifdef __cplusplus
}
#endif
static int pcm_wait(int64_t h) {
    for (int i=0;i<4000;i++) {
        int n=(int)nb_pcm_info(h,0);
        if (n) return n;
#ifdef _WIN32
        Sleep(1);
#else
        usleep(1000);
#endif
    }
    assert(0);
    return 0;
}
static void test_samples(void) {
    enum { frames=61*8000, bytes=frames*2 };
    uint32_t header[]={0x46464952,36+bytes,0x45564157,0x20746d66,16,65537,8000,16000,1048578,0x61746164,bytes};
    uint8_t *file=(uint8_t*)calloc(1,bytes+44);
    memcpy(file,header,44);
    int16_t *input=(int16_t*)(file+44);
    input[1]=128; input[16385]=-256; input[frames-1]=2048;
    int64_t h=nb_pcm_open(file,bytes+44);
    assert(h);
    int16_t part[16384];
    int read=0, pieces=0, high=0;
    for (;;) {
        int n=pcm_wait(h);
        if (n==-4) break;
        assert(n>0 && n<=16384 && read+n<=frames);
        assert(nb_pcm_info(h,1)==8000 && nb_pcm_info(h,2)==1);
        assert(nb_pcm_info(h,3)==frames || nb_pcm_info(h,3)==0);
        if (n>high) high=n;
        assert(!nb_pcm_read(h,(uint8_t*)part,1));
        assert(nb_pcm_info(h,0)==n);
        assert(nb_pcm_info(h,5)-pieces==1);
        assert(nb_pcm_read(h,(uint8_t*)part,2*n));
        assert(!memcmp(input+read,part,(size_t)n*2));
        read+=n; pieces++;
    }
#ifndef _WIN32
    assert(pieces==30);
#endif
    assert(read==frames && pieces>=30 && high<=16384);
    printf("PCM_PASS frames=%d blocks=%d peak=%d\n",read,pieces,high);
    nb_pcm_info(h,4);
    h=nb_pcm_open(file,bytes+44);
    assert(pcm_wait(h)>0);
    nb_pcm_info(h,4);
    h=nb_pcm_open(file+100,32);
    assert(pcm_wait(h)<0);
    nb_pcm_info(h,4);
    free(file);
    const char *paths[]={"tests/sound/clip.mp3","tests/sound/clip.flac","tests/sound/clip.long.flac"};
    for(int i=0;i<3;i++){
        FILE *f=NULL;
#ifdef _MSC_VER
        assert(!fopen_s(&f,paths[i],"rb"));
#else
        f=fopen(paths[i],"rb");
#endif
        assert(f);
        uint8_t data[65536];
        int size=(int)fread(data,1,sizeof data,f);
        fclose(f);
        h=nb_pcm_open(data,size);
        read=0;
        for (;;) {
            int n=pcm_wait(h);
            if(n==-4)break;
#ifdef _WIN32
            if(n==-1 && i>0)break;
#endif
            assert(n>0 && n<=16384);
            assert(nb_pcm_info(h,1)==48000 && nb_pcm_info(h,2)==2);
            assert(nb_pcm_read(h,data,n*4));
            if(!read && i==1)assert(data[1]==64 && data[3]==192);
            read+=n;
        }
        nb_pcm_info(h,4);
#ifdef _WIN32
        if(i>0 && !read)continue;
#endif
        assert(i==0?read>0:i==1?read==4800:read>240000);
    }
}
