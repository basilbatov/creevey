//Copyright 2005-2023 Dominic Yu. Some rights reserved.
//This work is licensed under the Creative Commons
//Attribution-NonCommercial-ShareAlike License. To view a copy of this
//license, visit http://creativecommons.org/licenses/by-nc-sa/2.0/ or send
//a letter to Creative Commons, 559 Nathan Abbott Way, Stanford,
//California 94305, USA.

#import "DYJpegtran.h"
#import "DYExiftags.h"

#import "SlideshowWindow.h"
#import "DYImageView.h"
#import "DYSlideshowOverlays.h"
#import "DYImageCache.h"
#import "DYCarbonGoodies.h"
#import "CreeveyController.h"
#import "DYRandomizableArray.h"
#import "DYFileWatcher.h"
#import "NSMutableArray+DYMovable.h"

static BOOL UsingMagicMouse(NSEvent *e) {
	return e.phase != NSEventPhaseNone || e.momentumPhase != NSEventPhaseNone;
}

@interface DYSlideshowContentView : NSView
@property (nonatomic) CGFloat notchHeight;
@property (nonatomic, readonly) NSRect imageRect;
@end
@implementation DYSlideshowContentView
- (void)drawRect:(NSRect)rect {
	// black rect under the notch spanning the width of the screen
	[NSColor.blackColor set];
	[NSBezierPath fillRect:NSIntersectionRect(self.notchRect, rect)];
}

- (NSRect)notchRect {
	NSRect r = self.bounds;
	r.origin.y = r.size.height - _notchHeight;
	r.size.height = _notchHeight;
	return r;
}

- (NSRect)imageRect {
	NSRect r = self.bounds;
	r.size.height -= _notchHeight;
	return r;
}
@end


// Keep the position visible even when a long filename has to be shortened.
@interface DYSlideCaption : NSView
- (void)showFilename:(NSString *)filename index:(NSUInteger)index count:(NSUInteger)count;
@end

@implementation DYSlideCaption {
	NSTextField *_name, *_position;
}

- (instancetype)initWithFrame:(NSRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.hidden = YES;
		self.wantsLayer = YES;
		self.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:.64].CGColor;
		self.layer.cornerRadius = 7;
		_name = [NSTextField labelWithString:@""];
		_name.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
		_name.textColor = NSColor.whiteColor;
		_name.lineBreakMode = NSLineBreakByTruncatingMiddle;
		_position = [NSTextField labelWithString:@""];
		_position.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
		_position.textColor = [NSColor colorWithWhite:1 alpha:.8];
		[self addSubview:_name];
		[self addSubview:_position];
	}
	return self;
}

- (NSView *)hitTest:(NSPoint)point { return nil; }

- (void)showFilename:(NSString *)filename index:(NSUInteger)index count:(NSUInteger)count {
	_name.stringValue = filename;
	_position.stringValue = [NSString stringWithFormat:@"%lu / %lu", index + 1, count];
	[_name sizeToFit];
	[_position sizeToFit];
	NSSize available = self.superview.bounds.size;
	CGFloat fixedWidth = NSWidth(_position.frame) + 32;
	CGFloat width = MIN(NSWidth(_name.frame), MAX(0, available.width - 24 - fixedWidth));
	self.frame = NSMakeRect(12, available.height - 42, width + fixedWidth, 30);
	_name.frame = NSMakeRect(10, 7, width, 17);
	[_position setFrameOrigin:NSMakePoint(width + 22, 8)];
	self.hidden = NO;
}
@end

@interface SlideshowWindow () <DYFileWatcherDelegate, DYImageViewDelegate>
@property (nonatomic, copy) NSComparator comparator;

- (void)jump:(NSInteger)n;
- (void)jumpTo:(NSUInteger)n;
- (void)setTimer:(NSTimeInterval)s;
- (void)runTimer;
- (void)killTimer;
- (void)updateInfoFld;
- (void)updateExifFld;

// cat methods
- (void)displayCats;
- (void)assignCat:(short int)n toggle:(BOOL)toggle;
@end

@implementation SlideshowWindow
{
	NSMutableSet * __strong *cats;
	DYImageView *imgView;
	BOOL cursorHidden;
	DYSlideshowOverlays *overlays;
	NSTextField *infoFld, *catsFld; BOOL hideInfoFld, moreExif;
	DYSlideCaption *caption;
	BOOL hideCaption;
	NSTextView *exifFld;
	
	DYImageCache *imgCache;
	
	BOOL timerPaused;
	NSTimer *autoTimer;
	
	NSMutableDictionary *rotations, *zooms, *flips;
	
	NSString *basePath;
	NSSize _oldBackingSize;
	NSUInteger currentIndex;
	NSUInteger lastIndex; // for outside access to last slide shown
	
	NSTextView *helpFld;
	NSImageView *loopImageView;
	
	BOOL loopMode, randomMode, _showPath;
	unsigned char keyIsRepeating;
	
	NSPoint loupeCenter, lastDragPoint;
	float loupeScale;
	NSString *displayedFile;

	DYRandomizableArray<NSString *> *filenames;
	NSOperationQueue *_upcomingQueue;
	DYFileWatcher *_fileWatcher;

	_Atomic BOOL _stopLoading;
	unsigned short int _sortType;
}
@synthesize autoRotate, autoadvanceTime = timerIntvl;

+ (void)initialize {
	if (self != [SlideshowWindow class]) return;
	[NSUserDefaults.standardUserDefaults registerDefaults:@{@"DYSlideshowWindowVisibleFields": @0,
															@"DYSlideshowWindowVisiblePath": @NO}];
}

#define MAX_CACHED 15
// MAX_CACHED must be bigger than the number of items you plan to have cached!
#define MAX_REPEATING_CACHED 6
// when key is held down, max to cache before skipping over
#define SLIDE_MIN_WIDTH 240
#define SLIDE_MIN_HEIGHT 160

- (instancetype)initWithContentRect:(NSRect)r styleMask:(NSWindowStyleMask)m backing:(NSBackingStoreType)b defer:(BOOL)d {
	// full screen window, force it to be NSBorderlessWindowMask
	if (self = [super initWithContentRect:r styleMask:NSWindowStyleMaskBorderless backing:b defer:d]) {
		filenames = [[DYRandomizableArray alloc] init];
		rotations = [[NSMutableDictionary alloc] init];
		flips = [[NSMutableDictionary alloc] init];
		zooms = [[NSMutableDictionary alloc] init];
		imgCache = [[DYImageCache alloc] initWithCapacity:MAX_CACHED];
		imgCache.fallbackImage = [NSImage imageNamed:@"brokendoc.tif"];
		_upcomingQueue = [[NSOperationQueue alloc] init];
		_upcomingQueue.maxConcurrentOperationCount = 2;
		_fileWatcher = [[DYFileWatcher alloc] initWithDelegate:self];
		
 		self.backgroundColor = NSColor.blackColor;
		self.opaque = NO;
		_fullscreenMode = YES; // set this to prevent autosaving the frame from the nib
		[self setMinSize:NSMakeSize(SLIDE_MIN_WIDTH, SLIDE_MIN_HEIGHT)];
		self.collectionBehavior = NSWindowCollectionBehaviorParticipatesInCycle|NSWindowCollectionBehaviorFullScreenNone|NSWindowCollectionBehaviorMoveToActiveSpace;
		// *** Unfortunately the menubar doesn't seem to show up on the second screen... Eventually we'll want to switch to use NSView's enterFullScreenMode:withOptions:
		currentIndex = NSNotFound;
   }
    return self;
}

- (void)awakeFromNib {
	self.contentView = [[DYSlideshowContentView alloc] initWithFrame:NSZeroRect];
	imgView = [[DYImageView alloc] initWithFrame:NSZeroRect];
	[self.contentView addSubview:imgView];
	imgView.frame = self.contentView.frame;
	imgView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(imgViewResized:) name:NSViewFrameDidChangeNotification object:imgView];
	imgView.delegate = self;
	self.acceptsMouseMovedEvents = YES;
	overlays = [[DYSlideshowOverlays alloc] initWithFrame:self.contentView.bounds filenames:filenames];
	__weak SlideshowWindow *weakSelf = self;
	overlays.selectIndex = ^(NSUInteger index) {
		[weakSelf jumpTo:index];
	};
	[self.contentView addSubview:overlays];
	
	infoFld = [[NSTextField alloc] initWithFrame:NSMakeRect(0,0,360,20)];
	[imgView addSubview:infoFld];
	infoFld.autoresizingMask = NSViewMaxXMargin|NSViewMaxYMargin;
	infoFld.backgroundColor = NSColor.grayColor;
	infoFld.bezeled = NO;
	infoFld.editable = NO;
	
	catsFld = [[NSTextField alloc] initWithFrame:NSMakeRect(0,imgView.bounds.size.height-20,300,20)];
	[imgView addSubview:catsFld];
	catsFld.autoresizingMask = NSViewMaxXMargin|NSViewMinYMargin;
	catsFld.backgroundColor = NSColor.grayColor;
	catsFld.bezeled = NO;
	catsFld.editable = NO; // **
	catsFld.hidden = YES;
	caption = [[DYSlideCaption alloc] initWithFrame:NSZeroRect];
	[imgView addSubview:caption];
	
	NSSize s = imgView.bounds.size;
	NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(s.width-360,0,360,s.height-20)];
	[imgView addSubview:sv];
	sv.autoresizingMask = NSViewHeightSizable | NSViewMinXMargin;
	
	exifFld = [[NSTextView alloc] initWithFrame:NSMakeRect(0,0,sv.contentSize.width,20)];
	sv.documentView = exifFld;
	exifFld.autoresizingMask = NSViewHeightSizable | NSViewWidthSizable | NSViewMinXMargin;

	sv.drawsBackground = NO;
	sv.hasVerticalScroller = YES;
	sv.verticalScroller = [[NSScroller alloc] init];
	sv.verticalScroller.controlSize = NSControlSizeSmall;
	sv.autohidesScrollers = YES;
	//[exifFld setEditable:NO];
	exifFld.drawsBackground = NO;
	exifFld.selectable = NO;
	//[exifFld setVerticallyResizable:NO];
	sv.hidden = YES;
	
	switch ([NSUserDefaults.standardUserDefaults integerForKey:@"DYSlideshowWindowVisibleFields"]) {
		case 0:
			hideInfoFld = YES;
			break;
		case 2:
			sv.hidden = NO;
			break;
		default:
			break;
	}
}

- (void)dealloc {
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)setTransparentImageBgColor:(NSColor *)aColor {
	imgView.imageBackgroundColor = aColor;
}

- (void)setFitWindowToImage:(BOOL)b {
	if (b != _fitWindowToImage) {
		_fitWindowToImage = b;
		[self resizeWindowToFit];
	}
}

- (void)setFullscreenMode:(BOOL)b {
	_fullscreenMode = b;
	if (self.isMainWindow) NSApp.presentationOptions = self.slideshowPresentationOptions;
	if (b) {
		self.styleMask = NSWindowStyleMaskBorderless;
		self.collectionBehavior = NSWindowCollectionBehaviorParticipatesInCycle|NSWindowCollectionBehaviorFullScreenNone|NSWindowCollectionBehaviorMoveToActiveSpace;
		self.hasShadow = NO; // avoid weird border from macOS 26's "liquid glass" effect
	} else {
		self.styleMask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable;
		self.collectionBehavior = NSWindowCollectionBehaviorParticipatesInCycle|NSWindowCollectionBehaviorFullScreenNone|NSWindowCollectionBehaviorMoveToActiveSpace;
		self.hasShadow = YES;
	}
	if (self.visible)
		[self configureScreen];
}

- (void)setAutoRotate:(BOOL)b {
	if (b == autoRotate) return;
	autoRotate = b;
	[rotations removeAllObjects];
	[flips removeAllObjects];
	if (currentIndex != NSNotFound) {
		[self displayImage];
	}
}

- (void)setCats:(NSMutableSet * __strong *)newCats {
    cats = newCats;
}

// must override this for borderless windows
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }

#pragma mark start/end stuff
- (void)setFilenames:(NSArray *)files basePath:(NSString *)s wantsSubfolders:(BOOL)b comparator:(NSComparator)block sortOrder:(short int)sortOrder {
	[self setFilenames:files basePath:s comparator:block sortOrder:sortOrder];
	_fileWatcher.wantsSubfolders = b;
	[_fileWatcher watchDirectory:s];
}

- (void)setFilenames:(NSArray *)files basePath:(NSString *)s comparator:(NSComparator)block sortOrder:(short int)sortOrder {
	if (currentIndex != NSNotFound)
		[self cleanUp];
	
	if (s != basePath) {
		if ([s characterAtIndex:s.length-1] != '/')
			basePath = [s stringByAppendingString:@"/"];
		else
			basePath = [s copy];
	}
	[filenames setArray:files];
	self.comparator = block;
	_sortType = abs(sortOrder);
}

// either files or dir can be empty
- (void)loadFilenames:(NSArray *)files fromPath:(NSString *)dir fullScreen:(BOOL)fullScreen wantsSubfolders:(BOOL)b comparator:(NSComparator)block sortOrder:(short int)sortOrder {
	static dispatch_queue_t _loadQueue;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		_loadQueue = dispatch_queue_create("phoenixslides.slideshow.load", NULL);
	});
	if (currentIndex != NSNotFound) [self cleanUp];
	self.fullscreenMode = fullScreen;
	[self configureScreen];
	currentIndex = NSNotFound;
	imgView.image = nil;
	self.title = NSProcessInfo.processInfo.processName;
	infoFld.hidden = NO;
	dispatch_async(dispatch_get_main_queue(), ^{
		[self makeKeyAndOrderFront:nil];
	});
	self.comparator = block;
	_sortType = abs(sortOrder);
	_stopLoading = YES;
	static _Atomic uint64_t blockTime;
	uint64_t timeStamp = blockTime = mach_absolute_time();
	dispatch_async(_loadQueue, ^{
		if (timeStamp == blockTime)
			[self loadDirectory:dir selectedFiles:files subfolders:b];
	});
}

- (NSString *)currentShortFilename {
	NSString *s = filenames[currentIndex];
	return s.length <= basePath.length ? s : [s substringFromIndex:basePath.length];
}

- (void)configureScreen // or rather, configure the window *for* the screen
{
	NSScreen *myScreen = self.visible ? self.screen : NSScreen.mainScreen;
	NSRect screenRect = myScreen.frame;
	DYSlideshowContentView *contentView = self.contentView;
	if (_fullscreenMode) {
		CGFloat notchHeight = 0;
		if (@available(macOS 12.0, *))
			if (![NSUserDefaults.standardUserDefaults boolForKey:@"pretendNotchIsntThere"])
				notchHeight = myScreen.safeAreaInsets.top;
		[self setFrame:screenRect display:NO];
		contentView.notchHeight = notchHeight;
		imgView.frame = contentView.imageRect;
	} else {
		if (!self.visible) {
			NSString *v = [NSUserDefaults.standardUserDefaults objectForKey:@"DYSlideshowWindowFrame"];
			NSRect r;
			if (v) {
				r = NSRectFromString(v);
			} else {
				// if no saved frame, put it in the top left of the screen
				r = screenRect;
				r.size.width = r.size.width/2;
				r.size.height = r.size.height/2;
				r.origin.y = screenRect.size.height;
			}
			[self setFrame:r display:NO];
		}
		contentView.notchHeight = 0;
		imgView.frame = contentView.imageRect;
	}
	overlays.topInset = contentView.notchHeight;
}

static NSSize BoundingSizeForScreen(NSScreen *screen) {
	NSSize s = screen.frame.size;
	if (@available(macOS 12.0, *))
		if (![NSUserDefaults.standardUserDefaults boolForKey:@"pretendNotchIsntThere"])
			s.height -= screen.safeAreaInsets.top;
	return s;
}

- (void)configureBacking {
	// this should only be called when the window is visible (when the backing scale factor has been updated)
	NSScreen *screen = self.screen;
	NSSize boundingSize = BoundingSizeForScreen(screen);
	NSSize backingSize = [imgView convertSizeToBacking:boundingSize];
	NSSize oldSize = imgCache.boundingSize;
	if (oldSize.width < backingSize.width || oldSize.height < backingSize.height)
		[imgCache removeAllImages];
	imgCache.boundingSize = backingSize;
	_oldBackingSize = backingSize;
}

- (void)resetScreen
{
	if ([self isVisible] && !NSEqualSizes(_oldBackingSize, [imgView convertSizeToBacking:BoundingSizeForScreen(self.screen)])) {
		[self configureScreen];
		[self configureBacking];
		[self displayImage];
	}
}

- (void)cleanUp {
	[self showSlideshowCursor];
	[overlays dismiss];
	[_fileWatcher stop];
	caption.hidden = YES;
	lastIndex = currentIndex;
	if (currentIndex != NSNotFound) {
		currentIndex = NSNotFound;
	}
	_stopLoading = YES;
	_isLoupeZoomActive = NO;
	displayedFile = nil;
	[self killTimer];
	[imgCache abortCaching];
	[_upcomingQueue cancelAllOperations];
	[self.undoManager removeAllActions];

	// this is a half-hearted attempt to clean up. Really we just rely on the countLimit on the cache
	NSUInteger n = MIN(filenames.count, MAX_CACHED);
	for (NSUInteger i=0; i<n; ++i) {
		[imgCache endAccess:ResolveAliasToPath(filenames[i])];
	}
}

- (void)endSlideshow {
	[self orderOut:nil];
}

- (void)orderOut:(id)sender {
	[self cleanUp];
	if (!_fullscreenMode)
		[NSUserDefaults.standardUserDefaults setObject:NSStringFromRect(self.frame) forKey:@"DYSlideshowWindowFrame"];
	[super orderOut:sender];
}

- (void)applyZoomDefaults {
	NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
	BOOL reset = [defaults boolForKey:@"slideshowResetZoomOnOpen"];
	if (reset) [zooms removeAllObjects];
	imgView.scalesUp = !reset && [defaults boolForKey:@"slideshowScaleUp"];
	imgView.showActualSize = !reset && [defaults boolForKey:@"slideshowActualSize"];
}

- (void)startSlideshow {
	[self startSlideshowAtIndex:NSNotFound]; // to distinguish from 0, for random mode
}
- (void)startSlideshowAtIndex:(NSUInteger)startIndex {
	if (filenames.count == 0) {
		NSBeep();
		return;
	}
	
	keyIsRepeating = 0;
	_isLoupeZoomActive = NO;
	displayedFile = nil;
	[imgView zoomToFit];
	[self applyZoomDefaults];
	if (!self.visible) {
		[self configureScreen];
	}
	
	if (randomMode) {
		[filenames randomizeStartingWithObjectAtIndex:startIndex];
		startIndex = 0;
	} else {
		if (startIndex == NSNotFound) startIndex = 0;
	}
	currentIndex = startIndex;
	hideCaption = NO;
	[self setTimer:timerIntvl]; // reset the timer, in case running
	if (helpFld) helpFld.hidden = YES;
	exifFld.string = @"";
	[imgCache beginCaching];
	[overlays dismiss];
	imgView.image = nil;
	self.title = NSProcessInfo.processInfo.processName;
	[self makeKeyAndOrderFront:nil];
	[self makeFirstResponder:self];
	[self configureBacking];
	overlays.hidden = NO;
	[self displayImage];

	NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
	BOOL seenIntro = [u boolForKey:@"seenSlideshowIntro"];
	if (!seenIntro) {
		NSAlert *alert = [[NSAlert alloc] init];
		alert.messageText = NSLocalizedString(@"Welcome to Phoenix Slides!",@"");
		alert.informativeText = NSLocalizedString(@"Hit the 'h' key to see a list of keyboard shortcuts you can use during the slideshow.",@"");
		[alert addButtonWithTitle:NSLocalizedString(@"Got It!", @"welcome alert button 1")];
		[alert addButtonWithTitle:NSLocalizedString(@"Show Me", @"welcome alert button 2")];
		if ([alert runModal] == NSAlertSecondButtonReturn)
			[self toggleHelp];
		[u setBool:YES forKey:@"seenSlideshowIntro"];
	}

	// ordering front seems to reset the cursor, so force it again
	[imgView setCursor];
}

- (NSApplicationPresentationOptions)slideshowPresentationOptions {
	// Auto-hide lets the system menu take the top edge before the filmstrip.
	return _fullscreenMode ? NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar
						   : NSApplicationPresentationDefault;
}

- (void)becomeMainWindow { // need this when switching apps
	NSApp.presentationOptions = self.slideshowPresentationOptions;
	[super becomeMainWindow];
}

- (void)resignMainWindow {
	[self showSlideshowCursor];
	[overlays dismiss];
	if (_fullscreenMode)
		NSApp.presentationOptions = NSApplicationPresentationDefault;
	[super resignMainWindow];
}

- (void)becomeKeyWindow {
	[super becomeKeyWindow];
	if (currentIndex != NSNotFound) {
		[overlays showIndex:currentIndex];
		overlays.hidden = NO;
	}
}

- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen
{
	// As of 10.15.1(?) when the menubar hides, the window will get moved up by the height of the menubar.
	// This should be the correct fix for that.
	if (_fullscreenMode)
		return [super constrainFrameRect:self.screen.frame toScreen:screen];
	return [super constrainFrameRect:frameRect toScreen:screen];
}

- (void)watcherFiles:(NSArray *)files deleted:(NSArray *)deleted {
	if (currentIndex == NSNotFound) return;
	BOOL needUpdate = NO;
	BOOL sortByModTime = _sortType == 2, sortBySize = _sortType == 6;
	for (NSString *s in files) {
		if (!sortByModTime && !sortBySize && [self.currentFile isEqualToString:s]) {
			[self redisplayImage];
			continue;
		}
		if (sortByModTime || sortBySize) {
			// modification time has changed, so it needs to be re-sorted
			NSUInteger idx = [filenames indexOfObject:s];
			if (idx != NSNotFound)
				[self removeImageForFile:s atIndex:idx];
		}
		NSUInteger insertIdx;
		if (NSNotFound == [filenames indexOfObject:s usingComparator:self.comparator insertIndex:&insertIdx]) {
			[filenames insertObject:s usingOrderedIndex:insertIdx atIndex:filenames.count]; // appends to end if in random mode
			if (!randomMode && insertIdx <= currentIndex) {
				currentIndex++;
			}
			needUpdate = YES;
		}
		// if the file is already in the list, we can ignore it
		// since any cached image will be auto-invalidated when the slideshow gets to it
	}
	for (NSString *s in deleted) {
		NSUInteger idx = (_sortType == 1) ? [filenames indexOfObject:s usingComparator:self.comparator] : [filenames indexOfObject:s];
		if (idx != NSNotFound)
			[self removeImageForFile:s atIndex:idx];
	}
	if (needUpdate)
		[self updateForAddedFiles];
	else if (files.count)
		[overlays reloadData];
}

- (void)watcherRootChanged:(NSURL *)fileRef {
	NSString *s = _fileWatcher.path, *newPath = fileRef.path;
	if (newPath == nil) {
		// directory no longer exists!
		dispatch_async(dispatch_get_main_queue(), ^{
			[self endSlideshow];
		});
		return;
	}
	basePath = newPath.length == 1 ? newPath : [newPath stringByAppendingString:@"/"];
	[filenames changeBase:s toPath:newPath];
	[overlays reloadData];
	[self displayImage];
}

#pragma mark timer stuff
// setTimer
// sets the interval between slide show advancing.
// set to 0 to stop.
- (void)setTimer:(NSTimeInterval)s {
	timerIntvl = s;
	[self updateTimer];
}

- (void)updateTimer {
	if (timerIntvl > 0.0)
		[self runTimer];
	else
		[self killTimer];
}

- (void)runTimer {
	[self killTimer]; // always remove the old timer
	if (loopMode || currentIndex+1 < filenames.count) {
		//NSLog(@"scheduling timer from %d", currentIndex);
		autoTimer = [NSTimer
scheduledTimerWithTimeInterval:timerIntvl
						target:self
					  selector:@selector(nextTimer:)
					  userInfo:nil repeats:NO];
		autoTimer.tolerance = 0.2;
	}
}

- (void)killTimer {
	[autoTimer invalidate]; autoTimer = nil;
}

- (void)pauseTimer {
	[self killTimer];
	timerPaused = YES;
	if (hideInfoFld) infoFld.hidden = NO;
	[self updateInfoFld];
}

- (void)nextTimer:(NSTimer *)t {
	//NSLog(@"timer fired!");
	autoTimer = nil; // so another thread won't send a message to a stale timer obj
	[self jump:1]; // works with loop mode
}

#pragma mark display stuff
- (void)updateExifFld {
	if (currentIndex >= filenames.count) return;
	NSMutableAttributedString *attStr;
	attStr = Fileinfo2EXIFString(filenames[currentIndex],
								 imgCache,moreExif);
	NSRange r = NSMakeRange(0,attStr.length);
	NSShadow *shdw = [[NSShadow alloc] init];
	shdw.shadowColor = NSColor.blackColor;
	shdw.shadowBlurRadius = 7; // 7 or 8 is good
	[attStr addAttribute:NSShadowAttributeName
				   value:shdw
				   range:r];
	[exifFld replaceCharactersInRange:NSMakeRange(0,exifFld.string.length)
							  withRTF:[attStr RTFFromRange:NSMakeRange(0,attStr.length)
										documentAttributes:@{}]];
	exifFld.textColor = NSColor.whiteColor;
}

- (void)imgViewResized:(id)obj {
	[self updateCaption];
	[self performSelectorOnMainThread:@selector(updateInfoFld) withObject:nil waitUntilDone:NO];
}

- (void)imageViewDragged:(DYImageView *)theImageView {
	if (_isLoupeZoomActive) {
		loupeCenter = theImageView.normalizedImageCenter;
		return;
	}
	if (currentIndex >= filenames.count) return;
	DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(filenames[currentIndex])];
	if (info) [self saveZoomAndLoadFullSize:info];
}

- (void)updateInfoFld {
	if (currentIndex >= filenames.count) return;
	NSString *path = filenames[currentIndex];
	DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(path)];
	if (info == nil) {
		// avoid crash if user tries to rotate before the image has loaded
		return;
	}
	id dir;
	int r = imgView.rotation;
	switch (r) {
		case 90: dir = NSLocalizedString(@" left", @""); break;
		case -90: dir = NSLocalizedString(@" right", @""); break;
		default: dir = @"";
	}
	if (r < 0) r = -r;
	float zoom = imgView.currentZoom;
	NSString *displayedFilename = _fullscreenMode ? (_showPath ? path : [self currentShortFilename]) : (_showPath ? [[path stringByDeletingLastPathComponent] stringByAppendingString:@"/"] : @"");
	if (displayedFilename.length) displayedFilename = [displayedFilename stringByAppendingString:@" - "];
	infoFld.stringValue = [NSString stringWithFormat:@"[%lu/%lu] %@%@ - %@%@%@%@ %@",
		currentIndex+1, (unsigned long)filenames.count,
		displayedFilename,
		FileSize2String(info->fileSize),
		info.pixelSizeAsString,
		(zoom != 1.0 || imgView.zoomMode) ? [NSString stringWithFormat:
			@" @ %.0f%%", zoom*100] : @"",
						   imgView.imageFlipped ? NSLocalizedString(@" flipped", @"") : @"",
		r ? [NSString stringWithFormat:
			NSLocalizedString(@" rotated%@ %i%C", @""), dir, r, 0xb0] : @"", //degrees
		timerIntvl && timerPaused ? [NSString stringWithFormat:@" %@(%.1f%@) %@",
			NSLocalizedString(@"Auto-advance", @""),
			timerIntvl,
			NSLocalizedString(@"seconds", @""),
			NSLocalizedString(@"PAUSED", @"")]
								  : @""];
	[infoFld sizeToFit];
}

- (void)resizeWindowToFit {
	if (_fullscreenMode || !_fitWindowToImage) return;
	if (currentIndex >= filenames.count) return;
	
	NSString *theFile = filenames[currentIndex];
	DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(theFile)];
	if (!info) return;
	
	NSNumber *rot = rotations[theFile];
	int r = rot.intValue;
	NSRect myFrame = self.frame;
	CGFloat oldY = NSMaxY(myFrame), titleBarHeight = myFrame.size.height - self.contentView.frame.size.height;
	NSSize max = self.screen.visibleFrame.size, imgSize = [imgView convertSizeFromBacking:info->pixelSize];
	max.height -= titleBarHeight;
	if (r == 90 || r == -90) {
		CGFloat tmp = imgSize.width;
		imgSize.width = imgSize.height;
		imgSize.height = tmp;
	}
	if (imgSize.width > max.width || imgSize.height > max.height) {
		if (imgView.showActualSize) {
			myFrame.size.width = MIN(imgSize.width, max.width);
			myFrame.size.height = MIN(imgSize.height, max.height);
		} else {
			float w_ratio = max.width/imgSize.width, h_ratio = max.height/imgSize.height;
			float f = MIN(w_ratio, h_ratio);
			myFrame.size = NSMakeSize(roundf(imgSize.width*f), roundf(imgSize.height*f));
		}
	} else {
		myFrame.size = imgSize;
	}
	myFrame.size.width = MAX(myFrame.size.width, SLIDE_MIN_WIDTH);
	myFrame.size.height += titleBarHeight;
	myFrame.size.height = MAX(myFrame.size.height, SLIDE_MIN_HEIGHT);
	myFrame.origin.y = oldY - myFrame.size.height;
	[self setFrame:myFrame display:YES];
}

- (void)redisplayImage {
	if (currentIndex >= filenames.count) return;
	NSString *theFile = filenames[currentIndex];
	[zooms removeObjectForKey:theFile]; // don't forget to reset the zoom/rotation!
	[rotations removeObjectForKey:theFile];
	[flips removeObjectForKey:theFile];
	[self displayImage];
}

- (void)uncacheImage:(NSString *)s {
	[imgCache removeImageForKey:ResolveAliasToPath(s)];
	[zooms removeObjectForKey:s];
	[rotations removeObjectForKey:s];
	[flips removeObjectForKey:s];
	[overlays reloadData];
	if ((currentIndex != NSNotFound && currentIndex != filenames.count) && [s isEqualToString:filenames[currentIndex]])
		[self displayImage];
}

- (void)displayImage {
	if (currentIndex == NSNotFound) return; // in case called after slideshow ended
									// not necessary if s/isActive/isKeyWindow/
	[overlays showIndex:currentIndex];
	if (currentIndex == filenames.count) { // if the last image was deleted, show a blank screen
		[self finishLoupe];
		displayedFile = nil;
		catsFld.hidden = YES;
		infoFld.hidden = NO;
		infoFld.stringValue = NSLocalizedString(@"End of slideshow (last file was deleted)", @"");
		caption.hidden = YES;
		[infoFld sizeToFit];
		exifFld.string = @"";
		imgView.image = nil;
		self.title = NSProcessInfo.processInfo.processName;
		return;
	}
	NSString *theFile = filenames[currentIndex];
	NSString *resolvedPath = ResolveAliasToPath(theFile);
	[self setTitleWithRepresentedFilename:theFile];
	NSImage *img = [self loadFromCache:resolvedPath];
	[self displayCats];
	if (img) {
		NSNumber *rot = rotations[theFile];
		displayedFile = theFile;
		DYImageViewZoomInfo *zoomInfo = _isLoupeZoomActive ? nil : zooms[theFile];
		int r = rot ? rot.intValue : 0;
		BOOL imgFlipped = [flips[theFile] boolValue];
		
		if (hideInfoFld) infoFld.hidden = YES; // this must happen before setImage, for redraw purposes
		imgView.preferWhiteBackground = IsNotCGImage(resolvedPath.pathExtension.lowercaseString);
		DYImageInfo *info = [imgCache infoForKey:resolvedPath];
		if (autoRotate && !rot && !imgFlipped && info->exifOrientation > 1) {
			// auto-rotate by exif orientation
			exiforientation_to_components(info->exifOrientation, &r, &imgFlipped);
			rotations[theFile] = @(r);
			flips[theFile] = @(imgFlipped);
		}
		[self resizeWindowToFit];
		if ((_isLoupeZoomActive || zoomInfo || imgView.showActualSize) && !info.hasFullSizeImage && img != imgCache.fallbackImage)
			[self loadFullSizeImage];
		else if (info->quality == DYImageQualityLow)
			[self loadNicerImage];
		[imgView setImage:img withSize:info->pixelSize rotated:r flipped:imgFlipped zoomInfo:zoomInfo];
		if (_isLoupeZoomActive) [imgView zoomToScale:loupeScale atNormalizedPoint:loupeCenter];
		if ([theFile.pathExtension.lowercaseString isEqualToString:@"webp"]) {
			// check for animated webp
			CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:theFile isDirectory:NO], NULL);
			if (src) {
				if (CGImageSourceGetCount(src) > 1)
					imgView.webpImageSource = CFBridgingRelease(src);
				else
					CFRelease(src);
			}
		}
		[self updateInfoFld];
		if (overlays.panelOpen) [NSCursor.arrowCursor set];
		if (!exifFld.enclosingScrollView.hidden) [self updateExifFld];
		if (timerIntvl) [self runTimer];
	} else {
		if (hideInfoFld) infoFld.hidden = NO;
		infoFld.stringValue = [NSString stringWithFormat:NSLocalizedString(@"Loading [%i/%i] %@...", @""),
			(unsigned int)currentIndex+1, (unsigned int)filenames.count, [self currentShortFilename]];
		[infoFld sizeToFit];
		return;
	}
	if (keyIsRepeating) return; // don't bother precaching if we're fast-forwarding anyway

	if (self.isKeyWindow && !imgView.dragMode && !imgView.zoomMode && !overlays.panelOpen &&
		!cursorHidden && NSPointInRect(self.mouseLocationOutsideOfEventStream, imgView.frame)) {
		[NSCursor hide];
		cursorHidden = YES;
	}

	DYImageQuality q = (_isLoupeZoomActive || imgView.showActualSize) ? DYImageQualityFull : DYImageQualityHigh;
	[_upcomingQueue cancelAllOperations];
	for (short i=1; i<=2; i++) {
		if (currentIndex+i >= filenames.count)
			break;
		NSString *aPath = ResolveAliasToPath(filenames[currentIndex+i]);
		[_upcomingQueue addOperationWithBlock:^{
			[imgCache cacheFile:aPath fullSize:q];
		}];
	}
}

- (void)showLoopAnimation {
	if ([NSUserDefaults.standardUserDefaults boolForKey:@"SlideshowSuppressLoopIndicator"]) return;
	if (!loopImageView) {
		NSImage *loopImage = [NSImage imageNamed:@"loop_forward.tiff"];
		loopImageView = [[NSImageView alloc] initWithFrame:(NSRect){NSZeroPoint, loopImage.size}];
		[self.contentView addSubview:loopImageView];
		loopImageView.image = loopImage;
	}
	NSRect r = loopImageView.frame;
	NSSize s = self.frame.size;
	r.origin.x = (int)(s.width-r.size.width)/2;
	r.origin.y = (int)(s.height-r.size.height)/2;
	loopImageView.frame = r;
	loopImageView.hidden = NO;

	NSDictionary *viewDict = @{ NSViewAnimationTargetKey: loopImageView, NSViewAnimationEffectKey: NSViewAnimationFadeOutEffect };
    NSViewAnimation *theAnim = [[NSViewAnimation alloc] initWithViewAnimations:@[viewDict]];
	theAnim.duration = 0.9;
    theAnim.animationCurve = NSAnimationEaseIn;

    [theAnim startAnimation];
}

- (void)jump:(NSInteger)n { // go forward n pics (negative numbers go backwards)
	if (n > 0)
		timerPaused = NO; // going forward unpauses auto-advance
	if ((n > 0 && currentIndex+1 >= filenames.count) || (n < 0 && currentIndex == 0)){
		if (loopMode) {
			if (randomMode && n > 0 && [NSUserDefaults.standardUserDefaults boolForKey:@"Slideshow:RerandomizeOnLoop"]) {
				// reshuffle whenever you loop through to the beginning
				[filenames randomize];
				[overlays reloadData];
			}
			[self jumpTo:n<0 ? filenames.count-1 : 0];
			[self showLoopAnimation];
		} else {
			NSBeep();
		}
	} else {
		if (n < 0 && labs(n) > currentIndex) {
			n = -currentIndex;
		} else if (n > 0 && n >= filenames.count - currentIndex) {
			n = filenames.count - 1 - currentIndex;
		}
		[self jumpTo:currentIndex+n];
	}
	if (n < 0 && timerIntvl && autoTimer)
		[self pauseTimer];
}

- (void)jump:(int)n ordered:(BOOL)ordered { // if ordered is YES, jump to the next/previous slide in the ordered sequence
	if (ordered && randomMode) {
		[self setTimer:0]; // always stop auto-advance here
		if (currentIndex >= filenames.count) {
			// stop if we just deleted the last file
			NSBeep();
			return;
		}
		NSUInteger newIndex = n < 0 ? [filenames orderedIndexOfObjectBeforeIndex:currentIndex] : [filenames orderedIndexOfObjectAfterIndex:currentIndex];
		if (newIndex == NSNotFound) {
			NSBeep();
			return;
		}
		[self jumpTo:newIndex];
	} else {
		[self jump:n];
	}
}

- (void)jumpTo:(NSUInteger)n {
	[self killTimer];
	currentIndex = n >= filenames.count ? filenames.count - 1 : n;
	[self displayImage];
}

- (void)saveZoomAndLoadFullSize:(DYImageInfo *)info {
	DYImageViewZoomInfo *zInfo = imgView.zoomInfo;
	if (zInfo) zooms[filenames[currentIndex]] = zInfo;
	[self updateInfoFld];
	if (info.image == imgView.image && !info.hasFullSizeImage)
		[self loadFullSizeImage];
}

- (void)setRotation:(int)n {
	n = [imgView addRotation:n];
	rotations[filenames[currentIndex]] = @(n);
	[self updateInfoFld];
	[self resizeWindowToFit];
}

- (void)toggleFlip {
	BOOL b = [imgView toggleFlip];
	NSString *s = filenames[currentIndex];
	flips[s] = @(b);

	// also update the rotation to match, since flipping will reverse it
	int r = [rotations[s] intValue];
	if (r == 90 || r == -90)
		rotations[s] = @(-r);
	
	[self updateInfoFld];
}

- (void)toggleExif {
	exifFld.enclosingScrollView.hidden = !exifFld.enclosingScrollView.hidden;
	if (!exifFld.enclosingScrollView.hidden)
		[self updateExifFld];
}

- (void)toggleHelp {
	if (!helpFld) {
		helpFld = [[NSTextView alloc] initWithFrame:NSZeroRect];
		[self.contentView addSubview:helpFld];
		if (![helpFld readRTFDFromFile:
			[NSBundle.mainBundle pathForResource:@"creeveyhelp" ofType:@"rtf"]])
			NSLog(@"couldn't load cheat sheet!");
		helpFld.backgroundColor = NSColor.lightGrayColor;
		helpFld.selectable = NO;
//		NSLayoutManager *lm = [helpFld layoutManager];
//		NSRange rnge = [lm glyphRangeForCharacterRange:NSMakeRange(0,[[helpFld textStorage] length])
//								  actualCharacterRange:NULL];
//		NSSize s = [lm boundingRectForGlyphRange:rnge
//								 inTextContainer:[lm textContainerForGlyphAtIndex:0
//																   effectiveRange:NULL]].size;
//			//[[helpFld textStorage] size];
//		NSLog(NSStringFromRange(rnge));
		NSSize s = [helpFld.textStorage size];
		NSRect r = NSMakeRect(0,0,s.width+10,s.height);
		// width must be bigger than text, or wrappage will occur
		s = self.contentView.frame.size;
		r.origin.x = s.width - r.size.width - 50;
		r.origin.y = s.height - r.size.height - 55;
		helpFld.frame = NSIntegralRect(r);
		helpFld.autoresizingMask = NSViewMinXMargin|NSViewMinYMargin;
		return;
	}
	helpFld.hidden = !helpFld.hidden;
}

#pragma mark event stuff
// Here's the bulk of our user interface, all keypresses
- (void)keyUp:(NSEvent *)e {
	if (keyIsRepeating) {
		keyIsRepeating = 0;
		switch ([e.characters characterAtIndex:0]) {
			case ' ':
			case NSRightArrowFunctionKey:
			case NSDownArrowFunctionKey:
			case NSLeftArrowFunctionKey:
			case NSUpArrowFunctionKey:
			case NSPageUpFunctionKey:
			case NSPageDownFunctionKey:
				[self displayImage];
				break;
			default:
				break;
		}
	}
}
- (void)keyDown:(NSEvent *)e {
	if (e.characters.length == 0) return; // avoid exception on deadkeys
	unichar c = [e.characters characterAtIndex:0];
	if (currentIndex == NSNotFound) {
		// loading filenames
		switch(c) {
			case 'q':
			case '\x1b':
				[self endSlideshow];
				return;
			default:
				NSBeep();
				return;
		}
	}
	if (currentIndex == filenames.count) {
		switch(c) {
			case ' ': // only allow shift-space to go back
				if ((e.modifierFlags & NSEventModifierFlagShift) == 0) return;
				// fallthrough
			case NSLeftArrowFunctionKey:
			case NSUpArrowFunctionKey:
			case NSHomeFunctionKey:
			case NSEndFunctionKey:
			case NSPageUpFunctionKey:
			case 'q':
			case '\x1b': // escape
			case 'h':
			case '?':
			case '/':
				break;
			default:
				NSBeep();
				return;
		}
	}
	if (c >= '1' && c <= '9') {
		if ((e.modifierFlags & NSEventModifierFlagNumericPad) != 0 && imgView.zoomMode) {
			if (c == '5') {
				NSBeep();
			} else {
				char x,y;
				c -= '0';
				if (c<=3) y = 1; else if (c>=7) y = -1; else y = 0;
				if (c%3 == 0) x = -1; else if (c%3 == 1) x = 1; else x=0;
				[imgView fakeDragX:(imgView.bounds.size.width/2)*x
								 y:(imgView.bounds.size.height/2)*y];
			}
		} else {
			if (timerIntvl == 0 || timerPaused) [self jump:1];
			[self setTimer:c - '0'];
		}
		return;
	}
	if (c == '0') {
		[self setTimer:0];
		[self updateInfoFld];
		return;
	}
	if (c >= NSF1FunctionKey && c <= NSF12FunctionKey) {
		[self assignCat:c - NSF1FunctionKey + 1
				 toggle:(e.modifierFlags & NSEventModifierFlagCommand) != 0];
		//NSLog(@"got cat %i", c - NSF1FunctionKey + 1);
		return;
	}
	if (e.ARepeat && keyIsRepeating < MAX_REPEATING_CACHED) {
		keyIsRepeating++;
	}
	if (c == ' ' && ((e.modifierFlags & NSEventModifierFlagShift) != 0)) {
		c = NSLeftArrowFunctionKey;
	}
	DYImageInfo *obj;
	switch (c) {
		case '!':
			[self setTimer:0.5];
			break;
		case '@':
			[self setTimer:1.5];
			break;
		case ' ':
			if (timerIntvl && autoTimer) {
				//[self setTimer:0];
				[self pauseTimer];
				break; // pause slideshow only
			}
			// otherwise advance
		case NSRightArrowFunctionKey:
		case NSDownArrowFunctionKey:
			// hold down option to go to the next non-randomized slide
			[self jump:1 ordered:(e.modifierFlags & NSEventModifierFlagOption) != 0];
			break;
		case NSLeftArrowFunctionKey:
		case NSUpArrowFunctionKey:
			[self jump:-1 ordered:(e.modifierFlags & NSEventModifierFlagOption) != 0];
			break;
		case NSHomeFunctionKey:
			[self jump:-currentIndex]; // <0 stops auto-advance
			break;
		case NSEndFunctionKey:
			[self jumpTo:filenames.count-1];
			break;
		case NSPageUpFunctionKey:
			[self jump:-10];
			break;
		case NSPageDownFunctionKey:
			[self jump:10];
			break;
		case 'q':
		case '\x1b': // escape
			[self endSlideshow];
			break;
		case 'i':
			// cycles three ways: info, info + exif, none
			hideInfoFld = !infoFld.hidden && !exifFld.enclosingScrollView.hidden;
			if (!infoFld.hidden)
				[self toggleExif];
			infoFld.hidden = hideInfoFld; // 10.3 or later!
			{
				unsigned short infoFldVisible = 0;
				if (!exifFld.enclosingScrollView.hidden) {
					infoFldVisible = 2;
				} else if (!hideInfoFld) {
					infoFldVisible = 1;
				}
				[NSUserDefaults.standardUserDefaults setInteger:infoFldVisible forKey:@"DYSlideshowWindowVisibleFields"];
			}
			break;
		case 'n':
			hideCaption = !hideCaption;
			[self updateCaption];
			break;
		case 'p':
			if (infoFld.hidden) {
				infoFld.hidden = NO;
				_showPath = YES;
			} else {
				_showPath = !_showPath;
			}
			[self updateInfoFld];
			[NSUserDefaults.standardUserDefaults setBool:_showPath forKey:@"DYSlideshowWindowVisiblePath"];
			break;
		case 'h':
		case '?':
		case '/':
		case NSHelpFunctionKey: // doesn't work, trapped at a higher level?
			[self toggleHelp];
			break;
		case 'I':
			if (exifFld.enclosingScrollView.hidden) {
				moreExif = YES;
				hideInfoFld = NO;
				[self toggleExif];
				infoFld.hidden = NO;
			} else {
				moreExif = !moreExif;
				[self updateExifFld];
			}
			[NSUserDefaults.standardUserDefaults setInteger:2 forKey:@"DYSlideshowWindowVisibleFields"];
			break;
		case 'l':
			[self setRotation:90];
			break;
		case 'r':
			[self setRotation:-90];
			break;
		case 'f':
			[self toggleFlip];
			break;
		case '=':
		case '+':
		case '-':
			if (_isLoupeZoomActive) return;
			if ((obj = [imgCache infoForKey:ResolveAliasToPath(filenames[currentIndex])])) {
				if (c == '+') [imgView zoomIn];
				else if (c == '-') [imgView zoomOut];
				else [imgView zoomActualSize];
				[self saveZoomAndLoadFullSize:obj];
			}
			break;
		case '*':
			if (_isLoupeZoomActive) return;
			[imgView zoomToFit];
			[self redisplayImage]; // this resets zoom, rotate, and flip
			break;
		default:
			[super keyDown:e];
	}
}

- (BOOL)performKeyEquivalent:(NSEvent *)e {
	if (!e.characters.length) return [super performKeyEquivalent:e];
	unichar c = [e.characters characterAtIndex:0];
	//NSLog([e charactersIgnoringModifiers]);
	//NSLog([e characters]);
	// charactersIgnoringModifiers is 10.4 or later, and doesn't play well with Dvorak Qwerty-cmd
	DYImageInfo *obj;
	switch (c) {
		case '=':
			if (e.modifierFlags & NSEventModifierFlagCommand)
				c = '+';
			// intentional fall-through
		case '+':
		case '-':
			if (_isLoupeZoomActive) return YES;
			if (currentIndex >= filenames.count) { NSBeep(); return YES; }
			if ((obj = [imgCache infoForKey:ResolveAliasToPath(filenames[currentIndex])])) {
				if (c == '+') [imgView zoomIn];
				else if (c == '-') [imgView zoomOut];
				else [imgView zoomActualSize];
				[self saveZoomAndLoadFullSize:obj];
			}
			return YES;
		default:
			return [super performKeyEquivalent:e];
	}
}


- (void)mouseDown:(NSEvent *)e {
	if (currentIndex >= filenames.count || ![displayedFile isEqual:filenames[currentIndex]] ||
		imgView.image == imgCache.fallbackImage || [self.contentView hitTest:e.locationInWindow] != imgView)
		return;
	if (![imgView getNormalizedImagePoint:&loupeCenter atWindowPoint:e.locationInWindow]) return;

	_isLoupeZoomActive = YES;
	loupeScale = (e.modifierFlags & NSEventModifierFlagShift) ? 2 : 1;
	[self makeFirstResponder:self];
	lastDragPoint = e.locationInWindow;
	// Snap using the current preview. The full-resolution callback will
	// reapply this same center only if the button is still down.
	[imgView zoomToScale:loupeScale atNormalizedPoint:loupeCenter];
	[zooms removeObjectForKey:displayedFile];
	DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(displayedFile)];
	if (info && !info.hasFullSizeImage) [self loadFullSizeImage];
	[self updateInfoFld];
}

- (void)mouseDragged:(NSEvent *)e {
	if (!_isLoupeZoomActive) return;
	NSPoint p = e.locationInWindow;
	if (imgView.dragMode)
		[imgView fakeDragX:p.x - lastDragPoint.x y:p.y - lastDragPoint.y];
	lastDragPoint = p;
}

- (void)finishLoupe {
	if (!_isLoupeZoomActive) return;
	_isLoupeZoomActive = NO;
	if (currentIndex < filenames.count) [zooms removeObjectForKey:filenames[currentIndex]];
	[imgView zoomToFit];
	[self resizeWindowToFit];
	[self updateInfoFld];
}

- (void)mouseUp:(NSEvent *)e {
	[self finishLoupe];
}

- (void)resignKeyWindow {
	[self finishLoupe];
	[super resignKeyWindow];
}

- (void)rightMouseDown:(NSEvent *)e {
	if (currentIndex != NSNotFound) [self jump:-1];
}

- (void)sendEvent:(NSEvent *)e {
	NSEventType t = e.type;
	if (t == NSEventTypeMouseMoved || t == NSEventTypeMouseEntered || t == NSEventTypeMouseExited ||
		t == NSEventTypeLeftMouseDown || t == NSEventTypeRightMouseDown)
		[self showSlideshowCursor];
	// Recover even if a fast move to the edge missed a tracking transition.
	if (t == NSEventTypeMouseMoved) [overlays mouseMoved:e];
	if (t == NSEventTypeLeftMouseDown && [overlays handleMouseDown:e]) return;

	// override to send right clicks to self
	if (t == NSEventTypeRightMouseDown)	{
		[self rightMouseDown:e];
		return;
	}
	// Capture the gesture across image swaps and even outside the window.
	if (t == NSEventTypeLeftMouseDown && self.isKeyWindow && [self.contentView hitTest:e.locationInWindow] == imgView) {
		[self mouseDown:e];
		return;
	}
	if (_isLoupeZoomActive) {
		if (t == NSEventTypeLeftMouseDragged) { [self mouseDragged:e]; return; }
		if (t == NSEventTypeLeftMouseUp) { [self mouseUp:e]; return; }
	}
	[super sendEvent:e];
}

- (void)showSlideshowCursor {
	if (cursorHidden) {
		[NSCursor unhide];
		cursorHidden = NO;
	}
}

- (void)scrollWheel:(NSEvent *)e {
	if (_isLoupeZoomActive || currentIndex == NSNotFound || UsingMagicMouse(e)) return;
	float y = e.deltaY;
	int sign = y < 0 ? 1 : -1;
	[self jump:sign*(floor(fabs(y)/7.0)+1)];
}

- (void)magnifyWithEvent:(NSEvent *)event
{
	if (_isLoupeZoomActive || currentIndex >= filenames.count) return;
	NSString *filename = filenames[currentIndex];
	DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(filename)];
	if (info) {
		[imgView zoomBy:event.magnification atPoint:event.locationInWindow];
		[self saveZoomAndLoadFullSize:info];
	}
}


#pragma mark cache stuff

- (NSImage *)loadFromCache:(NSString *)s {
	NSImage *img = [imgCache imageForKeyInvalidatingCacheIfNecessary:s];
	if (img)
		return img;
	if (keyIsRepeating < MAX_REPEATING_CACHED || currentIndex == 0 || currentIndex == filenames.count-1) {
		DYImageQuality fullSize = (_isLoupeZoomActive || imgView.showActualSize) ? DYImageQualityFull : DYImageQualityLow;
		NSString *file = filenames[currentIndex];
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
			@autoreleasepool {
				[imgCache cacheFile:s fullSize:fullSize]; // this operation takes time...
				dispatch_async(dispatch_get_main_queue(), ^{
					if (self->currentIndex < self->filenames.count && [file isEqual:self->filenames[self->currentIndex]])
						[self displayImage];
				});
			}
		});
	}
	return nil;
}

- (void)loadFullSizeImage {
	NSString *path = filenames[currentIndex];
	DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(path)];
	if (!info || info.image == imgCache.fallbackImage) return;
	unsigned short oldOrientation = info->exifOrientation;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		@autoreleasepool {
			if ([imgCache loadFullSizeImageForCached:info]) {
				dispatch_async(dispatch_get_main_queue(), ^{
					// This works around a bizarre case where when we created the scaled image,
					// CGBitmapContextCreate failed and reset the exif orientation to zero.
					// Now with the full size the exif orientation may be set (correctly) again.
					unsigned short newOrientation = info->exifOrientation;
					int rot = [rotations[path] intValue];
					BOOL flipd = [flips[path] boolValue];
					if (oldOrientation == 0 && newOrientation > 1
						&& (rot || flipd)) {
						// if the user had previously rotated or flipped the image,
						// we'll need to do some math to adjust those values
						int exifRot;
						BOOL exifFlipd;
						exiforientation_to_components(newOrientation, &exifRot, &exifFlipd);
						rot += flipd ? -exifRot : exifRot;
						if (rot < -90) rot += 360; else if (rot >= 180) rot -= 360;
						flipd = (flipd != exifFlipd);
						rotations[path] = @(rot);
						flips[path] = @(flipd);
					}
					if (currentIndex < filenames.count && [filenames[currentIndex] isEqualToString:path])
						[self displayImage];
				});
			}
		}
	});
}

- (void)loadNicerImage {
	NSString *path = filenames[currentIndex];
	DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(path)];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
		@autoreleasepool {
			if ([imgCache loadHighInterpolationImageForCached:info])
				dispatch_async(dispatch_get_main_queue(), ^{
					if (currentIndex < filenames.count && [filenames[currentIndex] isEqualToString:path])
						[self displayImage];
				});
		}
	});
}

#pragma mark accessors

- (BOOL)isActive {
	return currentIndex != NSNotFound;
}
- (NSUInteger)currentIndex {
	return self.visible ? currentIndex : lastIndex;
}
- (NSString *)currentFile {
	NSUInteger idx = self.currentIndex;
	if (idx >= filenames.count) { // if showing "last file was deleted" screen
		return nil;
	}
	return filenames[idx];
}
- (NSURL *)baseURL {
	return [NSURL fileURLWithPath:basePath isDirectory:YES];
}
- (unsigned short)currentOrientation {
	NSString *theFile = filenames[self.currentIndex];
	NSNumber *rot = rotations[theFile];
	return components_to_exiforientation(rot ? rot.intValue : 0, [flips[theFile] boolValue]);
}
- (unsigned short)currentFileExifOrientation {
	return [imgCache infoForKey:ResolveAliasToPath(filenames[self.currentIndex])]->exifOrientation;
}

- (BOOL)currentImageLoaded {
	NSString *s = self.currentFile;
	if (s == nil) return NO;
	return [imgCache infoForKey:ResolveAliasToPath(s)] != nil;
}

- (void)removeImageForFile:(NSString *)s {
	[self removeImageForFile:s atIndex:NSNotFound];
}
- (void)removeImageForFile:(NSString *)s atIndex:(NSUInteger)n {
	BOOL trashMode = (n == NSNotFound);
	if (trashMode) {
		// first, check the expected case
		if ([self.currentFile isEqualToString:s]) {
			n = currentIndex;
		} else {
			if (_sortType == 1) {
				// safe to use _comparator if sorting by filename
				n = [filenames indexOfObject:s usingComparator:_comparator];
			} else {
				// but not if _comparator is trying to find metadata about a non-existent file
				n = [filenames indexOfObject:s];
			}
			if (n == NSNotFound) return;
		}
	}
	BOOL current = (currentIndex == n);
	[filenames removeObjectAtIndex:n];
	[imgCache removeImageForKey:ResolveAliasToPath(s)];
	// if file before current file was deleted, shift index back one
	if (n < currentIndex)
		currentIndex--;
	// in trashMode, if currentIndex == [filenames count], that means the last file in the list
	// was deleted, and displayImage will show a blank screen.
	else if (!trashMode && currentIndex == filenames.count)
		currentIndex--;

	if (filenames.count == 0) {
		// no more images to display!
		[self endSlideshow];
		return;
	}
	[overlays reloadData];
	[overlays showIndex:currentIndex];
	if (current)
		[self displayImage]; // reload at the current index
	else {
		[self updateCaption];
		[self updateInfoFld];
	}
}

- (void)insertFile:(NSString *)s atIndex:(NSUInteger)idx {
	idx = [filenames insertObject:s usingComparator:_comparator atIndex:idx];
	[overlays reloadData];
	[self jumpTo:idx];
}

- (void)filesWereUndeleted:(NSArray *)a {
	NSString *path = basePath;
	if (path.length > 1 && [path characterAtIndex:path.length-1] == '/')
		path = [basePath substringToIndex:path.length-1];
	BOOL subFolders = _fileWatcher.wantsSubfolders;
	BOOL needUpdate = NO;
	for (NSString *s in a) {
		if (subFolders ? [s hasPrefix:basePath] : [s.stringByDeletingLastPathComponent isEqualToString:path]) {
			NSUInteger idx = [filenames insertObject:s usingComparator:_comparator atIndex:filenames.count];
			if (!randomMode && idx <= currentIndex) {
				currentIndex++;
			}
			needUpdate = YES;
		}
	}
	if (needUpdate)
		[self updateForAddedFiles];
}

- (void)updateForAddedFiles {
	[overlays reloadData];
	[overlays showIndex:currentIndex];
	// check if we're in trashMode
	[self updateCaption];
	if (imgView.image == nil)
		[self redisplayImage];
	else
		[self updateInfoFld];
}

- (void)updateCaption {
	if (currentIndex >= filenames.count || hideCaption) {
		caption.hidden = YES;
	} else {
		[caption showFilename:filenames[currentIndex].lastPathComponent index:currentIndex count:filenames.count];
	}
	CGFloat top = caption.hidden ? NSHeight(imgView.bounds) : NSMinY(caption.frame) - 6;
	[catsFld setFrameOrigin:NSMakePoint(caption.hidden ? 0 : 12, top - NSHeight(catsFld.frame))];
}

#pragma mark cat methods
- (void)displayCats {
	NSMutableArray *labels = [NSMutableArray arrayWithCapacity:1];
	NSString *s = filenames[currentIndex];
	short int i;
	for (i=0; i<NUM_FNKEY_CATS; ++i) {
		if ([cats[i] containsObject:s])
			[labels addObject:[NSString stringWithFormat:NSLocalizedString(@"Group %i", @""), i+2]];
	}
	if (labels.count) {
		catsFld.stringValue = [labels componentsJoinedByString:@", "];
		[catsFld sizeToFit];
		catsFld.hidden = NO;
	} else {
		catsFld.hidden = YES;
	}
	[self updateCaption];
}

- (void)assignCat:(short int)n toggle:(BOOL)toggle{
	if (n==1) {
		short int i;
		for (i=0; i<NUM_FNKEY_CATS; ++i)
			[cats[i] removeObject:filenames[currentIndex]];
	} else {
		id s = filenames[currentIndex];
		if (toggle && [cats[n-2] containsObject:s])
			[cats[n-2] removeObject:s];
		else
			[cats[n-2] addObject:s];
		if (toggle)
			[imgView setNeedsDisplayInRect:catsFld.frame]; // in case the field shrinks
	}
	[self displayCats];
	[(CreeveyController *)NSApp.delegate updateCats];
}


#pragma mark menu methods
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
	if (menuItem.tag == 3) // Loop
		return YES;
	if (menuItem.tag == 8 || menuItem.tag == 9) {
		menuItem.state = menuItem.tag == 8 ? imgView.scalesUp : imgView.showActualSize;
		return currentIndex < filenames.count && !_isLoupeZoomActive;
	}
	if (menuItem.tag == 7) // random
		return YES;
	// check if the item's menu is the slideshow menu
	return [menuItem.menu itemWithTag:3] ? [self isActive]
										   : [super validateMenuItem:menuItem];
}

- (IBAction)endSlideshow:(id)sender {
	[self endSlideshow];
}

- (IBAction)toggleLoopMode:(id)sender {
	NSMenuItem *item = sender;
	item.state = loopMode = !item.state;
}
- (IBAction)toggleCheatSheet:(id)sender {
	[self toggleHelp];
}
- (IBAction)toggleScalesUp:(id)sender {
	NSMenuItem *item = sender;
	BOOL b = !item.state;
	item.state = b;
	imgView.scalesUp = b;
	if (currentIndex >= filenames.count) return;
	if (currentIndex != NSNotFound)
		[self updateInfoFld];
}
- (IBAction)toggleRandom:(id)sender {
	NSMenuItem *item = sender;
	BOOL b = !item.state;
	item.state = b;
	BOOL oldRandomMode = randomMode;
	randomMode = b;
	if (currentIndex == NSNotFound)
		return;
	// slideshow is running, so we need to do some cleanup
	if (randomMode == oldRandomMode)
		return; // but if this is a "forced" toggle from hitting "Apply Settings", no action is required
	if (randomMode) {
		if (currentIndex == filenames.count) currentIndex = NSNotFound;
		[filenames randomizeStartingWithObjectAtIndex:currentIndex];
		currentIndex = 0;
	} else {
		if (currentIndex == filenames.count)
			currentIndex = 0;
		else
			currentIndex = [filenames orderedIndexFromIndex:currentIndex];
		[filenames derandomize];
	}
	[overlays reloadData];
	[self displayImage];
}
- (IBAction)toggleShowActualSize:(id)sender {
	NSMenuItem *item = sender;
	BOOL b = !item.state;
	item.state = b;
	imgView.showActualSize = b;
	if (b && currentIndex < filenames.count) {
		DYImageInfo *info = [imgCache infoForKey:ResolveAliasToPath(filenames[currentIndex])];
		if (!info.hasFullSizeImage)
			[self loadFullSizeImage];
	}
	[self resizeWindowToFit];
}

- (void)updateStatusOnMainThread:(NSString * (^)(void))f {
	static _Atomic uint64_t statusTime;
	uint64_t timeStamp = statusTime = mach_absolute_time();
	dispatch_async(dispatch_get_main_queue(), ^{
		if (statusTime == timeStamp) {
			infoFld.stringValue = f() ?: @"";
			[infoFld sizeToFit];
		}
	});
}

- (void)loadDirectory:(NSString *)path selectedFiles:(NSArray *)selectedFiles subfolders:(BOOL)recurseSubfolders {
	_stopLoading = NO;
	@autoreleasepool {
		CreeveyController *appDelegate = (CreeveyController *)NSApp.delegate;
		NSString *loadingMsg = NSLocalizedString(@"Getting filenames...", @"");
		[self updateStatusOnMainThread:^NSString *{ return loadingMsg; }];
		NSMutableArray *files = [NSMutableArray array];
		if (path && selectedFiles.count <= 1) {
			NSUInteger i = 0;
			NSDirectoryEnumerator *e = CreeveyEnumerator(path, recurseSubfolders);
			for (NSURL *url in e) {
				@autoreleasepool {
					if ([appDelegate handledDirectory:url subfolders:recurseSubfolders e:e])
						continue;
					if ([appDelegate shouldShowFile:url]) {
						[files addObject:url.path];
						if ((++i & 127) == 0) [self updateStatusOnMainThread:^NSString *{ return [NSString stringWithFormat:@"%@ (%lu)", loadingMsg, i]; }];
					}
					if (_stopLoading)
						return;
				}
			}
		} else {
			if (!path) path = [selectedFiles[0] stringByDeletingLastPathComponent];
			for (NSString *aPath in selectedFiles) {
				if ([appDelegate shouldShowFile:[NSURL fileURLWithPath:aPath]])
					[files addObject:aPath];
				path = [path commonPrefixWithString:aPath options:0];
			}
		}
		if (files.count) {
			[self updateStatusOnMainThread:^NSString *{
				return [NSString stringWithFormat:NSLocalizedString(@"Sorting %lu filenames…", @""), files.count];
			}];
			[files sortUsingComparator:self.comparator];
			NSUInteger startIndex = (selectedFiles.count != 1) ? NSNotFound : [files indexOfObject:selectedFiles[0] inSortedRange:NSMakeRange(0, files.count) options:0 usingComparator:_comparator];
			if (_stopLoading) return;
			dispatch_async(dispatch_get_main_queue(), ^{
				NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
				[self setFilenames:files basePath:path wantsSubfolders:recurseSubfolders comparator:_comparator sortOrder:_sortType];
				self.autoRotate = [u boolForKey:@"autoRotateByOrientationTag"];
				self.autoadvanceTime = [u boolForKey:@"slideshowAutoadvance"] ? [u floatForKey:@"slideshowAutoadvanceTime"] : 0;
				[self startSlideshowAtIndex:startIndex];
			});
		} else {
			[self updateStatusOnMainThread:^NSString *{
				return [NSLocalizedString(@"No image files found: ", @"long filepath appended here") stringByAppendingString:path];
			}];
		}
	}
}

@end
