#import <AppKit/AppKit.h>

static NSView *validationView(void) {
  for (NSWindow *window in NSApp.windows) {
    if ([window.title isEqualToString:@"NativeBit AX"]) return window.contentView;
  }
  return nil;
}

int32_t nb_validation_start(void) {
  return [validationView() accessibilityChildren] != nil;
}

static void collect(NSArray *children, NSMutableArray *result) {
  for (id child in children) {
    [result addObject:child];
    collect([child accessibilityChildren], result);
  }
}

static BOOL verifyField(id field, NSString *title, NSString *value, NSString *help,
                        NSArray *errors) {
  if (![[field accessibilityTitle] isEqual:title] ||
      ![[field accessibilityValue] isEqual:value] ||
      !NSEqualRanges([field accessibilitySelectedTextRange], NSMakeRange(0, value.length)) ||
      NSIsEmptyRect([field accessibilityFrame])) {
    NSLog(@"Unexpected field %@, value %@, selection %@", [field accessibilityTitle],
          [field accessibilityValue], NSStringFromRange([field accessibilitySelectedTextRange]));
    return NO;
  }
  NSString *actual = [field accessibilityHelp];
  if (help ? (![actual isEqual:help] || ![field isAccessibilitySelectorAllowed:@selector(accessibilityHelp)])
           : actual != nil) {
    NSLog(@"%@ AXHelp expected %@, got %@", title, help, actual);
    return NO;
  }
  NSArray *links = [field accessibilityLinkedUIElements];
  SEL linked = @selector(accessibilityLinkedUIElements);
  if (!errors.count) return links.count == 0 && ![field isAccessibilitySelectorAllowed:linked];
  id message = links.firstObject;
  return [field isAccessibilitySelectorAllowed:linked] &&
         links.count == 1 && [errors containsObject:message] &&
         [message isAccessibilitySelectorAllowed:linked] &&
         !NSIsEmptyRect([message accessibilityFrame]) &&
         [[message accessibilityRole] isEqual:NSAccessibilityStaticTextRole] &&
         [[message accessibilityValue] isEqual:help] &&
         [[message accessibilityLinkedUIElements] isEqualToArray:@[field]];
}

// Use only the public AppKit tree, including the button action back to Signal.
int32_t nb_validation_step(int32_t step) {
  @autoreleasepool {
    NSArray *actions = @[@"显示错误", @"清除", @"仅标记无效", @"清除"];
    NSMutableArray *nodes = [NSMutableArray array];
    collect([validationView() accessibilityChildren], nodes);
    NSMutableArray *errors = [NSMutableArray array];
    id name = nil, notes = nil, button = nil;
    for (id node in nodes) {
      NSString *role = [node accessibilityRole];
      if ([role isEqual:NSAccessibilityTextFieldRole]) name = node;
      if ([role isEqual:NSAccessibilityTextAreaRole]) notes = node;
      if ([[node accessibilityRoleDescription] isEqual:@"error message"]) [errors addObject:node];
      if (step < 4 && [role isEqual:NSAccessibilityButtonRole] &&
          [[node accessibilityTitle] isEqual:actions[step]]) button = node;
    }
    if (errors.count != (step == 1 ? 2U : 0U)) {
      NSLog(@"Unexpected error count %lu", (unsigned long)errors.count);
      return 0;
    }
    NSString *fallback = step == 3 ? @"Invalid value" : nil;
    if (!verifyField(name, @"姓名", @"小林", step == 1 ? @"请填写完整姓名" : fallback, errors) ||
        !verifyField(notes, @"备注", @"第一行\n第二行", step == 1 ? @"请补充联系方式" : fallback, errors)) {
      return 0;
    }
    if (step == 4) return 1;
    if (![button isAccessibilityEnabled] || ![button accessibilityPerformPress]) {
      NSLog(@"Could not press %@", actions[step]);
      return 0;
    }
    return 1;
  }
}
