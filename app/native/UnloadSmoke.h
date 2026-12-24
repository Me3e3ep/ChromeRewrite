// Loopback server port of the current stage.
static int unloadPort;
// Smoke stage for untouched script pages (Unload.h). Offline pages under
// https://reader.invalid/unload-*, a loopback download and a simulated clock.
// Chained from checkWebIdle: checkMediaHints → UnloadSmoke → TransferSmoke.

static void unloadFail(int code, NSString *what) {
    fprintf(stderr, "Untouched page check %d failed: %s\n", code, what.UTF8String);
    finishSmoke(code);
}

static void unloadWait(BOOL (^ready)(void), double seconds, int code, NSString *what, dispatch_block_t then) {
    if (ready()) { then(); return; }
    if (seconds <= 0) { unloadFail(code, what); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        unloadWait(ready, seconds - 0.05, code, what, then);
    });
}

static BrowserPage *unloadShown(ShellView *shell) {
    for (BrowserPage *page in pages.allValues) if (page.view.superview == shell.content) return page;
    return nil;
}

// One second of silence, so playback is real but inaudible.
static NSString *unloadSilence(void) {
    NSMutableData *wav = [NSMutableData data];
    uint32_t samples = 8000, bytes = samples * 2;
    [wav appendBytes:"RIFF" length:4];
    uint32_t riff = 36 + bytes; [wav appendBytes:&riff length:4];
    [wav appendBytes:"WAVEfmt " length:8];
    uint32_t fmt = 16, rate = 8000, byteRate = 16000; uint16_t pcm = 1, channels = 1, align = 2, bits = 16;
    [wav appendBytes:&fmt length:4]; [wav appendBytes:&pcm length:2]; [wav appendBytes:&channels length:2];
    [wav appendBytes:&rate length:4]; [wav appendBytes:&byteRate length:4]; [wav appendBytes:&align length:2];
    [wav appendBytes:&bits length:2];
    [wav appendBytes:"data" length:4]; [wav appendBytes:&bytes length:4];
    [wav increaseLengthBy:bytes];
    return [@"data:audio/wav;base64," stringByAppendingString:[wav base64EncodedStringWithOptions:0]];
}

// Smoke pages for page_open and page_navigate. Nil for every other address.
static NSString *UnloadSmokeHTML(NSString *address) {
    if (![address hasPrefix:@"https://reader.invalid/unload-"]) return nil;
    NSString *name = [address substringFromIndex:@"https://reader.invalid/unload-".length];
    NSMutableString *article = [NSMutableString string];
    for (int i = 0; i < 60; i++) [article appendFormat:@"<p>Paragraph %d of a long synthetic study text.</p>", i];
    // A realistic scripted reading page: inline script, SVG, a custom element
    // with a shadow root, an empty search form and a consent banner. Any
    // frame keeps a page, so the frame is added only where it is tested. A
    // history state object reopens through WebKit's saved history, which
    // cannot load offline; TabDataSmoke checks it on its loopback server.
    NSString *read = [NSString stringWithFormat:
        @"<header><svg width=16 height=16><rect width=16 height=16 /></svg> Site"
         "<form role=search><input type=search placeholder=Search></form></header>"
         "<x-card>card</x-card><article style='font-size:40px'>%@</article>"
         "<div role=dialog style='position:fixed;left:0;top:0'><button id=accept style='width:120px;height:40px'>Accept</button></div>"
         "<script>customElements.define('x-card', class extends HTMLElement { connectedCallback() {"
         "  this.attachShadow({mode: 'open'}).innerHTML = '<b><slot></slot></b>'; } });"
         "document.getElementById('accept').onclick = e => e.target.parentElement.remove();"
         "window.timer = setInterval(() => {}, 1000);</script>", article];
    // The same page without a frame, where WebKit's playback answer is decided
    // by the top frame alone.
    NSString *plain = read;
    NSString *framed = [read stringByAppendingString:@"<iframe srcdoc='<p>Frame</p>' width=200 height=80></iframe>"];
    NSString *silence = unloadSilence();
    NSString *tabdata = [@"<script>const all = []; for (let i = 0; i < sessionStorage.length; i++) { const k = sessionStorage.key(i); all.push([k, sessionStorage.getItem(k)]) }"
        "window.first = all; if (!all.length) { sessionStorage.setItem('quote', `it's \"q\"`); sessionStorage.setItem('lines', 'a\\u2028b\\u2029c\\nd');"
        "sessionStorage.setItem('__proto__', 'proto'); sessionStorage.setItem('lone', '\\ud800x') }</script>" stringByAppendingString:plain];
    NSString *frame = @"<iframe id=fr style='position:fixed;left:0;top:60px;width:200px;height:100px;border:0' srcdoc='%@'></iframe>";
    NSString *shadowAudio = [NSString stringWithFormat:@"<audio autoplay loop src=%@></audio>", silence];
    NSDictionary *bodies = @{
        @"read": read, @"subframe": framed, @"hist-a": read,
        // Every kind of frame keeps a page, also one only a shadow root holds.
        @"frame-sandbox": [read stringByAppendingString:@"<iframe sandbox srcdoc='<p>Sandboxed</p>'></iframe>"],
        @"frame-cross": [read stringByAppendingString:@"<iframe src='https://other.invalid/frame'></iframe>"],
        @"frame-shadow": [read stringByAppendingString:@"<div id=host></div><script>document.getElementById('host').attachShadow({mode: 'closed'}).innerHTML = '<iframe srcdoc=\"<p>Inner</p>\"></iframe>'</script>"],
        // Pages that change just before the probe's second look.
        @"race-frame": read, @"race-nav": read, @"race-pinch": read,
        // Closed shadow roots, one with an open root nested inside, which
        // the ledger cannot look into.
        @"race-shadow": [read stringByAppendingString:@"<div id=h></div><script>window.sr = document.getElementById('h').attachShadow({mode: 'closed'});</script>"],
        @"race-nested": [read stringByAppendingString:@"<div id=h></div><script>{ const sr = document.getElementById('h').attachShadow({mode: 'closed'});"
                         "const inner = document.createElement('div'); sr.append(inner); window.ir = inner.attachShadow({mode: 'open'}); }</script>"],
        @"race-edit": [read stringByAppendingString:@"<input id=f>"],
        @"race-media": [read stringByAppendingFormat:@"<audio id=a src='%@'></audio>", unloadSilence()], @"hist-b": read, @"hist-c": read, @"hist-d": read,
        @"typed": [read stringByAppendingString:@"<textarea id=t style='position:fixed;left:0;top:60px;width:200px;height:60px'></textarea>"],
        @"focus": [read stringByAppendingString:@"<textarea id=t></textarea><script>document.getElementById('t').focus()</script>"],
        @"playing": [read stringByAppendingFormat:@"<audio id=a loop src='%@'></audio><script>document.getElementById('a').play()</script>", unloadSilence()],
        // WebKit reports this never-played element as playing.
        @"unplayed": [plain stringByAppendingFormat:@"<video src='%@'></video>", silence],
        @"edited": [read stringByAppendingString:@"<input id=f><script>document.getElementById('f').value = 'prefilled'</script>"],
        @"keys": read,
        @"consent": read,
        // A followed link changes the address, so its click does not count.
        @"link-hash": [plain stringByAppendingString:@"<a id=lk href='#part' style='position:fixed;left:0;top:60px;width:120px;height:40px'>part</a><p id=part>part</p>"],
        // A counter behind a link that runs page code instead of navigating.
        @"js-link": [plain stringByAppendingString:@"<a id=lk href='javascript:void(0)' onclick='window.count = (window.count || 0) + 1'"
                     " style='position:fixed;left:0;top:60px;width:120px;height:40px'>count</a>"],
        // A click that changes state and gives the page a new address of its own.
        @"pushstate": [plain stringByAppendingString:@"<button id=bt onclick=\"window.step = 2; history.pushState({}, '', '/unload-pushstate-2'); document.title = 'Step 2'\""
                       " style='position:fixed;left:0;top:60px;width:120px;height:40px'>next</button>"],
        // A frame scrolled on its own: the saved reading point is the top page's.
        @"frame-scroll": [plain stringByAppendingFormat:frame, @"<p style=\"height:900px\">tall</p><script>scrollTo(0, 300)</script>"],
        // A game keeps arrow keys from scrolling the page.
        @"arrows": [read stringByAppendingString:@"<script>addEventListener('keydown', e => { if (e.key.startsWith('Arrow')) e.preventDefault() })</script>"],
        // A reload would start with empty sessionStorage and sign the site out.
        @"session": [plain stringByAppendingString:@"<script>sessionStorage.setItem('signed-in', '1')</script>"],
        // Tab data. The first script notes what storage held before it ran,
        // then fills it with strings that are easy to get wrong.
        @"tabdata": tabdata, @"tabdata-moved": tabdata,
        // A same-origin frame shares the top frame's storage.
        @"session-same": [plain stringByAppendingFormat:frame, @"<script>sessionStorage.setItem(\"frame\", \"1\")</script>"],
        // Kept: over 256 KB for the tab, over the cap for all tabs.
        // Storage beside an edit: the page stays, and its data is not sent.
        @"session-edit": [read stringByAppendingString:@"<input id=f><script>document.getElementById('f').value = 'typed'; sessionStorage.setItem('k', 'v')</script>"],
        @"session-big": [plain stringByAppendingString:@"<script>sessionStorage.setItem('big', 'x'.repeat(140000))</script>"],
        @"session-total": [plain stringByAppendingString:@"<script>sessionStorage.setItem('total', 'y'.repeat(3000))</script>"],
        // Replaced by a PDF document in its step.
        @"pdf": plain,
        @"canvas": [read stringByAppendingString:@"<canvas id=cv style='position:fixed;left:0;top:60px;width:100px;height:100px'></canvas>"],
        @"body-attr": [read stringByAppendingString:@"<body onbeforeunload='return null'>"],
        @"frame-click": [read stringByAppendingFormat:frame, @"<p style=\"height:300px\">frame</p>"],
        @"frame-typed": [read stringByAppendingFormat:frame, @"<textarea style=\"width:180px;height:80px\"></textarea>"],
        @"frame-back": [[read stringByAppendingFormat:frame, @"<textarea style=\"width:180px;height:80px\"></textarea>"]
                        stringByAppendingString:@"<script>addEventListener('pageshow', e => { if (e.persisted) window.restored = true })</script>"],
        @"away": plain,
        @"frame-attr": [read stringByAppendingFormat:frame, @"<body onbeforeunload=\"return null\">frame"],
        @"frame-edited": [read stringByAppendingFormat:frame,
                          @"<input id=g><script>document.getElementById(\"g\").value = \"prefilled\"</script>"],
        // Autoplay in a shadow root inside a frame, beside an unplayed element
        // that would explain WebKit's answer on its own.
        @"shadow-frame": [[read stringByAppendingFormat:frame, [NSString stringWithFormat:
                              @"<div id=h></div><script>document.getElementById(\"h\").attachShadow({mode: \"open\"}).innerHTML = \"%@\"</script>",
                              shadowAudio]] stringByAppendingFormat:@"<video src='%@'></video>", silence],
        @"closed-shadow": [plain stringByAppendingFormat:
                           @"<div id=h></div><script>document.getElementById('h').attachShadow({mode: 'closed'}).innerHTML = '%@'</script>", shadowAudio],
        // Playback outside the document, which only WebKit can hear.
        @"detached": [plain stringByAppendingFormat:@"<script>window.a = new Audio('%@'); a.loop = true; a.play()</script>", silence],
        @"declarative": [plain stringByAppendingFormat:@"<div><template shadowrootmode=closed>%@</template></div>", shadowAudio],
        // The same beside an unplayed element that would explain WebKit's answer.
        @"declarative-video": [plain stringByAppendingFormat:@"<video src='%@'></video><div><template shadowrootmode=closed>%@</template></div>",
                               silence, shadowAudio],
        @"webaudio": [read stringByAppendingString:@"<script>window.context = new AudioContext()</script>"],
        @"played": [read stringByAppendingFormat:@"<audio id=a src='%@'></audio>"
                    "<script>const a = document.getElementById('a'); a.onplaying = () => a.pause(); a.play()</script>", unloadSilence()],
        // Paused part way: Play would resume it, a reload would start over.
        @"paused": [read stringByAppendingFormat:@"<audio id=a loop src='%@'></audio><script>const a = document.getElementById('a');"
                    "a.onplaying = () => setTimeout(() => a.pause(), 300); a.play()</script>", unloadSilence()],
        @"download": [read stringByAppendingString:@"<a id=slow download>slow</a>"],
        @"beforeunload": [read stringByAppendingString:@"<script>addEventListener('beforeunload', e => { e.preventDefault(); e.returnValue = ''; })</script>"],
        @"unload": [read stringByAppendingString:@"<script>window.onunload = () => {}</script>"],
        // A handler removed again still counts: the page cannot clear the mark.
        @"removed": [read stringByAppendingString:@"<script>const f = () => {}; addEventListener('beforeunload', f); removeEventListener('beforeunload', f)</script>"],
        @"opener": [read stringByAppendingString:@"<button id=pop style='position:fixed;left:0;top:60px;width:120px;height:40px'"
                    " onclick=\"window.child = window.open('/unload-child')\">pop</button>"],
        @"child": @"<p>child</p>",
    };
    NSString *body = bodies[name];
    return body ? [NSString stringWithFormat:@"<!doctype html><title>Unload %@</title><body>%@", name, body] : nil;
}

static NSString *unloadHistory;
static NSString *unloadList(WKWebView *web) {
    NSMutableArray *urls = [NSMutableArray array];
    for (WKBackForwardListItem *item in web.backForwardList.backList) [urls addObject:item.URL.absoluteString];
    [urls addObject:[@"current " stringByAppendingString:web.backForwardList.currentItem.URL.absoluteString ?: @""]];
    for (WKBackForwardListItem *item in web.backForwardList.forwardList) [urls addObject:item.URL.absoluteString];
    return [urls componentsJoinedByString:@" "];
}

// One trusted key press through WebKit's own text input, as a user's.
static void unloadKey(WKWebView *web, unsigned short code, NSString *chars) {
    [web.window makeFirstResponder:web];
    for (int i = 0; i < 2; i++) {
        NSEventType type = i ? NSEventTypeKeyUp : NSEventTypeKeyDown;
        NSEvent *key = [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:0
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:web.window.windowNumber context:nil
            characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code];
        if (type == NSEventTypeKeyDown) [web keyDown:key]; else [web keyUp:key];
    }
}

// Idle ticks 100 ms apart, as the 5 s timer would send them.
static void unloadIdle(int ticks, dispatch_block_t then) {
    if (ticks <= 0) { then(); return; }
    command(@"idle");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ unloadIdle(ticks - 1, then); });
}

// Idle ticks at the smoke clock `at` until one probes `page` as untouched,
// then `during` runs at once, before the probe can answer.
static void unloadTickUntil(BrowserPage *page, NSString *at, int ticks, dispatch_block_t during, dispatch_block_t then) {
    if (ticks <= 0) { unloadFail(184, [page.address stringByAppendingString:@" was never probed"]); return; }
    [smokeProbed removeAllObjects];
    command([@"smoke-clock\t" stringByAppendingString:at]);
    command(@"idle");
    if (smokeProbed.count > 2) { unloadFail(185, @"more than two untouched probes in one tick"); return; }
    if ([smokeProbed containsObject:@(page.load)]) { during(); then(); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        unloadTickUntil(page, at, ticks - 1, during, then);
    });
}

// Whether every kept page is still the same loaded page.
static NSString *unloadReleased(NSArray<NSString *> *kept, NSDictionary *opened) {
    for (NSString *name in kept) {
        BrowserPage *page = opened[name][1];
        if (pages[@(page.load)] != page) return name;
    }
    return nil;
}

// Open each named page in its own tab, run its interaction while it is shown,
// and record its tab ID and page.
typedef void (^UnloadStep)(BrowserPage *page, WKWebView *web, dispatch_block_t next);
// Pages with no interaction and no media load side by side, waited for at
// the end; the rest one at a time.
static NSMutableArray<BrowserPage *> *unloadLoading;
static void unloadOpen(ShellView *shell, NSArray<NSString *> *names, NSDictionary<NSString *, UnloadStep> *steps,
                       NSMutableDictionary *opened, dispatch_block_t then) {
    if (!names.count) {
        NSArray<BrowserPage *> *loading = unloadLoading ?: @[];
        unloadLoading = nil;
        unloadWait(^BOOL {
            for (BrowserPage *page in loading) if (!page.finished || ((WKWebView *)page.view).loading) return NO;
            return YES;
        }, 10, 141, @"background pages did not load", then);
        return;
    }
    NSString *name = names.firstObject;
    NSArray *rest = [names subarrayWithRange:NSMakeRange(1, names.count - 1)];
    command([@"new\t" stringByAppendingString:shell.wid]);
    NSString *tab = shell.selected;
    // Kept: storage in a frame of another origin, which an https page could
    // not load from the loopback server.
    navigate(shell, [name isEqual:@"session-cross"] ? [NSString stringWithFormat:@"http://127.0.0.1:%d/storage-top", unloadPort]
                                                    : [@"https://reader.invalid/unload-" stringByAppendingString:name]);
    BrowserPage *page = unloadShown(shell);
    WKWebView *web = (WKWebView *)page.view;
    if (![web isKindOfClass:WKWebView.class]) { unloadFail(140, name); return; }
    BOOL media = [name containsString:@"media"] || [name containsString:@"video"] || [name containsString:@"audio"] ||
                 [name containsString:@"play"] || [name isEqual:@"paused"] || [name isEqual:@"download"];
    if (!steps[name] && !media) {
        opened[name] = @[tab, page];
        [unloadLoading ?: (unloadLoading = [NSMutableArray array]) addObject:page];
        unloadOpen(shell, rest, steps, opened, then);
        return;
    }
    unloadWait(^BOOL { return page.finished && !web.loading; }, 5, 141, [name stringByAppendingString:@" did not load"], ^{
        opened[name] = @[tab, page];
        dispatch_block_t next = ^{ unloadOpen(shell, rest, steps, opened, then); };
        UnloadStep step = steps[name];
        if (step) step(page, web, next);
        else next();
    });
}

// Trusted text in the frame's textarea, through WebKit's own text input.
static void unloadFrameType(WKWebView *web, int code, dispatch_block_t then) {
    linkClick(web, @"fr", 0, LinkLeft, ^{
        [web.window makeFirstResponder:web];
        [(id<NSTextInputClient>)web insertText:@"x" replacementRange:NSMakeRange(NSNotFound, 0)];
        __block BOOL typed = NO;
        unloadWait(^BOOL {
            [web evaluateJavaScript:@"document.getElementById('fr').contentDocument.querySelector('textarea').value"
                  completionHandler:^(id v, NSError *e) { typed = [v isEqual:@"x"]; }];
            return typed;
        }, 3, code, @"typing into a frame", then);
    });
}

// The page loses focus again, so only the mark under test keeps it.
static void unloadBlur(WKWebView *web, dispatch_block_t then) {
    [web evaluateJavaScript:@"document.activeElement?.blur(); getSelection().removeAllRanges()"
          completionHandler:^(id v, NSError *e) { then(); }];
}

// What the untouched probe itself reports, without the activity gate in
// front of it. Each page must show the bits its signal sets; the reading page
// and the never-played video must show none.
// A page that changes between the probe's two looks gets no answer: a frame
// added, a new address, an edit or media starting.
static void unloadRaces(NSArray<NSString *> *names, NSDictionary *opened, dispatch_block_t then) {
    if (!names.count) { smokeProbeRecheck = nil; then(); return; }
    NSString *name = names.firstObject;
    NSArray *rest = [names subarrayWithRange:NSMakeRange(1, names.count - 1)];
    BrowserPage *page = opened[name][1];
    NSString *change = @{
        @"race-frame": @"document.body.append(document.createElement('iframe')); 0",
        @"race-nav": @"history.replaceState(history.state, '', location.pathname + '-moved'); 0",
        @"race-edit": @"document.getElementById('f').value = 'typed'; 0",
        @"race-media": @"document.getElementById('a').play(); 0",
        @"race-shadow": @"sr.append(document.createElement('iframe')); 0",
        @"race-nested": @"{ const d = document.createElement('div'); d.innerHTML = '<p><iframe></iframe></p>'; ir.append(d); } 0",
    }[name];
    __block BOOL changed = NO, released = NO;
    BOOL pinch = [name isEqual:@"race-pinch"];
    smokeProbeRecheck = ^(BrowserPage *p, WKWebView *w) {
        if (p != page) return;
        changed = YES;
        if (pinch) w.magnification = 2;
        else [w evaluateJavaScript:change completionHandler:nil];
    };
    UnloadState *state = UnloadStateFor(page);
    state.mediaAt = -INFINITY;
    UnloadProbe(page, (WKWebView *)page.view, ^BOOL { return YES; }, ^(uint32_t bits, double x, double y, NSArray *entries, NSString *origin) {
        state.probedAt = -INFINITY;
        if (bits == UnloadAnswered) released = YES;
    });
    unloadWait(^BOOL { return changed && !state.probing; }, 3, 200, [name stringByAppendingString:@" was never looked at twice"], ^{
        state.probedAt = -INFINITY;
        if (pinch) ((WKWebView *)page.view).magnification = 1;
        if (released) { unloadFail(200, [name stringByAppendingString:@" changed during its probe and could still be released"]); return; }
        unloadRaces(rest, opened, then);
    });
}
static void unloadProbeBits(NSArray<NSString *> *names, NSDictionary<NSString *, NSNumber *> *expected,
                            NSDictionary<NSString *, NSArray *> *opened, dispatch_block_t then) {
    if (!names.count) { then(); return; }
    NSString *name = names.firstObject;
    NSArray *rest = [names subarrayWithRange:NSMakeRange(1, names.count - 1)];
    BrowserPage *page = opened[name][1];
    UnloadState *state = UnloadStateFor(page);
    // The host's grace period would answer for media on its own.
    state.mediaAt = -INFINITY;
    __block BOOL answered = NO;
    UnloadProbe(page, (WKWebView *)page.view, ^BOOL { return YES; }, ^(uint32_t bits, double x, double y, NSArray *entries, NSString *origin) {
        if (answered) return;
        answered = YES;
        state.probedAt = -INFINITY;
        uint32_t want = expected[name].unsignedIntValue;
        BOOL ok = want ? (bits & want) == want : bits == UnloadAnswered;
        if (!ok) { unloadFail(163, [NSString stringWithFormat:@"%@ reported %#x, expected %#x", name, bits, want]); return; }
        // Storage comes only from a page nothing else keeps, whole or not at all.
        NSUInteger pairs = [name hasPrefix:@"tabdata"] ? 4 : [@[@"session", @"session-total"] containsObject:name] ? 1 : 0;
        if (entries.count != 2 * pairs) { unloadFail(192, [NSString stringWithFormat:@"%@ sent %lu storage strings", name, (unsigned long)entries.count]); return; }
        // The loopback top page is not HTTPS, so ask its frame on its own.
        if ([name isEqual:@"session-cross"]) {
            WKFrameInfo *frame = state.frames.allValues.firstObject;
            if (!frame) { unloadFail(199, @"session-cross frame never reported"); return; }
            [(WKWebView *)page.view callAsyncJavaScript:@"return globalThis.unloadFrameReport?.() ?? -1" arguments:nil inFrame:frame
                inContentWorld:UnloadWorld() completionHandler:^(id v, NSError *e) {
                    if (([v intValue] & UnloadUnrestorable) == 0) { unloadFail(199, [NSString stringWithFormat:@"session-cross frame reported %@", v]); return; }
                    unloadProbeBits(rest, expected, opened, then);
                }];
            return;
        }
        unloadProbeBits(rest, expected, opened, then);
    });
    // A frame that cannot answer keeps its page without any answer: the probe
    // ends silently.
    BOOL silentOK = [name hasPrefix:@"frame-"] && expected[name].unsignedIntValue == UnloadUnrestorable;
    __block double waited = 0;
    __block void (^check)(void);
    void (^poll)(void) = check = ^{
        if (answered) { check = nil; return; }
        waited += 0.05;
        if (!(silentOK && !state.probing) && waited < 3) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), check);
            return;
        }
        check = nil;
        if (silentOK) {
            answered = YES;
            state.probing = NO;
            state.probedAt = -INFINITY;
            unloadProbeBits(rest, expected, opened, then);
            return;
        }
        unloadFail(164, [name stringByAppendingString:@" gave no probe answer"]);
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), poll);
}

static void UnloadSmoke(ShellView *shell, dispatch_block_t done) {
    // A download that stays in progress for the whole stage, about 60 seconds.
    // Also a frame of another origin that keeps its own sessionStorage.
    __block int port = transferServe(^NSData *(NSString *path, int fd) {
        if ([path hasPrefix:@"/storage-top"])
            return transferResponse(@"Content-Type: text/html\r\n", [NSString stringWithFormat:@"<iframe src='http://localhost:%d/storage-frame'></iframe>", unloadPort]);
        if ([path hasPrefix:@"/storage-frame"])
            return transferResponse(@"Content-Type: text/html\r\n", @"<script>sessionStorage.setItem('cross', '1')</script>");
        const char *head = "HTTP/1.0 200 OK\r\nContent-Type: application/octet-stream\r\n"
            "Content-Disposition: attachment; filename=unload.bin\r\nContent-Length: 6000000\r\n\r\n";
        if (write(fd, head, strlen(head)) < 0) return nil;
        char chunk[10000] = {0};
        for (int i = 0; i < 600; i++) {
            if (write(fd, chunk, sizeof chunk) < 0) break;
            usleep(100000);
        }
        return nil;
    });
    if (!port) { unloadFail(142, @"loopback server"); return; }
    unloadPort = port;
    // Small enough that session-total alone passes the cap for all tabs.
    tabDataLimit = 4096;
    NSMutableDictionary<NSString *, NSArray *> *opened = [NSMutableDictionary dictionary];
    NSDictionary<NSString *, UnloadStep> *steps = @{
        // A reading key the page does not cancel does not block. Scroll to a reading point.
        @"read": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadKey(web, 125, [NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey]);
            // The key's own scroll is animated: let it finish first.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                [web evaluateJavaScript:@"window.scrollTo(0, 600)" completionHandler:^(id v, NSError *e) { next(); }];
            });
        },
        // Closing a consent banner is a click that changed what only memory holds.
        @"consent": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"accept", 0, LinkLeft, ^{
                __block BOOL removed = NO;
                unloadWait(^BOOL {
                    [web evaluateJavaScript:@"document.getElementById('accept') === null"
                          completionHandler:^(id v, NSError *e) { removed = [v boolValue]; }];
                    return removed;
                }, 3, 143, @"consent click", ^{
                    unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadClick) != 0; }, 3, 179, @"click not noted", next);
                });
            });
        },
        @"link-hash": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"lk", 0, LinkLeft, ^{
                unloadWait(^BOOL { return [web.URL.fragment isEqual:@"part"]; }, 3, 178, @"link not followed", ^{
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                        if (UnloadStateFor(page).marks & UnloadClick) { unloadFail(178, @"followed link counted as a click"); return; }
                        next();
                    });
                });
            });
        },
        @"js-link": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"lk", 0, LinkLeft, ^{
                unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadClick) != 0; }, 3, 188, @"javascript: link click not noted", next);
            });
        },
        @"pushstate": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"bt", 0, LinkLeft, ^{
                unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadClick) != 0 && [web.URL.path isEqual:@"/unload-pushstate-2"]; },
                           3, 189, @"click before pushState not noted", next);
            });
        },
        @"arrows": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadKey(web, 124, [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey]);
            unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadKeys) != 0; }, 3, 182, @"cancelled arrow key not noted", next);
        },
        // A twelve-page PDF from the web, which scrolls inside WebKit.
        @"pdf": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            NSView *sheet = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 400)];
            PDFDocument *doc = [[PDFDocument alloc] initWithData:[sheet dataWithPDFInsideRect:sheet.bounds]];
            for (int i = 1; i < 12; i++) [doc insertPage:[[doc pageAtIndex:0] copy] atIndex:i];
            NSData *data = doc.dataRepresentation;
            NSURL *url = web.URL;
            if (@available(macOS 12.0, *))
                [web loadSimulatedRequest:[NSURLRequest requestWithURL:url]
                                 response:[[NSURLResponse alloc] initWithURL:url MIMEType:@"application/pdf"
                                                       expectedContentLength:data.length textEncodingName:nil]
                             responseData:data];
            __block BOOL pdf = NO;
            unloadWait(^BOOL {
                [web evaluateJavaScript:@"document.contentType" inFrame:nil inContentWorld:UnloadWorld()
                      completionHandler:^(id v, NSError *e) { pdf = [v isEqual:@"application/pdf"]; }];
                return pdf && page.finished && !web.loading;
            }, 5, 183, @"PDF document", next);
        },
        // Two simulated navigations give the tab a real back list.
        @"hist-a": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            navigate(shell, @"https://reader.invalid/unload-hist-b");
            unloadWait(^BOOL { return page.finished && !web.loading && [web.URL.path isEqual:@"/unload-hist-b"]; }, 5, 144,
                       @"second history entry", ^{
                navigate(shell, @"https://reader.invalid/unload-hist-c");
                unloadWait(^BOOL { return page.finished && !web.loading && [web.URL.path isEqual:@"/unload-hist-c"]; }, 5, 144,
                           @"third history entry", ^{
                navigate(shell, @"https://reader.invalid/unload-hist-d");
                unloadWait(^BOOL { return page.finished && !web.loading && web.backForwardList.backList.count >= 2; }, 5, 144,
                           @"fourth history entry", ^{
                    // Back once, so the list has a forward entry to keep.
                    [web goBack];
                    unloadWait(^BOOL { return page.finished && !web.loading && [web.URL.path isEqual:@"/unload-hist-c"] &&
                                              web.backForwardList.forwardList.count == 1; }, 5, 144, @"back to the third entry", ^{
                        unloadHistory = unloadList(web);
                        next();
                    });
                });
                });
            });
        },
        // Typed through WebKit's own text input, as a user would.
        @"typed": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"t", 0, LinkLeft, ^{
                [web.window makeFirstResponder:web];
                // The smoke window is never key, so text arrives through the
                // text input client, as from dictation or an input method.
                [web evaluateJavaScript:@"document.getElementById('t').focus()" completionHandler:^(id v, NSError *e) {
                    [(id<NSTextInputClient>)web insertText:@"x" replacementRange:NSMakeRange(NSNotFound, 0)];
                }];
                __block BOOL typed = NO;
                unloadWait(^BOOL {
                    [web evaluateJavaScript:@"document.getElementById('t').value" completionHandler:^(id v, NSError *e) {
                        typed = [v isEqual:@"x"];
                    }];
                    return typed;
                }, 3, 145, @"typing into a textarea", ^{
                    // The page tries to clear the record: it empties the field,
                    // fakes events and replaces functions in its own world.
                    [web evaluateJavaScript:
                        @"const t = document.getElementById('t'); t.value = ''; t.blur();"
                         "dispatchEvent(new Event('input'));"
                         "window.untouchedReport = () => [location.href, 0, 0, 0]; window.unloadRestorable = () => true;"
                         "[typeof window.webkit?.messageHandlers?.unloadSignal,"
                         " Function.prototype.toString.call(EventTarget.prototype.addEventListener).replace(/\\s+/g, ' ')].join('|')"
                        inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id seen, NSError *e) {
                        if (e || ![seen isEqual:@"undefined|function addEventListener() { [native code] }"]) {
                            unloadFail(146, [NSString stringWithFormat:@"the page can see the ledger: %@", seen ?: e]); return;
                        }
                        next();
                    }];
                });
            });
        },
        // F01: the speaker shows only for media that really plays.
        @"playing": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing && (page_activity(page.load) & 1); }, 3, 158, @"no speaker while playing", next);
        },
        @"unplayed": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            __block BOOL webkitPlaying = NO;
            [web requestMediaPlaybackStateWithCompletionHandler:^(WKMediaPlaybackState state) {
                webkitPlaying = state == WKMediaPlaybackStatePlaying;
                sampleMedia(page, nil);
            }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
                if (!webkitPlaying) { unloadFail(159, @"WebKit no longer reports unplayed media as playing; revisit F01"); return; }
                if (page.playing || (page_activity(page.load) & 1)) { unloadFail(160, @"speaker for media that never played"); return; }
                next();
            });
        },
        // Web Audio stays with WebKit's own answer, and the page sees a native constructor.
        @"webaudio": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            [web evaluateJavaScript:@"[new AudioContext() instanceof AudioContext, context.constructor === AudioContext,"
                 " Function.prototype.toString.call(AudioContext).replace(/\\s+/g, ' ')].join('|')"
                completionHandler:^(id seen, NSError *e) {
                if (![seen isEqual:@"true|true|function AudioContext() { [native code] }"]) {
                    unloadFail(161, [NSString stringWithFormat:@"AudioContext looks wrapped: %@", seen ?: e]); return;
                }
                unloadWait(^BOOL { return UnloadStateFor(page).rawMedia; }, 3, 162, @"Web Audio not noted", next);
            }];
        },
        @"keys": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadKey(web, 12, @"q");
            unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadKeys) != 0; }, 3, 165, @"key press not noted", next);
        },
        @"canvas": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"cv", 0, LinkLeft, ^{
                unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadInput) != 0; }, 3, 166, @"canvas click not noted", next);
            });
        },
        @"frame-click": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"fr", 0, LinkLeft, ^{
                unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadFrameClick) != 0; }, 3, 167,
                           @"frame click not noted", ^{ unloadBlur(web, next); });
            });
        },
        @"frame-typed": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadFrameType(web, 168, ^{ unloadBlur(web, next); });
        },
        // Typed in a frame, then Back from the back/forward cache: the
        // restored page still remembers it.
        @"frame-back": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            // A simulated load first: the next one replaces an HTML string's entry.
            [web evaluateJavaScript:@"window.old = true" completionHandler:^(id v, NSError *e) {
            navigate(shell, @"https://reader.invalid/unload-frame-back");
            __block BOOL fresh = NO;
            unloadWait(^BOOL {
                [web evaluateJavaScript:@"window.old !== true && document.readyState === 'complete'"
                      completionHandler:^(id v, NSError *e) { fresh = [v boolValue]; }];
                return fresh && page.finished && !web.loading;
            }, 5, 169, @"simulated load", ^{
            unloadFrameType(web, 169, ^{
                navigate(shell, @"https://reader.invalid/unload-away");
                unloadWait(^BOOL { return page.finished && !web.loading && [web.URL.path isEqual:@"/unload-away"]; }, 5, 169,
                           @"navigating away", ^{
                    if (UnloadStateFor(page).marks & UnloadInput) { unloadFail(169, @"marks survived a new document"); return; }
                    [web goBack];
                    __block BOOL restored = NO;
                    unloadWait(^BOOL {
                        [web evaluateJavaScript:@"window.restored === true" completionHandler:^(id v, NSError *e) { restored = [v boolValue]; }];
                        return restored && page.finished && !web.loading;
                    }, 5, 170, @"Back did not restore the page from the back/forward cache", ^{
                        unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadInput) != 0; }, 3, 171,
                                   @"frame input forgotten after Back", ^{ unloadBlur(web, next); });
                    });
                });
            });
            });
            }];
        },
        // Part of the fix for F01: media events inside a shadow root reach the ledger.
        @"shadow-frame": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing; }, 3, 172, @"no speaker for shadow-root media in a frame", next);
        },
        @"closed-shadow": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing; }, 3, 173, @"no speaker for media in a closed shadow root", next);
        },
        @"detached": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing; }, 3, 174, @"no speaker for a detached Audio element", next);
        },
        @"download": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            NSString *slow = [NSString stringWithFormat:@"http://127.0.0.1:%d/unload-slow", port];
            [web evaluateJavaScript:[NSString stringWithFormat:@"const a = document.getElementById('slow'); a.href = '%@'; a.click()", slow]
                  completionHandler:nil];
            unloadWait(^BOOL { return TransferActivity(page.load) != 0; }, 3, 147, @"download did not start", next);
        },
        @"opener": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            NSUInteger before = pages.count;
            linkClick(web, @"pop", 0, LinkLeft, ^{
                unloadWait(^BOOL { return pages.count > before && LinkRelated(page); }, 3, 148, @"window.open child", ^{
                    // window.open selected the child. Return to the opener's window state.
                    next();
                });
            });
        },
    };
    NSArray *names = @[@"read", @"subframe", @"frame-sandbox", @"frame-cross", @"frame-shadow",
                       @"race-frame", @"race-nav", @"race-edit", @"race-media", @"race-shadow", @"race-nested", @"race-pinch", @"hist-a", @"unplayed", @"webaudio", @"typed", @"focus", @"playing", @"played", @"download",
                       @"beforeunload", @"unload", @"removed", @"opener", @"edited", @"keys", @"canvas", @"body-attr",
                       @"frame-click", @"frame-typed", @"frame-back", @"frame-edited", @"frame-attr", @"shadow-frame", @"closed-shadow", @"detached", @"declarative", @"declarative-video",
                       @"consent", @"link-hash", @"arrows", @"session", @"pdf", @"paused", @"js-link", @"pushstate", @"frame-scroll",
                       @"tabdata", @"tabdata-moved", @"session-same", @"session-cross", @"session-edit", @"session-big", @"session-total"];
    // Released only because their sessionStorage is held for them.
    NSArray *stored = @[@"session", @"tabdata", @"tabdata-moved"];
    NSArray *kept = @[@"subframe", @"frame-sandbox", @"frame-cross", @"frame-shadow", @"session-same", @"typed", @"focus", @"playing", @"played", @"download", @"beforeunload", @"unload", @"removed",
                      @"opener",
                      @"edited", @"keys", @"canvas", @"body-attr", @"frame-click", @"frame-typed", @"frame-back", @"frame-edited",
                      @"frame-attr", @"session-cross", @"session-edit", @"session-big", @"session-total", @"shadow-frame", @"closed-shadow", @"detached", @"declarative", @"declarative-video",
                      @"consent", @"link-hash", @"arrows", @"pdf", @"paused", @"js-link", @"pushstate", @"frame-scroll"];
    NSDictionary<NSString *, NSNumber *> *bits = @{
        @"read": @0, @"subframe": @(UnloadUnrestorable), @"unplayed": @0,
        @"frame-sandbox": @(UnloadUnrestorable), @"frame-cross": @(UnloadUnrestorable), @"frame-shadow": @(UnloadUnrestorable),
        @"race-frame": @0, @"race-nav": @0, @"race-edit": @0, @"race-media": @0, @"race-shadow": @0, @"race-nested": @0, @"race-pinch": @0, @"typed": @(UnloadInput), @"focus": @(UnloadFocus), @"playing": @(UnloadMedia),
        @"played": @(UnloadMedia), @"download": @(UnloadTransfer), @"beforeunload": @(UnloadBeforeUnload),
        @"unload": @(UnloadBeforeUnload), @"removed": @(UnloadBeforeUnload), @"opener": @(UnloadRelated),
        @"edited": @(UnloadEdited), @"keys": @(UnloadKeys), @"canvas": @(UnloadInput), @"body-attr": @(UnloadBeforeUnload),
        @"frame-click": @(UnloadFrameClick), @"frame-typed": @(UnloadInput), @"frame-back": @(UnloadInput),
        @"frame-edited": @(UnloadEdited), @"frame-attr": @(UnloadBeforeUnload), @"shadow-frame": @(UnloadMedia), @"closed-shadow": @(UnloadMedia), @"detached": @(UnloadMedia),
        @"declarative": @(UnloadMedia), @"declarative-video": @(UnloadMedia),
        // link-hash changed its address, so the probe gives no answer at all.
        @"consent": @(UnloadClick), @"arrows": @(UnloadKeys),
        @"session": @0, @"tabdata": @0, @"tabdata-moved": @0, @"session-same": @(UnloadUnrestorable), @"session-total": @0,
        @"session-cross": @(UnloadUnrestorable), @"session-edit": @(UnloadEdited), @"session-big": @(UnloadUnrestorable), @"pdf": @(UnloadUnrestorable), @"paused": @(UnloadMedia),
        @"js-link": @(UnloadClick), @"pushstate": @(UnloadClick), @"frame-scroll": @(UnloadUnrestorable),
    };
    unloadOpen(shell, names, steps, opened, ^{
        command([@"new\t" stringByAppendingString:shell.wid]);
        NSString *blank = shell.selected;
        BrowserPage *read = opened[@"read"][1];
        // The normal five-minute rule still releases only passive pages.
        command(@"simulate-idle");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            if (pages[@(read.load)] != read) { unloadFail(149, @"scripted page released by the five-minute rule"); return; }
            unloadProbeBits(bits.allKeys, bits, opened, ^{ unloadRaces(@[@"race-frame", @"race-nav", @"race-edit", @"race-media", @"race-shadow", @"race-nested", @"race-pinch"], opened, ^{
            BrowserPage *hist = opened[@"hist-a"][1], *unplayed = opened[@"unplayed"][1];
            // Memory Saver, at normal pressure. Nine minutes hidden: too early.
            command(@"smoke-clock\t540");
            command(@"idle");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            if (pages[@(read.load)] != read || pages[@(hist.load)] != hist || pages[@(unplayed.load)] != unplayed) {
                unloadFail(175, @"untouched page released before ten minutes"); return;
            }
            // Eleven minutes. Before the scripted page's probe answers, its
            // deadline moves back: it stays. Only the host's recheck sees that.
            unloadTickUntil(read, @"660", 40, ^{ command(@"smoke-clock\t0"); }, ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (pages[@(read.load)] != read) { unloadFail(180, @"page released after its deadline moved back"); return; }
            // The once-a-minute native gate runs on real time, which the smoke clock skips.
            for (NSArray *entry in opened.allValues) UnloadStateFor(entry[1]).probedAt = -INFINITY;
            // Over thirteen minutes, but offline: nothing is probed or released.
            smokeOffline = YES;
            command(@"smoke-clock\t800");
            unloadIdle(20, ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            smokeOffline = NO;
            if (pages[@(read.load)] != read || pages[@(hist.load)] != hist || pages[@(unplayed.load)] != unplayed) {
                unloadFail(177, @"untouched page released while offline"); return;
            }
            // Online, two probes per tick. The history page is shown and
            // hidden again while its probe runs, so it stays.
            unloadTickUntil(hist, @"800", 40, ^{
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"hist-a"][0]]);
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, blank]);
            }, ^{
            unloadIdle(25, ^{
            unloadWait(^BOOL { return !pages[@(read.load)] && !pages[@(unplayed.load)]; }, 5, 150,
                       @"untouched scripted or unplayed-media page kept at normal pressure", ^{
            for (NSString *name in stored) {
                BrowserPage *p = opened[name][1];
                if (pages[@(p.load)] == p) { unloadFail(193, [name stringByAppendingString:@" with tab data kept"]); return; }
                if (!tabData[@(p.tab)].items.count) { unloadFail(193, [name stringByAppendingString:@" released without its tab data"]); return; }
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            if (pages[@(hist.load)] != hist) { unloadFail(176, @"page shown and hidden during its probe was released"); return; }
            NSString *lost = unloadReleased(kept, opened);
            if (lost) { unloadFail(151, [lost stringByAppendingString:@" was released"]); return; }
            // Ten more minutes hidden: the history page goes too.
            for (NSArray *entry in opened.allValues) UnloadStateFor(entry[1]).probedAt = -INFINITY;
            command(@"smoke-clock\t1500");
            unloadIdle(25, ^{
            unloadWait(^BOOL { return !pages[@(hist.load)]; }, 5, 150, @"untouched history page kept at normal pressure", ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
                command(@"smoke-clock\t0");
                NSString *lost = unloadReleased(kept, opened);
                if (lost) { unloadFail(151, [lost stringByAppendingString:@" was released"]); return; }
                BrowserPage *downloading = opened[@"download"][1];
                if (!TransferActivity(downloading.load)) { unloadFail(155, @"download finished before the check"); return; }
                // A reopened tab confirms its data, which is only then zeroed
                // and dropped. The first script seeing it is checked in
                // TabDataSmoke, where the restored page can load.
                uint64_t dataTab = ((BrowserPage *)opened[@"tabdata"][1]).tab;
                TabData *held = tabData[@(dataTab)];
                NSArray<NSMutableData *> *buffers = held.items;
                [smokeSeedLog removeAllObjects];
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"tabdata"][0]]);
                BrowserPage *back = unloadShown(shell);
                if (!back.tabDataSeeder || tabData[@(dataTab)] != held || !held.items) { unloadFail(194, @"tab data taken before the page confirmed it"); return; }
                unloadWait(^BOOL { return [smokeSeedLog containsObject:@"ok"]; }, 8, 194, @"tab data not confirmed by the reopened tab", ^{
                if (tabData[@(dataTab)] || held.items) { unloadFail(194, @"tab data held after use"); return; }
                for (NSData *b in buffers) for (NSUInteger i = 0; i < b.length; i++) if (((const uint8_t *)b.bytes)[i]) { unloadFail(194, @"tab data not zeroed"); return; }
                WKBackForwardList *list = ((WKWebView *)back.view).backForwardList;
                if (list.backList.count || list.forwardList.count) {
                    unloadFail(194, @"seed document left in the history"); return;
                }
                // Sent to another address: the data is dropped, never applied.
                uint64_t movedTab = ((BrowserPage *)opened[@"tabdata-moved"][1]).tab;
                tabData[@(movedTab)].address = @"https://reader.invalid/unload-elsewhere";
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"tabdata-moved"][0]]);
                BrowserPage *moved = unloadShown(shell);
                __block BOOL empty = NO;
                unloadWait(^BOOL {
                    [(WKWebView *)moved.view evaluateJavaScript:@"Array.isArray(window.first) && window.first.length === 0"
                        completionHandler:^(id v, NSError *e) { empty = [v boolValue]; }];
                    return moved.finished && empty;
                }, 8, 195, @"tab data applied at another address", ^{
                if (tabData[@(movedTab)]) { unloadFail(195, @"tab data held after its address changed"); return; }
                // Closing the tab during its restore zeroes the data at once.
                uint64_t closedTab = ((BrowserPage *)opened[@"session"][1]).tab;
                NSArray<NSMutableData *> *closing = tabData[@(closedTab)].items;
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"session"][0]]);
                if (!unloadShown(shell).tabDataSeeder) { unloadFail(196, @"session tab not restoring"); return; }
                command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, opened[@"session"][0]]);
                if (tabData[@(closedTab)]) { unloadFail(196, @"tab data held after its tab closed"); return; }
                for (NSData *b in closing) for (NSUInteger i = 0; i < b.length; i++) if (((const uint8_t *)b.bytes)[i]) { unloadFail(196, @"closed tab's data not zeroed"); return; }
                // Clearing only caches keeps held data; clearing session storage drops it.
                TabDataHold(999997, TabDataFrom(@"https://reader.invalid/unload-clear", @"https://reader.invalid", @[@"k", @"v"]));
                NSUInteger before = tabData.count;
                ClearSiteData(WKWebsiteDataStore.nonPersistentDataStore, [NSSet setWithObject:WKWebsiteDataTypeDiskCache], NSDate.distantPast, ^{});
                if (tabData.count != before) { unloadFail(197, @"tab data dropped by a cache-only clear"); return; }
                ClearSiteData(WKWebsiteDataStore.nonPersistentDataStore, [NSSet setWithObject:WKWebsiteDataTypeSessionStorage], NSDate.distantPast, ^{});
                if (tabData.count || tabDataBytes) { unloadFail(197, @"tab data held after clearing site data"); return; }
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, blank]);
                // Reopen: the address and reading point return on the scripted page.
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"read"][0]]);
                BrowserPage *again = unloadShown(shell);
                WKWebView *web = (WKWebView *)again.view;
                if (again == read || ![web isKindOfClass:WKWebView.class]) { unloadFail(152, @"reopen"); return; }
                __block double y = 0;
                unloadWait(^BOOL {
                    [web evaluateJavaScript:@"window.scrollY" completionHandler:^(id v, NSError *e) { y = [v doubleValue]; }];
                    return again.finished && [web.URL.absoluteString isEqual:@"https://reader.invalid/unload-read"] &&
                           [again.address isEqual:web.URL.absoluteString] && fabs(y - 600) <= 2;
                }, 5, 153, @"address and scroll position after reopening", ^{
                    // Reopen: Back and Forward return intact.
                    command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"hist-a"][0]]);
                    BrowserPage *restored = unloadShown(shell);
                    WKWebView *h = (WKWebView *)restored.view;
                    unloadWait(^BOOL {
                        return [h isKindOfClass:WKWebView.class] && [unloadList(h) isEqual:unloadHistory];
                    }, 5, 154, @"back and forward list after reopening", ^{
                    // The reopened entry cannot load in the smoke test. Retry
                    // must keep Back and Forward.
                    unloadWait(^BOOL { return restored.errorPage != nil; }, 5, 181, @"no error page for the reopened entry", ^{
                    // Reapplying the saved list replaces its items.
                    WKBackForwardListItem *before = h.backForwardList.currentItem;
                    page_control(restored.load, 0);
                    if (h.backForwardList.currentItem == before) { unloadFail(181, @"Retry did not reapply the saved history"); return; }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
                    unloadWait(^BOOL { return [unloadList(h) isEqual:unloadHistory]; }, 3, 181,
                               [@"Retry changed the back and forward list: " stringByAppendingString:unloadList(h)], ^{
                    // Back from the error page fails too. Retry there goes to
                    // that entry and keeps the rest of the list.
                    page_control(restored.load, -1);
                    unloadWait(^BOOL { return [restored.errorPage.failedURL.path isEqual:@"/unload-hist-b"]; }, 5, 186,
                               @"no error page after Back", ^{
                    WKBackForwardListItem *failed = h.backForwardList.currentItem;
                    page_control(restored.load, 0);
                    // The saved list is reapplied, so its items are new.
                    if (h.backForwardList.currentItem == failed) { unloadFail(186, @"Retry after Back did not reapply the saved history"); return; }
                    NSString *back = @"current https://reader.invalid/unload-hist-b https://reader.invalid/unload-hist-c https://reader.invalid/unload-hist-d";
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
                    unloadWait(^BOOL { return [unloadList(h) isEqual:back]; }, 3, 186,
                               [@"Retry after Back changed the list: " stringByAppendingString:unloadList(h)], ^{
                    // Clearing history also forgets the list Retry would reapply.
                    NSMutableDictionary *flags = [NSMutableDictionary dictionary];
                    for (BrowserPage *p in pages.allValues) flags[@(p.load)] = @[@(p.historyCleared), @(p.approved)];
                    // Held tab data stays, as a loaded tab keeps its storage.
                    TabDataHold(999998, TabDataFrom(@"https://reader.invalid/unload-history", @"https://reader.invalid", @[@"k", @"v"]));
                    web_invalidate_history();
                    if (!tabData[@(999998)].items) { unloadFail(198, @"tab data dropped by clearing history"); return; }
                    BOOL kept = restored.restoredHistory != nil;
                    for (BrowserPage *p in pages.allValues) { p.historyCleared = [flags[@(p.load)][0] boolValue]; p.approved = [flags[@(p.load)][1] boolValue]; }
                    if (kept) { unloadFail(187, @"cleared history kept for Retry"); return; }
                    // Quitting drops held tab data.
                    TabDataHold(999999, TabDataFrom(@"https://reader.invalid/unload-quit", @"https://reader.invalid", @[@"k", @"v"]));
                    command(@"session-quit-save");
                    if (tabData.count || tabDataBytes) { unloadFail(198, @"tab data held after quit"); return; }
                    tabDataLimit = 4 << 20;
                    {
                        TransferCenter *center = TransferCenter.shared;
                        for (TransferRecord *r in center.records.copy)
                            if (r.state == DownloadActive) [center cancel:r];
                        for (NSArray *entry in opened.allValues)
                            command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, entry[0]]);
                        for (BrowserPage *child in pages.allValues.copy)
                            if ([child.address hasSuffix:@"/unload-child"])
                                command([NSString stringWithFormat:@"close\t%@\t%llu", shell.wid, child.tab]);
                        command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, blank]);
                        unloadWait(^BOOL {
                            for (TransferRecord *r in center.records) if (r.state == DownloadActive) return NO;
                            return YES;
                        }, 3, 156, @"download cancel", ^{
                        center.list.clear();
                        if (center.records.count) { unloadFail(157, @"download records left"); return; }
                        puts("Untouched page checks passed: Memory Saver released the scripted, history and never-played media pages after ten minutes "
                             "hidden at normal pressure, two probes per tick, not after nine, not offline, not after the deadline moved back and not while "
                             "the page was shown and hidden during its probe; address, scroll and history restored, also after Retry; "
                             "speaker only for playing media, also in shadow roots, frames and detached elements; Web Audio noted; the probe reports each veto itself; "
                             "typed, focused, edited, key, cancelled arrow, click, canvas, frame click, frame typing (also after Back), frame edit, frame body handler, "
                             "playing, recently played, shadow-root and declarative shadow media, downloading, beforeunload, unload, body handler, removed-handler, "
                             "opener, sessionStorage, paused media, scrolled frame, javascript: link, pushState and PDF pages kept; a followed link is not a click; "
                             "Retry also after Back keeps the saved list, and clearing history forgets it; page script cannot clear a veto; "
                             "every kind of frame keeps a page; a frame (also in closed shadow roots), address, edit, media or pinch change between the probe's two looks gives no answer");
                        done();
                        });
                    }
                });
            });
                    });
                    });
                    });
            });
            });
            });
            });
            });
                    });
                    });
                    });
            });
            });
            });
            });
                    });
            });
            });
            });
                });
            });
        });
});
    });
}
