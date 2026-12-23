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
// counts the same text in an isolated world, so pages can neither see nor
// alter it. It follows WebKit's matching (checked 2026-12-23 against WebKit's
// own results, see FindPageTest.m): case-insensitive; an unaccented query
// matches accented text ("cafe" finds "café") but an accented one needs the
// accent; curly and straight quotes match; compatibility forms fold ("ﬁ").
// Visible text joins within a block and breaks between blocks; whitespace
// runs collapse; text fields, then same-origin frames, are searched after
// the page as WebKit does. Closed <details> and hidden text are skipped.
// Shadow roots and cross-origin frames are not counted: the ordinal is then
// 0 (unknown) when the selection is outside the counted text.
// The folded text is cached until the DOM changes, so Next and Previous only
// locate the selection. Building it is linear in the text length.
static NSString *const FindCountScript = @
    "const S = globalThis.__chromeRewriteFind || (globalThis.__chromeRewriteFind = {built: [], matches: null, observed: new WeakSet()});\n"
    "const QUOTES = {'\\u2018': \"'\", '\\u2019': \"'\", '\\u201a': \"'\", '\\u201b': \"'\", '\\u2032': \"'\",\n"
    "  '\\u201c': '\"', '\\u201d': '\"', '\\u201e': '\"', '\\u201f': '\"', '\\u2033': '\"'};\n"
    "const MARKS = /\\p{M}/gu, folds = S.folds || (S.folds = new Map());\n"
    "const fold = (ch, exact) => {\n"
    "  const c = ch.charCodeAt(0);\n"
    "  if (c < 128) return c >= 65 && c <= 90 ? String.fromCharCode(c + 32) : ch;\n"
    "  const key = (exact ? '1' : '0') + ch;\n"
    "  let f = folds.get(key);\n"
    "  if (f === undefined) {\n"
    "    f = QUOTES[ch] || ch;\n"
    "    f = exact ? f.normalize('NFKC').toLowerCase() : f.normalize('NFKD').replace(MARKS, '').toLowerCase();\n"
    "    folds.set(key, f);\n"
    "  }\n"
    "  return f;\n"
    "};\n"
    "const space = (c) => c === 32 || (c >= 9 && c <= 13) || c === 160 || c === 0x1680 || (c >= 0x2000 && c <= 0x200a) ||\n"
    "  c === 0x2028 || c === 0x2029 || c === 0x202f || c === 0x205f || c === 0x3000;\n"
    // Folds data[0, end) after output state prev; returns [text, prev].
    "const foldRun = (data, end, prev, exact) => {\n"
    "  let out = '';\n"
    "  for (let i = 0; i < end; i++) {\n"
    "    const c = data.charCodeAt(i);\n"
    "    if (space(c)) { if (prev && prev !== ' ' && prev !== '\\n') { out += ' '; prev = ' '; } continue; }\n"
    "    let ch = data[i];\n"
    "    if (c >= 0xd800 && c < 0xdc00 && i + 1 < data.length) { ch = data.substr(i, 2); i++; }\n"
    "    const f = fold(ch, exact);\n"
    "    if (f) { out += f; prev = f[f.length - 1]; }\n"
    "  }\n"
    "  return [out, prev];\n"
    "};\n"
    "const dirty = () => { S.built = []; S.matches = null; };\n"
    "const build = (exact) => {\n"
    "  const parts = [], nodes = new Map(), controls = new Map(), docs = [];\n"
    "  let len = 0, prev = '';\n"
    "  const push = (data, end) => { const r = foldRun(data, end, prev, exact); if (r[0]) { parts.push(r[0]); len += r[0].length; } prev = r[1]; };\n"
    "  const brk = () => { if (prev && prev !== '\\n') { parts.push('\\n'); len++; prev = '\\n'; } };\n"
    "  const skip = new Set(['script', 'style', 'noscript', 'template', 'title', 'select', 'option']);\n"
    "  const fields = new Set(['', 'text', 'search', 'url', 'tel', 'email']);\n"
    "  const walk = (doc) => {\n"
    "    const root = doc.body || doc.documentElement;\n"
    "    if (!root) return;\n"
    "    docs.push(doc);\n"
    "    if (!S.observed.has(doc)) {\n"
    "      S.observed.add(doc);\n"
    "      new MutationObserver(dirty).observe(doc, {subtree: true, childList: true, characterData: true, attributes: true});\n"
    "      doc.addEventListener('input', dirty, true);\n"
    "      if (doc.defaultView) doc.defaultView.addEventListener('resize', dirty);\n"
    "    }\n"
    "    const view = doc.defaultView || window, styles = new Map(), shown = new Map(), frames = [];\n"
    "    const display = (e) => { let d = styles.get(e); if (d === undefined) { d = view.getComputedStyle(e).display; styles.set(e, d); } return d; };\n"
    "    const rendered = (e) => e.checkVisibility ? e.checkVisibility() : display(e) !== 'none';\n"
    "    const visible = (e) => {\n"
    "      let v = shown.get(e);\n"
    "      if (v === undefined) { v = e.checkVisibility ? e.checkVisibility({visibilityProperty: true}) : e.getClientRects().length > 0; shown.set(e, v); }\n"
    "      return v;\n"
    "    };\n"
    "    const blockOf = (e) => {\n"
    "      for (; e && e !== root; e = e.parentElement) { const d = display(e); if (!d.startsWith('inline') && d !== 'contents') return e; }\n"
    "      return root;\n"
    "    };\n"
    "    let last = null;\n"
    "    const walker = doc.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {acceptNode(n) {\n"
    "      if (len >= 4000000) return NodeFilter.FILTER_REJECT;\n"
    "      if (n.nodeType === 3) {\n"
    "        const p = n.parentElement;\n"
    "        if (!p || !n.data.length || (p.localName === 'details' && !p.open)) return NodeFilter.FILTER_REJECT;\n"
    "        return visible(p) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;\n"
    "      }\n"
    "      const name = n.localName;\n"
    "      if (skip.has(name) || !rendered(n)) return NodeFilter.FILTER_REJECT;\n"
    "      if (name === 'iframe' || name === 'frame') { frames.push(n); return NodeFilter.FILTER_REJECT; }\n"
    "      if (name === 'textarea' || (name === 'input' && fields.has(n.getAttribute('type') ? n.type : ''))) {\n"
    "        if (visible(n)) { brk(); controls.set(n, [len, prev, exact]); push(n.value, n.value.length); brk(); last = n; }\n"
    "        return NodeFilter.FILTER_REJECT;\n"
    "      }\n"
    "      return NodeFilter.FILTER_SKIP;\n"
    "    }});\n"
    "    for (let n; (n = walker.nextNode());) {\n"
    "      const block = blockOf(n.parentElement);\n"
    "      if (last && block !== last) brk();\n"
    "      last = block;\n"
    "      nodes.set(n, [len, prev]);\n"
    "      push(n.data, n.data.length);\n"
    "    }\n"
    "    for (const f of frames) { let d = null; try { d = f.contentDocument; } catch (e) {} if (d) { brk(); walk(d); } }\n"
    "  };\n"
    "  walk(document);\n"
    "  return {text: parts.join(''), nodes, controls, docs, exact};\n"
    "};\n"
    // The selection's offset in the folded text, or -1 when it is not counted.
    "const located = (b) => {\n"
    "  for (const doc of b.docs) {\n"
    "    const sel = doc.getSelection();\n"
    "    if (!sel || !sel.rangeCount) continue;\n"
    "    const r = sel.getRangeAt(0);\n"
    "    let node = r.startContainer, off = r.startOffset;\n"
    "    if (node.nodeType === 1) {\n"
    "      const child = node.childNodes[off], c = child && b.controls.get(child);\n"
    "      if (c) { const at = child.selectionStart || 0; return c[0] + foldRun(child.value, at, c[1], b.exact)[0].length; }\n"
    "      if (!child || child.nodeType !== 3) continue;\n"
    "      node = child; off = 0;\n"
    "    }\n"
    "    const n = b.nodes.get(node);\n"
    "    if (n) return n[0] + foldRun(node.data, off, n[1], b.exact)[0].length;\n"
    "  }\n"
    "  return -1;\n"
    "};\n"
    "const raw = String(query);\n"
    "const exact = /\\p{M}/u.test(raw.normalize('NFD'));\n"
    "const q = foldRun(raw, raw.length, 'x', exact)[0];\n"
    "if (!q.trim()) return [0, 0];\n"
    "const b = S.built[+exact] || (S.built[+exact] = build(exact));\n"
    "if (!S.matches || S.matches.q !== q || S.matches.b !== b) {\n"
    "  const starts = [];\n"
    "  for (let i = b.text.indexOf(q); i >= 0; i = b.text.indexOf(q, i + q.length)) starts.push(i);\n"
    "  S.matches = {q, b, starts};\n"
    "}\n"
    "const starts = S.matches.starts, at = located(b);\n"
    "let lo = 0, hi = starts.length;\n"
    "while (lo < hi) { const mid = (lo + hi) >> 1; if (starts[mid] <= at) lo = mid + 1; else hi = mid; }\n"
    "const ordinal = lo > 0 && at < starts[lo - 1] + q.length ? lo : 0;\n"
    "return [ordinal, starts.length];\n";

// Typing and restoring search again from the start of the active match, as
// Chrome's find-as-you-type does, rather than moving past it.
static NSString *const FindRestartScript = @
    "const s = getSelection();\n"
    "if (s && s.rangeCount && !s.isCollapsed) s.collapseToStart();\n";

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
            void (^find)(void)=^{
                WKWebView *now=web;
                if (!now) { result(0,0); return; }
                [now findString:query withConfiguration:config completionHandler:^(WKFindResult *r) {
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
                        // WebKit matched text the count cannot see (a shadow root or another origin's frame).
                        result(ordinal,total>0 ? total : -1);
                    }];
                }];
            };
            // Next and Previous move from the active match; a new or restored query starts at it.
            if (direction) { find(); return; }
            [current callAsyncJavaScript:FindRestartScript arguments:@{} inFrame:nil inContentWorld:FindWorld()
                       completionHandler:^(id value, NSError *error) { find(); }];
        };
    } else if ([view isKindOfClass:PDFView.class]) {
        PDFPageFind *finder=[PDFPageFind new]; finder.view=(PDFView *)view; finder.shell=shell;
        shell.findHandler=^(NSString *query, NSInteger direction, void (^result)(NSInteger, NSInteger)) {
            [finder search:query direction:direction result:result];
        };
    } else shell.findHandler=nil;
}
