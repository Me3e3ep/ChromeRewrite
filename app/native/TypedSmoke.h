// Offline smoke stage for typed addresses (TypedInput.h). A loopback HTTP
// server stands in for every site; no real host is contacted.
//   finishSmoke → LinkSmokeOnce → TypedSmokeOnce
// 110 search encoding, 111 localhost:PORT, 112 refused https falls back,
// 113 TLS failure falls back, 114 a link to a failing https address never
// falls back, 115 loopback http shows no "Not secure", 119 setup.

// While set, the generic page check (checkSmoke) ignores this stage's pages.
static BOOL typedTest;

static void typedFail(int code, NSString *why) {
    typedTest = NO;
    ShellTypedInputHTTPSPortForTesting = 0;
    fprintf(stderr, "Typed address check %d failed: %s\n", code, LossyUTF8(why));
    finishSmoke(code);
}

static void typedWait(BOOL (^ready)(void), double seconds, int code, NSString *what, dispatch_block_t then) {
    if (ready()) { then(); return; }
    if (seconds <= 0) { typedFail(code, what); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        typedWait(ready, seconds - 0.05, code, what, then);
    });
}

static BrowserPage *typedPage(ShellView *shell) {
    for (BrowserPage *page in pages.allValues)
        if ([@(page.tab).stringValue isEqual:shell.selected] && page.view.superview == shell.content) return page;
    return nil;
}

// The selected page committed exactly this address with no error page.
static BOOL typedLoaded(ShellView *shell, NSString *address) {
    BrowserPage *page = typedPage(shell);
    WKWebView *web = (WKWebView *)page.view;
    return [web isKindOfClass:WKWebView.class] && !web.loading && !page.errorPage &&
        [web.URL.absoluteString isEqual:address] && page.finished;
}

static void TypedSmoke(ShellView *shell) {
    typedTest = YES;
    NSString *search = webURL(@"what is c++").absoluteString;
    if (![search isEqual:@"https://www.google.com/search?q=what+is+c%2B%2B"]) { typedFail(110, search ?: @"nil"); return; }
    int server = fixtureListen(0), dead = fixtureListen(0);
    uint16_t port = fixturePort(server), refused = fixturePort(dead);
    close(dead);
    if (server < 0 || !port || !refused) { typedFail(119, @"no loopback server"); return; }
    fixtureServe(server);
    command([@"new\t" stringByAppendingString:shell.wid]);

    NSString *local = [NSString stringWithFormat:@"http://localhost:%u/local", port];
    navigate(shell, [NSString stringWithFormat:@"localhost:%u/local", port]);
    typedWait(^BOOL { return typedLoaded(shell, local); }, 10, 111, @"localhost:PORT over http", ^{
      if (shell.securityLevel != ShellSecurityNone) { typedFail(115, @"localhost shows Not secure"); return; }
      // Testing https port with nothing listening: refused, then http.
      if (httpFallbackCount) { typedFail(112, @"unexpected fallback"); return; }
      ShellTypedInputHTTPSPortForTesting = refused;
      NSString *fallback = [NSString stringWithFormat:@"http://127.0.0.1:%u/fallback", port];
      navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/fallback", port]);
      typedWait(^BOOL { return typedLoaded(shell, fallback); }, 10, 112, @"refused https fallback", ^{
        if (httpFallbackCount != 1) { typedFail(112, @"loaded without trying https"); return; }
        // The https port is the plain HTTP server: the TLS handshake fails.
        ShellTypedInputHTTPSPortForTesting = port;
        NSString *tls = [NSString stringWithFormat:@"http://127.0.0.1:%u/tls", port];
        navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/tls", port]);
        typedWait(^BOOL { return typedLoaded(shell, tls); }, 10, 113, @"TLS failure fallback", ^{
          if (httpFallbackCount != 2) { typedFail(113, @"loaded without trying https"); return; }
          ShellTypedInputHTTPSPortForTesting = 0;
          if (shell.securityLevel != ShellSecurityNone) { typedFail(115, @"127.0.0.1 shows Not secure"); return; }
          // A page-initiated https load that fails shows its error page.
          BrowserPage *page = typedPage(shell);
          WKWebView *web = (WKWebView *)page.view;
          NSString *link = [NSString stringWithFormat:@"https://127.0.0.1:%u/link", refused];
          [web evaluateJavaScript:[NSString stringWithFormat:@"location.href='%@'", link] completionHandler:nil];
          typedWait(^BOOL { return typedPage(shell).errorPage != nil; }, 10, 114, @"link error page", ^{
            BrowserPage *now = typedPage(shell);
            if (![now.errorPage.failedURL.absoluteString isEqual:link]) { typedFail(114, @"link error page address"); return; }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
              BrowserPage *later = typedPage(shell);
              // Still the error page: no http retry was made for the link.
              if (!later.errorPage || httpFallbackCount != 2 || [((WKWebView *)later.view).URL.path isEqual:@"/link"]) { typedFail(114, @"link fell back to http"); return; }
              close(server);
              typedTest = NO;
              puts("Typed address checks passed: c++ encoding, localhost:PORT, refused and TLS https fallback, no link fallback");
              finishSmoke(0);
            });
          });
        });
      });
    });
}

static BOOL TypedSmokeOnce(void) {
    static BOOL started;
    if (started) return NO;
    started = YES;
    NSSet *before = [NSSet setWithArray:windows.allKeys];
    command(@"window");
    ShellView *shell = nil;
    for (NSString *wid in windows)
        if (![before containsObject:wid] && [windows[wid].contentView isKindOfClass:ShellView.class])
            shell = (ShellView *)windows[wid].contentView;
    if (!shell) { typedFail(119, @"no fresh window"); return YES; }
    TypedSmoke(shell);
    return YES;
}
