#import "DYSlideshowOverlays.h"

static const CGFloat EdgeWidth = 20;

@implementation DYSlideshowPanel
- (instancetype)initWithFilenames:(DYRandomizableArray *)filenames {
	if ((self = [super initWithFrame:NSZeroRect])) {
		_filenames = filenames;
		_index = NSNotFound;
		self.material = NSVisualEffectMaterialHUDWindow;
		self.blendingMode = NSVisualEffectBlendingModeWithinWindow;
		self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
		self.state = NSVisualEffectStateActive;
	}
	return self;
}

- (void)setIndex:(NSUInteger)index {
	if (index == _index) return;
	_index = index;
	[self refresh];
}

- (void)refresh {}
- (void)cancel { _index = NSNotFound; }
- (void)reset { [self cancel]; }
- (BOOL)handleMouseDown:(NSEvent *)event { return NO; }
@end

@implementation DYSlideshowOverlays {
	NSUInteger _index;
	NSView *_topEdge, *_rightEdge;
	DYFilmstrip *_strip;
	DYSlideshowPanel *_drawer, *_openPanel;
	CGFloat _stripHeight, _drawerWidth;
}

- (instancetype)initWithFrame:(NSRect)frame filenames:(DYRandomizableArray *)filenames {
	if ((self = [super initWithFrame:frame])) {
		_index = NSNotFound;
		self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		self.wantsLayer = YES;
		self.layer.masksToBounds = YES;
		self.hidden = YES;
		_topEdge = [self addTrigger];
		_stripHeight = 130;
		_strip = [[DYFilmstrip alloc] initWithFilenames:filenames];
		[self addSubview:_strip];

		_rightEdge = [self addTrigger];
		_drawerWidth = 280;
		_drawer = [[DYExifDrawer alloc] initWithFilenames:filenames];
		[self addSubview:_drawer];
		[self layoutPanels];
	}
	return self;
}

- (NSView *)addTrigger {
	// InVisibleRect ignores the tracking rect. Give each edge its own view,
	// independent of the moving HUD, so crossing into it never loses tracking.
	NSView *edge = [[NSView alloc] initWithFrame:NSZeroRect];
	[edge addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
		options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
		owner:self userInfo:nil]];
	[self addSubview:edge];
	return edge;
}

- (BOOL)panelOpen { return _openPanel != nil; }

- (NSView *)hitTest:(NSPoint)point {
	if (!_openPanel || self.hidden || !NSPointInRect([self convertPoint:point fromView:self.superview], _openPanel.frame))
		return nil;
	return [super hitTest:point];
}

- (void)setTopInset:(CGFloat)topInset {
	_topInset = topInset;
	_drawer.needsLayout = YES;
	[self layoutPanels];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
	[self layoutPanels];
}

- (NSRect)frameForPanel:(NSView *)panel open:(BOOL)open {
	CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
	if (panel == _strip) {
		CGFloat height = MIN(h, _stripHeight + _topInset);
		return NSMakeRect(0, open ? h - height : h, w, height);
	}
	CGFloat width = MIN(w, _drawerWidth);
	return NSMakeRect(open ? w - width : w, 0, width, h);
}

- (void)layoutTriggers {
	// Expand the active tracking area to the panel's final bounds immediately,
	// including during the slide-in animation.
	NSRect top = [self frameForPanel:_strip open:YES];
	NSRect right = [self frameForPanel:_drawer open:YES];
	if (_openPanel != _strip) {
		// Start below the camera housing, so a fast sweep to the very
		// top and a deliberate hover below the notch both work.
		top.size.height = MIN(NSHeight(self.bounds), EdgeWidth + _topInset);
		top.origin.y = NSHeight(self.bounds) - top.size.height;
	}
	if (_openPanel != _drawer) {
		right.origin.x = NSWidth(self.bounds) - EdgeWidth;
		right.size.width = EdgeWidth;
	}
	_topEdge.frame = top;
	_rightEdge.frame = right;
}

- (void)layoutPanels {
	[self layoutTriggers];
	_drawer.frame = [self frameForPanel:_drawer open:_openPanel == _drawer];
	_strip.frame = [self frameForPanel:_strip open:_openPanel == _strip];
}

- (BOOL)handleMouseDown:(NSEvent *)event {
	return !self.hidden && [_openPanel handleMouseDown:event];
}

- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event { [self mouseMoved:event]; }

- (void)mouseMoved:(NSEvent *)event {
	// The tracking areas exclude drags and the window forwards only mouseMoved.
	// Sampling global button state here can discard an already queued crossing.
	if (self.hidden || !self.window.isKeyWindow) return;
	NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
	// AppKit can report the exact upper or right coordinate of a display.
	// NSPointInRect excludes those edges. Count them, but never clamp points
	// that are actually outside the window on another display.
	if (p.x == NSMaxX(self.bounds)) p.x = nextafter(p.x, 0);
	if (p.y == NSMaxY(self.bounds)) p.y = nextafter(p.y, 0);
	if (_openPanel && NSPointInRect(p, [self frameForPanel:_openPanel open:YES])) return;

	DYSlideshowPanel *panel = nil;
	if (_topEdge && NSPointInRect(p, _topEdge.frame)) panel = _strip;
	else if (_rightEdge && NSPointInRect(p, _rightEdge.frame)) panel = _drawer;
	if (panel == _openPanel) return;

	[_openPanel cancel];
	_openPanel = panel;
	[self layoutTriggers];
	if (panel) {
		[NSCursor setHiddenUntilMouseMoves:NO];
		[NSCursor.arrowCursor set];
		panel.index = _index;
	}
	[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
		context.duration = 0.18;
		_drawer.animator.frame = [self frameForPanel:_drawer open:panel == _drawer];
		_strip.animator.frame = [self frameForPanel:_strip open:panel == _strip];
	}];
}

- (void)dismiss {
	self.hidden = YES;
	_openPanel = nil;
	_index = NSNotFound;
	[_strip reset];
	[_drawer reset];
	[self layoutPanels];
}

- (void)showIndex:(NSUInteger)index {
	if (index != _index && _openPanel != _strip)
		[_strip prepareForIndex:index];
	_index = index;
	_openPanel.index = index;
}

- (void)reloadData {
	[_strip reset];
	[_drawer reset];
	_openPanel.index = _index;
}
@end
