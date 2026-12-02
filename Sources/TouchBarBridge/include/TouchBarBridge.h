#import <AppKit/AppKit.h>

// Guard the private global Touch Bar API at runtime. Public NSTouchBar still
// works in the preview window if the system API is unavailable.
BOOL MPTBInstallControlStripItem(NSTouchBarItem *item);
void MPTBRemoveControlStripItem(NSTouchBarItem *item);
BOOL MPTBPresent(NSTouchBar *bar, NSString *identifier);
void MPTBDismiss(NSTouchBar *bar);
BOOL MPTBHasHardware(void);
