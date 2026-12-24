#pragma once
#include <stdint.h>
#include <string.h>
static inline int nb_offer_name(const uint16_t *s,int n) {
  if (!s || n<1 || n>200 || s[n-1]==' ' || s[n-1]=='.') return 0;
  char word[6]={0};
  int head=1;
  for (int i=0;i<n;i++) {
    int c=s[i];
    if (c<32 || c=='<' || c=='>' || c==':' || c=='"' || c=='/' || c=='\\' || c=='|' || c=='?' || c=='*') return 0;
    if (c=='.' || c==' ') head=0;
    if (head && i<5) {
      if (c==0xb9 || c==0xb2 || c==0xb3) c='1';
      word[i]=c>=128 ? '_' : (char)(c>='a' && c<='z' ? c-32 : c);
    }
  }
  if (!word[4] && word[3]>='0' && word[3]<='9')
    return strncmp(word,"COM",3) && strncmp(word,"LPT",3);
  return strcmp(word,"CON") && strcmp(word,"PRN") && strcmp(word,"AUX") && strcmp(word,"NUL");
}
typedef struct { uint64_t since, bytes, completed; } NbIdle;
static inline int nb_stalled(NbIdle *s, uint64_t now, uint64_t bytes, uint64_t completed) {
  if (completed != s->completed || bytes > s->bytes) {
    s->since = now;
    s->bytes = bytes;
    s->completed = completed;
  }
  return now - s->since >= 60000;
}
