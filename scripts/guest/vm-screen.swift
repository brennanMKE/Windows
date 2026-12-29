// Things that scripts/guest/record.sh needs on the screen of a test VM.
//
//   vm-screen alert   an alert that a program without a window of its own can ask
//                     macOS to show. The same process draws it as the privacy
//                     prompts. Ends when the alert does, after 30 seconds.
//   vm-screen lock    lock the screen at once
//
// Compiled on the host and not part of the package. It refuses to run outside a
// VM, so it can never lock a real Mac.

import Foundation

var inVM: Int32 = 0
var size = MemoryLayout<Int32>.size
guard sysctlbyname("kern.hv_vmm_present", &inVM, &size, nil, 0) == 0, inVM == 1 else {
    fputs("This locks the screen, so it runs only in a VM.\n", stderr)
    exit(2)
}

switch CommandLine.arguments.dropFirst().first {
case "alert":
    var answer: CFOptionFlags = 0
    CFUserNotificationDisplayAlert(
        30, kCFUserNotificationStopAlertLevel, nil, nil, nil,
        "Sample alert" as CFString, "Sample text" as CFString, "OK" as CFString, nil, nil, &answer)
case "lock":
    // Private, but the only way that needs no key press. There is no result.
    guard let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
          let symbol = dlsym(login, "SACLockScreenImmediate") else {
        fputs("macOS has no SACLockScreenImmediate.\n", stderr)
        exit(1)
    }
    _ = unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)()
default:
    fputs("Usage: vm-screen alert|lock\n", stderr)
    exit(64)
}
