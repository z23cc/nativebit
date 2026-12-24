// One association per process. The grant goes through the same ledger as clicks.
static __weak NbWindowContext *nbLocked;
static uint32_t nbGeneration;
static CGPoint nbSavedPoint;
static id nbSpaceWatch;

static void nb_unlock(NbWindowContext *ctx, BOOL lost) {
  if (!ctx || nbLocked != ctx) return;
  nbLocked = nil;
  [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:nbSpaceWatch];
  nbSpaceWatch = nil;
  CGWarpMouseCursorPosition(nbSavedPoint);
  CGAssociateMouseAndMouseCursorPosition(true);
  [NSCursor unhide];
  if (lost) nb_event_append_pointer(ctx.app, ctx.windowId, nb_host_now_ns(), nbGeneration,
                                    3, 0, 0x8000, 0, 0);
}

static BOOL nb_lock(NbWindowContext *ctx, uint32_t gen, BOOL take) {
  if (!take) {
    if (nbGeneration == gen) nb_unlock(ctx, NO);
    return YES;
  }
  if (!gen || nbLocked || !ctx.nsWindow.isKeyWindow || !NSApp.active) return NO;
  CGEventRef current = CGEventCreate(NULL);
  if (!current) return NO;
  nbSavedPoint = CGEventGetLocation(current);
  CFRelease(current);
  if (CGAssociateMouseAndMouseCursorPosition(false) != kCGErrorSuccess) return NO;
  nbLocked = ctx;
  nbGeneration = gen;
  [NSCursor hide];
  nbSpaceWatch = [NSWorkspace.sharedWorkspace.notificationCenter
      addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification object:nil
      queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *_){
        (void)_;
        if (nbGeneration == gen) nb_unlock(ctx, YES);
      }];
  nb_event_append_pointer(ctx.app, ctx.windowId, nb_host_now_ns(), gen, 0, 0, 0x8000, 0, 0);
  return YES;
}
