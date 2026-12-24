#include "../nb_text_ranges.h"
#include <assert.h>
#include <stddef.h>
int main(void) {
  // e + accent, space, word, CRLF, then an empty line
  const uint8_t marks[] = {7,0,1,3,1,0,7};
  const int32_t lines[] = {0,3,6};
  NbText t = {marks,6,lines,3};
  assert(nb_text_unit(t,1,NB_CHAR).end == 2);
  assert(nb_text_unit(t,2,NB_WORD).start == 0);
  assert(nb_text_unit(t,3,NB_LINE).end == 6);
  assert(nb_text_step(t,6,NB_PARAGRAPH,-1) == 0);
  assert(nb_text_step(t,0,NB_DOCUMENT,1) == 6);
  assert(nb_text_line(t,6) == 2 && nb_text_line(t,7) == -1);
  assert(nb_text_step(t,-1,NB_LINE,-1)==0);
  assert(nb_text_unit(t,-2,NB_CHAR).end==0);
  assert(nb_text_step(t,7,NB_WORD,-1)==6);
  assert(nb_text_unit(t,7,NB_LINE).start==6);
  assert(nb_text_unit(t,6,NB_LINE).start==6);
  assert(nb_text_unit(t,6,NB_PARAGRAPH).start==6);
  NbText empty = {marks,6,NULL,0};
  assert(nb_text_unit(empty,3,NB_LINE).end==3);
  assert(nb_text_step(empty,3,NB_LINE,-1)==3);
  NbEdits edits = {0};
  NbTextRange r = {2,4}, caret = {2,2};
  NbSplice insert = {2,0,3}, remove = {1,3,0};
  nb_text_edit(&edits,insert);
  assert(nb_text_track(&edits,0,&r) && r.start == 5 && r.end == 7);
  nb_text_edit(&edits,remove);
  assert(nb_text_track(&edits,1,&caret) && caret.start == 1 && caret.end == 1);
  for (int i=2;i<65;i++) nb_text_edit(&edits,insert);
  assert(nb_text_track(&edits,1,&r));
  assert(!nb_text_track(&edits,0,&r));
}
