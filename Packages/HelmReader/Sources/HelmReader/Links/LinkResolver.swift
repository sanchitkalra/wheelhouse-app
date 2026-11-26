import Foundation

public enum LinkResolver {
    /// Rules 3.2. TODO(owner A): the stub ignores everything as `.empty`.
    public static func resolve(_ raw: String, cwd: String, home: String, files: FileProbing) -> LinkTarget {
        .ignored(.empty)
    }
}
