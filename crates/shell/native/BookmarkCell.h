// Bookmarks bar buttons sized as Chrome's: at most 150 points wide with six
// points at each end. Only a folder has an icon, so only a folder makes room
// for one, and a title that does not fit ends in an ellipsis.
static const CGFloat BookmarkMaxWidth=150, BookmarkInset=6, BookmarkIconRoom=22, BookmarkGap=4;
@interface BookmarkCell : NSButtonCell
@end
@implementation BookmarkCell
-(NSRect)imageRectForBounds:(NSRect)bounds {
    NSSize size=self.image.size;
    return NSMakeRect(NSMinX(bounds)+BookmarkInset,NSMidY(bounds)-size.height/2,size.width,size.height);
}
-(NSRect)titleRectForBounds:(NSRect)bounds {
    CGFloat left=BookmarkInset+(self.image ? BookmarkIconRoom : 0), height=ceil(self.attributedTitle.size.height);
    return NSMakeRect(NSMinX(bounds)+left,floor(NSMidY(bounds)-height/2),MAX(1,NSWidth(bounds)-left-BookmarkInset),height);
}
-(void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view {
    if (self.image) [self drawImage:self.image withFrame:[self imageRectForBounds:frame] inView:view];
    [self drawTitle:self.attributedTitle withFrame:[self titleRectForBounds:frame] inView:view];
}
@end
// The width a title needs, before the cap.
static CGFloat bookmarkWidth(NSString *title, BOOL folder, NSFont *font) {
    return ceil([title sizeWithAttributes:@{NSFontAttributeName:font}].width)+1+2*BookmarkInset+(folder ? BookmarkIconRoom : 0);
}
