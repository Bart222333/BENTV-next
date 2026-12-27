import XCTest
@testable import BTCore

/// 加密配置解密验证（真实样例：Jsnzkpg 饭太硬系加密接口，2026-12-27 抓取）
final class TvBoxConfigDecryptTests: XCTestCase {

    func testDecryptRealEncryptedConfig() throws {
        let fixtures = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
        let hexURL = fixtures.appendingPathComponent("encrypted-config.hex")
        let data = try Data(contentsOf: hexURL)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(TvBoxConfigDecrypt.isEncryptedHex(text))

        let decrypted = try TvBoxConfigDecrypt.decryptIfEncrypted(data)

        // 与 openssl 解密基准逐字节一致
        let referenceURL = fixtures.appendingPathComponent("decrypted-config.json")
        XCTAssertEqual(decrypted, try Data(contentsOf: referenceURL))

        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: decrypted) as? [String: Any]
        )
        let sites = try XCTUnwrap(json["sites"] as? [[String: Any]])
        XCTAssertEqual(sites.count, 30)
        XCTAssertNotNil(json["lives"])
    }

    func testPlainConfigPassesThrough() throws {
        let plain = Data("{\"sites\":[]}".utf8)
        let result = try TvBoxConfigDecrypt.decryptIfEncrypted(plain)
        XCTAssertEqual(result, plain)
    }
}
