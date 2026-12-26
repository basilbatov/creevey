#import "DYSlideshowOverlays.h"
#import "DYCarbonGoodies.h"
#import "DYExiftags.h"

@implementation DYExifDrawer {
	NSScrollView *_metadataScroll;
	NSTextView *_metadata;
	NSOperationQueue *_properties;
}

- (instancetype)initWithFilenames:(DYRandomizableArray *)filenames {
	if ((self = [super initWithFilenames:filenames])) {
		_properties = [[NSOperationQueue alloc] init];
		_properties.maxConcurrentOperationCount = 1;
		_metadataScroll = [NSTextView scrollableTextView];
		_metadataScroll.drawsBackground = NO;
		_metadataScroll.autohidesScrollers = YES;
		_metadata = _metadataScroll.documentView;
		_metadata.drawsBackground = NO;
		_metadata.editable = NO;
		_metadata.selectable = NO;
		_metadata.textContainerInset = NSMakeSize(15, 20);
		[self addSubview:_metadataScroll];
	}
	return self;
}

- (void)layout {
	[super layout];
	DYSlideshowOverlays *host = (DYSlideshowOverlays *)self.superview;
	_metadataScroll.frame = NSMakeRect(0, 0, NSWidth(self.bounds), MAX(0, NSHeight(self.bounds) - host.topInset));
}

- (void)cancel {
	[super cancel];
	[_properties cancelAllOperations];
}

- (void)refresh {
	[_properties cancelAllOperations];
	_metadata.string = @"";
	if (self.index >= self.filenames.count) return;
	NSString *path = self.filenames[self.index];
	[self displayMetadata:nil forPath:path];
	NSBlockOperation *request = [[NSBlockOperation alloc] init];
	__weak NSOperation *weakRequest = request;
	[request addExecutionBlock:^{
		NSArray *fields = [DYExiftags summaryForFile:ResolveAliasToPath(path)];
		NSOperation *operation = weakRequest;
		dispatch_async(dispatch_get_main_queue(), ^{
			if (operation.cancelled ||
				self.index >= self.filenames.count || ![path isEqual:self.filenames[self.index]]) return;
			[self displayMetadata:fields forPath:path];
		});
	}];
	[_properties addOperation:request];
}

- (void)displayMetadata:(NSArray<NSArray<NSString *> *> *)fields forPath:(NSString *)path {
	NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
	void (^append)(NSString *, CGFloat, NSFontWeight, NSColor *, CGFloat) =
	^(NSString *line, CGFloat size, NSFontWeight weight, NSColor *color, CGFloat spacing) {
		NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
		style.paragraphSpacing = spacing;
		[text appendAttributedString:[[NSAttributedString alloc] initWithString:[line stringByAppendingString:@"\n"]
			attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:size weight:weight],
				NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style}]];
	};
	NSColor *secondary = [NSColor colorWithWhite:1 alpha:.68];
	append(path.lastPathComponent, 17, NSFontWeightSemibold, NSColor.whiteColor, 19);
	for (NSArray *field in fields) {
		append(field[0], 11, NSFontWeightMedium, secondary, 2);
		append(field[1], 14, NSFontWeightRegular, NSColor.whiteColor, 13);
	}
	if (!fields.count)
		append(fields ? NSLocalizedString(@"No metadata available", @"") : NSLocalizedString(@"Reading metadata…", @""), 13, NSFontWeightRegular, secondary, 0);
	[_metadata.textStorage setAttributedString:text];
	[_metadata scrollRangeToVisible:NSMakeRange(0, 0)];
}

@end
