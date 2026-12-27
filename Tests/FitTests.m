#import "TestSupport.h"
#import "CreeveyController.h"

static NSButton *Checkbox(NSView *pane, NSString *key) {
	for (NSView *view in pane.subviews) {
		if (![view isKindOfClass:NSButton.class]) continue;
		NSString *path = [view infoForBinding:NSValueBinding][NSObservedKeyPathKey];
		if ([path isEqual:[@"values." stringByAppendingString:key]]) return (NSButton *)view;
	}
	NSCAssert(NO, @"Missing preference for %@", key);
	return nil;
}

static void Reopen(SlideshowWindow *window, DYImageView *view) {
	[window endSlideshow];
	[window startSlideshowAtIndex:8];
	WaitFor(^BOOL{ return view.image != nil; }, @"reopened photo");
}

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	// Exercise the compiled checkbox and its bindings in the test executable's
	// own preferences domain, separate from both Release and preview apps.
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	for (NSString *key in @[@"slideshowResetZoomOnOpen", @"slideshowActualSize", @"slideshowScaleUp"])
		[defaults removeObjectForKey:key];
	CreeveyController *owner = [[CreeveyController alloc] init];
	[owner applicationWillFinishLaunching:[NSNotification notificationWithName:NSApplicationWillFinishLaunchingNotification object:NSApp]];
	owner.slidesWindow = window;
	NSBundle *app = [NSBundle bundleWithPath:@"build/DerivedData/Build/Products/Release/Phoenix Slides.app"];
	NSArray *objects;
	NSCAssert([app loadNibNamed:@"PrefsWin" owner:owner topLevelObjects:&objects], @"Load slideshow settings");
	NSTabView *tabs = [owner.prefsWin.contentView.subviews firstObject];
	[tabs selectTabViewItemWithIdentifier:@"slideshow"];
	NSView *pane = tabs.selectedTabViewItem.view;
	NSButton *reset = Checkbox(pane, @"slideshowResetZoomOnOpen");
	NSButton *scale = Checkbox(pane, @"slideshowScaleUp");
	NSButton *actual = Checkbox(pane, @"slideshowActualSize");
	if (NSProcessInfo.processInfo.arguments.count > 1) {
		NSCAssert(actual.state || scale.state, @"Read existing sizing preferences");
		NSCAssert(!reset.state && scale.enabled && actual.enabled, @"Preserve existing sizing choices on upgrade");
		Reopen(window, view);
		NSCAssert(view.showActualSize == actual.state && view.scalesUp == scale.state, @"Apply existing preferences");
		return;
	}
	NSCAssert(reset.state && !scale.enabled && !actual.enabled, @"Default to fit and disable competing options");
	NSCAssert(!view.zoomMode && !view.showActualSize && !view.scalesUp, @"Initial zoom");
	Key(window, '=');
	view.scalesUp = YES;
	view.showActualSize = YES;
	NSCAssert(view.zoomMode, @"Start at actual pixels before reopening");
	Reopen(window, view);
	NSCAssert(!view.zoomMode && !view.showActualSize && !view.scalesUp, @"Reopen at fit");
	Key(window, '+');
	Key(window, '*');
	NSCAssert(!view.zoomMode && !view.dragMode, @"Reset current photo");
	[reset performClick:nil];
	NSCAssert(!reset.state && scale.enabled && actual.enabled, @"Opt out restores sizing controls");
	[actual performClick:nil];
	[scale performClick:nil];
	[owner.slideshowApplyBtn performClick:nil];
	NSCAssert(view.showActualSize && view.scalesUp, @"Apply Settings updates the active slideshow");
	Reopen(window, view);
	NSCAssert(view.showActualSize && view.scalesUp, @"Use selected sizing preferences");
	Key(window, '=');
	Reopen(window, view);
	NSCAssert(view.zoomMode, @"Remember this photo's zoom while reset is off");
	[reset performClick:nil];
	Reopen(window, view);
	NSCAssert(!view.zoomMode && !view.showActualSize && !view.scalesUp, @"Re-enable reset despite saved choices");
	[reset performClick:nil];
	NSCAssert(scale.state && actual.state, @"Remember the previous choices");
	[scale performClick:nil];
	[actual performClick:nil];
	[reset performClick:nil];
}
