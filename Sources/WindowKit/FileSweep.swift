import Foundation

public enum FileSweep {
    /// Deletes the items in `directory` last modified before `cutoff` whose name
    /// passes `matching`.
    public static func removeItems(in directory: URL, modifiedBefore cutoff: Date,
                                   matching: (String) -> Bool = { _ in true }) {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for item in items where matching(item.lastPathComponent) {
            guard let mod = try? item.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate else { continue }
            if mod < cutoff { try? FileManager.default.removeItem(at: item) }
        }
    }

    /// Deletes old responses that no client collected, and old temporary files
    /// from either side. Requests still waiting are kept, whatever their age.
    public static func removeLeftovers(inRequests directory: URL, modifiedBefore cutoff: Date) {
        removeItems(in: directory, modifiedBefore: cutoff) {
            $0.hasSuffix(".response.json") || $0.hasSuffix(".tmp")
        }
    }
}
