#pragma once
#include "../../common/nb_text_ranges.h"
struct AxDocument {
  std::vector<NbTextBox> boxes;
  int focus=0;
  std::vector<uint8_t> marks;
  std::vector<int> lines;
};

struct AxNode {
  std::shared_ptr<AxDocument> doc;
  NbAxNodeRecord record{};
  NbAxState state{};
  std::string label, hint, shortcut;
  std::shared_ptr<std::vector<uint16_t>> value;
};

struct Snapshot {
  using Value = std::vector<uint16_t>;
  uint32_t revision = 0;
  std::vector<AxNode> nodes;
  std::unordered_map<uint64_t,unsigned> index;
  uint32_t staging = 0,docRev=0;
  std::map<uint64_t,std::shared_ptr<AxDocument>> docs;
  std::map<uint64_t,std::pair<uint32_t,Value>> staged;

  bool newer(uint32_t rev) const {
    return rev && (!revision || (rev!=revision && ((rev-revision)&NB_AX_REV_MASK)<0x20000000U));
  }

  bool stage(uint32_t rev, uint64_t id, uint32_t start, const uint16_t *s, uint32_t n, uint32_t total) {
    if (!newer(rev) || !id || !s || !n || uint64_t(start)+n>total) return false;
    if (staging!=rev) {
      staged.clear();
      staging=rev;
    }
    auto &[length,units] = staged[id];
    if (!start) { length=total; units.clear(); }
    if (length!=total || units.size()!=start) return false;
    units.insert(units.end(),s,s+n);
    return true;
  }

  bool publish(const uint8_t *data, int length) {
    if (!data || length<int(sizeof(NbAxHeader)) || unsigned(length)>NB_AX_MAX_TOTAL_BYTES) return false;
    auto h = read_wire<NbAxHeader>(data);
    uint32_t rev = h.rev_flags & NB_AX_REV_MASK;
    if (h.magic!=NB_AX_MAGIC || !nb_ax_valid_version(h.version) || h.hdr_bytes!=NB_AX_HEADER_BYTES ||
        h.total_bytes!=unsigned(length) || !newer(rev) || !nb_ax_extensions(data,length,h)) return false;
    auto bytes = h.total_bytes-h.str_pool_off;
    if (bytes%2 || bytes>NB_AX_STR_POOL_MAX_BYTES || h.focused_idx < -1 || h.focused_idx>=int(h.node_count)) return false;
    auto records = data+h.hdr_bytes, extra = records+sizeof(NbAxNodeRecord)*h.node_count;
    auto pool = data+h.str_pool_off;
    auto slice = [&](uint32_t off,uint32_t n) {
      Value v(n);
      if (n) std::memcpy(v.data(),pool+off,n*2);
      return v;
    };
    Snapshot next;
    next.revision=rev;
    next.nodes.resize(h.node_count);
    for (unsigned i=0;i<h.node_count;++i) {
      auto &node = next.nodes[i];
      auto &r = node.record;
      r = record<NbAxNodeRecord>(records,i);
      if (!r.packed_id || !next.index.emplace(r.packed_id,i).second ||
          r.parent_idx < -1 || r.parent_idx>=int(i) || !nb_ax_valid_role_flags(h.version,r.role,r.flags) ||
          !nb_ax_valid_steps(r.role,r.row_count) || !std::isfinite(r.x) || !std::isfinite(r.y) ||
          !(r.w>=0 && r.h>=0) || !std::isfinite(r.w) || !std::isfinite(r.h) ||
          bool(r.flags&NB_AX_NODE_FLAG_FOCUSED)!=(h.focused_idx==int(i)) ||
          r.sel_start<0 || r.sel_len<0 || uint64_t(r.sel_start)+r.sel_len>r.value_total_cu) return false;
      auto target = unsigned(r.row_index)<i ? next.nodes[r.row_index].record : NbAxNodeRecord{};
      if (!nb_ax_valid_relation(r.role,r.row_index,i,target.role,target.flags) ||
          !nb_ax_read_state(records,&extra,r,&node.state)) return false;
      if (r.label_off%2 || r.label_cu>NB_AX_MAX_LABEL_CU || r.label_off+2ull*r.label_cu>bytes) return false;
      node.label = utf8(slice(r.label_off,r.label_cu).data(),r.label_cu);
      node.shortcut = utf8(slice(node.state.key_off,node.state.key_cu).data(),node.state.key_cu);
      node.hint = utf8(slice(node.state.hint_off,node.state.hint_cu).data(),node.state.hint_cu);
      if (rev==docRev && docs.count(r.packed_id)) {
        node.doc=docs.at(r.packed_id);
        if (node.doc->focus>=0 && node.doc->marks.size()!=r.value_total_cu+1ull) return false;
      }
      uint32_t mode = (r.flags>>4)&3;
      if (mode==NB_AX_VALUE_MODE_INLINE) {
        if (r.value_off%2 || r.value_cu!=r.value_total_cu || 2ull*r.value_cu>NB_AX_MAX_INLINE_VALUE_BYTES ||
            r.value_off+2ull*r.value_cu>bytes) return false;
        node.value = std::make_shared<Value>(slice(r.value_off,r.value_cu));
      } else {
        if (r.value_off || r.value_cu || (!r.value_total_cu)!=(mode==NB_AX_VALUE_MODE_EMPTY)) return false;
        if (mode==NB_AX_VALUE_MODE_UNCHANGED) {
          auto it = index.find(r.packed_id);
          if (it==index.end()) return false;
          node.value = nodes[it->second].value;
        } else if (mode==NB_AX_VALUE_MODE_EXTERNAL) {
          auto it = staged.find(r.packed_id);
          if (staging!=rev || it==staged.end() || it->second.first!=r.value_total_cu) return false;
          node.value = std::make_shared<Value>(it->second.second);
        }
      }
      if (r.value_total_cu && (!node.value || node.value->size()!=r.value_total_cu)) return false;
    }
    *this=std::move(next);
    return true;
  }
};
