// Selected-view search only. PDFKit streams matches without a synchronous full-document scan.
@interface PDFPageFind : NSObject
@property(nonatomic,weak) PDFView *view;
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,weak) PDFDocument *document;
@property(nonatomic,strong) NSMutableArray<PDFSelection *> *matches;
@property(nonatomic) NSInteger index;
@property(nonatomic,weak) PDFSelection *highlight;
@property(nonatomic,copy) NSString *highlightText;
@property(nonatomic,copy) void (^result)(BOOL);
-(void)clear;
-(void)search:(NSString *)query direction:(NSInteger)direction result:(void (^)(BOOL))result;
@end
@implementation PDFPageFind
-(void)clear {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self.shell setFindLimitReached:NO];
    [self.document cancelFindString];
    // The user may have selected different text while Find was still open.
    if (self.highlight && self.view.currentSelection == self.highlight &&
        [self.highlight.string isEqual:self.highlightText])
        [self.view setCurrentSelection:nil animate:NO];
    self.highlight=nil; self.highlightText=nil;
    self.document=nil; self.matches=nil; self.result=nil;
}
-(void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
-(void)highlightMatch:(PDFSelection *)selection {
    [self.view setCurrentSelection:selection animate:YES];
    self.highlight=self.view.currentSelection;
    self.highlightText=self.highlight.string;
    [self.view scrollSelectionToVisible:nil];
}
-(void)found:(NSNotification *)note {
    PDFSelection *selection=note.userInfo[PDFDocumentFoundSelectionKey];
    if (!selection || self.matches.count>=2000) return;
    [self.matches addObject:selection];
    if (self.matches.count==2000) [self.shell setFindLimitReached:YES];
    if (self.matches.count==1) {
        [self highlightMatch:selection];
        if (self.result) self.result(YES);
    }
}
-(void)ended:(NSNotification *)note {
    if (!self.matches.count && self.result) self.result(NO);
}
-(void)search:(NSString *)query direction:(NSInteger)direction result:(void (^)(BOOL))result {
    if (direction==2 || !query.length) { [self clear]; return; }
    if (direction && self.matches.count) {
        NSInteger count=self.matches.count;
        self.index=(self.index+direction+count)%count;
        PDFSelection *selection=self.matches[self.index];
        [self highlightMatch:selection]; result(YES); return;
    }
    PDFView *view=self.view;
    [self clear]; self.view=view; self.document=view.document;
    if (!self.document) { result(NO); return; }
    self.matches=[NSMutableArray array]; self.index=0; self.result=result;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(found:) name:PDFDocumentDidFindMatchNotification object:self.document];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(ended:) name:PDFDocumentDidEndFindNotification object:self.document];
    [self.document beginFindString:query withOptions:NSCaseInsensitiveSearch];
}
@end
static void bindFind(ShellView *shell, NSView *view) {
    if ([view isKindOfClass:WKWebView.class]) {
        __weak WKWebView *web=(WKWebView *)view;
        shell.findHandler=^(NSString *query, NSInteger direction, void (^result)(BOOL)) {
            WKWebView *current=web;
            if (!current) { result(NO); return; }
            if (direction==2) {
                WKFindConfiguration *config=[WKFindConfiguration new];
                [current findString:@"" withConfiguration:config completionHandler:^(WKFindResult *r){}]; return;
            }
            WKFindConfiguration *config=[WKFindConfiguration new];
            config.caseSensitive=NO; config.wraps=YES; config.backwards=direction<0;
            NSURL *url=current.URL;
            [current findString:query withConfiguration:config completionHandler:^(WKFindResult *r) {
                result((!url || [url isEqual:web.URL]) && r.matchFound);
            }];
        };
    } else if ([view isKindOfClass:PDFView.class]) {
        PDFPageFind *finder=[PDFPageFind new]; finder.view=(PDFView *)view; finder.shell=shell;
        shell.findHandler=^(NSString *query, NSInteger direction, void (^result)(BOOL)) {
            [finder search:query direction:direction result:result];
        };
    } else shell.findHandler=nil;
}
