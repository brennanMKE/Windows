// LabHost: an app that runs a command, as a terminal does.
//
//   LabHost COMMAND [ARGUMENT...]
//
// For the VM tests only, and not part of the package. macOS holds this app
// responsible for what the command asks for, so a prompt names LabHost and not the
// command. A shell between the two is there on purpose, as in a terminal. Ends
// with the command, and with its exit code.

import AppKit

var inVM: Int32 = 0
var size = MemoryLayout<Int32>.size
guard sysctlbyname("kern.hv_vmm_present", &inVM, &size, nil, 0) == 0, inVM == 1 else {
    fputs("This starts commands that raise permission prompts, so it runs only in a VM.\n", stderr)
    exit(2)
}
let command = Array(CommandLine.arguments.dropFirst())
guard !command.isEmpty else {
    fputs("Usage: LabHost COMMAND [ARGUMENT...]\n", stderr)
    exit(64)
}

let shell = Process()
shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
// The second command keeps the shell from replacing itself with the first.
shell.arguments = ["-f", "-c", "\"$@\"; exit $?", "zsh"] + command
shell.terminationHandler = { exit($0.terminationStatus) }
try shell.run()
NSApplication.shared.run()
