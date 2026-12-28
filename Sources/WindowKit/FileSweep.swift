import Foundation

public enum FileSweep {
    /// Deletes the items in `directory` last modified before `cutoff`.
    public static func removeItems(in directory: URL, modifiedBefore cutoff: Date) {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for item in items {
            guard let mod = try? item.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate else { continue }
            if mod < cutoff { try? FileManager.default.removeItem(at: item) }
        }
    }
}
