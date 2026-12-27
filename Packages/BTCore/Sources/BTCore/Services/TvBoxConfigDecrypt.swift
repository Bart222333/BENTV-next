import Foundation
import CommonCrypto

/// TVBox 加密配置解密（自解密 hex 方言，2026-12 社区主流）。
/// 格式：hex("$#" + key + "#$") + hex(AES-128-CBC 密文, PKCS#7) + hex(iv)
/// key/iv 为 ASCII 字符串，右侧补 '0' 到 16 字节。
/// 实测样例：Jsnzkpg 配置（key=dhcfjno，iv=13 位数字时间戳）。
public enum TvBoxConfigDecrypt {

    public enum DecryptError: Error, CustomStringConvertible {
        case notEncrypted
        case badHeader
        case decryptFailed(String)

        public var description: String {
            switch self {
            case .notEncrypted: return "非加密配置"
            case .badHeader: return "加密头格式异常"
            case .decryptFailed(let reason): return "解密失败：\(reason)"
            }
        }
    }

    /// 内容是否为加密 hex 形态：全 [0-9a-f]、偶数长度、且以 "$#" 的 hex 开头
    public static func isEncryptedHex(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count.isMultiple(of: 2), trimmed.count >= 22 else { return false }
        guard trimmed.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return false }
        return trimmed.hasPrefix("2423")  // "$#"
    }

    /// 解密；非加密形态原样返回
    public static func decryptIfEncrypted(_ data: Data) throws -> Data {
        guard let text = String(data: data, encoding: .utf8), isEncryptedHex(text) else {
            return data
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(hexString: trimmed) else { throw DecryptError.decryptFailed("hex 解码失败") }
        guard raw.count > 24 else { throw DecryptError.badHeader }
        let header = raw.subdata(in: 0..<11)
        guard header.count == 11,
              let headerText = String(data: header, encoding: .utf8),
              headerText.hasPrefix("$#"), headerText.hasSuffix("#$") else {
            throw DecryptError.badHeader
        }
        let key = String(headerText.dropFirst(2).dropLast(2))
        let iv = String(data: raw.subdata(in: (raw.count - 13)..<(raw.count)), encoding: .utf8) ?? ""
        let cipher = raw.subdata(in: 11..<(raw.count - 13))
        guard cipher.count % 16 == 0, !cipher.isEmpty else {
            throw DecryptError.decryptFailed("密文长度非法：\(cipher.count)")
        }

        let keyBytes = padded(key, 16)
        let ivBytes = padded(iv, 16)
        var outLength = cipher.count + 16
        var out = Data(count: outLength)
        let status = out.withUnsafeMutableBytes { outPtr -> CCCryptorStatus in
            cipher.withUnsafeBytes { cipherPtr in
                CCCrypt(
                    CCOperation(kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyBytes.withUnsafeBytes { $0.baseAddress },
                    keyBytes.count,
                    ivBytes.withUnsafeBytes { $0.baseAddress },
                    cipherPtr.baseAddress,
                    cipher.count,
                    outPtr.baseAddress,
                    outLength,
                    &outLength
                )
            }
        }
        guard status == kCCSuccess else {
            throw DecryptError.decryptFailed("CCCrypt status \(status)")
        }
        return out.subdata(in: 0..<outLength)
    }

    private static func padded(_ text: String, _ length: Int) -> Data {
        var bytes = Array(text.utf8)
        while bytes.count < length { bytes.append(0x30) }  // '0'
        return Data(bytes.prefix(length))
    }
}

extension Data {
    init?(hexString: String) {
        var data = Data(capacity: hexString.count / 2)
        var index = hexString.startIndex
        while index < hexString.endIndex {
            let next = hexString.index(index, offsetBy: 2)
            guard let byte = UInt8(hexString[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        self = data
    }
}
