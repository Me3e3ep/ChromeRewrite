// Selected-view search only. PDFKit streams matches without a synchronous full-document scan.
@interface PDFPageFind : NSObject
@property(nonatomic,weak) PDFView *view;
@property(nonatomic,weak) ShellView *shell;
@property(nonatomic,weak) PDFDocument *document;
@property(nonatomic,strong) NSMutableArray<PDFSelection *> *matches;
@property(nonatomic) NSInteger index;
@property(nonatomic,weak) PDFSelection *highlight;
@property(nonatomic,copy) NSString *highlightText;
@property(nonatomic,copy) void (^result)(NSInteger ordinal, NSInteger total);
-(void)clear;
-(void)search:(NSString *)query direction:(NSInteger)direction result:(void (^)(NSInteger, NSInteger))result;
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
    NSUInteger count=self.matches.count;
    if (count==2000) [self.shell setFindLimitReached:YES];
    if (count==1) [self highlightMatch:selection];
    // The count grows while PDFKit streams matches; report the first and
    // then every 50th, and the final total when the search ends.
    if ((count==1 || count%50==0) && self.result) self.result(self.index+1,count);
}
-(void)ended:(NSNotification *)note {
    NSUInteger count=self.matches.count;
    if (self.result) self.result(count ? self.index+1 : 0,count);
}
-(void)search:(NSString *)query direction:(NSInteger)direction result:(void (^)(NSInteger, NSInteger))result {
    if (direction==2 || !query.length) { [self clear]; return; }
    if (direction && self.matches.count) {
        NSInteger count=self.matches.count;
        self.index=(self.index+direction+count)%count;
        PDFSelection *selection=self.matches[self.index];
        [self highlightMatch:selection]; result(self.index+1,count); return;
    }
    PDFView *view=self.view;
    [self clear]; self.view=view; self.document=view.document;
    if (!self.document) { result(0,0); return; }
    self.matches=[NSMutableArray array]; self.index=0; self.result=result;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(found:) name:PDFDocumentDidFindMatchNotification object:self.document];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(ended:) name:PDFDocumentDidEndFindNotification object:self.document];
    [self.document beginFindString:query withOptions:NSCaseInsensitiveSearch];
}
@end
// Match count and active ordinal for WebKit pages, like Chrome's "n/m". WebKit
// finds and selects the match with findString:withConfiguration:; this script
// counts the same visible text in an isolated world, so pages can neither see
// nor alter it. Text nodes join within a block and break between blocks, so
// "Fo<b>x</b>" matches and hidden text does not. Whitespace runs collapse as
// rendered. Frames and shadow roots are not counted.
static NSString *const FindCountScript = @
    "const q = String(query).toLowerCase().replace(/\\s+/g, ' ');\n"
    "const root = document.body || document.documentElement;\n"
    "if (!q || !root) return [0, 0];\n"
    "const sel = getSelection();\n"
    "const range = sel && sel.rangeCount ? sel.getRangeAt(0) : null;\n"
    "const styles = new Map();\n"
    "const blockOf = (el) => {\n"
    "  for (let e = el; e && e !== root; e = e.parentElement) {\n"
    "    let d = styles.get(e);\n"
    "    if (d === undefined) { d = getComputedStyle(e).display; styles.set(e, d); }\n"
    "    if (!d.startsWith('inline') && d !== 'contents') return e;\n"
    "  }\n"
    "  return root;\n"
    "};\n"
    "const skip = new Set(['script', 'style', 'noscript', 'template', 'title']);\n"
    "const visible = (el) => el.checkVisibility ? el.checkVisibility({visibilityProperty: true}) : el.getClientRects().length > 0;\n"
    "const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {acceptNode(n) {\n"
    "  const p = n.parentElement;\n"
    "  return p && n.data.length && !skip.has(p.localName) && visible(p) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;\n"
    "}});\n"
    "let text = '', last = null, at = -1;\n"
    "for (let n; (n = walker.nextNode()) && text.length < 4000000;) {\n"
    "  const block = blockOf(n.parentElement);\n"
    "  if (last && block !== last) text += '\\n';\n"
    "  last = block;\n"
    "  const data = n.data, mark = range && range.startContainer === n ? range.startOffset : -1;\n"
    "  for (let i = 0; i < data.length; i++) {\n"
    "    if (i === mark) at = text.length;\n"
    "    const c = data[i];\n"
    "    if (/\\s/.test(c)) { if (text.length && !text.endsWith(' ') && !text.endsWith('\\n')) text += ' '; }\n"
    "    else text += c.toLowerCase();\n"
    "  }\n"
    "}\n"
    "let total = 0, ordinal = 0;\n"
    "for (let i = text.indexOf(q); i >= 0; i = text.indexOf(q, i + q.length)) {\n"
    "  total++;\n"
    "  if (at >= 0 && i <= at) ordinal = total;\n"
    "}\n"
    "return [ordinal, total];\n";

static WKContentWorld *FindWorld(void) {
    static WKContentWorld *world;
    if (!world) world=[WKContentWorld worldWithName:@"ChromeRewriteFind"];
    return world;
}

static void bindFind(ShellView *shell, NSView *view) {
    if ([view isKindOfClass:WKWebView.class]) {
        __weak WKWebView *web=(WKWebView *)view;
        shell.findHandler=^(NSString *query, NSInteger direction, void (^result)(NSInteger, NSInteger)) {
            WKWebView *current=web;
            if (!current) { result(0,0); return; }
            if (direction==2) {
                WKFindConfiguration *config=[WKFindConfiguration new];
                [current findString:@"" withConfiguration:config completionHandler:^(WKFindResult *r){}]; return;
            }
            WKFindConfiguration *config=[WKFindConfiguration new];
            config.caseSensitive=NO; config.wraps=YES; config.backwards=direction<0;
            NSURL *url=current.URL;
            [current findString:query withConfiguration:config completionHandler:^(WKFindResult *r) {
                WKWebView *live=web;
                if (!live || (url && ![url isEqual:live.URL])) { result(0,0); return; }
                if (!r.matchFound) { result(0,0); return; }
                [live callAsyncJavaScript:FindCountScript arguments:@{@"query":query} inFrame:nil inContentWorld:FindWorld()
                        completionHandler:^(id value, NSError *error) {
                    NSArray *pair=[value isKindOfClass:NSArray.class] ? value : nil;
                    if (error || pair.count!=2 || ![pair[0] isKindOfClass:NSNumber.class] || ![pair[1] isKindOfClass:NSNumber.class]) {
                        result(0,-1); return;  // Found, count unavailable.
                    }
                    NSInteger ordinal=[pair[0] integerValue], total=[pair[1] integerValue];
                    // WebKit matched text the count cannot see (a frame or shadow root).
                    result(ordinal,total>0 ? total : -1);
                }];
            }];
        };
    } else if ([view isKindOfClass:PDFView.class]) {
        PDFPageFind *finder=[PDFPageFind new]; finder.view=(PDFView *)view; finder.shell=shell;
        shell.findHandler=^(NSString *query, NSInteger direction, void (^result)(NSInteger, NSInteger)) {
            [finder search:query direction:direction result:result];
        };
    } else shell.findHandler=nil;
}
