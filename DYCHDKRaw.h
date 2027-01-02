@import Cocoa;

// Headerless CHDK sensor dumps. A normal Canon CRW or DNG returns nil.
@interface DYCHDKRaw : NSObject
+ (instancetype)rawAtPath:(NSString *)path;
+ (instancetype)rawAtPath:(NSString *)path lookForCompanion:(BOOL)lookForCompanion;
@property (nonatomic, readonly) NSSize pixelSize;
@property (nonatomic, readonly) NSString *jpegPath;
@property (nonatomic, readonly) NSDictionary *properties;
- (CGImageSourceRef)createImageSource CF_RETURNS_RETAINED;
- (CGImageRef)createThumbnail:(NSUInteger)maxLength applyOrientation:(BOOL)rotate CF_RETURNS_RETAINED;
@end
