#import "TouchBarBridge.h"
#import <objc/message.h>
#import <dlfcn.h>

static void *DFR(void) {
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
                        RTLD_LAZY | RTLD_LOCAL);
    });
    return handle;
}

static void Presence(NSString *identifier, BOOL visible) {
    void *handle = DFR();
    void (*fn)(NSString *, BOOL) = handle ? dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier") : NULL;
    if (fn) fn(identifier, visible);
}

BOOL MPTBInstallControlStripItem(NSTouchBarItem *item) {
    SEL selector = NSSelectorFromString(@"addSystemTrayItem:");
    if (![NSTouchBarItem respondsToSelector:selector]) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(NSTouchBarItem.class, selector, item);
    Presence(item.identifier, YES);
    return YES;
}

void MPTBRemoveControlStripItem(NSTouchBarItem *item) {
    Presence(item.identifier, NO);
    SEL selector = NSSelectorFromString(@"removeSystemTrayItem:");
    if ([NSTouchBarItem respondsToSelector:selector])
        ((void (*)(id, SEL, id))objc_msgSend)(NSTouchBarItem.class, selector, item);
}

BOOL MPTBPresent(NSTouchBar *bar, NSString *identifier) {
    SEL selector = NSSelectorFromString(@"presentSystemModalTouchBar:systemTrayItemIdentifier:");
    if (![NSTouchBar respondsToSelector:selector]) return NO;
    // Keep the system Control Strip and its close button available.
    ((void (*)(id, SEL, id, id))objc_msgSend)(NSTouchBar.class, selector, bar, identifier);
    return YES;
}

void MPTBDismiss(NSTouchBar *bar) {
    SEL selector = NSSelectorFromString(@"dismissSystemModalTouchBar:");
    if ([NSTouchBar respondsToSelector:selector])
        ((void (*)(id, SEL, id))objc_msgSend)(NSTouchBar.class, selector, bar);
}

BOOL MPTBHasHardware(void) {
    void *handle = DFR();
    void *(*mainDisplay)(void) = handle ? dlsym(handle, "DFRTouchBarGetMain") : NULL;
    return mainDisplay && mainDisplay() != NULL;
}
