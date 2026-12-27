#import "DYSlideshowOverlays.h"
#import "DYCarbonGoodies.h"

@interface DYFilmstripItem : NSCollectionViewItem
@property (nonatomic) NSOperation *request;
@end

@implementation DYFilmstripItem
- (void)loadView {
	self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 116, 106)];
	self.view.wantsLayer = YES;
	self.view.layer.cornerRadius = 7;
	self.view.layer.borderColor = NSColor.systemYellowColor.CGColor;

	NSImageView *image = [[NSImageView alloc] initWithFrame:NSMakeRect(6, 23, 104, 77)];
	image.imageScaling = NSImageScaleProportionallyUpOrDown;
	[self.view addSubview:image];
	self.imageView = image;
	NSTextField *name = [NSTextField labelWithString:@""];
	name.frame = NSMakeRect(5, 5, 106, 15);
	name.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
	name.lineBreakMode = NSLineBreakByTruncatingMiddle;
	name.alignment = NSTextAlignmentCenter;
	[self.view addSubview:name];
	self.textField = name;
}

- (void)setSelected:(BOOL)selected {
	[super setSelected:selected];
	self.view.layer.borderWidth = selected ? 2 : 0;
	self.textField.textColor = selected ? NSColor.systemYellowColor : NSColor.whiteColor;
}

- (void)prepareForReuse {
	[super prepareForReuse];
	[_request cancel];
	_request = nil;
	self.imageView.image = nil;
}
@end

@interface DYFilmstripScrollView : NSScrollView
@end
@implementation DYFilmstripScrollView
- (void)scrollWheel:(NSEvent *)event {
	// Use the dominant axis for a horizontal swipe or a vertical mouse wheel.
	CGFloat x = event.scrollingDeltaX, y = event.scrollingDeltaY;
	CGFloat delta = fabs(x) >= fabs(y) ? x : y;
	NSClipView *clip = self.contentView;
	NSRect bounds = clip.bounds;
	bounds.origin.x -= delta * (event.hasPreciseScrollingDeltas ? 1 : 40);
	// Direct clip-view scrolling bypasses NSScrollView's usual bounds check.
	[clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
	[self reflectScrolledClipView:clip];
}
@end

static NSImage *FilmstripThumbnail(NSString *path) {
	NSURL *url = ResolveAliasURL([NSURL fileURLWithPath:path isDirectory:NO]);
	if (IsNotCGImage(url.pathExtension.lowercaseString))
		return [[NSImage alloc] initWithContentsOfURL:url];
	NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCache: @NO};
	CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)options);
	if (!source) return nil;
	NSDictionary *settings = @{
		(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
		(__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
		(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @200,
		(__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES
	};
	CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), (__bridge CFDictionaryRef)settings);
	CFRelease(source);
	if (!thumb) return nil;
	NSImage *image = [[NSImage alloc] initWithCGImage:thumb size:NSZeroSize];
	CGImageRelease(thumb);
	return image;
}

@interface DYFilmstrip () <NSCollectionViewDataSource, NSCollectionViewDelegate>
@end

@implementation DYFilmstrip {
	BOOL _needsReload, _selectingWithMouse;
	NSScrollView *_stripScroll;
	NSCollectionView *_collection;
	NSOperationQueue *_thumbnails;
	NSCache<NSString *, NSImage *> *_cache;
}

- (instancetype)initWithFilenames:(DYRandomizableArray *)filenames {
	if ((self = [super initWithFilenames:filenames])) {
		_needsReload = YES;
		_thumbnails = [[NSOperationQueue alloc] init];
		_thumbnails.maxConcurrentOperationCount = 2;
		_thumbnails.qualityOfService = NSQualityOfServiceUtility;
		_cache = [[NSCache alloc] init];
		_cache.countLimit = 160;

		NSCollectionViewFlowLayout *layout = [[NSCollectionViewFlowLayout alloc] init];
		layout.scrollDirection = NSCollectionViewScrollDirectionHorizontal;
		layout.itemSize = NSMakeSize(116, 106);
		layout.minimumLineSpacing = 6;
		layout.sectionInset = NSEdgeInsetsMake(12, 12, 12, 12);
		_collection = [[NSCollectionView alloc] initWithFrame:NSZeroRect];
		_collection.collectionViewLayout = layout;
		_collection.backgroundColors = @[NSColor.clearColor];
		_collection.selectable = YES;
		_collection.dataSource = self;
		_collection.delegate = self;
		[_collection registerClass:DYFilmstripItem.class forItemWithIdentifier:@"thumbnail"];
		_stripScroll = [[DYFilmstripScrollView alloc] initWithFrame:NSZeroRect];
		_stripScroll.drawsBackground = NO;
		_stripScroll.horizontalScrollElasticity = NSScrollElasticityNone;
		_stripScroll.documentView = _collection;
		[self addSubview:_stripScroll];
	}
	return self;
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
	_stripScroll.frame = NSMakeRect(0, 0, NSWidth(self.bounds), MIN(130, NSHeight(self.bounds)));
	if (self.index != NSNotFound) [self updateSelection];
}

- (void)refresh {
	if (_needsReload) {
		_needsReload = NO;
		[_collection reloadData];
	}
	[self updateSelection];
}

- (void)cancel {
	[super cancel];
	_needsReload = YES;
	[_thumbnails cancelAllOperations];
}

- (void)reset {
	[super reset];
	[_cache removeAllObjects];
	[_collection reloadData];
}

- (void)updateSelection {
	if (self.index >= self.filenames.count) {
		_collection.selectionIndexPaths = [NSSet set];
		return;
	}
	NSIndexPath *path = [NSIndexPath indexPathForItem:self.index inSection:0];
	_collection.selectionIndexPaths = [NSSet setWithObject:path];
	if (!_selectingWithMouse)
		[_collection scrollToItemsAtIndexPaths:_collection.selectionIndexPaths scrollPosition:NSCollectionViewScrollPositionCenteredHorizontally];
}

- (NSInteger)collectionView:(NSCollectionView *)view numberOfItemsInSection:(NSInteger)section {
	return self.index == NSNotFound ? 0 : self.filenames.count;
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)view itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath {
	DYFilmstripItem *item = [view makeItemWithIdentifier:@"thumbnail" forIndexPath:indexPath];
	if (indexPath.item >= self.filenames.count) return item;
	NSString *path = self.filenames[indexPath.item];
	item.textField.stringValue = path.lastPathComponent;
	item.view.toolTip = path.lastPathComponent;
	item.imageView.image = [_cache objectForKey:path];
	if (!item.imageView.image && self.index != NSNotFound) {
		// Only visible cells request work. A recycled cell must never receive
		// an older decode, even if the user scrolls back to the same filename.
		NSBlockOperation *request = [[NSBlockOperation alloc] init];
		item.request = request;
		__weak DYFilmstripItem *weakItem = item;
		__weak NSOperation *weakRequest = request;
		[request addExecutionBlock:^{
			@autoreleasepool {
				NSImage *image = FilmstripThumbnail(path);
				NSOperation *operation = weakRequest;
				dispatch_async(dispatch_get_main_queue(), ^{
					DYFilmstripItem *cell = weakItem;
					if (operation.cancelled || cell.request != operation) return;
					if (image) [self->_cache setObject:image forKey:path];
					cell.imageView.image = image ?: [NSImage imageNamed:@"brokendoc.tif"];
					cell.request = nil;
				});
			}
		}];
		[_thumbnails addOperation:request];
	}
	return item;
}

- (void)collectionView:(NSCollectionView *)view didEndDisplayingItem:(NSCollectionViewItem *)item forRepresentedObjectAtIndexPath:(NSIndexPath *)path {
	[((DYFilmstripItem *)item).request cancel];
}

- (BOOL)handleMouseDown:(NSEvent *)event {
	// Let the slideshow keep first responder and its arrow key shortcuts.
	if (self.hidden) return NO;
	NSPoint point = [_collection convertPoint:event.locationInWindow fromView:nil];
	if (!NSPointInRect(point, _collection.visibleRect)) return NO;
	NSIndexPath *path = [_collection indexPathForItemAtPoint:point];
	DYSlideshowOverlays *host = (DYSlideshowOverlays *)self.superview;
	if (path && path.item < self.filenames.count && host.selectIndex) {
		// The host updates the selected index synchronously, before decoding.
		// Keep this thumbnail and its neighbors under the pointer.
		_selectingWithMouse = YES;
		host.selectIndex(path.item);
		_selectingWithMouse = NO;
	}
	return YES;
}
@end
