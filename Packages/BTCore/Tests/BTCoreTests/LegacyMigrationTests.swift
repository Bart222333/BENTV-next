import XCTest
import SwiftData
@testable import BTCore

final class LegacyMigrationTests: XCTestCase {

    @MainActor
    func testImportGroupsMergesAndIsIdempotent() throws {
        let json = """
        [
          {"config":1,"configTitle":"旧A","name":"频道一","group":"G","url":"http://a/1.ts","logo":"","tvgName":"","seq":0,"httpHeader":"","httpUserAgent":"","httpReferrer":""},
          {"config":1,"configTitle":"旧A","name":"频道一","group":"G","url":"http://a/2.ts","logo":"","tvgName":"","seq":1,"httpHeader":"","httpUserAgent":"","httpReferrer":""},
          {"config":2,"configTitle":"旧B","name":"频道二","group":"H","url":"http://b/1.ts","logo":"http://l","tvgName":"","seq":0,"httpHeader":"Cookie: x=1","httpUserAgent":"","httpReferrer":""}
        ]
        """
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("legacy-migration-test.json")
        try json.data(using: .utf8)!.write(to: tmp)

        let container = try ModelContainer(
            for: BTStore.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext

        // 3 条记录，旧A 内同名同组合并为 1 主 + 1 备选
        let imported = try LegacyMigration.importLegacy(into: context, path: tmp.path)
        XCTAssertEqual(imported, 2)

        let subs = try context.fetch(FetchDescriptor<Subscription>())
        XCTAssertEqual(subs.count, 2)
        let subA = try XCTUnwrap(subs.first { $0.title == "旧A" })
        XCTAssertEqual(subA.kind, .legacy)
        XCTAssertEqual(subA.channels.count, 1)
        XCTAssertEqual(subA.channels.first?.alternatives, ["http://a/2.ts"])
        let subB = try XCTUnwrap(subs.first { $0.title == "旧B" })
        XCTAssertEqual(subB.channels.first?.httpHeaders["http-header"], "Cookie: x=1")
        XCTAssertEqual(subB.channels.first?.tvgLogo, "http://l")

        // 幂等：重复导入不产生重复配置
        let again = try LegacyMigration.importLegacy(into: context, path: tmp.path)
        XCTAssertEqual(again, 2)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Subscription>()).count, 2)
    }

    @MainActor
    func testMissingFileThrows() throws {
        let container = try ModelContainer(
            for: BTStore.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        XCTAssertThrowsError(
            try LegacyMigration.importLegacy(
                into: container.mainContext,
                path: "/nonexistent/legacy.json"
            )
        )
    }
}
