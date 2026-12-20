// macOS native compilation probe. Pipe the Rust export into this script on stdin.
import Foundation
import WebKit

let data = FileHandle.standardInput.readDataToEndOfFile()
guard let json = String(data: data, encoding: .utf8) else { fatalError("Invalid UTF-8") }
let identifier = "blocking-synthetic-probe-\(UUID().uuidString)"
let store = WKContentRuleListStore.default()
var done = false
var success = false
store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
    guard list != nil else {
        fputs("Compilation failed: \(String(describing: error))\n", stderr)
        done = true
        return
    }
    store.removeContentRuleList(forIdentifier: identifier) { error in
        if let error = error { fputs("Cleanup failed: \(error)\n", stderr) }
        success = error == nil
        done = true
    }
}
while !done { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
if !success { exit(1) }
print("WebKit compilation and cleanup succeeded")
