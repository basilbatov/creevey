#import "TestSupport.h"
#import "DYExiftags.h"

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	NSString *a = files[8], *b = files[9], *raw = files[11];
	NSMutableArray *values = [NSMutableArray array];
	for (NSArray *field in [DYExiftags summaryForFile:a]) [values addObject:field[1]];
	for (NSString *value in @[@"Example 50", @"Prime 35", @"35 mm", @"52 mm", @"f/2.8", @"1/250s",
			@"400", @"-0.7 EV", @"Pattern", @"Auto", @"3200 × 2400 px"])
		NSCAssert([values containsObject:value], @"Missing %@ in %@", value, values);
	NSString *rawTags = [DYExiftags tagsForFile:raw moreTags:NO];
	for (NSString *value in @[@"Example Test RAW", @"Prime 35", @"35 mm", @"52 mm", @"f/2.8", @"1/250s",
			@"400", @"-0.7 EV", @"Pattern", @"Auto", @"640 × 480 px"])
		NSCAssert([rawTags containsString:value], @"Missing %@ in %@", value, rawTags);
	NSCAssert([[DYExiftags tagsForFile:b moreTags:NO] containsString:@"2.5s"], @"Long exposure");
	NSCAssert(![DYExiftags summaryForFile:[a stringByAppendingString:@".missing"]].count, @"Missing photo");
}
