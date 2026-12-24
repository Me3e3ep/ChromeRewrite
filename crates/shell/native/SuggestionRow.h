// One address suggestion: an icon, the title or search, then its address.
//
// After Chrome's omnibox popup (Chromium main adc13e7, checked 2026-12-23):
//   chrome/browser/ui/views/omnibox/omnibox_match_cell_view.cc: 40-point rows,
//     and ComputeMatchMaxWidths, which gives the first text at least 300 points
//     (or what it needs) before the second gets the rest.
//   chrome/browser/ui/views/omnibox/omnibox_text_view.cc: matches are bold, and
//     addresses use kColorOmniboxResultsUrl (kColorSysPrimary).
//   components/omnibox/browser/autocomplete_controller.cc: pages list the title
//     first. autocomplete_match_classification.cc: pages embolden what was
//     typed, searches embolden what was not.
//   components/omnibox/browser/autocomplete_match.cc GetVectorIcon: a magnifier
//     for a search, a clock for a past search, a star for a bookmark and a
//     globe for any other page.
//   components/omnibox/browser/omnibox_edit_model.cc GetMatchIcon: a page's
//     own icon comes before all of these, also for a bookmark.
static const CGFloat SuggestionRowHeight=40, SuggestionMinSecondary=40;

@interface SuggestionRow : NSButton
@property(nonatomic) CGFloat iconCenter, textLeft;
@property(nonatomic) BOOL current;
@property(nonatomic,copy,readonly) NSAttributedString *primary, *secondary;
// `item` holds url and kind ("search", "history", "bookmark"), and optionally
// title, past (a search made earlier in this window) and address (shown
// instead of the shortened url, and instead of the title if only one fits).
-(void)showItem:(NSDictionary *)item typed:(NSString *)typed font:(NSFont *)font;
// Widths for the two texts in `available` points, less the separator's.
+(void)fitPrimary:(CGFloat *)primary secondary:(CGFloat *)secondary separator:(CGFloat)separator available:(CGFloat)available;
@end

@implementation SuggestionRow {
    NSAttributedString *_separator;
    NSString *_symbol;
    BOOL _addressMatters;
    BOOL _hovered;
}
-(BOOL)isFlipped { return YES; }
-(void)setCurrent:(BOOL)current { if (current==_current) return; _current=current; self.needsDisplay=YES; }
-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas.copy) if (area.owner==self) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
-(void)mouseEntered:(NSEvent *)event { _hovered=YES; self.needsDisplay=YES; }
-(void)mouseExited:(NSEvent *)event { _hovered=NO; self.needsDisplay=YES; }
+(void)fitPrimary:(CGFloat *)primary secondary:(CGFloat *)secondary separator:(CGFloat)separator available:(CGFloat)available {
    CGFloat first=*primary, second=*secondary, room=available-separator;
    if (second<=0 || room<=0) { *primary=MIN(first,MAX(0,available)); *secondary=0; return; }
    if (first+second<=room) return;
    *primary=MIN(MIN(MAX(MAX(ceil(room/2),room-second),300),first),room);
    *secondary=MIN(second,room-*primary);
    // Chrome keeps even a sliver. A lone ellipsis says nothing, so drop it.
    if (*secondary<MIN(second,SuggestionMinSecondary)) { *primary=MIN(first,available); *secondary=0; }
}
-(void)showItem:(NSDictionary *)item typed:(NSString *)typed font:(NSFont *)font {
    BOOL search=[item[@"kind"] isEqual:@"search"];
    NSString *url=item[@"url"] ?: @"", *title=item[@"title"] ?: @"", *address=item[@"address"] ?: ShellDisplayURL(url);
    NSFont *bold=[NSFont boldSystemFontOfSize:font.pointSize];
    NSAttributedString *(^text)(NSString *,ThemeColorName)=^NSAttributedString *(NSString *string, ThemeColorName color) {
        return [[NSAttributedString alloc] initWithString:string attributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:ThemeColor(color)}];
    };
    NSAttributedString *(^page)(NSString *,ThemeColorName)=^NSAttributedString *(NSString *string, ThemeColorName color) {
        NSMutableAttributedString *styled=[text(string,color) mutableCopy];
        [styled addAttribute:NSFontAttributeName value:bold range:ShellTypedRange(string,typed)];
        return styled;
    };
    if (search) {
        NSMutableAttributedString *query=[text(url,ThemePopupText) mutableCopy];
        NSRange match=ShellTypedRange(url,typed);
        if (match.length && match.length<url.length) {
            [query addAttribute:NSFontAttributeName value:bold range:NSMakeRange(0,url.length)];
            [query addAttribute:NSFontAttributeName value:font range:match];
        }
        _primary=query;
        _secondary=text(@"Google Search",ThemePopupSecondary);
    } else if (title.length) {
        _primary=page(title,ThemePopupText);
        _secondary=page(address,ThemeAccent);
    } else {
        _primary=page(address,ThemeAccent);
        _secondary=nil;
    }
    _addressMatters=item[@"address"]!=nil;
    _separator=text(@" - ",ThemePopupSecondary);
    NSImage *site=search ? nil : [item[@"kind"] isEqual:@"bookmark"] ? bestIcon(url,nil) : siteIcon([NSURL URLWithString:url]);
    self.image=site;
    _symbol=site ? nil : search ? (item[@"past"] ? @"clock" : @"magnifyingglass") : [item[@"kind"] isEqual:@"bookmark"] ? @"star" : @"globe";
    self.accessibilityLabel=_secondary ? [NSString stringWithFormat:@"%@, %@",_primary.string,_secondary.string] : _primary.string;
    self.needsDisplay=YES;
}
-(void)drawRect:(NSRect)dirty {
    if (self.current || _hovered || self.highlighted) {
        [ThemeColor(self.current || self.highlighted ? ThemePressed : ThemeHover) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:8 yRadius:8] fill];
    }
    CGFloat height=NSHeight(self.bounds);
    if (_symbol) drawCentered(tintedSymbol(_symbol,14,NSFontWeightRegular,ThemeResolved(ThemePopupSecondary,self.effectiveAppearance)),NSMakePoint(self.iconCenter,height/2));
    else [self.image drawInRect:NSMakeRect(self.iconCenter-8,(height-16)/2,16,16) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    CGFloat x=self.textLeft, first=ceil(_primary.size.width), second=ceil(_secondary.size.width), gap=ceil(_separator.size.width);
    [SuggestionRow fitPrimary:&first secondary:&second separator:gap available:NSWidth(self.bounds)-x-10];
    NSAttributedString *leading=_primary;
    // An inline completion's destination is what Return opens, so it is never
    // the text that gives way.
    if (_addressMatters && _secondary.length && second<ceil(_secondary.size.width)) {
        leading=_secondary; first=MIN(ceil(leading.size.width),NSWidth(self.bounds)-x-10); second=0;
    }
    CGFloat line=ceil(_primary.size.height);
    void (^draw)(NSAttributedString *,CGFloat,CGFloat)=^(NSAttributedString *text, CGFloat left, CGFloat width) {
        [text drawWithRect:NSMakeRect(left,round((height-line)/2),width,line)
                   options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingTruncatesLastVisibleLine context:nil];
    };
    draw(leading,x,first);
    if (second<=0) return;
    draw(_separator,x+first,gap);
    draw(_secondary,x+first+gap,second);
}
@end
