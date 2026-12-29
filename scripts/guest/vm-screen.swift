// Things that scripts/guest/record.sh needs on the screen of a test VM.
//
//   vm-screen alert   an alert that a program without a window of its own can ask
//                     macOS to show. The same process draws it as the privacy
//                     prompts. Ends when the alert does, after 30 seconds.
//   vm-screen lock    lock the screen at once
//   vm-screen switch  show the login window, as fast user switching does. The user stays
//                     logged in behind it, and only a password brings them back
//
// Compiled on the host and not part of the package. It refuses to run outside a
// VM, so it can never lock a real Mac.

import Foundation

var inVM: Int32 = 0
var size = MemoryLayout<Int32>.size
guard sysctlbyname("kern.hv_vmm_present", &inVM, &size, nil, 0) == 0, inVM == 1 else {
    fputs("This locks or leaves the screen, so it runs only in a VM.\n", stderr)
    exit(2)
}

/// Private, but the only way that needs no key press. The result says nothing.
func callLogin(_ function: String) {
    guard let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
          let symbol = dlsym(login, function) else {
        fputs("macOS has no \(function).\n", stderr)
        exit(1)
    }
    _ = unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)()
}

switch CommandLine.arguments.dropFirst().first {
case "alert":
    var answer: CFOptionFlags = 0
    CFUserNotificationDisplayAlert(
        30, kCFUserNotificationStopAlertLevel, nil, nil, nil,
        "Sample alert" as CFString, "Sample text" as CFString, "OK" as CFString, nil, nil, &answer)
case "lock": callLogin("SACLockScreenImmediate")
case "switch": callLogin("SACSwitchToLoginWindow")
default:
    fputs("Usage: vm-screen alert|lock|switch\n", stderr)
    exit(64)
}
