@import Cocoa;
#import "SlideshowWindow.h"
#import "DYImageView.h"

void WaitFor(BOOL (^ready)(void), NSString *description);
NSEvent *Mouse(NSWindow *window, NSEventType type, NSPoint location);
void Key(NSWindow *window, unichar key);

// Each test executable supplies its own case. The slideshow starts on file 8.
void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files);
