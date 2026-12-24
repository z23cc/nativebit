#ifndef NATIVEBIT_AX_TEST_PACKET_H
#define NATIVEBIT_AX_TEST_PACKET_H
#include "nb_ax_wire.h"
#include <math.h>

// A complete v7 tree, shared by the AppKit and UIA bridge suites.
enum { NB_TEST_AX_COUNT = 8, NB_TEST_AX_EXT = 32 + NB_TEST_AX_COUNT * 72,
       NB_TEST_AX_SIZE = NB_TEST_AX_EXT + 12 + 8 + 32 + 8, NB_TEST_AX_BAD = 10 };

static inline void nb_test_ax_packet(uint8_t *out, uint32_t rev, int fault) {
  NbAxHeader h;
  memset(&h, 0, sizeof(h));
  h.magic = NB_AX_MAGIC;
  h.version = NB_AX_VERSION_V7;
  h.hdr_bytes = 32;
  h.focused_idx = -1;
  h.node_count = NB_TEST_AX_COUNT;
  h.str_pool_off = h.total_bytes = NB_TEST_AX_SIZE;
  h.rev_flags = rev;
  NbAxNodeRecord nodes[NB_TEST_AX_COUNT];
  memset(nodes, 0, sizeof(nodes));
  const uint32_t roles[] = {37,39,40,42,45,36,43,25};
  const int32_t parents[] = {-1,0,1,1,-1,-1,-1,-1};
  const int32_t index[] = {10000,5000,5000,5000,-1,2,1,-1};
  const int32_t count[] = {3,0,1,2,0,0,2,0};
  for (unsigned i = 0; i < NB_TEST_AX_COUNT; ++i) {
    nodes[i].packed_id = 9000+i;
    nodes[i].role = roles[i];
    nodes[i].parent_idx = parents[i];
    nodes[i].flags = 1;
    nodes[i].row_index = index[i];
    nodes[i].row_count = count[i];
    nodes[i].w = nodes[i].h = 20;
  }
  nodes[1].flags |= NB_AX_NODE_FLAG_SELECTED;
  nodes[3].flags |= NB_AX_NODE_FLAG_SELECTED;
  nodes[4].flags |= NB_AX_NODE_FLAG_SETTABLE;
  nodes[6].flags |= NB_AX_NODE_MIXED;
  nodes[7].flags |= 0x4000;
  int32_t cells[] = {1,1,1,1,2};
  double range[] = {4.5,-5,10,0.5};
  int32_t position[] = {5000,10000};
  switch (fault) {
    case 1: nodes[7].flags |= NB_AX_NODE_MIXED; break;
    case 2: h.str_pool_off -= 2; break;
    case 3: h.str_pool_off += 2; h.total_bytes += 2; break;
    case 4: position[0] = 10001; break;
    case 5: cells[3] = 0; break;
    case 6: nodes[0].row_index = 4999; break;
    case 7: nodes[3].row_count = 4; break;
    case 8: range[0] = NAN; break;
    case 9: range[3] = INFINITY; break;
    case 10: range[1] = 11; break;
  }
  memcpy(out,&h,sizeof(h));
  memcpy(out+32,nodes,sizeof(nodes));
  memcpy(out+NB_TEST_AX_EXT,cells,sizeof(cells));
  memcpy(out+NB_TEST_AX_EXT+20,range,sizeof(range));
  memcpy(out+NB_TEST_AX_EXT+52,position,sizeof(position));
}
#endif
