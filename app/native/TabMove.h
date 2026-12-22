// WebKit knows which frame owns the key event. Never send typed content
// across the bridge, and never accept commands from the page's JS world.
@interface TabMoveHandler : NSObject <WKScriptMessageHandler>
@end
@implementation TabMoveHandler
-(void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    WKWebView *web=message.webView;
    NSWindow *window=web.window;
    ShellView *shell=(ShellView *)window.contentView;
    if (!window.keyWindow || ![shell isKindOfClass:ShellView.class] || web.superview!=shell.content) return;
    NSResponder *focus=window.firstResponder;
    if (![focus isKindOfClass:NSView.class] || ![(NSView *)focus isDescendantOf:web]) return;
    if ([message.body isEqual:@"ArrowLeft"]) [shell moveSelectedTabBy:-1];
    if ([message.body isEqual:@"ArrowRight"]) [shell moveSelectedTabBy:1];
}
@end

static void installTabMove(WKUserContentController *controller) {
    WKContentWorld *world=[WKContentWorld worldWithName:@"ChromeRewrite.TabMove"];
    [controller addScriptMessageHandler:[TabMoveHandler new] contentWorld:world name:@"moveTab"];
    NSString *source=@"window.addEventListener('keydown', e => {"
        "if (!e.isTrusted || !e.metaKey || !e.shiftKey || e.altKey || e.ctrlKey || e.isComposing ||"
        "    (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight')) return;"
        "if (document.designMode === 'on' || e.composedPath().some(n => n instanceof Element &&"
        "    (n.isContentEditable || n.matches('input, textarea, select, [role=textbox], [role=searchbox]')))) return;"
        "e.preventDefault(); e.stopImmediatePropagation();"
        "window.webkit.messageHandlers.moveTab.postMessage(e.key);"
        "}, true);";
    [controller addUserScript:[[WKUserScript alloc] initWithSource:source
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO inContentWorld:world]];
}
