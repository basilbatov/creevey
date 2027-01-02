@import Cocoa;
#import "DYRandomizableArray.h"

@interface DYSlideshowPanel : NSVisualEffectView
@property (nonatomic, readonly) DYRandomizableArray<NSString *> *filenames;
@property (nonatomic) NSUInteger index;
- (instancetype)initWithFilenames:(DYRandomizableArray *)filenames;
- (void)refresh;
- (void)cancel;
- (void)reset;
- (BOOL)handleMouseDown:(NSEvent *)event;
@end

@interface DYFilmstrip : DYSlideshowPanel
- (void)prepareForIndex:(NSUInteger)index;
@end

// Keeps the two edge panels in sync with the slideshow's live, ordered list.
@interface DYSlideshowOverlays : NSView
- (instancetype)initWithFrame:(NSRect)frame filenames:(DYRandomizableArray *)filenames;
@property (nonatomic, copy) void (^selectIndex)(NSUInteger index);
@property (nonatomic) CGFloat topInset;
@property (nonatomic, readonly) BOOL panelOpen;
- (void)showIndex:(NSUInteger)index;
- (BOOL)handleMouseDown:(NSEvent *)event;
- (void)reloadData;
- (void)dismiss;
@end

@interface DYExifDrawer : DYSlideshowPanel
@end
