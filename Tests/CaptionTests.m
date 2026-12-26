#import "TestSupport.h"

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	NSView *caption = [window valueForKey:@"caption"];
	NSTextField *name = [caption valueForKey:@"name"];
	NSTextField *position = [caption valueForKey:@"position"];
	NSCAssert(!caption.hidden && [name.stringValue isEqual:files[8].lastPathComponent], @"Caption starts on current image");
	NSCAssert([position.stringValue isEqual:@"9 / 20"], @"One-based position");
	NSCAssert(NSMaxY(caption.frame) == NSHeight(view.bounds) - 12, @"Top left placement");
	NSPoint center = [caption convertPoint:NSMakePoint(NSMidX(caption.bounds), NSMidY(caption.bounds)) toView:nil];
	NSCAssert([window.contentView hitTest:center] == view, @"Caption passes mouse clicks to the photo");
	Key(window, NSRightArrowFunctionKey);
	NSCAssert([position.stringValue isEqual:@"10 / 20"] && [name.stringValue isEqual:files[9].lastPathComponent], @"Arrow updates caption");
	[window removeImageForFile:files[9]];
	NSCAssert([position.stringValue isEqual:@"10 / 19"] && [name.stringValue isEqual:files[10].lastPathComponent], @"Removing current photo");
	Key(window, 'n');
	NSCAssert(caption.hidden, @"Hide filename");
	Key(window, 'n');
	[window setContentSize:NSMakeSize(260, 200)];
	NSCAssert(!caption.hidden && NSMaxX(caption.frame) <= NSWidth(view.bounds) - 12, @"Narrow window");
	NSCAssert(NSMaxY(caption.frame) == NSHeight(view.bounds) - 12, @"Stays at top after resize");
	Key(window, NSEndFunctionKey);
	NSCAssert([position.stringValue isEqual:@"19 / 19"], @"End of folder");
	[window removeImageForFile:window.currentFile];
	NSCAssert(caption.hidden, @"No stale filename on the blank end screen");
}
