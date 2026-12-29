import Darwin

/// Proof that this process runs in a virtual machine.
///
/// Every request takes one, and the only way to get one is `check`, so no code
/// path can ask for access on a real Mac without having looked first.
public struct VMPermit: Sendable {
    private init() {}

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// Only a clear 1 counts. A flag that cannot be read is a refusal too.
    public static func check(flag: Int32?) throws(Refusal) -> VMPermit {
        guard let flag else {
            throw Refusal(description: "cannot tell whether this is a virtual machine")
        }
        guard flag == 1 else {
            throw Refusal(description: "this is not a virtual machine (kern.hv_vmm_present is \(flag))")
        }
        return VMPermit()
    }

    /// `kern.hv_vmm_present`, or nil if it cannot be read.
    public static func systemFlag() -> Int32? {
        var flag: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.hv_vmm_present", &flag, &size, nil, 0) == 0,
              size == MemoryLayout<Int32>.size else { return nil }
        return flag
    }
}
