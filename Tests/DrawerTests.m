#import "TestSupport.h"
#import "DYSlideshowOverlays.h"

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	DYSlideshowOverlays *overlays = [window valueForKey:@"overlays"];
	NSView *right = [overlays valueForKey:@"rightEdge"];
	NSCAssert(NSWidth(right.frame) == 20 && NSMaxX(right.frame) == NSWidth(window.contentView.bounds), @"Right trigger");
	NSPoint edge = NSMakePoint(639, 200);
	[overlays mouseEntered:Mouse(window, NSEventTypeMouseMoved, edge)];
	NSCAssert(overlays.panelOpen, @"Right-edge crossing opens the drawer");
	NSTextView *metadata = [overlays valueForKeyPath:@"drawer.metadata"];
	WaitFor(^BOOL{ return [metadata.string containsString:@"1/250s"]; }, @"drawer");
	WaitFor(^BOOL{ return [window.contentView hitTest:edge] != view; }, @"drawer hit testing");
	[overlays mouseExited:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(410, 240))];
	NSCAssert(overlays.panelOpen, @"Keep drawer open beyond the 20 point trigger");
	Key(window, NSRightArrowFunctionKey);
	WaitFor(^BOOL{ return [metadata.string containsString:@"2.5s"]; }, @"drawer refresh");
	[overlays mouseExited:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(100, 200))];
	NSCAssert(!overlays.panelOpen, @"Drawer exit");
}
