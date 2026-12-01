import GRDB

// GRDB conformances for the plain value types (columns are snake_case).
extension Repo: FetchableRecord, PersistableRecord {
    public static var databaseTableName: String { "repos" }
    public static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    public static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }
}
extension Project: FetchableRecord, PersistableRecord {
    public static var databaseTableName: String { "projects" }
    public static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    public static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }
}
extension Session: FetchableRecord, PersistableRecord {
    public static var databaseTableName: String { "sessions" }
    public static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    public static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }
}
extension Todo: FetchableRecord, PersistableRecord {
    public static var databaseTableName: String { "todos" }
    public static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    public static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }
}
