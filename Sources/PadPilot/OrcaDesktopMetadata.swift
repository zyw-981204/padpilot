import Foundation
import SQLite3
import PadPilotCore

/// A read-only, optional projection. Schema changes must never break CLI discovery or navigation.
enum OrcaDesktopMetadata {
    static func read() -> [SessionMetadata]? {
        guard let data = projection(query), let items = try? JSONDecoder().decode([SessionMetadata].self, from: data),
              !items.isEmpty else { return nil }
        return items
    }

    static func readQuickCommands() -> [OrcaQuickCommand]? {
        guard let data = projection("SELECT coalesce(json_extract(payload,'$.terminalQuickCommands'),'[]') FROM profile_state_documents WHERE domain='settings' AND domain_version=1 LIMIT 1") else { return nil }
        return try? JSONDecoder().decode([OrcaQuickCommand].self, from: data)
    }

    private static func projection(_ query: String) -> Data? {
        struct Index: Decodable {
            struct Profile: Decodable { let id: String }
            let activeProfileId: String
            let profiles: [Profile]
        }
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Orca")
        guard let data = try? Data(contentsOf: root.appendingPathComponent("orca-profile-index.json")),
              let index = try? JSONDecoder().decode(Index.self, from: data),
              index.activeProfileId.range(of: "^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$", options: .regularExpression) != nil,
              index.profiles.contains(where: { $0.id == index.activeProfileId }) else { return nil }
        let file = root.appendingPathComponent("profiles").appendingPathComponent(index.activeProfileId)
            .appendingPathComponent("profile-state.db")
        var database: OpaquePointer?
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let database { sqlite3_close(database) }
            return nil
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 150)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_text(statement, 0) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard count <= 8_000_000 else { return nil }
        let result = Data(bytes: bytes, count: count)
        // A profile switch during the read must not attach another profile's names or history.
        guard (try? Data(contentsOf: root.appendingPathComponent("orca-profile-index.json"))) == data else { return nil }
        return result
    }

    private static let query = """
    WITH documents AS (
      SELECT domain, payload, updated_at FROM profile_state_documents
      WHERE domain_version = 1 AND domain IN ('projectGroups', 'folderWorkspaces', 'repos', 'workspaceSession')
    ), names AS (
      SELECT w.key AS workspace, json_extract(t.value,'$.id') AS tab,
        json_extract(t.value,'$.customTitle') AS name
      FROM documents d, json_each(d.payload,'$.tabsByWorktree') w, json_each(w.value) t
      WHERE d.domain='workspaceSession'
    ), active AS (
      SELECT payload, updated_at,
        CASE WHEN json_extract(payload,'$.activeWorkspaceKey') LIKE 'folder:%'
          THEN json_extract(payload,'$.activeWorkspaceKey')
          WHEN json_extract(payload,'$.activeWorkspaceKey') LIKE 'worktree:%'
          THEN substr(json_extract(payload,'$.activeWorkspaceKey'),10)
          ELSE json_extract(payload,'$.activeWorktreeId') END AS workspace
      FROM documents WHERE domain='workspaceSession'
    )
    SELECT json_group_array(json(record)) FROM (
      SELECT json_object('kind','group','id',json_extract(e.value,'$.id'),
        'name',json_extract(e.value,'$.name')) AS record
      FROM documents d, json_each(d.payload) e WHERE d.domain='projectGroups'
      UNION ALL
      SELECT json_object('kind','folder','id',json_extract(e.value,'$.id'),
        'name',json_extract(e.value,'$.name'),'path',json_extract(e.value,'$.folderPath'),
        'group',json_extract(e.value,'$.projectGroupId'),
        'host',coalesce(json_extract(e.value,'$.executionHostId'),
          CASE WHEN json_extract(e.value,'$.connectionId') IS NULL THEN 'local' ELSE '' END))
      FROM documents d, json_each(d.payload) e WHERE d.domain='folderWorkspaces'
        AND coalesce(json_extract(e.value,'$.isArchived'),0)=0
      UNION ALL
      SELECT json_object('kind','repo','id',json_extract(e.value,'$.id'),
        'name',json_extract(e.value,'$.displayName'),'path',json_extract(e.value,'$.path'),
        'group',json_extract(e.value,'$.projectGroupId'))
      FROM documents d, json_each(d.payload) e WHERE d.domain='repos'
      UNION ALL
      SELECT json_object('kind','tab','workspace',w.key,'tab',json_extract(t.value,'$.entityId'),
        'name',coalesce(nullif(n.name,''),json_extract(t.value,'$.title')),
        'usedAt',json_extract(t.value,'$.lastFocusedAt') / 1000.0)
      FROM documents d, json_each(d.payload,'$.unifiedTabs') w, json_each(w.value) t
      LEFT JOIN names n ON n.workspace=w.key AND n.tab=json_extract(t.value,'$.entityId')
      WHERE d.domain='workspaceSession' AND json_extract(t.value,'$.contentType')='terminal'
      UNION ALL
      SELECT json_object('kind','active','workspace',workspace,
        'host',coalesce(json_extract(payload,'$.activeWorkspaceExecutionHostId'),'local'),
        'tab',coalesce((SELECT value FROM json_each(payload,'$.activeTabIdByWorktree') WHERE key=workspace),
          json_extract(payload,'$.activeTabId')), 'usedAt',updated_at / 1000.0)
      FROM active
    )
    """
}
