// Phase 3 P3.5: On-demand NSAccessibility bridge, 72B NBAX v1..v6 strict validator,
// immutable host value store, 30s hysteresis, and zero-reentrancy ledger actions.
// Included by `nb_window_macos.m` (compiled with -fobjc-arc -Wall -Wextra -Werror -O2).

#include "../../common/nb_ax_wire.h"
#include "../../common/nb_text_ranges.h"

BOOL g_nb_test_force_voiceover_off = NO;
BOOL g_nb_test_suppress_ax_notifications = NO;
int32_t g_nb_test_ax_notifications_posted = 0;
NSDictionary *g_nb_test_last_ax_announcement = nil;

static const NSUInteger NB_MAX_AX_ACTIONS = 256U;
static const uint64_t NB_AX_INACTIVITY_NS = 30000000000ULL; // 30s hysteresis
static const uint64_t NB_AX_MAX_STAGED_VALUE_BYTES = 16777216ULL; // 16 MiB per single field
static const uint64_t NB_AX_MAX_STAGED_WINDOW_BYTES = 67108864ULL; // 64 MiB per window
static const NSUInteger NB_AX_MAX_SET_VALUE_UTF8 = 4194304U; // 4 MiB max incoming SetValue
// Stands in for an error message the view did not supply, next to the other role wording below.
#define NB_AX_INVALID_FALLBACK_HELP @"Invalid value"

@interface NbAxActionRecord : NSObject
@property(nonatomic, assign) uint64_t handle;
@property(nonatomic, assign) uint32_t kind; // NB_AX_ACTION_*
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, assign) uint64_t packedId;
@property(nonatomic, assign) uint64_t barrierSerial;
@property(nonatomic, assign) uint32_t axRev; // The snapshot the request was made against.
@property(nonatomic, copy) NSString *valueText;
@end

@implementation NbAxActionRecord
@end

@interface NbAxStagedValue : NSObject
@property(nonatomic, assign) uint32_t totalCu;
@property(nonatomic, assign) uint32_t receivedCu;
@property(nonatomic, strong) NSMutableData *utf16Data;
@end

@implementation NbAxStagedValue
@end

@interface NbAxText : NSObject
@property(nonatomic) int32_t focus;
@property(nonatomic) BOOL upstream;
@property(nonatomic, copy) NSData *marks, *lines, *boxes;
@property(nonatomic) NbEdits history;
@end
@implementation NbAxText
- (NbText)text {
  return (NbText){self.marks.bytes, (int32_t)self.marks.length - 1,
                  self.lines.bytes, (int32_t)(self.lines.length / sizeof(int32_t))};
}
@end

@interface NbAxElement : NSAccessibilityElement
@property(nonatomic, strong) NbAxText *doc;
@property(nonatomic, weak) NbWindowContext *winCtx;
@property(nonatomic, weak) id axParent;
@property(nonatomic, assign) uint32_t windowId;
@property(nonatomic, assign) uint64_t packedId;
@property(nonatomic, assign) uint32_t generation;
@property(nonatomic, assign) BOOL invalidated;
@property(nonatomic, assign) uint32_t axRole;
@property(nonatomic, assign) NSRect viewRectPt;
@property(nonatomic, copy) NSString *axLabel;
@property(nonatomic, copy) NSString *axShortcut;
@property(nonatomic, assign) int32_t selStart;
@property(nonatomic, assign) int32_t selLen;
@property(nonatomic, assign) uint32_t axFlags;
@property(nonatomic, assign) NbAxState state;
@property(nonatomic, assign) int32_t rowIndex;
@property(nonatomic, assign) int32_t rowCount;
@property(nonatomic, assign) uint32_t valueTotalCu;
@property(nonatomic, strong) NSArray<NbAxElement *> *axChildren;
// TabPanel -> selected Tab, ListBox -> expanded ComboBox, from the NBAX v3 relationship index.
@property(nonatomic, weak) NbAxElement *axRelTarget;
// Inverse of axRelTarget: panels of a Tab, popups of a ComboBox.
@property(nonatomic, copy) NSArray<NbAxElement *> *axRelSources;
// The NBAX v4 Tooltip describing this element; kept apart from axRelSources so it never shows up
// among a Tab's panels or a ComboBox's popups.
@property(nonatomic, weak) NbAxElement *axTooltip;
// The NBAX v5 ErrorMessage rejecting this control's value, isolated from axRelSources for the
// same reason. Only ever set on a control published with NB_AX_NODE_FLAG_INVALID.
@property(nonatomic, weak) NbAxElement *axErrorMessage;
@end

// Modular 30-bit forward freshness check (`1..0x3FFFFFFF`).
// `current == 0U` (initial / after inactivity reset) accepts any valid non-zero `candidate`.
static BOOL nb_ax_rev_is_newer(uint32_t candidate, uint32_t current) {
  uint32_t c = candidate & NB_AX_REV_MASK;
  if (c == 0U) {
    return NO;
  }
  uint32_t cur = current & NB_AX_REV_MASK;
  if (cur == 0U) {
    return YES;
  }
  uint32_t diff = (c - cur) & NB_AX_REV_MASK;
  return (diff != 0U && diff < 0x20000000U);
}

static void nb_ax_purge_window_actions(NbAppContext *app, uint32_t window_id) {
  if (app == nil || app.axActions.count == 0U) {
    return;
  }
  NSMutableArray<NSNumber *> *deadKeys = [NSMutableArray array];
  NSMutableSet<NSNumber *> *deadHandles = [NSMutableSet set];
  BOOL retiredBarrier = NO;
  for (NSNumber *k in app.axActions) {
    NbAxActionRecord *rec = (NbAxActionRecord *)app.axActions[k];
    if (rec.windowId == window_id) {
      [deadKeys addObject:k];
      [deadHandles addObject:@(rec.handle)];
      if (rec.barrierSerial != 0ULL) {
        if (app.outstandingBarriers[@(rec.barrierSerial)] != nil) {
          [app.outstandingBarriers removeObjectForKey:@(rec.barrierSerial)];
          retiredBarrier = YES;
        } else if (app.barrierPendingSerial == rec.barrierSerial) {
          app.barrierPendingSerial = 0ULL;
          app.barrierWindowId = 0U;
          retiredBarrier = YES;
        }
      }
    }
  }
  if (deadKeys.count > 0U) {
    [app.axActions removeObjectsForKeys:deadKeys];
    NSUInteger total = app.dispatchLedger.length / sizeof(NbDispatchEntry);
    NbDispatchEntry *entries = (NbDispatchEntry *)app.dispatchLedger.mutableBytes;
    for (NSUInteger i = 0; i < total; i++) {
      if (entries[i].channel == NB_DISPATCH_CHAN_AX_ACTION &&
          [deadHandles containsObject:@(entries[i].payload_handle)]) {
        entries[i].payload_handle = 0ULL;
      }
    }
    nb_trim_leading_dispatch_tombstones(app);
  }
  if (retiredBarrier) {
    nb_recompute_barrier_from_outstanding(app);
  }
}

static void nb_ax_mark_queried(NbWindowContext *ctx) {
  if (ctx == nil || !ctx.windowInitialized) {
    return;
  }
  ctx.axLastQueryNs = nb_host_now_ns();
  if (!ctx.axActive) {
    ctx.axActive = YES;
    if (ctx.app != nil) {
      nb_apple_notify_surface_changed(ctx.app);
    }
  }
}

static BOOL nb_ax_enqueue_action(
    NbWindowContext *ctx, uint32_t kind, uint64_t packed_id, NSString *value_text) {
  if (ctx == nil || !ctx.windowInitialized || ctx.app == nil || packed_id == 0ULL) {
    return NO;
  }
  NbAppContext *app = ctx.app;
  if (app.axActions.count >= NB_MAX_AX_ACTIONS) {
    return NO;
  }
  if (value_text != nil) {
    NSUInteger utf8Len = [value_text lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (utf8Len > NB_AX_MAX_SET_VALUE_UTF8) {
      return NO;
    }
  }
  uint64_t handle = app.nextAxActionHandle;
  if (handle == 0ULL) handle = 1ULL;
  app.nextAxActionHandle = handle + 1ULL;

  // Every AX action can mutate focus, IME owner, or controlled TextInput value -> arm focus barrier.
  uint64_t barrier_serial = nb_arm_barrier(app, ctx.windowId);

  NbAxActionRecord *rec = [[NbAxActionRecord alloc] init];
  rec.handle = handle;
  rec.kind = kind;
  rec.windowId = ctx.windowId;
  rec.packedId = packed_id;
  rec.barrierSerial = barrier_serial;
  rec.axRev = ctx.axSnapshotRev & NB_AX_REV_MASK;
  rec.valueText = (value_text != nil) ? [value_text copy] : @"";
  app.axActions[@(handle)] = rec;

  NbDispatchEntry entry;
  entry.barrier_serial = barrier_serial;
  entry.channel = NB_DISPATCH_CHAN_AX_ACTION;
  entry.window_id = ctx.windowId;
  entry.payload_handle = handle;
  [app.dispatchLedger appendBytes:&entry length:sizeof(entry)];
  nb_post_wake_if_blocking(app);
  return YES;
}

static void nb_ax_invalidate_window(NbWindowContext *ctx) {
  if (ctx == nil) {
    return;
  }
  if (ctx.app != nil) {
    nb_ax_purge_window_actions(ctx.app, ctx.windowId);
  }
  if (ctx.axElementsById != nil) {
    for (NSNumber *k in ctx.axElementsById) {
      NbAxElement *el = (NbAxElement *)ctx.axElementsById[k];
      el.invalidated = YES;
      el.axParent = nil;
      el.axChildren = @[];
      el.axRelTarget = nil;
      el.axRelSources = @[];
      el.axTooltip = nil;
      el.axErrorMessage = nil;
    }
    [ctx.axElementsById removeAllObjects];
  }
  ctx.axRootElements = @[];
  ctx.axCommittedValues = @{};
  ctx.axFocusedIndex = -1;
  ctx.axSnapshotRev = 0U;
  ctx.axStatuses = nil;
  ctx.axStagedRev = 0U;
  ctx.axTextStage = nil;
  ctx.axTextRev = 0;
  if (ctx.axStagedValues != nil) {
    [ctx.axStagedValues removeAllObjects];
  }
  ctx.axStagedTotalBytes = 0ULL;
  if (ctx.axPendingNotifications != nil) {
    [ctx.axPendingNotifications removeAllObjects];
  }
  ctx.axActive = NO;
  ctx.axWrapperGen += 1U;
}

// The notification a later `notif` replaces while both wait: a row ends up open or closed.
static NSAccessibilityNotificationName nb_ax_superseded_notification(
    NSAccessibilityNotificationName notif) {
  if ([notif isEqualToString:NSAccessibilityRowExpandedNotification]) {
    return NSAccessibilityRowCollapsedNotification;
  }
  if ([notif isEqualToString:NSAccessibilityRowCollapsedNotification]) {
    return NSAccessibilityRowExpandedNotification;
  }
  return nil;
}

static void nb_ax_post_or_defer_notification(
    NbWindowContext *ctx, id target, NSAccessibilityNotificationName notif) {
  if (ctx == nil || notif == nil) {
    return;
  }
  id effTarget = (target != nil) ? target : ctx.metalView;
  if (effTarget == nil) {
    return;
  }
  if (ctx.inLiveResize) {
    if (ctx.axPendingNotifications == nil) {
      ctx.axPendingNotifications = [NSMutableArray array];
    }
    for (NSArray *pair in ctx.axPendingNotifications) {
      if (pair.count == 2U && pair[0] == effTarget && [(NSString *)pair[1] isEqualToString:notif]) {
        return;
      }
    }
    NSAccessibilityNotificationName superseded = nb_ax_superseded_notification(notif);
    if (superseded != nil) {
      [ctx.axPendingNotifications removeObject:@[effTarget, superseded]];
    }
    [ctx.axPendingNotifications addObject:@[effTarget, notif]];
    return;
  }
  g_nb_test_ax_notifications_posted += 1;
  if (!g_nb_test_suppress_ax_notifications) {
    NSAccessibilityPostNotification(effTarget, notif);
  }
}

// During live resize only the last committed tree is announced at flush.
static void nb_ax_announce_current_status(NbWindowContext *ctx) {
  if (ctx.inLiveResize) return;
  id target = (ctx.nsWindow != nil) ? (id)ctx.nsWindow : (id)ctx.metalView;
  if (!target) return;
  for (NbAxElement *status in ctx.axStatuses) {
    NSString *text = status.axLabel;
    uint32_t serial = status.rowCount;
    uint32_t delta = (serial - ctx.axLastAnnouncement) & 0x7fffffffU;
    if (!text.length || status.rowCount <= 0 ||
        (ctx.axLastAnnouncement && (!delta || delta >= 0x40000000U))) continue;
    ctx.axLastAnnouncement = serial;
    NSDictionary *info = @{
      NSAccessibilityAnnouncementKey : text,
      NSAccessibilityPriorityKey : @(NSAccessibilityPriorityMedium),
    };
    g_nb_test_ax_notifications_posted += 1;
    g_nb_test_last_ax_announcement = info;
    if (!g_nb_test_suppress_ax_notifications) {
      NSAccessibilityPostNotificationWithUserInfo(
          target, NSAccessibilityAnnouncementRequestedNotification, info);
    }
  }
}

static void nb_ax_flush_deferred_notifications(NbWindowContext *ctx) {
  if (ctx == nil || ctx.inLiveResize || ctx.metalView == nil) {
    return;
  }
  if (ctx.axPendingNotifications.count > 0U) {
    NSArray *pending = [ctx.axPendingNotifications copy];
    [ctx.axPendingNotifications removeAllObjects];
    for (NSArray *pair in pending) {
      if (pair.count != 2U) continue;
      id target = pair[0];
      if ([target isKindOfClass:[NbAxElement class]] && ((NbAxElement *)target).invalidated) {
        continue;
      }
      NSAccessibilityNotificationName notif = (NSAccessibilityNotificationName)pair[1];
      g_nb_test_ax_notifications_posted += 1;
      if (!g_nb_test_suppress_ax_notifications) {
        NSAccessibilityPostNotification(target, notif);
      }
    }
  }
  nb_ax_announce_current_status(ctx);
}

static NSAccessibilityRole nb_ax_role_from_wire(uint32_t role) {
  switch (role) {
    case 1U: return NSAccessibilityGroupRole;
    case 2U: return NSAccessibilityButtonRole;
    case 3U: return NSAccessibilityTextFieldRole;
    case 4U: return NSAccessibilityTextAreaRole;
    case 5U: return NSAccessibilityStaticTextRole;
    case 6U: return NSAccessibilityListRole;
    case 7U: return NSAccessibilityRowRole;
    case 8U: return NSAccessibilityMenuRole;
    case NB_AX_ROLE_GRID:
    case NB_AX_ROLE_TABLE: return NSAccessibilityTableRole;
    case NB_AX_ROLE_TABLE_ROW: return NSAccessibilityRowRole;
    case NB_AX_ROLE_COLUMN_HEADER:
    case NB_AX_ROLE_ROW_HEADER:
    case NB_AX_ROLE_CELL: return NSAccessibilityCellRole;
    case NB_AX_ROLE_SPIN_BUTTON: return NSAccessibilityIncrementorRole;
    case NB_AX_ROLE_MENU_CHECK:
    case NB_AX_ROLE_MENU_RADIO:
    case 9U: return NSAccessibilityMenuItemRole;
    case 10U: return NSAccessibilityGroupRole; // Dialog uses Group + AXDialog subrole + "dialog" desc
    case NB_AX_ROLE_CHECK_BOX: return NSAccessibilityCheckBoxRole;
    case NB_AX_ROLE_RADIO_GROUP: return NSAccessibilityRadioGroupRole;
    case NB_AX_ROLE_RADIO_BUTTON: return NSAccessibilityRadioButtonRole;
    case NB_AX_ROLE_SWITCH: return NSAccessibilityButtonRole; // Matches NSSwitch: Button + AXSwitch
    case NB_AX_ROLE_TAB_LIST: return NSAccessibilityTabGroupRole; // Matches NSTabView
    case NB_AX_ROLE_TAB: return NSAccessibilityRadioButtonRole; // NSTabView tab: + AXTabButton
    case NB_AX_ROLE_TAB_PANEL: return NSAccessibilityGroupRole;
    // A non-editable Select matches NSPopUpButton; AXComboBox implies an editable field.
    case NB_AX_ROLE_COMBO_BOX: return NSAccessibilityPopUpButtonRole;
    case NB_AX_ROLE_LIST_BOX: return NSAccessibilityListRole;
    // AppKit has no list option control; web engines expose listbox options as text.
    case NB_AX_ROLE_LIST_OPTION: return NSAccessibilityStaticTextRole;
    // Tooltip, Status and ModalDialog are groups, as WebKit exposes their ARIA roles.
    case NB_AX_ROLE_TOOLTIP: return NSAccessibilityGroupRole;
    case NB_AX_ROLE_STATUS: return NSAccessibilityGroupRole;
    case NB_AX_ROLE_MODAL_DIALOG: return NSAccessibilityGroupRole;
    // An error message is the text that rejects a control's value, as web engines expose it.
    case NB_AX_ROLE_ERROR_MESSAGE: return NSAccessibilityStaticTextRole;
    // The v6 roles follow WebKit's mapping of the ARIA role each one is named after.
    case NB_AX_ROLE_LINK: return NSAccessibilityLinkRole;
    case NB_AX_ROLE_TOGGLE_BUTTON: return NSAccessibilityCheckBoxRole; // + AXToggle
    case NB_AX_ROLE_DISCLOSURE: return NSAccessibilityButtonRole; // + AXExpanded
    case NB_AX_ROLE_SLIDER: return NSAccessibilitySliderRole;
    case NB_AX_ROLE_PROGRESS_BAR: return NSAccessibilityProgressIndicatorRole;
    case NB_AX_ROLE_SEPARATOR: return NSAccessibilitySplitterRole; // + AXContentSeparator
    case NB_AX_ROLE_TOOLBAR: return NSAccessibilityToolbarRole;
    case NB_AX_ROLE_MENU_BAR: return NSAccessibilityMenuBarRole;
    case NB_AX_ROLE_IMAGE: return NSAccessibilityImageRole;
    // NSAccessibilityHeadingRole needs macOS 26; the string is what web engines always used.
    case NB_AX_ROLE_HEADING: return @"AXHeading";
    case NB_AX_ROLE_TREE: return NSAccessibilityOutlineRole;
    case NB_AX_ROLE_TREE_ITEM: return NSAccessibilityRowRole; // + AXOutlineRow
    default: return NSAccessibilityGroupRole;
  }
}

static BOOL nb_ax_role_is_checkable(uint32_t role) {
  return role == NB_AX_ROLE_CHECK_BOX || role == NB_AX_ROLE_RADIO_BUTTON ||
         role == NB_AX_ROLE_SWITCH || role == NB_AX_ROLE_TOGGLE_BUTTON;
}

// Roles whose row_index is a position in basis points, reported as 0..100.
static BOOL nb_ax_role_is_range(uint32_t role) {
  return role == NB_AX_ROLE_SLIDER || role == NB_AX_ROLE_PROGRESS_BAR || role == NB_AX_ROLE_SPIN_BUTTON;
}

// Roles with AXExpanded. A TreeItem discloses rows instead.
static BOOL nb_ax_role_has_expanded(uint32_t role) {
  return role == NB_AX_ROLE_COMBO_BOX || role == NB_AX_ROLE_DISCLOSURE;
}

// Containers that report their current items (nbReportedItems).
static BOOL nb_ax_role_reports_items(uint32_t role) {
  return role == NB_AX_ROLE_TAB_LIST || role == NB_AX_ROLE_LIST_BOX || role == NB_AX_ROLE_TREE || role == NB_AX_ROLE_GRID;
}

static BOOL nb_ax_role_has_relation(uint32_t role) {
  return role == NB_AX_ROLE_TAB_PANEL || role == NB_AX_ROLE_LIST_BOX;
}

// Roles whose row_index is a row position. Elsewhere it names a related node or, from v6 on, is a
// level or a position in basis points.
static BOOL nb_ax_role_row_is_position(uint32_t role) {
  return !nb_ax_role_has_relation(role) && role != NB_AX_ROLE_TOOLTIP &&
         role != NB_AX_ROLE_ERROR_MESSAGE && role < NB_AX_ROLE_LINK;
}

static void nb_ax_add_unique(NSMutableArray *list, id obj) {
  if (obj != nil && [list indexOfObjectIdenticalTo:obj] == NSNotFound) {
    [list addObject:obj];
  }
}

@implementation NbAxElement

- (void)nbTouchQueried {
  if (!self.invalidated) {
    NbWindowContext *ctx = self.winCtx;
    if (ctx != nil) {
      nb_ax_mark_queried(ctx);
    }
  }
}

- (BOOL)isAccessibilityElement {
  return !self.invalidated;
}

- (id)accessibilityParent {
  if (self.invalidated) return nil;
  [self nbTouchQueried];
  return self.axParent;
}

- (NSArray *)accessibilityChildren {
  if (self.invalidated) return @[];
  [self nbTouchQueried];
  NSView *native = [self.winCtx.plane accessibleView:self.packedId parent:self];
  if (native) return NSAccessibilityUnignoredChildren(@[native]);
  return (self.axChildren != nil) ? self.axChildren : @[];
}

- (NSAccessibilityRole)accessibilityRole {
  if (self.invalidated) return NSAccessibilityUnknownRole;
  [self nbTouchQueried];
  if (self.axRole == NB_AX_ROLE_PROGRESS_BAR && self.rowIndex < 0) {
    return NSAccessibilityBusyIndicatorRole;
  }
  return nb_ax_role_from_wire(self.axRole);
}

- (NSAccessibilitySubrole)accessibilitySubrole {
  if (self.invalidated) return nil;
  [self nbTouchQueried];
  if (self.doc.focus < 0) return NSAccessibilitySecureTextFieldSubrole;
  if (self.axRole == 10U) {
    return NSAccessibilityDialogSubrole;
  }
  if (self.axRole == NB_AX_ROLE_SWITCH) {
    return NSAccessibilitySwitchSubrole;
  }
  if (self.axRole == NB_AX_ROLE_TAB) {
    return NSAccessibilityTabButtonSubrole;
  }
  if (self.axRole == NB_AX_ROLE_MODAL_DIALOG) {
    return NSAccessibilityDialogSubrole;
  }
  if (self.axRole == NB_AX_ROLE_TOOLTIP) {
    return @"AXUserInterfaceTooltip";
  }
  if (self.axRole == NB_AX_ROLE_STATUS) {
    return @"AXApplicationStatus";
  }
  if (self.axRole == NB_AX_ROLE_TOGGLE_BUTTON) {
    return NSAccessibilityToggleSubrole;
  }
  if (self.axRole == NB_AX_ROLE_SEPARATOR) {
    // WebKit's subrole for role=separator: a line between contents, not a splitter to drag.
    return @"AXContentSeparator";
  }
  if (self.axRole == NB_AX_ROLE_TREE_ITEM) {
    return NSAccessibilityOutlineRowSubrole;
  }
  return nil;
}

- (NSString *)accessibilityRoleDescription {
  if (self.invalidated) return @"";
  [self nbTouchQueried];
  // Spec §6 probe #4: NSAccessibilityRoleDescription(AXGroup, AXDialog) returns "group" on macOS.
  if (self.axRole == 10U || self.axRole == NB_AX_ROLE_MODAL_DIALOG) {
    return @"dialog";
  }
  if (self.axRole == NB_AX_ROLE_TOOLTIP) {
    return @"tooltip";
  }
  if (self.axRole == NB_AX_ROLE_STATUS) {
    return @"status";
  }
  if (self.axRole == NB_AX_ROLE_ERROR_MESSAGE) {
    return @"error message";
  }
  if (self.axRole == NB_AX_ROLE_SEPARATOR) {
    return @"separator";
  }
  if (self.axRole == NB_AX_ROLE_HEADING) {
    return @"heading";
  }
  return NSAccessibilityRoleDescription([self accessibilityRole], [self accessibilitySubrole]);
}

- (NSString *)accessibilityTitle {
  if (self.invalidated) return @"";
  [self nbTouchQueried];
  return (self.axLabel != nil) ? self.axLabel : @"";
}

- (NSString *)accessibilityLabel {
  if (self.invalidated) return @"";
  [self nbTouchQueried];
  return (self.axLabel != nil) ? self.axLabel : @"";
}

- (BOOL)isAccessibilityEnabled {
  if (self.invalidated) return NO;
  [self nbTouchQueried];
  return (self.axFlags & NB_AX_NODE_FLAG_ENABLED) != 0U;
}

- (BOOL)isAccessibilityFocused {
  if (self.invalidated) return NO;
  [self nbTouchQueried];
  return [self nbFocusOwner].nbFocusTarget == self;
}

// The element that holds the runtime's focus on behalf of this one: the Tree of an active row.
- (NbAxElement *)nbFocusOwner {
  if (self.axRole == NB_AX_ROLE_TABLE_ROW && (self.axFlags & NB_AX_NODE_FLAG_ACTIVE) &&
      [self.axParent isKindOfClass:[NbAxElement class]] &&
      (((NbAxElement *)self.axParent).axFlags & NB_AX_NODE_FLAG_FOCUSED)) return self.axParent;
  if ((self.axFlags & NB_AX_NODE_FLAG_ACTIVE) != 0U && self.axRole == NB_AX_ROLE_TREE_ITEM) {
    NbAxElement *tree = [self nbOutline];
    if ((tree.axFlags & NB_AX_NODE_FLAG_FOCUSED) != 0U) {
      return tree;
    }
  }
  return (self.axFlags & NB_AX_NODE_FLAG_FOCUSED) != 0U ? self : nil;
}

// What AppKit is told has the focus when this element holds it: a Tree hands it to its active row,
// which may differ from the selected ones.
- (NbAxElement *)nbFocusTarget {
  if (self.axRole == NB_AX_ROLE_GRID)
    return [self nbChildrenWithRole:NB_AX_ROLE_TABLE_ROW flag:NB_AX_NODE_FLAG_ACTIVE].firstObject ?: self;
  if (self.axRole == NB_AX_ROLE_TREE) {
    for (NbAxElement *row in [self nbOutlineRows]) {
      if ((row.axFlags & NB_AX_NODE_FLAG_ACTIVE) != 0U) {
        return row;
      }
    }
  }
  return self;
}

- (NSInteger)accessibilityRowCount { return self.invalidated ? 0 : self.rowIndex; }
- (NSInteger)accessibilityColumnCount { return self.invalidated ? 0 : self.rowCount; }
- (NSRange)accessibilityRowIndexRange {
  return self.invalidated ? NSMakeRange(NSNotFound, 0) : NSMakeRange(self.rowIndex - 1, self.state.rows);
}
- (NSRange)accessibilityColumnIndexRange {
  return self.invalidated ? NSMakeRange(NSNotFound, 0) : NSMakeRange(self.rowCount - 1, self.state.columns);
}
- (NSAccessibilitySortDirection)accessibilitySortDirection {
  return self.state.sort == 1 ? NSAccessibilitySortDirectionAscending :
         self.state.sort == 2 ? NSAccessibilitySortDirectionDescending : NSAccessibilitySortDirectionUnknown;
}

- (NSArray *)nbHeaders:(BOOL)column {
  if (self.invalidated) return @[];
  BOOL cell = self.state.rows > 0;
  NbAxElement *table = cell ? [(NbAxElement *)self.axParent axParent] : self;
  NSMutableArray *headers = [NSMutableArray array];
  for (NbAxElement *row in table.axChildren) {
    if (row.axRole != NB_AX_ROLE_TABLE_ROW) continue;
    for (NbAxElement *h in row.axChildren) {
      if (h.axRole != (column ? NB_AX_ROLE_COLUMN_HEADER : NB_AX_ROLE_ROW_HEADER)) continue;
      if (!cell || (h != self && NSIntersectionRange(
          column ? self.accessibilityColumnIndexRange : self.accessibilityRowIndexRange,
          column ? h.accessibilityColumnIndexRange : h.accessibilityRowIndexRange).length)) [headers addObject:h];
    }
  }
  return headers;
}
- (NSArray *)accessibilityRowHeaderUIElements { return [self nbHeaders:NO]; }
- (NSArray *)accessibilityColumnHeaderUIElements { return [self nbHeaders:YES]; }

// AppKit has no public sibling count or current-item selector. Export the
// corresponding attributes through the same dictionary used by AX clients.
- (NSDictionary *)nbAdditionalAttributes {
  if (self.invalidated) return @{};
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  if (self.axShortcut.length) a[@"AXKeyShortcuts"] = self.axShortcut;
  if (self.state.position) {
    a[@"AXARIAPosInSet"] = @(self.state.position);
    a[@"AXARIASetSize"] = @(self.state.size);
  }
  NSUInteger current = (self.axFlags & NB_AX_NODE_CURRENT) >> 14;
  if (current) a[@"AXARIACurrent"] = @[@"", @"page", @"step", @"date", @"true"][current];
  if (self.axRole == NB_AX_ROLE_MENU_CHECK || self.axRole == NB_AX_ROLE_MENU_RADIO) {
    a[@"AXMenuItemMarkChar"] = (self.axFlags & NB_AX_NODE_MIXED) ? @"–" :
        (self.axFlags & NB_AX_NODE_FLAG_CHECKED) ? (self.axRole == NB_AX_ROLE_MENU_RADIO ? @"●" : @"✓") : @"";
  }
  return a;
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
- (NSArray *)accessibilityAttributeNames {
  return [[super accessibilityAttributeNames] arrayByAddingObjectsFromArray:self.nbAdditionalAttributes.allKeys];
}
- (id)accessibilityAttributeValue:(NSString *)name {
  return self.nbAdditionalAttributes[name] ?: [super accessibilityAttributeValue:name];
}
#pragma clang diagnostic pop

- (NSInteger)accessibilityIndex {
  if (!self.invalidated && self.axRole == NB_AX_ROLE_TREE_ITEM) {
    [self nbTouchQueried];
    NSArray<NbAxElement *> *rows = [[self nbOutline] nbOutlineRows];
    return (rows != nil) ? (NSInteger)[rows indexOfObjectIdenticalTo:self] : NSNotFound;
  }
  if (!self.invalidated && self.state.position) return self.state.position - 1;
  if (!self.invalidated && self.axRole == NB_AX_ROLE_TABLE_ROW) return self.rowIndex - 1;
  if (self.invalidated || self.rowIndex < 0 || !nb_ax_role_row_is_position(self.axRole)) {
    return NSNotFound;
  }
  [self nbTouchQueried];
  return (NSInteger)self.rowIndex;
}

- (NSString *)nbCurrentCommittedString {
  NbWindowContext *ctx = self.winCtx;
  if (self.invalidated || ctx == nil || self.doc.focus < 0) {
    return nil;
  }
  nb_ax_mark_queried(ctx);
  NSDictionary<NSNumber *, NSString *> *vals = ctx.axCommittedValues;
  NSString *v = (vals != nil) ? vals[@(self.packedId)] : nil;
  if (v != nil) {
    return v;
  }
  if (self.axRole == 5U || self.axRole == NB_AX_ROLE_LIST_OPTION ||
      self.axRole == NB_AX_ROLE_ERROR_MESSAGE) {
    // StaticText falls back to its label so VoiceOver reads AXValue without string-pool duplication.
    return (self.axLabel != nil) ? self.axLabel : @"";
  }
  if (self.axRole == 3U || self.axRole == 4U || self.axRole == NB_AX_ROLE_COMBO_BOX) {
    return @"";
  }
  return nil;
}

- (NSArray<NbAxElement *> *)nbChildrenWithRole:(uint32_t)role flag:(uint32_t)flag {
  NSMutableArray<NbAxElement *> *out = [NSMutableArray array];
  for (NbAxElement *ch in self.axChildren) {
    if (ch.axRole == role && (flag == 0U || (ch.axFlags & flag) != 0U)) {
      [out addObject:ch];
    }
  }
  return out;
}

// The Tree a TreeItem belongs to, through any groups between them.
- (NbAxElement *)nbOutline {
  id up = self.axParent;
  while ([up isKindOfClass:[NbAxElement class]]) {
    if (((NbAxElement *)up).axRole == NB_AX_ROLE_TREE) {
      return up;
    }
    up = ((NbAxElement *)up).axParent;
  }
  return nil;
}

- (void)nbCollectRowsInto:(NSMutableArray<NbAxElement *> *)out {
  for (NbAxElement *ch in self.axChildren) {
    if (ch.axRole == NB_AX_ROLE_TREE_ITEM) {
      [out addObject:ch];
    }
    if (ch.axRole != NB_AX_ROLE_TREE) {
      [ch nbCollectRowsInto:out];
    }
  }
}

// The rows of a Tree in packet order. Which row discloses which follows from their levels, so an
// app may publish them flat or nested.
- (NSArray<NbAxElement *> *)nbOutlineRows {
  NSMutableArray<NbAxElement *> *rows = [NSMutableArray array];
  [self nbCollectRowsInto:rows];
  return rows;
}

// The items a container reports: TabList AXValue (its selected tab), ListBox AXSelectedChildren
// and Tree AXSelectedRows. In a ListBox the active option leads while it exists so VoiceOver
// follows it with focus left on the ComboBox; otherwise the committed selection is reported. A
// Tree's active row is the focused element instead (nbFocusTarget).
// Publishing compares this before and after commit, so accessors and notifications cannot disagree.
- (NSArray<NbAxElement *> *)nbReportedItems {
  if (self.axRole == NB_AX_ROLE_GRID) {
    return [self nbChildrenWithRole:NB_AX_ROLE_TABLE_ROW flag:NB_AX_NODE_FLAG_SELECTED];
  }
  if (self.axRole == NB_AX_ROLE_TAB_LIST) {
    NbAxElement *tab = [self nbChildrenWithRole:NB_AX_ROLE_TAB flag:NB_AX_NODE_FLAG_SELECTED].firstObject;
    return (tab != nil) ? @[tab] : @[];
  }
  if (self.axRole == NB_AX_ROLE_LIST_BOX) {
    NbAxElement *active =
        [self nbChildrenWithRole:NB_AX_ROLE_LIST_OPTION flag:NB_AX_NODE_FLAG_ACTIVE].firstObject;
    if (active != nil) {
      return @[active];
    }
    return [self nbChildrenWithRole:NB_AX_ROLE_LIST_OPTION flag:NB_AX_NODE_FLAG_SELECTED];
  }
  if (self.axRole == NB_AX_ROLE_TREE) {
    NSMutableArray<NbAxElement *> *selected = [NSMutableArray array];
    for (NbAxElement *row in [self nbOutlineRows]) {
      if ((row.axFlags & NB_AX_NODE_FLAG_SELECTED) != 0U) {
        [selected addObject:row];
      }
    }
    return selected;
  }
  return @[];
}

// What tells the reported items apart. The rows of a list are slots, so they go by their entry too.
- (NSArray *)nbReportedItemIds {
  NSMutableArray *ids = [NSMutableArray array];
  for (NbAxElement *item in [self nbReportedItems]) {
    [ids addObject:@(item.packedId)];
    if (self.axRole == NB_AX_ROLE_LIST_BOX) {
      [ids addObjectsFromArray:@[@(item.state.position), item.axLabel ?: @""]];
    }
  }
  return ids;
}

- (id)accessibilityValue {
  if (self.axRole == NB_AX_ROLE_COLUMN_HEADER) return nil;
  if (!self.invalidated && nb_ax_role_is_checkable(self.axRole)) {
    [self nbTouchQueried];
    if (self.axFlags & NB_AX_NODE_MIXED) return @2;
    return @((self.axFlags & NB_AX_NODE_FLAG_CHECKED) != 0U ? 1 : 0);
  }
  if (!self.invalidated && self.axRole == NB_AX_ROLE_TAB) {
    [self nbTouchQueried];
    return @((self.axFlags & NB_AX_NODE_FLAG_SELECTED) != 0U ? 1 : 0);
  }
  if (!self.invalidated && self.axRole == NB_AX_ROLE_TAB_LIST) {
    // NSTabView reports the selected tab element as its value.
    [self nbTouchQueried];
    return [self nbReportedItems].firstObject;
  }
  if (!self.invalidated && nb_ax_role_is_range(self.axRole)) {
    // The packet's value string is AXValueDescription here.
    [self nbTouchQueried];
    if (self.axRole == NB_AX_ROLE_SPIN_BUTTON) return @(self.state.value);
    return (self.rowIndex >= 0) ? @((double)self.rowIndex / 100.0) : nil;
  }
  if (!self.invalidated && self.axRole == NB_AX_ROLE_HEADING) {
    // AXHeading's value is its level, as WebKit reports it.
    [self nbTouchQueried];
    return @(self.rowIndex);
  }
  return [self nbCurrentCommittedString];
}

- (id)accessibilityMinValue {
  if (self.axRole == NB_AX_ROLE_SPIN_BUTTON && (self.rowCount & 1)) return nil;
  if (self.invalidated || !nb_ax_role_is_range(self.axRole)) return nil;
  [self nbTouchQueried];
  return @(self.axRole == NB_AX_ROLE_SPIN_BUTTON ? self.state.min : 0.0);
}

- (id)accessibilityMaxValue {
  if (self.axRole == NB_AX_ROLE_SPIN_BUTTON && (self.rowCount & 2)) return nil;
  if (self.invalidated || !nb_ax_role_is_range(self.axRole)) return nil;
  [self nbTouchQueried];
  return @(self.axRole == NB_AX_ROLE_SPIN_BUTTON ? self.state.max : 100.0);
}

- (NSString *)accessibilityValueDescription {
  if (self.invalidated || !nb_ax_role_is_range(self.axRole)) return nil;
  return [self nbCurrentCommittedString];
}

// AppKit advertises an attribute or action whenever its selector is implemented, so v3 state
// stays hidden on roles that do not carry it (v1/v2 elements keep their previous surface).
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector {
  uint32_t role = self.axRole;
  if (selector == @selector(setAccessibilitySelectedTextRange:) ||
      selector == @selector(setAccessibilityVisibleCharacterRange:))
    return [self nbHasText] && (self.axFlags & NB_AX_NODE_FLAG_ENABLED);
  if (selector == @selector(accessibilitySelectedText) ||
      selector == @selector(accessibilityVisibleCharacterRange) ||
      selector == @selector(accessibilityLineForIndex:) ||
      selector == @selector(accessibilityRangeForLine:) ||
      selector == @selector(accessibilityRangeForIndex:) ||
      selector == @selector(accessibilityRangeForPosition:) ||
      selector == @selector(accessibilityFrameForRange:) ||
      selector == @selector(accessibilityAttributedStringForRange:) ||
      selector == @selector(accessibilityInsertionPointLineNumber))
    return [self nbHasText];
  if (self.doc.focus < 0 && (selector == @selector(accessibilitySelectedTextRange) ||
      selector == @selector(accessibilityNumberOfCharacters) ||
      selector == @selector(accessibilityStringForRange:) || selector == @selector(accessibilityValue))) return NO;
  BOOL table = role == NB_AX_ROLE_TABLE || role == NB_AX_ROLE_GRID;
  if (selector == @selector(accessibilityRowCount) || selector == @selector(accessibilityColumnCount)) return table;
  if (selector == @selector(accessibilitySortDirection)) return role == NB_AX_ROLE_COLUMN_HEADER;
  if (selector == @selector(accessibilityRowIndexRange) || selector == @selector(accessibilityColumnIndexRange))
    return self.state.rows > 0;
  if (selector == @selector(accessibilityRowHeaderUIElements) || selector == @selector(accessibilityColumnHeaderUIElements))
    return table || self.state.rows > 0;
  if (selector == @selector(isAccessibilityExpanded)) {
    return nb_ax_role_has_expanded(role);
  }
  if (selector == @selector(setAccessibilityExpanded:)) {
    return nb_ax_role_has_expanded(role) && [self nbCanRequestExpanded];
  }
  if (selector == @selector(accessibilityPerformShowMenu)) {
    return role == NB_AX_ROLE_COMBO_BOX && [self nbCanRequestExpanded];
  }
  if (selector == @selector(isAccessibilitySelected)) {
    return role == NB_AX_ROLE_LIST_OPTION || role == NB_AX_ROLE_TREE_ITEM || role == NB_AX_ROLE_TABLE_ROW || role == NB_AX_ROLE_CELL;
  }
  if (role == NB_AX_ROLE_SPIN_BUTTON && selector == @selector(accessibilityMinValue)) return !(self.rowCount & 1);
  if (role == NB_AX_ROLE_SPIN_BUTTON && selector == @selector(accessibilityMaxValue)) return !(self.rowCount & 2);
  if (selector == @selector(accessibilityMinValue) ||
      selector == @selector(accessibilityMaxValue) ||
      selector == @selector(accessibilityValueDescription)) {
    return nb_ax_role_is_range(role);
  }
  if (selector == @selector(accessibilityPerformIncrement) ||
      selector == @selector(accessibilityPerformDecrement)) {
    return [self nbCanStep];
  }
  if (selector == @selector(accessibilityRows) ||
      selector == @selector(accessibilityVisibleRows) ||
      selector == @selector(accessibilitySelectedRows)) {
    return table || role == NB_AX_ROLE_TREE;
  }
  if (selector == @selector(isAccessibilityDisclosed) ||
      selector == @selector(accessibilityDisclosureLevel) ||
      selector == @selector(accessibilityDisclosedRows) ||
      selector == @selector(accessibilityDisclosedByRow)) {
    return role == NB_AX_ROLE_TREE_ITEM;
  }
  if (selector == @selector(setAccessibilityDisclosed:)) {
    return role == NB_AX_ROLE_TREE_ITEM && [self nbCanRequestExpanded];
  }
  if (selector == @selector(setAccessibilityValue:)) {
    return (self.axFlags & NB_AX_NODE_FLAG_ENABLED) && (self.axFlags & NB_AX_NODE_FLAG_SETTABLE);
  }
  if (selector == @selector(accessibilitySelectedChildren)) {
    return role == NB_AX_ROLE_LIST_BOX;
  }
  if (selector == @selector(accessibilityTabs) || selector == @selector(accessibilityContents)) {
    return role == NB_AX_ROLE_TAB_LIST;
  }
  if (selector == @selector(accessibilityLinkedUIElements)) {
    // An invalid control links to its error message, and that message links back to the control. A
    // text field links to the list of its completions.
    return role == NB_AX_ROLE_TAB || role == NB_AX_ROLE_COMBO_BOX || self.axRelSources.count > 0U ||
           (role == NB_AX_ROLE_ERROR_MESSAGE && self.axRelTarget != nil) ||
           [self nbLiveErrorMessage] != nil;
  }
  if (selector == @selector(accessibilityTitleUIElement)) {
    return role == NB_AX_ROLE_TAB_PANEL;
  }
  // Role 10 Dialog never asserts modality; only v4 ModalDialog does.
  if (selector == @selector(isAccessibilityModal)) {
    return role == NB_AX_ROLE_MODAL_DIALOG;
  }
  if (selector == @selector(accessibilityHelp) && [self nbHelpText] != nil) {
    return YES;
  }
  return [super isAccessibilitySelectorAllowed:selector];
}

- (NSString *)nbTooltipText {
  NbAxElement *tip = self.axTooltip;
  if (self.invalidated || tip == nil || tip.invalidated) return nil;
  return (tip.axLabel != nil) ? tip.axLabel : @"";
}

// The live error message of an invalid control, or nil. The INVALID bit is read here too, so a
// link left over from an older wrapper can never describe a control as rejected.
- (NbAxElement *)nbLiveErrorMessage {
  NbAxElement *err = self.axErrorMessage;
  if (self.invalidated || err == nil || err.invalidated ||
      (self.axFlags & NB_AX_NODE_FLAG_INVALID) == 0U) {
    return nil;
  }
  return err;
}

- (NSString *)nbErrorText {
  NbAxElement *err = [self nbLiveErrorMessage];
  if (err == nil) return nil;
  return (err.axLabel != nil) ? err.axLabel : @"";
}

// AppKit has no public attribute for a validation error, so the tooltip and the error text share
// AXHelp: VoiceOver reads it right after the control's title and value. A control marked invalid
// with nothing readable to show for it still says so, rather than looking valid to assistive
// technology; clearing the bit restores whatever help it had.
- (NSString *)nbHelpText {
  NSString *tip = [self nbTooltipText];
  NSString *err = [self nbErrorText];
  if (err.length == 0U && !self.invalidated &&
      (self.axFlags & NB_AX_NODE_FLAG_INVALID) != 0U) {
    err = NB_AX_INVALID_FALLBACK_HELP;
  }
  if (err.length == 0U) return tip;
  if (tip.length == 0U) return err;
  return [NSString stringWithFormat:@"%@ %@", tip, err];
}

- (BOOL)isAccessibilityModal {
  if (self.invalidated || self.axRole != NB_AX_ROLE_MODAL_DIALOG) return NO;
  [self nbTouchQueried];
  return YES;
}

// The owner of a v4 Tooltip is described by the tooltip text, as AppKit reports a view's toolTip.
// An invalid control appends the v5 error message so the reason is read with the field.
- (NSString *)accessibilityHelp {
  NSString *help = [self nbHelpText];
  if (help == nil) return nil;
  [self nbTouchQueried];
  return help;
}

- (BOOL)isAccessibilityExpanded {
  if (self.invalidated || !nb_ax_role_has_expanded(self.axRole)) return NO;
  [self nbTouchQueried];
  return (self.axFlags & NB_AX_NODE_FLAG_EXPANDED) != 0U;
}

- (BOOL)isAccessibilitySelected {
  if (self.invalidated ||
      (self.axRole != NB_AX_ROLE_LIST_OPTION && self.axRole != NB_AX_ROLE_TREE_ITEM && self.axRole != NB_AX_ROLE_CELL && self.axRole != NB_AX_ROLE_TABLE_ROW)) {
    return NO;
  }
  [self nbTouchQueried];
  return (self.axFlags & NB_AX_NODE_FLAG_SELECTED) != 0U;
}

- (NSArray *)accessibilityRows {
  if (!self.invalidated && (self.axRole == NB_AX_ROLE_GRID || self.axRole == NB_AX_ROLE_TABLE)) {
    NSMutableArray *rows = [NSMutableArray array];
    for (NbAxElement *row in self.axChildren) if (row.axRole == NB_AX_ROLE_TABLE_ROW) [rows addObject:row];
    return rows;
  }
  if (self.invalidated || self.axRole != NB_AX_ROLE_TREE) return @[];
  [self nbTouchQueried];
  return [self nbOutlineRows];
}

- (NSArray *)accessibilityVisibleRows {
  return [self accessibilityRows];
}

- (NSArray *)accessibilitySelectedRows {
  if (!self.invalidated && self.axRole == NB_AX_ROLE_GRID)
    return [self nbChildrenWithRole:NB_AX_ROLE_TABLE_ROW flag:NB_AX_NODE_FLAG_SELECTED];
  if (self.invalidated || self.axRole != NB_AX_ROLE_TREE) return @[];
  [self nbTouchQueried];
  return [self nbReportedItems];
}

- (BOOL)isAccessibilityDisclosed {
  if (self.invalidated || self.axRole != NB_AX_ROLE_TREE_ITEM) return NO;
  [self nbTouchQueried];
  return (self.axFlags & NB_AX_NODE_FLAG_EXPANDED) != 0U;
}

// 0-based on macOS; WebKit converts from the 1-based aria-level the same way.
- (NSInteger)accessibilityDisclosureLevel {
  if (self.invalidated || self.axRole != NB_AX_ROLE_TREE_ITEM) return 0;
  [self nbTouchQueried];
  return (NSInteger)self.rowIndex - 1;
}

// The nearest row above with a lower level.
- (id)accessibilityDisclosedByRow {
  if (self.invalidated || self.axRole != NB_AX_ROLE_TREE_ITEM) return nil;
  [self nbTouchQueried];
  NbAxElement *above = nil;
  for (NbAxElement *row in [[self nbOutline] nbOutlineRows]) {
    if (row == self) {
      return above;
    }
    if (row.rowIndex < self.rowIndex) {
      above = row;
    }
  }
  return nil;
}

// The rows directly under this one: those whose accessibilityDisclosedByRow it is.
- (id)accessibilityDisclosedRows {
  if (self.invalidated || self.axRole != NB_AX_ROLE_TREE_ITEM) return @[];
  [self nbTouchQueried];
  NSMutableArray<NbAxElement *> *disclosed = [NSMutableArray array];
  BOOL below = NO;
  int32_t lowest = INT32_MAX;
  for (NbAxElement *row in [[self nbOutline] nbOutlineRows]) {
    if (row == self) {
      below = YES;
    } else if (below) {
      if (row.rowIndex <= self.rowIndex) {
        break;
      }
      if (row.rowIndex <= lowest) {
        lowest = row.rowIndex;
        [disclosed addObject:row];
      }
    }
  }
  return disclosed;
}

- (NSArray *)accessibilitySelectedChildren {
  if (self.invalidated || self.axRole != NB_AX_ROLE_LIST_BOX) return @[];
  [self nbTouchQueried];
  return [self nbReportedItems];
}

- (NSArray *)accessibilityTabs {
  if (self.invalidated || self.axRole != NB_AX_ROLE_TAB_LIST) return @[];
  [self nbTouchQueried];
  return [self nbChildrenWithRole:NB_AX_ROLE_TAB flag:0U];
}

- (NSArray *)accessibilityContents {
  if (self.invalidated || self.axRole != NB_AX_ROLE_TAB_LIST) return @[];
  [self nbTouchQueried];
  NSMutableArray<NbAxElement *> *panels = [NSMutableArray array];
  for (NbAxElement *tab in [self nbChildrenWithRole:NB_AX_ROLE_TAB flag:0U]) {
    [panels addObjectsFromArray:tab.axRelSources];
  }
  return panels;
}

- (NSArray *)accessibilityLinkedUIElements {
  if (self.invalidated) return @[];
  [self nbTouchQueried];
  if (self.axRole == NB_AX_ROLE_ERROR_MESSAGE) {
    NbAxElement *owner = self.axRelTarget;
    return (owner != nil && !owner.invalidated) ? @[owner] : @[];
  }
  NSArray<NbAxElement *> *sources = (self.axRelSources != nil) ? self.axRelSources : @[];
  NbAxElement *err = [self nbLiveErrorMessage];
  if (err == nil) {
    return sources;
  }
  NSMutableArray<NbAxElement *> *linked = [sources mutableCopy];
  nb_ax_add_unique(linked, err);
  return [linked copy];
}

- (id)accessibilityTitleUIElement {
  if (self.invalidated || self.axRole != NB_AX_ROLE_TAB_PANEL) return nil;
  [self nbTouchQueried];
  return self.axRelTarget;
}

- (BOOL)nbHasText {
  return !self.invalidated && self.winCtx && self.doc && self.doc.focus >= 0;
}

- (BOOL)nbValidRange:(NSRange)r {
  if (![self nbHasText]) return NO;
  [self nbTouchQueried];
  return r.location <= self.valueTotalCu && r.length <= self.valueTotalCu - r.location;
}

- (NSInteger)accessibilityLineForIndex:(NSInteger)i {
  if (i < 0 || ![self nbValidRange:NSMakeRange(i,0)]) return NSNotFound;
  return nb_text_line(self.doc.text, (int32_t)i);
}

- (NSInteger)accessibilityInsertionPointLineNumber {
  NSInteger line = [self accessibilityLineForIndex:self.doc.focus];
  if (self.doc.upstream && line != NSNotFound && line > 0 &&
      self.doc.text.lines[line] == self.doc.focus) return line - 1;
  return line;
}

- (NSRange)accessibilityRangeForLine:(NSInteger)i {
  if (![self nbHasText]) return NSMakeRange(NSNotFound,0);
  [self nbTouchQueried];
  NbText t = self.doc.text;
  if (i < 0 || i >= t.count) return NSMakeRange(NSNotFound,0);
  int32_t end = (i+1 < t.count) ? t.lines[i+1] : t.length;
  return NSMakeRange(t.lines[i],end-t.lines[i]);
}

- (NSRange)accessibilityRangeForIndex:(NSInteger)i {
  if (i < 0 || ![self nbValidRange:NSMakeRange(i,0)]) return NSMakeRange(NSNotFound,0);
  if (i == self.valueTotalCu) return NSMakeRange(i,0);
  NbTextRange r = nb_text_unit(self.doc.text,(int32_t)i,NB_CHAR);
  return NSMakeRange(r.start,r.end-r.start);
}

- (NSString *)accessibilitySelectedText {
  return [self nbHasText] ? [self accessibilityStringForRange:self.accessibilitySelectedTextRange] : nil;
}

- (NSAttributedString *)accessibilityAttributedStringForRange:(NSRange)range {
  if (![self nbValidRange:range]) return nil;
  return [[NSAttributedString alloc] initWithString:[self accessibilityStringForRange:range]];
}

- (NSRange)accessibilityVisibleCharacterRange {
  if (![self nbHasText]) return NSMakeRange(NSNotFound,0);
  [self nbTouchQueried];
  NSUInteger n = self.doc.boxes.length / sizeof(NbTextBox);
  if (!n) return NSMakeRange(NSNotFound,0);
  const NbTextBox *boxes = self.doc.boxes.bytes;
  return NSMakeRange(boxes[0].start,boxes[n-1].end-boxes[0].start);
}

- (NSRange)accessibilityRangeForPosition:(NSPoint)point {
  NbWindowContext *ctx = self.winCtx;
  if (![self nbHasText] || !ctx.nsWindow) return NSMakeRange(NSNotFound,0);
  [self nbTouchQueried];
  NSPoint p = [ctx.metalView convertPoint:[ctx.nsWindow convertPointFromScreen:point] fromView:nil];
  const NbTextBox *b = self.doc.boxes.bytes;
  for (NSUInteger i=0; i<self.doc.boxes.length/sizeof(*b); ++i,++b)
    if (NSPointInRect(p,NSMakeRect(b->x,b->y,b->w,b->h))) return NSMakeRange(b->start,b->end-b->start);
  return NSMakeRange(NSNotFound,0);
}

- (NSRect)accessibilityFrameForRange:(NSRange)r {
  NbWindowContext *ctx = self.winCtx;
  if (![self nbValidRange:r] || !ctx.nsWindow) return NSZeroRect;
  const NbTextBox *b = self.doc.boxes.bytes;
  NSRect frame = NSZeroRect;
  for (NSUInteger i=0; i<self.doc.boxes.length/sizeof(*b); ++i,++b) {
    NSRect rect = NSMakeRect(b->x,b->y,b->w,b->h);
    if (!r.length && b->start == (int32_t)r.location) {
      frame = NSMakeRect(b->caret,rect.origin.y,1,rect.size.height);
      if (self.doc.upstream && self.doc.focus == b->start) break;
    } else if (r.length && b->start < (int32_t)NSMaxRange(r) && b->end > (int32_t)r.location && b->start != b->end) {
      frame = NSUnionRect(frame,rect);
    }
  }
  if (NSIsEmptyRect(frame)) return NSZeroRect;
  return [ctx.nsWindow convertRectToScreen:[ctx.metalView convertRect:frame toView:nil]];
}

- (void)nbRequestText:(NSRange)r kind:(uint32_t)kind {
  if (![self nbValidRange:r] || !(self.axFlags & NB_AX_NODE_FLAG_ENABLED)) return;
  NbText t = self.doc.text;
  if (!(t.marks[r.location]&NB_CHAR) || !(t.marks[NSMaxRange(r)]&NB_CHAR)) return;
  nb_ax_enqueue_action(self.winCtx,kind,self.packedId,
      [NSString stringWithFormat:@"%07u%07u",(unsigned)r.location,(unsigned)NSMaxRange(r)]);
}

- (void)setAccessibilitySelectedTextRange:(NSRange)r { [self nbRequestText:r kind:9]; }
- (void)setAccessibilityVisibleCharacterRange:(NSRange)r { [self nbRequestText:r kind:10]; }

- (NSInteger)accessibilityNumberOfCharacters {
  NSString *s = [self nbCurrentCommittedString];
  return (s != nil) ? (NSInteger)s.length : 0;
}

- (NSRange)accessibilitySelectedTextRange {
  NSString *s = [self nbCurrentCommittedString];
  NSUInteger total = (s != nil) ? s.length : 0U;
  NSUInteger start = (self.selStart > 0) ? (NSUInteger)self.selStart : 0U;
  if (start > total) start = total;
  NSUInteger len = (self.selLen > 0) ? (NSUInteger)self.selLen : 0U;
  if (start + len > total) len = total - start;
  return NSMakeRange(start, len);
}

- (NSString *)accessibilityStringForRange:(NSRange)range {
  NSString *s = [self nbCurrentCommittedString];
  if (s == nil || range.location >= s.length || range.length == 0U) {
    return @"";
  }
  NSUInteger maxLen = s.length - range.location;
  NSUInteger clampedLen = (range.length <= maxLen) ? range.length : maxLen;
  return [s substringWithRange:NSMakeRange(range.location, clampedLen)];
}

- (NSRect)accessibilityFrame {
  NbWindowContext *ctx = self.winCtx;
  if (self.invalidated || ctx == nil || ctx.metalView == nil || ctx.nsWindow == nil) {
    return NSZeroRect;
  }
  nb_ax_mark_queried(ctx);
  NSRect winRect = [ctx.metalView convertRect:self.viewRectPt toView:nil];
  return [ctx.nsWindow convertRectToScreen:winRect];
}

- (BOOL)accessibilityPerformPress {
  NbWindowContext *ctx = self.winCtx;
  if (self.invalidated || ctx == nil) {
    return NO;
  }
  nb_ax_mark_queried(ctx);
  if ((self.axFlags & NB_AX_NODE_FLAG_ENABLED) == 0U ||
      (self.axFlags & NB_AX_NODE_FLAG_PRESS) == 0U) {
    return NO;
  }
  return nb_ax_enqueue_action(ctx, NB_AX_ACTION_PRESS, self.packedId, nil);
}

// Expand and collapse carry the target state and never consult the published EXPANDED flag,
// so a request against a stale snapshot cannot toggle the popup the wrong way.
// Shared by the selector gate and the actions, so a request is advertised exactly when it runs.
- (BOOL)nbCanRequestExpanded {
  return !self.invalidated && nb_ax_allows_expand(self.axRole, self.axFlags);
}

- (BOOL)nbRequestExpanded:(BOOL)expanded {
  NbWindowContext *ctx = self.winCtx;
  if (self.invalidated || ctx == nil) {
    return NO;
  }
  nb_ax_mark_queried(ctx);
  if (![self nbCanRequestExpanded]) {
    return NO;
  }
  return nb_ax_enqueue_action(
      ctx, expanded ? NB_AX_ACTION_EXPAND : NB_AX_ACTION_COLLAPSE, self.packedId, nil);
}

- (void)setAccessibilityExpanded:(BOOL)expanded {
  if (nb_ax_role_has_expanded(self.axRole)) {
    (void)[self nbRequestExpanded:expanded];
  }
}

- (void)setAccessibilityDisclosed:(BOOL)disclosed {
  if (self.axRole == NB_AX_ROLE_TREE_ITEM) {
    (void)[self nbRequestExpanded:disclosed];
  }
}

// NSPopUpButton's AXShowMenu opens its menu.
- (BOOL)accessibilityPerformShowMenu {
  return self.axRole == NB_AX_ROLE_COMBO_BOX && [self nbRequestExpanded:YES];
}

- (BOOL)nbCanStep {
  return !self.invalidated && nb_ax_allows_step(self.axRole, self.axFlags);
}

- (BOOL)nbStep:(uint32_t)kind {
  NbWindowContext *ctx = self.winCtx;
  if (self.invalidated || ctx == nil) {
    return NO;
  }
  nb_ax_mark_queried(ctx);
  return [self nbCanStep] && nb_ax_enqueue_action(ctx, kind, self.packedId, nil);
}

- (BOOL)accessibilityPerformIncrement {
  return [self nbStep:NB_AX_ACTION_INCREMENT];
}

- (BOOL)accessibilityPerformDecrement {
  return [self nbStep:NB_AX_ACTION_DECREMENT];
}

- (void)setAccessibilityFocused:(BOOL)focused {
  NbWindowContext *ctx = self.winCtx;
  if (!focused || self.invalidated || ctx == nil) {
    return;
  }
  nb_ax_mark_queried(ctx);
  if ((self.axFlags & NB_AX_NODE_FLAG_ENABLED) == 0U) {
    return;
  }
  (void)nb_ax_enqueue_action(ctx, NB_AX_ACTION_FOCUS, self.packedId, nil);
}

- (BOOL)nbCanSetRange {
  return !self.invalidated && nb_ax_allows_set_range(self.axRole, self.axFlags);
}

// `value` is on the 0..100 scale accessibilityValue reports.
- (void)nbSetRangeValue:(id)value {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || ![value isKindOfClass:[NSNumber class]]) {
    return;
  }
  nb_ax_mark_queried(ctx);
  double percent = [(NSNumber *)value doubleValue];
  if (![self nbCanSetRange] || !(percent >= 0.0 && percent <= 100.0)) {
    return;
  }
  (void)nb_ax_enqueue_action(ctx, NB_AX_ACTION_SET_RANGE, self.packedId,
                             [NSString stringWithFormat:@"%ld", lround(percent * 100.0)]);
}

- (void)setAccessibilityValue:(id)value {
  if (!(self.axFlags & NB_AX_NODE_FLAG_SETTABLE)) return;
  if ([value isKindOfClass:[NSNumber class]] && self.axRole != NB_AX_ROLE_SLIDER) value = [value stringValue];
  if (self.axRole == NB_AX_ROLE_SLIDER) {
    if ([value isKindOfClass:[NSString class]]) {
      NSScanner *scanner = [NSScanner scannerWithString:value];
      double percent;
      if (![scanner scanDouble:&percent] || !scanner.isAtEnd) return;
      value = @(percent);
    }
    [self nbSetRangeValue:value];
    return;
  }
  NbWindowContext *ctx = self.winCtx;
  if (self.invalidated || ctx == nil || ![value isKindOfClass:[NSString class]]) {
    return;
  }
  nb_ax_mark_queried(ctx);
  if ((self.axFlags & NB_AX_NODE_FLAG_ENABLED) == 0U ||
      (self.axFlags & NB_AX_NODE_FLAG_SETTABLE) == 0U) {
    return;
  }
  (void)nb_ax_enqueue_action(ctx, NB_AX_ACTION_SET_VALUE, self.packedId, (NSString *)value);
}

- (NbAxElement *)nbHitTestViewPoint:(NSPoint)viewPt {
  if (self.invalidated) {
    return nil;
  }
  if (self.axChildren != nil) {
    for (NSInteger i = (NSInteger)self.axChildren.count - 1; i >= 0; i--) {
      NbAxElement *hit = [self.axChildren[(NSUInteger)i] nbHitTestViewPoint:viewPt];
      if (hit != nil) {
        return hit;
      }
    }
  }
  if (self.viewRectPt.size.width > 0.0 && self.viewRectPt.size.height > 0.0 &&
      NSPointInRect(viewPt, self.viewRectPt)) {
    return self;
  }
  return nil;
}

@end

@implementation NbMetalView (NbAccessibility)

- (BOOL)isAccessibilityElement {
  return NO;
}

- (NSAccessibilityRole)accessibilityRole {
  return NSAccessibilityGroupRole;
}

- (NSArray *)accessibilityChildren {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || !ctx.windowInitialized) {
    return @[];
  }
  nb_ax_mark_queried(ctx);
  return (ctx.axRootElements != nil) ? ctx.axRootElements : @[];
}

- (id)accessibilityFocusedUIElement {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || !ctx.windowInitialized) {
    return self;
  }
  nb_ax_mark_queried(ctx);
  NSView *native = [ctx.plane nativeFocus];
  if (native) return [native accessibilityFocusedUIElement] ?: native;
  if (ctx.axFocusedIndex >= 0 && ctx.axElementsById != nil) {
    for (NSNumber *k in ctx.axElementsById) {
      NbAxElement *el = (NbAxElement *)ctx.axElementsById[k];
      if (!el.invalidated && (el.axFlags & NB_AX_NODE_FLAG_FOCUSED) != 0U) {
        return [el nbFocusTarget];
      }
    }
  }
  return self;
}

- (id)accessibilityHitTest:(NSPoint)point {
  NbWindowContext *ctx = self.winCtx;
  if (ctx == nil || !ctx.windowInitialized || ctx.nsWindow == nil) {
    return self;
  }
  nb_ax_mark_queried(ctx);
  NSPoint winPt = [ctx.nsWindow convertPointFromScreen:point];
  NSPoint viewPt = [self convertPoint:winPt fromView:nil];
  NSView *native = [ctx.plane nativeHit:viewPt];
  if (native) return [native accessibilityHitTest:point] ?: native;
  NSArray *roots = ctx.axRootElements;
  if (roots != nil) {
    for (NSInteger i = (NSInteger)roots.count - 1; i >= 0; i--) {
      NbAxElement *rootEl = (NbAxElement *)roots[(NSUInteger)i];
      NbAxElement *hit = [rootEl nbHitTestViewPoint:viewPt];
      if (hit != nil) {
        return hit;
      }
    }
  }
  return self;
}

@end

int32_t nb_host_window_ax_is_active(int64_t window_handle) {
  if (window_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    return (ctx != nil && ctx.windowInitialized && ctx.axActive) ? 1 : 0;
  }
}

int32_t nb_host_window_ax_check_inactivity(int64_t window_handle, uint64_t now_ns) {
  if (window_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx == nil || !ctx.windowInitialized || !ctx.axActive) {
      return 0;
    }
    BOOL voEnabled = g_nb_test_force_voiceover_off
                         ? NO
                         : [[NSWorkspace sharedWorkspace] isVoiceOverEnabled];
    if (voEnabled) {
      return 0;
    }
    if (now_ns >= ctx.axLastQueryNs && (now_ns - ctx.axLastQueryNs) >= NB_AX_INACTIVITY_NS) {
      nb_ax_invalidate_window(ctx);
      return 1;
    }
    return 0;
  }
}

int32_t nb_host_window_ax_stage_value_chunk(
    int64_t window_handle,
    uint32_t rev,
    uint64_t packed_id,
    uint32_t offset_cu,
    const uint16_t *utf16_ptr,
    uint32_t len_cu,
    uint32_t total_cu) {
  uint32_t clean_rev = rev & NB_AX_REV_MASK;
  if (window_handle == 0 || clean_rev == 0U || packed_id == 0ULL || total_cu == 0U ||
      (len_cu > 0U && utf16_ptr == NULL)) {
    return 0;
  }
  uint64_t end_cu = (uint64_t)offset_cu + (uint64_t)len_cu;
  if (end_cu > (uint64_t)total_cu) {
    return 0;
  }
  uint64_t total_bytes = (uint64_t)total_cu * 2ULL;
  if (total_bytes > NB_AX_MAX_STAGED_VALUE_BYTES) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx == nil || !ctx.windowInitialized) {
      return 0;
    }
    // Reject stale staging revisions before mutating any in-progress newer staging!
    if (!nb_ax_rev_is_newer(clean_rev, ctx.axSnapshotRev)) {
      return 0;
    }
    if (ctx.axStagedValues == nil) {
      ctx.axStagedValues = [NSMutableDictionary dictionary];
    }
    if (ctx.axStagedRev != 0U && clean_rev != ctx.axStagedRev) {
      if (!nb_ax_rev_is_newer(clean_rev, ctx.axStagedRev)) {
        return 0;
      }
      [ctx.axStagedValues removeAllObjects];
      ctx.axStagedTotalBytes = 0ULL;
      ctx.axStagedRev = clean_rev;
    } else if (ctx.axStagedRev == 0U) {
      ctx.axStagedRev = clean_rev;
    }
    NbAxStagedValue *sv = (NbAxStagedValue *)ctx.axStagedValues[@(packed_id)];
    if (offset_cu == 0U) {
      if (sv != nil) {
        return 0; // Duplicate start chunk for same rev/id
      }
      if (ctx.axStagedTotalBytes + total_bytes > NB_AX_MAX_STAGED_WINDOW_BYTES) {
        return 0;
      }
      sv = [[NbAxStagedValue alloc] init];
      sv.totalCu = total_cu;
      sv.receivedCu = 0U;
      sv.utf16Data = [NSMutableData dataWithCapacity:(NSUInteger)total_bytes];
      ctx.axStagedValues[@(packed_id)] = sv;
      ctx.axStagedTotalBytes += total_bytes;
    } else {
      if (sv == nil || sv.totalCu != total_cu || sv.receivedCu != offset_cu) {
        return 0; // Non-contiguous or mismatched total_cu
      }
    }
    if (len_cu > 0U) {
      [sv.utf16Data appendBytes:utf16_ptr length:(NSUInteger)len_cu * 2U];
      sv.receivedCu += len_cu;
    }
    return 1;
  }
}

// Text v1 is a private desktop attachment. The only borrowed buffers here
// are the arguments. Commit together with NBAX after full validation.
int32_t nb_host_window_ax_text_v1(int64_t handle, uint32_t rev, uint64_t pk,
    const uint16_t *text, int32_t n, int32_t focus, int32_t upstream, const uint8_t *marks,
    const int32_t *lines, int32_t count, const int32_t *boxes, int32_t words,
    int32_t start, int32_t removed, int32_t inserted) {
  NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)handle;
  if (!ctx.axActive || !ctx.windowInitialized || !pk || !nb_ax_rev_is_newer(rev,ctx.axSnapshotRev) ||
      n < 0 || n > 8388608 || focus > n || count < 0 || words < 0 || words % 7) return 0;
  if (ctx.axTextRev != rev) {
    ctx.axTextStage = [NSMutableDictionary dictionary];
    ctx.axTextRev = rev;
  }
  NbAxText *doc = [NbAxText new];
  doc.focus = focus;
  doc.upstream = upstream != 0;
  if (focus >= 0) {
    if (n && (removed || inserted) && !nb_host_window_ax_stage_value_chunk(handle,rev,pk,0,text,n,n)) return 0;
    doc.marks = [NSData dataWithBytes:marks length:n+1];
    doc.boxes = [NSData dataWithBytes:boxes length:words*sizeof(int32_t)];
    NSMutableData *table = [NSMutableData dataWithBytes:lines length:count*sizeof(int32_t)];
    if (!count) {
      for (int32_t i=0; i<n; ++i)
        if (marks[i] & NB_PARAGRAPH) [table appendBytes:&i length:sizeof(i)];
    }
    if ((!n && !count) || (n && text[n-1]=='\n' && (!count || lines[count-1]!=n)))
      [table appendBytes:&n length:sizeof(n)];
    doc.lines = table;
    NbAxElement *old = ctx.axElementsById[@(pk)];
    NbEdits log = {0};
    if (old.doc) log = old.doc.history;
    if (removed || inserted) nb_text_edit(&log,(NbSplice){start,removed,inserted});
    doc.history = log;
  }
  ctx.axTextStage[@(pk)] = doc;
  return 1;
}

// Decode UTF-16LE bytes with strict lone-surrogate -> U+FFFD replacement (bijective with MoonBit).
static NSString *nb_ax_decode_utf16_sanitized(const uint8_t *raw_bytes, uint32_t cu_len) {
  if (cu_len == 0U || raw_bytes == NULL) {
    return @"";
  }
  BOOL needsSanitize = NO;
  for (uint32_t i = 0U; i < cu_len; i++) {
    uint16_t u0 = (uint16_t)raw_bytes[i * 2U] | ((uint16_t)raw_bytes[i * 2U + 1U] << 8);
    if (u0 >= 0xD800U && u0 <= 0xDBFFU) {
      if (i + 1U < cu_len) {
        uint16_t u1 =
            (uint16_t)raw_bytes[(i + 1U) * 2U] | ((uint16_t)raw_bytes[(i + 1U) * 2U + 1U] << 8);
        if (u1 >= 0xDC00U && u1 <= 0xDFFFU) {
          i += 1U;
          continue;
        }
      }
      needsSanitize = YES;
      break;
    } else if (u0 >= 0xDC00U && u0 <= 0xDFFFU) {
      needsSanitize = YES;
      break;
    }
  }
  if (!needsSanitize) {
    NSString *s = [[NSString alloc] initWithBytes:raw_bytes
                                           length:(NSUInteger)cu_len * 2U
                                         encoding:NSUTF16LittleEndianStringEncoding];
    return (s != nil) ? s : @"";
  }
  NSMutableData *clean = [NSMutableData dataWithLength:(NSUInteger)cu_len * 2U];
  uint16_t *dst = (uint16_t *)clean.mutableBytes;
  for (uint32_t i = 0U; i < cu_len; i++) {
    uint16_t u0 = (uint16_t)raw_bytes[i * 2U] | ((uint16_t)raw_bytes[i * 2U + 1U] << 8);
    if (u0 >= 0xD800U && u0 <= 0xDBFFU) {
      if (i + 1U < cu_len) {
        uint16_t u1 =
            (uint16_t)raw_bytes[(i + 1U) * 2U] | ((uint16_t)raw_bytes[(i + 1U) * 2U + 1U] << 8);
        if (u1 >= 0xDC00U && u1 <= 0xDFFFU) {
          dst[i] = u0;
          dst[i + 1U] = u1;
          i += 1U;
          continue;
        }
      }
      dst[i] = 0xFFFDU;
    } else if (u0 >= 0xDC00U && u0 <= 0xDFFFU) {
      dst[i] = 0xFFFDU;
    } else {
      dst[i] = u0;
    }
  }
  NSString *s = [[NSString alloc] initWithBytes:dst
                                         length:(NSUInteger)cu_len * 2U
                                       encoding:NSUTF16LittleEndianStringEncoding];
  return (s != nil) ? s : @"";
}

static NSString *nb_ax_decode_utf16_slice(
    const uint8_t *pool_base, uint32_t byte_off, uint32_t cu_len) {
  if (cu_len == 0U) {
    return @"";
  }
  return nb_ax_decode_utf16_sanitized(pool_base + byte_off, cu_len);
}

int32_t nb_host_window_publish_ax_snapshot(
    int64_t window_handle, const uint8_t *bytes, int32_t byte_len) {
  if (window_handle == 0 || bytes == NULL ||
      byte_len < (int32_t)NB_AX_HEADER_BYTES ||
      byte_len > (int32_t)NB_AX_MAX_TOTAL_BYTES) {
    return 0;
  }
  @autoreleasepool {
    NbWindowContext *ctx = (__bridge NbWindowContext *)(void *)(uintptr_t)window_handle;
    if (ctx == nil || !ctx.windowInitialized) {
      return 0;
    }

    NbAxHeader hdr;
    memcpy(&hdr, bytes, sizeof(NbAxHeader));
    if (hdr.magic != NB_AX_MAGIC ||
        !nb_ax_valid_version(hdr.version) ||
        hdr.hdr_bytes != NB_AX_HEADER_BYTES ||
        hdr.node_count > NB_AX_MAX_NODES) {
      return 0;
    }
    uint64_t expected_pool_off =
        (uint64_t)NB_AX_HEADER_BYTES + (uint64_t)hdr.node_count * (uint64_t)NB_AX_RECORD_BYTES;
    if (!nb_ax_extensions(bytes, (uint32_t)byte_len, hdr)) {
      return 0;
    }
    if ((uint64_t)hdr.total_bytes != (uint64_t)(uint32_t)byte_len ||
        hdr.total_bytes < hdr.str_pool_off) {
      return 0;
    }
    uint32_t pool_bytes = hdr.total_bytes - hdr.str_pool_off;
    if (pool_bytes > NB_AX_STR_POOL_MAX_BYTES || (pool_bytes & 1U) != 0U) {
      return 0;
    }
    if (hdr.focused_idx < -1 || hdr.focused_idx >= (int32_t)hdr.node_count) {
      return 0;
    }
    uint32_t rev = hdr.rev_flags & NB_AX_REV_MASK;
    NSDictionary *docs = ctx.axTextRev == rev ? ctx.axTextStage : nil;
    if (!nb_ax_rev_is_newer(rev, ctx.axSnapshotRev)) {
      return 0; // Stale or duplicate revision rejected before mutation!
    }

    const uint8_t *rec_base = bytes + NB_AX_HEADER_BYTES;
    const uint8_t *ext = bytes + expected_pool_off;
    NSMutableData *stateData = [NSMutableData dataWithLength:sizeof(NbAxState) * hdr.node_count];
    NbAxState *states = stateData.mutableBytes;
    const uint8_t *pool_base = bytes + hdr.str_pool_off;
    NSDictionary<NSNumber *, NSString *> *oldValues =
        (ctx.axCommittedValues != nil) ? ctx.axCommittedValues : @{};
    NSMutableSet<NSNumber *> *seenIds = [NSMutableSet setWithCapacity:hdr.node_count];
    NSMutableDictionary<NSNumber *, NSString *> *nextValues = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *decodedLabels = [NSMutableArray arrayWithCapacity:hdr.node_count];
    int32_t focusedFlagCount = 0;
    int32_t focusedFlagIdx = -1;
    NSMutableArray *statuses = [NSMutableArray array];

    // Pass 1: strict full-packet validation before mutating ANY live window AX state.
    for (uint32_t i = 0U; i < hdr.node_count; i++) {
      NbAxNodeRecord rec;
      memcpy(&rec, rec_base + (size_t)i * sizeof(NbAxNodeRecord), sizeof(NbAxNodeRecord));
      if (rec.packed_id == 0ULL) {
        return 0;
      }
      NSNumber *pkNum = @(rec.packed_id);
      if ([seenIds containsObject:pkNum]) {
        return 0; // Duplicate packed_id
      }
      [seenIds addObject:pkNum];

      if (rec.parent_idx < -1 || rec.parent_idx >= (int32_t)i) {
        return 0; // Violates strict parent_idx < own_idx DAG order
      }
      if (!nb_ax_read_state(rec_base, &ext, rec, &states[i]) || !nb_ax_valid_role_flags(hdr.version, rec.role, rec.flags)) {
        return 0;
      }
      uint32_t relRole = 0U;
      uint32_t relFlags = 0U;
      if (rec.row_index >= 0 && (uint32_t)rec.row_index < i) {
        NbAxNodeRecord target;
        memcpy(&target, rec_base + (size_t)rec.row_index * sizeof(NbAxNodeRecord),
               sizeof(NbAxNodeRecord));
        relRole = target.role;
        relFlags = target.flags;
      }
      if (!nb_ax_valid_relation(rec.role, rec.row_index, i, relRole, relFlags) ||
          !nb_ax_valid_steps(rec.role, rec.row_count)) {
        return 0;
      }
      if (!isfinite(rec.x) || !isfinite(rec.y) || !isfinite(rec.w) || !isfinite(rec.h) ||
          rec.w < 0.0f || rec.h < 0.0f) {
        return 0;
      }
      if ((rec.flags & NB_AX_NODE_FLAG_FOCUSED) != 0U) {
        focusedFlagCount += 1;
        focusedFlagIdx = (int32_t)i;
      }
      if (rec.label_cu > NB_AX_MAX_LABEL_CU || (rec.label_off & 1U) != 0U ||
          (uint64_t)rec.label_off + (uint64_t)rec.label_cu * 2ULL > (uint64_t)pool_bytes) {
        return 0;
      }

      uint32_t vmode = (rec.flags >> 4) & 3U;
      NbAxText *doc = docs[pkNum];
      if (doc && (doc.focus < 0 ? rec.value_total_cu != 0 : doc.marks.length != rec.value_total_cu+1ULL)) return 0;
      if (vmode == NB_AX_VALUE_MODE_EMPTY) {
        if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu != 0U) {
          return 0;
        }
      } else if (vmode == NB_AX_VALUE_MODE_INLINE) {
        if ((rec.value_off & 1U) != 0U ||
            rec.value_cu != rec.value_total_cu ||
            (uint64_t)rec.value_cu * 2ULL > (uint64_t)NB_AX_MAX_INLINE_VALUE_BYTES ||
            (uint64_t)rec.value_off + (uint64_t)rec.value_cu * 2ULL > (uint64_t)pool_bytes) {
          return 0;
        }
        nextValues[pkNum] = nb_ax_decode_utf16_slice(pool_base, rec.value_off, rec.value_cu);
      } else if (vmode == NB_AX_VALUE_MODE_UNCHANGED) {
        if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu == 0U) {
          return 0;
        }
        NSString *existing = oldValues[pkNum];
        if (existing == nil || existing.length != (NSUInteger)rec.value_total_cu) {
          return 0; // Unchanged references missing or mismatched host baseline!
        }
        nextValues[pkNum] = existing;
      } else {
        // NB_AX_VALUE_MODE_EXTERNAL
        if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu == 0U) {
          return 0;
        }
        if (ctx.axStagedRev != rev || ctx.axStagedValues == nil) {
          return 0;
        }
        NbAxStagedValue *sv = (NbAxStagedValue *)ctx.axStagedValues[pkNum];
        if (sv == nil || sv.totalCu != rec.value_total_cu || sv.receivedCu != sv.totalCu) {
          return 0;
        }
        NSString *extStr = nb_ax_decode_utf16_sanitized(
            (const uint8_t *)sv.utf16Data.bytes, sv.totalCu);
        nextValues[pkNum] = extStr;
      }

      if (rec.sel_start < 0 || rec.sel_len < 0 ||
          (uint64_t)rec.sel_start + (uint64_t)rec.sel_len > (uint64_t)rec.value_total_cu) {
        return 0;
      }
      [decodedLabels addObject:nb_ax_decode_utf16_slice(pool_base, rec.label_off, rec.label_cu)];
    }

    // Strict focused_idx <-> NB_AX_NODE_FLAG_FOCUSED parity check.
    if (hdr.focused_idx == -1) {
      if (focusedFlagCount != 0) {
        return 0;
      }
    } else if (focusedFlagCount != 1 || focusedFlagIdx != hdr.focused_idx) {
      return 0;
    }

    // Pass 2: snapshot previous semantic fields & relationships BEFORE mutating surviving wrappers.
    NSMutableDictionary<NSNumber *, id> *oldEls =
        (ctx.axElementsById != nil) ? ctx.axElementsById : [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSArray<NSNumber *> *> *oldChildOrder =
        [NSMutableDictionary dictionaryWithCapacity:oldEls.count];
    NSMutableDictionary<NSNumber *, NSNumber *> *oldParentPkMap =
        [NSMutableDictionary dictionaryWithCapacity:oldEls.count];
    NSMutableArray<NSNumber *> *oldRootOrder = [NSMutableArray array];
    if (ctx.axRootElements != nil) {
      for (NbAxElement *rel in ctx.axRootElements) {
        [oldRootOrder addObject:@(rel.packedId)];
      }
    }
    uint64_t prevFocusedPk = 0ULL;
    NSMutableDictionary<NSNumber *, NSArray *> *oldReportedIds =
        [NSMutableDictionary dictionary];
    for (NSNumber *k in oldEls) {
      NbAxElement *el = (NbAxElement *)oldEls[k];
      if (!el.invalidated && (el.axFlags & NB_AX_NODE_FLAG_FOCUSED) != 0U) {
        prevFocusedPk = [el nbFocusTarget].packedId;
      }
      if (!el.invalidated && nb_ax_role_reports_items(el.axRole)) {
        oldReportedIds[k] = [el nbReportedItemIds];
      }
      if ([el.axParent isKindOfClass:[NbAxElement class]]) {
        oldParentPkMap[k] = @(((NbAxElement *)el.axParent).packedId);
      } else {
        oldParentPkMap[k] = @(0ULL);
      }
      NSMutableArray<NSNumber *> *cPks = [NSMutableArray arrayWithCapacity:el.axChildren.count];
      for (NbAxElement *ch in el.axChildren) {
        [cPks addObject:@(ch.packedId)];
      }
      oldChildOrder[k] = cPks;
    }

    NSMutableDictionary<NSNumber *, id> *newEls =
        [NSMutableDictionary dictionaryWithCapacity:hdr.node_count];
    NSMutableArray<NbAxElement *> *flatEls = [NSMutableArray arrayWithCapacity:hdr.node_count];
    NSMutableArray<NSMutableArray<NbAxElement *> *> *childLists =
        [NSMutableArray arrayWithCapacity:hdr.node_count];
    NSMutableArray<NbAxElement *> *roots = [NSMutableArray array];
    NSMutableArray<NSNumber *> *newRootOrder = [NSMutableArray array];

    NSMutableArray<NbAxElement *> *titleChangedEls = [NSMutableArray array];
    NSMutableArray<NbAxElement *> *valueChangedEls = [NSMutableArray array];
    NSMutableArray<NbAxElement *> *selectionChangedEls = [NSMutableArray array];
    NSMutableArray<NbAxElement *> *expandedChangedEls = [NSMutableArray array];
    NSMutableArray<NbAxElement *> *disclosedChangedEls = [NSMutableArray array];
    NSMutableArray<NbAxElement *> *selectedChildrenChangedEls = [NSMutableArray array];
    NSMutableArray<NbAxElement *> *invalidChangedEls = [NSMutableArray array];
    BOOL structureChanged = (oldEls.count != hdr.node_count);

    for (uint32_t i = 0U; i < hdr.node_count; i++) {
      NbAxNodeRecord rec;
      memcpy(&rec, rec_base + (size_t)i * sizeof(NbAxNodeRecord), sizeof(NbAxNodeRecord));
      NSNumber *pkNum = @(rec.packed_id);
      NbAxElement *el = (NbAxElement *)oldEls[pkNum];
      NbAxText *doc = docs[pkNum];
      BOOL isNew = (el == nil || el.invalidated);
      if (isNew) {
        el = [[NbAxElement alloc] init];
        ctx.axWrapperGen += 1U;
        el.generation = ctx.axWrapperGen;
        el.windowId = ctx.windowId;
        el.packedId = rec.packed_id;
        structureChanged = YES;
      } else {
        NSString *oldLbl = (el.axLabel != nil) ? el.axLabel : @"";
        NSString *newLbl = decodedLabels[i];
        if (![oldLbl isEqualToString:newLbl]) {
          [titleChangedEls addObject:el];
        }
        if (el.axRole != rec.role) {
          structureChanged = YES;
        }
        if (doc.focus >= 0 && (el.selStart != rec.sel_start || el.selLen != rec.sel_len ||
            el.doc.focus != doc.focus || el.doc.upstream != doc.upstream)) {
          [selectionChangedEls addObject:el];
        }
        NSString *oldV = oldValues[pkNum];
        NSString *newV = nextValues[pkNum];
        uint32_t flipped = el.axFlags ^ rec.flags;
        BOOL checkedChanged =
            ((flipped & NB_AX_NODE_FLAG_CHECKED) != 0U && nb_ax_role_is_checkable(rec.role)) ||
            ((flipped & NB_AX_NODE_FLAG_SELECTED) != 0U && rec.role == NB_AX_ROLE_TAB);
        BOOL rowChanged = el.rowIndex != rec.row_index;
        NbAxState previous = el.state;
        BOOL stateChanged = memcmp(&previous, &states[i], sizeof(previous)) != 0 ||
            (flipped & (NB_AX_NODE_CURRENT | NB_AX_NODE_MIXED)) ||
            ((rec.role == NB_AX_ROLE_MENU_CHECK || rec.role == NB_AX_ROLE_MENU_RADIO) && (flipped & NB_AX_NODE_FLAG_CHECKED));
        BOOL numberChanged =
            rowChanged && (nb_ax_role_is_range(rec.role) || rec.role == NB_AX_ROLE_HEADING);
        // A progress bar changes role when its position becomes known or unknown, and a tree its
        // shape with a row's level or whether the row can expand.
        if ((rec.role == NB_AX_ROLE_PROGRESS_BAR && (el.rowIndex < 0) != (rec.row_index < 0)) ||
            (rec.role == NB_AX_ROLE_TREE_ITEM &&
             (rowChanged || (flipped & NB_AX_NODE_FLAG_EXPANDABLE) != 0U))) {
          structureChanged = YES;
        }
        if (stateChanged || checkedChanged || numberChanged || (oldV == nil && newV != nil) || (oldV != nil && newV == nil) ||
            (oldV != nil && newV != nil && ![oldV isEqualToString:newV])) {
          [valueChangedEls addObject:el];
        }
        if ((flipped & NB_AX_NODE_FLAG_EXPANDED) != 0U) {
          if (nb_ax_role_has_expanded(rec.role)) {
            [expandedChangedEls addObject:el];
          } else if (rec.role == NB_AX_ROLE_TREE_ITEM) {
            [disclosedChangedEls addObject:el];
          }
        }
        if ((flipped & NB_AX_NODE_FLAG_INVALID) != 0U) {
          [invalidChangedEls addObject:el];
        }
      }

      el.doc = doc;
      el.winCtx = ctx;
      el.invalidated = NO;
      el.axRole = rec.role;
      el.viewRectPt = NSMakeRect((CGFloat)rec.x, (CGFloat)rec.y, (CGFloat)rec.w, (CGFloat)rec.h);
      el.axLabel = decodedLabels[i];
      el.axShortcut = states[i].key_cu ?
          nb_ax_decode_utf16_slice(pool_base,states[i].key_off,states[i].key_cu) : nil;
      el.accessibilityCustomActions = nil;
      el.accessibilityPlaceholderValue = states[i].hint_cu ?
          nb_ax_decode_utf16_slice(pool_base,states[i].hint_off,states[i].hint_cu) : nil;
      el.selStart = rec.sel_start;
      el.selLen = rec.sel_len;
      el.axFlags = rec.flags;
      if (rec.role == NB_AX_ROLE_STATUS) [statuses addObject:el];
      el.state = states[i];
      el.rowIndex = rec.row_index;
      el.rowCount = rec.row_count;
      el.valueTotalCu = rec.value_total_cu;

      newEls[pkNum] = el;
      [flatEls addObject:el];
      [childLists addObject:[NSMutableArray array]];
    }

    for (uint32_t i = 0U; i < hdr.node_count; i++) {
      NbAxNodeRecord rec;
      memcpy(&rec, rec_base + (size_t)i * sizeof(NbAxNodeRecord), sizeof(NbAxNodeRecord));
      NbAxElement *el = flatEls[i];
      uint64_t newParPk = 0ULL;
      if (rec.parent_idx < 0) {
        el.axParent = ctx.metalView;
        [roots addObject:el];
        [newRootOrder addObject:@(el.packedId)];
      } else {
        NbAxElement *par = flatEls[(NSUInteger)rec.parent_idx];
        el.axParent = par;
        newParPk = par.packedId;
        if (rec.flags & NB_AX_NODE_NAMED) {
          NSArray *actions = par.accessibilityCustomActions ?: @[];
          if (actions.count < 16 && (rec.flags & NB_AX_NODE_FLAG_PRESS) && el.axLabel.length) {
            __weak NbAxElement *weak = el;
            NSAccessibilityCustomAction *action = [[NSAccessibilityCustomAction alloc]
                initWithName:el.axLabel handler:^BOOL{
                  NbAxElement *target = weak;
                  return target.winCtx.axSnapshotRev == rev && [target accessibilityPerformPress];
                }];
            par.accessibilityCustomActions = [actions arrayByAddingObject:action];
          }
        } else {
          [childLists[(NSUInteger)rec.parent_idx] addObject:el];
        }
      }
      NSNumber *oldParNum = oldParentPkMap[@(el.packedId)];
      if (oldParNum != nil && oldParNum.unsignedLongLongValue != newParPk) {
        structureChanged = YES;
      }
    }
    if (![oldRootOrder isEqualToArray:newRootOrder]) {
      structureChanged = YES;
    }

    // Relationships: validated above to point at an earlier selected Tab or expanded ComboBox.
    NSMutableDictionary<NSNumber *, NSMutableArray<NbAxElement *> *> *relSources =
        [NSMutableDictionary dictionary];
    // A tooltip or error message appearing or leaving changes the tree and posts LayoutChanged;
    // AppKit has no notification for AXHelp itself.
    for (uint32_t i = 0U; i < hdr.node_count; i++) {
      flatEls[i].axTooltip = nil;
      flatEls[i].axErrorMessage = nil;
    }
    for (uint32_t i = 0U; i < hdr.node_count; i++) {
      NbAxElement *el = flatEls[i];
      NbAxElement *target = nil;
      if (el.axRole == NB_AX_ROLE_TOOLTIP && el.rowIndex >= 0) {
        target = flatEls[(NSUInteger)el.rowIndex];
        // Duplicate tooltips are accepted; the owner's AXHelp keeps the first in packet order.
        if (target.axTooltip == nil) {
          target.axTooltip = el;
        }
      } else if (el.axRole == NB_AX_ROLE_ERROR_MESSAGE && el.rowIndex >= 0) {
        // Validated above to name an earlier invalid control. Duplicates are accepted, and only
        // the first in packet order is linked: it alone feeds the control's AXHelp, so it alone
        // gets the back link, leaving the pair symmetric in both directions.
        NbAxElement *owner = flatEls[(NSUInteger)el.rowIndex];
        if (owner.axErrorMessage == nil) {
          owner.axErrorMessage = el;
          target = owner;
        }
      } else if (nb_ax_role_has_relation(el.axRole) && el.rowIndex >= 0) {
        target = flatEls[(NSUInteger)el.rowIndex];
        NSNumber *key = @(el.rowIndex);
        if (relSources[key] == nil) {
          relSources[key] = [NSMutableArray array];
        }
        [relSources[key] addObject:el];
      }
      if (el.axRelTarget != target) {
        structureChanged = YES;
      }
      el.axRelTarget = target;
    }
    for (uint32_t i = 0U; i < hdr.node_count; i++) {
      NSArray<NbAxElement *> *sources = relSources[@(i)];
      flatEls[i].axRelSources = (sources != nil) ? [sources copy] : @[];
    }

    for (uint32_t i = 0U; i < hdr.node_count; i++) {
      NbAxElement *el = flatEls[i];
      el.axChildren = [childLists[i] copy];
      NSArray<NSNumber *> *prevC = oldChildOrder[@(el.packedId)];
      if (prevC != nil) {
        if (prevC.count != el.axChildren.count) {
          structureChanged = YES;
        } else {
          for (NSUInteger ci = 0U; ci < prevC.count; ci++) {
            if (prevC[ci].unsignedLongLongValue != el.axChildren[ci].packedId) {
              structureChanged = YES;
              break;
            }
          }
        }
      }
    }

    // Containers notify when the items they report change, however that happened: a state flip,
    // an item replaced under a new id, or a removed active option. A new TabList or Tree is
    // covered by LayoutChanged like other new elements; a new ListBox is a popup opening, so it
    // announces its current item.
    for (NbAxElement *el in flatEls) {
      if (!nb_ax_role_reports_items(el.axRole)) {
        continue;
      }
      NSArray *before = oldReportedIds[@(el.packedId)];
      if (before == nil) {
        if (el.axRole != NB_AX_ROLE_LIST_BOX) {
          continue;
        }
        before = @[];
      }
      if ([before isEqualToArray:[el nbReportedItemIds]]) {
        continue;
      }
      if (el.axRole == NB_AX_ROLE_TAB_LIST) {
        nb_ax_add_unique(valueChangedEls, el);
      } else {
        [selectedChildrenChangedEls addObject:el];
      }
    }

    // Invalidate evicted wrappers so stale AppKit references immediately turn inert.
    for (NSNumber *k in oldEls) {
      if (newEls[k] == nil) {
        NbAxElement *deadEl = (NbAxElement *)oldEls[k];
        deadEl.invalidated = YES;
        deadEl.axParent = nil;
        deadEl.axChildren = @[];
        deadEl.axRelTarget = nil;
        deadEl.axRelSources = @[];
        deadEl.axTooltip = nil;
        deadEl.axErrorMessage = nil;
        structureChanged = YES;
      }
    }

    // Atomic commit of {tree, immutable committed_values}. Only clear staging when it belongs to
    // this or an older revision; preserve staged chunks already queued for a newer revision.
    ctx.axElementsById = newEls;
    ctx.axRootElements = [roots copy];
    ctx.axCommittedValues = [nextValues copy]; // immutable NSDictionary!
    ctx.axFocusedIndex = hdr.focused_idx;
    ctx.axSnapshotRev = rev;
    if (docs) { ctx.axTextStage = nil; ctx.axTextRev = 0; }
    if (ctx.axStagedRev != 0U && !nb_ax_rev_is_newer(ctx.axStagedRev, rev)) {
      ctx.axStagedRev = 0U;
      if (ctx.axStagedValues != nil) {
        [ctx.axStagedValues removeAllObjects];
      }
      ctx.axStagedTotalBytes = 0ULL;
    }

    // Coalesced / liveResize-deferred notifications posted strictly AFTER atomic commit.
    NbAxElement *focusHolder =
        (hdr.focused_idx >= 0) ? flatEls[(NSUInteger)hdr.focused_idx] : nil;
    if ([focusHolder nbFocusTarget].packedId != prevFocusedPk) {
      nb_ax_post_or_defer_notification(
          ctx, ctx.metalView, NSAccessibilityFocusedUIElementChangedNotification);
    }
    for (NbAxElement *el in titleChangedEls) {
      nb_ax_post_or_defer_notification(ctx, el, NSAccessibilityTitleChangedNotification);
    }
    for (NbAxElement *el in valueChangedEls) {
      nb_ax_post_or_defer_notification(ctx, el, NSAccessibilityValueChangedNotification);
    }
    for (NbAxElement *el in selectionChangedEls) {
      nb_ax_post_or_defer_notification(ctx, el, NSAccessibilitySelectedTextChangedNotification);
    }
    for (NbAxElement *el in expandedChangedEls) {
      // AppKit has no public name; HIServices AXWebConstants.h defines it for custom engines.
      nb_ax_post_or_defer_notification(
          ctx, el, (__bridge NSAccessibilityNotificationName)kAXExpandedChangedNotification);
    }
    for (NbAxElement *el in disclosedChangedEls) {
      nb_ax_post_or_defer_notification(
          ctx, el, (el.axFlags & NB_AX_NODE_FLAG_EXPANDED) != 0U
                       ? NSAccessibilityRowExpandedNotification
                       : NSAccessibilityRowCollapsedNotification);
    }
    for (NbAxElement *el in selectedChildrenChangedEls) {
      nb_ax_post_or_defer_notification(
          ctx, el, (el.axRole == NB_AX_ROLE_TREE || el.axRole == NB_AX_ROLE_GRID)
                       ? NSAccessibilitySelectedRowsChangedNotification
                       : NSAccessibilitySelectedChildrenChangedNotification);
    }
    for (NbAxElement *el in invalidChangedEls) {
      // AppKit has no public name either; HIServices AXWebConstants.h defines it for custom engines.
      nb_ax_post_or_defer_notification(
          ctx, el, (__bridge NSAccessibilityNotificationName)kAXInvalidStatusChangedNotification);
    }
    ctx.axStatuses = statuses;
    nb_ax_announce_current_status(ctx);
    if (structureChanged) {
      nb_ax_post_or_defer_notification(
          ctx, ctx.metalView, NSAccessibilityLayoutChangedNotification);
    }
    return 1;
  }
}

int32_t nb_host_take_ax_action(
    int64_t app_handle,
    uint64_t action_handle,
    uint32_t *out_meta3,
    uint64_t *out_packed_id,
    uint8_t *out_utf8_buf,
    int32_t utf8_cap,
    int32_t *out_utf8_bytes) {
  if (app_handle == 0 || action_handle == 0ULL || out_meta3 == NULL ||
      out_packed_id == NULL || out_utf8_bytes == NULL) {
    return NB_POLL_ERROR;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbAxActionRecord *rec = (NbAxActionRecord *)app.axActions[@(action_handle)];
    if (rec == nil) {
      *out_utf8_bytes = 0;
      return 0;
    }
    NSData *utf8Data = (rec.valueText != nil && rec.valueText.length > 0U)
                           ? [rec.valueText dataUsingEncoding:NSUTF8StringEncoding]
                           : [NSData data];
    if (utf8Data.length > (NSUInteger)INT32_MAX) {
      return NB_POLL_ERROR;
    }
    *out_utf8_bytes = (int32_t)utf8Data.length;
    if ((int32_t)utf8Data.length > utf8_cap) {
      // Non-destructive on buffer-too-small so MoonBit can grow buffer and retry!
      return NB_POLL_BUFFER_TOO_SMALL;
    }
    out_meta3[0] = rec.kind;
    out_meta3[1] = rec.windowId;
    out_meta3[2] = rec.axRev;
    *out_packed_id = rec.packedId;
    if (utf8Data.length > 0U && out_utf8_buf != NULL) {
      memcpy(out_utf8_buf, utf8Data.bytes, utf8Data.length);
    }
    [app.axActions removeObjectForKey:@(action_handle)];
    return 1;
  }
}
