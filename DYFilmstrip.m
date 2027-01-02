#import "DYSlideshowOverlays.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import "DYCarbonGoodies.h"
#import "DYCHDKRaw.h"
#import "DYImageSource.h"

@interface DYFilmstripItem : NSCollectionViewItem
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
	self.representedObject = nil;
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

// NSURLCache manages disk space and eviction. The private URLs below are
// only keys for local data. No URL session or network request is made.
static NSURLCache *FilmstripDiskCache(void) {
	static NSURLCache *cache;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
		if (!bundleID) return;
		NSURL *base = [NSFileManager.defaultManager URLForDirectory:NSCachesDirectory inDomain:NSUserDomainMask
			appropriateForURL:nil create:YES error:nil];
		if (!base) return;
		NSURL *folder = [[base URLByAppendingPathComponent:bundleID] URLByAppendingPathComponent:@"Filmstrip"];
		cache = [[NSURLCache alloc] initWithMemoryCapacity:2 * 1024 * 1024 diskCapacity:128 * 1024 * 1024 directoryURL:folder];
	});
	return cache;
}

static NSURLRequest *ThumbnailKey(NSURL *url) {
	struct stat file;
	if (stat(url.fileSystemRepresentation, &file) || !S_ISREG(file.st_mode) || !file.st_size) return nil;
	// A replacement, in-place edit or orientation change must miss the cache.
	// Keep filenames and folder paths out of the on-disk index.
	NSString *version = [NSString stringWithFormat:@"%llu/%lld/%ld.%ld/%ld.%ld/%@",
		file.st_ino, file.st_size, file.st_mtimespec.tv_sec, file.st_mtimespec.tv_nsec,
		file.st_ctimespec.tv_sec, file.st_ctimespec.tv_nsec, url.path];
	NSData *key = [version dataUsingEncoding:NSUTF8StringEncoding];
	unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(key.bytes, (CC_LONG)key.length, bytes);
	NSString *digest = [[NSData dataWithBytes:bytes length:sizeof(bytes)] base64EncodedStringWithOptions:0];
	return [NSURLRequest requestWithURL:[NSURL URLWithString:[@"filmstrip://v1/" stringByAppendingString:digest]]];
}

static CGImageRef CopyCachedThumbnail(NSURLCache *cache, NSURLRequest *key) {
	NSData *data = [cache cachedResponseForRequest:key].data;
	if (!data) return NULL;
	CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
	if (!source) return NULL;
	NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES};
	CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)options);
	CFRelease(source);
	return image;
}

static void StoreThumbnail(NSURLCache *cache, NSURLRequest *key, CGImageRef image) {
	// Encode just the small, already oriented image. Do not copy source metadata.
	CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
	BOOL opaque = alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaNoneSkipLast;
	NSMutableData *data = [NSMutableData data];
	CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
		opaque ? CFSTR("public.jpeg") : CFSTR("public.png"), 1, NULL);
	if (!dest) return;
	NSDictionary *options = @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.9};
	CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)options);
	BOOL ok = CGImageDestinationFinalize(dest);
	CFRelease(dest);
	if (!ok) return;
	NSURLResponse *response = [[NSURLResponse alloc] initWithURL:key.URL MIMEType:opaque ? @"image/jpeg" : @"image/png"
		expectedContentLength:data.length textEncodingName:nil];
	[cache storeCachedResponse:[[NSCachedURLResponse alloc] initWithResponse:response data:data] forRequest:key];
}

static CGImageRef CreateImageIOThumbnail(NSURL *url) {
	NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCache: @NO};
	CGImageSourceRef source = DYCreateImageSourceWithURL(url, (__bridge CFDictionaryRef)options);
	if (!source) return NULL;
	// Prefer the camera's preview. Forcing a new thumbnail can develop the
	// entire RAW file just to paint a 104-point cell.
	NSDictionary *settings = @{
		(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageIfAbsent: @YES,
		(__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
		(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @200,
		(__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES
	};
	size_t index = CGImageSourceGetPrimaryImageIndex(source);
	CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, index, (__bridge CFDictionaryRef)settings);
	if (!thumb) {
		// Some files contain a broken embedded thumbnail but a usable image.
		NSMutableDictionary *fallback = settings.mutableCopy;
		[fallback removeObjectForKey:(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageIfAbsent];
		fallback[(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways] = @YES;
		thumb = CGImageSourceCreateThumbnailAtIndex(source, index, (__bridge CFDictionaryRef)fallback);
	}
	CFRelease(source);
	return thumb;
}

@implementation DYFilmstrip (ImageIO)
+ (NSImage *)imageIOThumbnailAtURL:(NSURL *)url cache:(NSURLCache *)cache {
	DYCHDKRaw *raw = [DYCHDKRaw rawAtPath:url.path];
	// A paired CRW can reuse the camera JPEG's cached preview. If the JPEG
	// changes or disappears, the key changes before we consult the cache.
	NSURL *preview = raw.jpegPath ? [NSURL fileURLWithPath:raw.jpegPath] : url;
	NSURLRequest *key = cache ? ThumbnailKey(preview) : nil;
	CGImageRef thumb = key ? CopyCachedThumbnail(cache, key) : NULL;
	if (!thumb) {
		thumb = raw && !raw.jpegPath ? [raw createThumbnail:200 applyOrientation:YES] : CreateImageIOThumbnail(preview);
		if (thumb && key) StoreThumbnail(cache, key, thumb);
		// Never store RAW pixels under the key of a damaged JPEG.
		if (!thumb && raw.jpegPath) thumb = [raw createThumbnail:200 applyOrientation:YES];
	}
	if (!thumb) return nil;
	NSImage *image = [[NSImage alloc] initWithCGImage:thumb size:NSZeroSize];
	CGImageRelease(thumb);
	return image;
}
@end

static NSImage *FilmstripThumbnail(NSString *path) {
	NSURL *url = ResolveAliasURL([NSURL fileURLWithPath:path isDirectory:NO]);
	if (IsNotCGImage(url.pathExtension.lowercaseString))
		return [[NSImage alloc] initWithContentsOfURL:url];
	return [DYFilmstrip imageIOThumbnailAtURL:url cache:FilmstripDiskCache()];
}

@interface DYFilmstrip () <NSCollectionViewDataSource, NSCollectionViewDelegate>
@end

@implementation DYFilmstrip {
	BOOL _needsReload, _selectingWithMouse, _updateScheduled;
	NSUInteger _preparation;
	NSScrollView *_stripScroll;
	NSCollectionView *_collection;
	NSOperationQueue *_thumbnails;
	NSMutableDictionary<NSString *, NSBlockOperation *> *_requests;
	NSCache<NSString *, NSImage *> *_cache;
}

- (instancetype)initWithFilenames:(DYRandomizableArray *)filenames {
	if ((self = [super initWithFilenames:filenames])) {
		_needsReload = YES;
		_thumbnails = [[NSOperationQueue alloc] init];
		_thumbnails.maxConcurrentOperationCount = 3;
		_thumbnails.qualityOfService = NSQualityOfServiceUserInitiated;
		_requests = [NSMutableDictionary dictionary];
		_cache = [[NSCache alloc] init];
		_cache.countLimit = 320;
		_cache.totalCostLimit = 48 * 1024 * 1024;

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
	_preparation++;
	if (_needsReload) {
		_needsReload = NO;
		[_collection reloadData];
	}
	[self updateSelection];
}

- (void)cancel {
	[super cancel];
	_needsReload = YES;
	_preparation++;
}

- (void)reset {
	[super reset];
	[_thumbnails cancelAllOperations];
	[_requests removeAllObjects];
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
	[self scheduleVisibleThumbnails];
}

- (NSInteger)collectionView:(NSCollectionView *)view numberOfItemsInSection:(NSInteger)section {
	return self.index == NSNotFound ? 0 : self.filenames.count;
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)view itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath {
	DYFilmstripItem *item = [view makeItemWithIdentifier:@"thumbnail" forIndexPath:indexPath];
	if (indexPath.item >= self.filenames.count) return item;
	NSString *path = self.filenames[indexPath.item];
	item.representedObject = path;
	item.textField.stringValue = path.lastPathComponent;
	item.view.toolTip = path.lastPathComponent;
	item.imageView.image = [_cache objectForKey:path];
	return item;
}

- (void)collectionView:(NSCollectionView *)view willDisplayItem:(NSCollectionViewItem *)item forRepresentedObjectAtIndexPath:(NSIndexPath *)path {
	if (item.representedObject) item.imageView.image = [_cache objectForKey:item.representedObject];
	[self scheduleVisibleThumbnails];
}

- (void)prepareForIndex:(NSUInteger)index {
	// Let the main photo load first. Skip intermediate stops during key repeat.
	NSUInteger generation = ++_preparation;
	if (index >= self.filenames.count) return;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
		if (generation != self->_preparation || self.index != NSNotFound || self.isHiddenOrHasHiddenAncestor) return;
		NSCollectionViewFlowLayout *layout = (NSCollectionViewFlowLayout *)self->_collection.collectionViewLayout;
		CGFloat stride = layout.itemSize.width + layout.minimumLineSpacing;
		NSUInteger count = self.filenames.count;
		if (index >= count) return;
		NSUInteger radius = MIN(count / 2, ceil(NSWidth(self.bounds) / (2 * stride)) + 1);
		NSUInteger center = MIN(MAX(index, radius), count - radius - 1);
		[self loadAroundIndex:center radius:radius visible:NO];
	});
}

- (void)scheduleVisibleThumbnails {
	// Wait for AppKit to finish recycling cells and centering the selection.
	// A fast scroll can replace a whole row in one pass.
	if (_updateScheduled) return;
	_updateScheduled = YES;
	dispatch_async(dispatch_get_main_queue(), ^{
		self->_updateScheduled = NO;
		if (self.index == NSNotFound) return;
		NSUInteger first = NSNotFound, last = 0;
		for (NSIndexPath *path in self->_collection.indexPathsForVisibleItems) {
			first = MIN(first, path.item);
			last = MAX(last, path.item);
		}
		if (first == NSNotFound) return;
		NSUInteger center = first + (last - first) / 2;
		[self loadAroundIndex:center radius:last - center visible:YES];
	});
}

- (void)loadAroundIndex:(NSUInteger)center radius:(NSUInteger)radius visible:(BOOL)visible {
	if (center >= self.filenames.count) return;
	// Keep only a few extra cells either side. Never enumerate a large folder.
	NSUInteger reach = radius + (visible ? 4 : 0);
	NSMutableSet *obsolete = [NSMutableSet setWithArray:_requests.allKeys];
	for (NSUInteger distance = 0; distance <= reach; ++distance) {
		BOOL priority = visible && distance <= radius;
		if (center + distance < self.filenames.count) {
			NSString *path = self.filenames[center + distance];
			[obsolete removeObject:path];
			[self requestThumbnail:path visible:priority];
		}
		if (distance && distance <= center) {
			NSString *path = self.filenames[center - distance];
			[obsolete removeObject:path];
			[self requestThumbnail:path visible:priority];
		}
	}
	for (NSString *path in obsolete) {
		[_requests[path] cancel];
		[_requests removeObjectForKey:path];
	}
}

- (void)requestThumbnail:(NSString *)path visible:(BOOL)visible {
	if ([_cache objectForKey:path]) return;
	NSBlockOperation *request = _requests[path];
	if (request) {
		if (visible) request.queuePriority = NSOperationQueuePriorityHigh;
		return;
	}
	request = [[NSBlockOperation alloc] init];
	_requests[path] = request;
	request.queuePriority = visible ? NSOperationQueuePriorityHigh : NSOperationQueuePriorityLow;
	request.qualityOfService = visible ? NSQualityOfServiceUserInitiated : NSQualityOfServiceUtility;
	__weak NSOperation *weakRequest = request;
	[request addExecutionBlock:^{
		@autoreleasepool {
			NSOperation *operation = weakRequest;
			if (operation.cancelled) return;
			NSImage *image = FilmstripThumbnail(path);
			dispatch_async(dispatch_get_main_queue(), ^{
				if (operation.cancelled || self->_requests[path] != operation) return;
				[self->_requests removeObjectForKey:path];
				if (image) [self->_cache setObject:image forKey:path cost:image.size.width * image.size.height * 4];
				// Only touch cells still showing this file, including duplicate entries.
				for (NSCollectionViewItem *item in self->_collection.visibleItems) {
					if ([item.representedObject isEqual:path])
						item.imageView.image = image ?: [NSImage imageNamed:@"brokendoc.tif"];
				}
			});
		}
	}];
	[_thumbnails addOperation:request];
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
