// SPDX-License-Identifier: GPL-3.0-or-later
// RemoteMFiIdentity adapts the Remote MFI HTTP client specification from
// shilapi/xcertplay (RemoteMfiAuthenticationClient.kt). See THIRD_PARTY_NOTICES.txt.
import Foundation
import CryptoKit
import Security

public enum AccessoryCertificateType: String, Equatable {
    case mfi
    case baa
}

public struct AccessoryBAACertificates: Equatable {
    public let leaf: Data
    public let intermediate: Data
    public init(leaf: Data, intermediate: Data) {
        self.leaf = leaf
        self.intermediate = intermediate
    }
}

public protocol AccessoryAuthenticating: AnyObject {
    var certificateType: AccessoryCertificateType { get }
    var protocolMajor: UInt8 { get }
    func prepareCertificate() throws
    func iap2CertificateParameters() throws -> [(id: UInt16, value: Data)]
    func mfiCertificateData() throws -> Data
    func baaCertificates() throws -> AccessoryBAACertificates
    func sign(challenge: Data) throws -> Data
    func resetSession() throws
}

/// Uses an X9.63 EC private-key representation and RFC4754 signatures.
/// Keys are supplied locally; no identity is embedded in this source file.
public final class AccessoryIdentity: AccessoryAuthenticating {
    public let certificateChain: Data
    private let key: SecKey
    private let publicKey: SecKey

    public var certificateType: AccessoryCertificateType { .mfi }
    public var protocolMajor: UInt8 { 3 }

    public init(certificateChain: Data, leafCertificate: Data, privateKeyX963: Data) throws {
        guard certificateChain.count <= 65536, privateKeyX963.count == 97,
              let certificate = SecCertificateCreateWithData(nil, leafCertificate as CFData),
              let publicKey = SecCertificateCopyKey(certificate) else {
            throw ProtocolError.malformed("accessory identity encoding")
        }
        var error: Unmanaged<CFError>?
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits: 256
        ]
        guard let key = SecKeyCreateWithData(privateKeyX963 as CFData, attributes as CFDictionary, &error) else {
            if let error { throw error.takeRetainedValue() }
            throw ProtocolError.malformed("EC private key")
        }
        self.key = key; self.publicKey = publicKey; self.certificateChain = certificateChain
        let challenge = Data(repeating: 0x5a, count: 32)
        let signature = try sign(challenge: challenge)
        guard SecKeyVerifySignature(publicKey, .ecdsaSignatureRFC4754, challenge as CFData, signature as CFData, &error) else {
            throw ProtocolError.malformed("certificate does not match private key")
        }
    }

    public func prepareCertificate() throws {}

    public func iap2CertificateParameters() throws -> [(id: UInt16, value: Data)] {
        [(id: 0, value: certificateChain)]
    }

    public func mfiCertificateData() throws -> Data {
        certificateChain
    }

    public func baaCertificates() throws -> AccessoryBAACertificates {
        throw ProtocolError.malformed("local identity is not using BAA certificates")
    }

    public func sign(challenge: Data) throws -> Data {
        guard challenge.count == 32 else { throw ProtocolError.malformed("MFi v3 challenge must be 32 bytes") }
        var error: Unmanaged<CFError>?
        guard let result = SecKeyCreateSignature(key, .ecdsaSignatureRFC4754, challenge as CFData, &error) else {
            if let error { throw error.takeRetainedValue() }
            throw ProtocolError.malformed("ECDSA signing failed")
        }
        return result as Data
    }

    public func resetSession() throws {}
}

public enum RemoteMFiError: Error, LocalizedError, Equatable {
    case invalidAddress(String)
    case httpError(statusCode: Int, detail: String)
    case invalidData(String)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress(let message): return message
        case .httpError(let statusCode, let detail): return "远程 MFi 服务返回 HTTP \(statusCode)：\(detail)"
        case .invalidData(let message): return "远程 MFi 数据无效：\(message)"
        case .network(let message): return "远程 MFi 请求失败：\(message)"
        }
    }
}

private final class RemoteMFiNoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Blocking HTTP client compatible with shilapi/xcertplay's Remote MFI API:
/// GET /mfi/certificate, POST /mfi/sign, POST /mfi/reset with optional Bearer token.
public final class RemoteMFiIdentity: AccessoryAuthenticating {
    public struct ProbeResult: Equatable {
        public let certificateType: AccessoryCertificateType
        public let protocolMajor: UInt8
        public let certificateBytes: Int
        public let elapsedMilliseconds: Int
    }

    private struct CertificateInfo {
        let type: AccessoryCertificateType
        let protocolMajor: UInt8
        let wireCertificate: Data
        let baa: AccessoryBAACertificates?
    }

    private static let certificatePath = "/mfi/certificate"
    private static let signPath = "/mfi/sign"
    private static let resetPath = "/mfi/reset"
    private static let jsonContentType = "application/json; charset=utf-8"
    private static let maximumResponseBytes = 65_525
    private static let maximumHTTPBodyBytes = 2 * 1024 * 1024
    private static let minimumChallengeBytes = 1
    private static let maximumChallengeBytes = 128

    public let baseAddress: String
    private let bearerToken: String?
    private let timeout: TimeInterval
    private let maximumAttempts: Int
    private let session: URLSession
    private let delegate = RemoteMFiNoRedirectDelegate()
    private let lock = NSLock()
    private var cachedCertificate: CertificateInfo?

    public static func validatedServerURL(_ raw: String) throws -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty else {
            throw RemoteMFiError.invalidAddress("请输入远程 MFi 服务地址（例如 http://192.168.1.10:8000）。")
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            throw RemoteMFiError.invalidAddress("远程 MFi 服务地址必须以 http:// 或 https:// 开头并包含主机名。")
        }
        return trimmed
    }

    public init(serverAddress: String,
                token: String? = nil,
                timeout: TimeInterval = 10,
                maximumAttempts: Int = 2,
                sessionConfiguration: URLSessionConfiguration? = nil) throws {
        self.baseAddress = try Self.validatedServerURL(serverAddress)
        let cleanToken = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bearerToken = (cleanToken?.isEmpty == false) ? cleanToken : nil
        self.timeout = max(1, timeout)
        self.maximumAttempts = max(1, maximumAttempts)
        let config = sessionConfiguration ?? URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = self.timeout
        config.timeoutIntervalForResource = max(self.timeout * 2, self.timeout + 5)
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public var certificateType: AccessoryCertificateType {
        lock.lock()
        let existing = cachedCertificate?.type
        lock.unlock()
        if let existing { return existing }
        return (try? loadCertificateInfo().type) ?? .mfi
    }

    public var protocolMajor: UInt8 {
        lock.lock()
        let existing = cachedCertificate?.protocolMajor
        lock.unlock()
        if let existing { return existing }
        return (try? loadCertificateInfo().protocolMajor) ?? 3
    }

    public func clearCache() {
        lock.lock()
        cachedCertificate = nil
        lock.unlock()
    }

    public func prepareCertificate() throws {
        _ = try loadCertificateInfo()
    }

    public func verifyConnection() throws -> ProbeResult {
        clearCache()
        let start = ProcessInfo.processInfo.systemUptime
        let info = try loadCertificateInfo()
        let elapsedMs = max(1, Int(((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded()))
        return ProbeResult(certificateType: info.type,
                           protocolMajor: info.protocolMajor,
                           certificateBytes: info.wireCertificate.count,
                           elapsedMilliseconds: elapsedMs)
    }

    public func iap2CertificateParameters() throws -> [(id: UInt16, value: Data)] {
        let info = try loadCertificateInfo()
        if let baa = info.baa {
            return [
                (id: 0, value: baa.leaf),
                (id: 1, value: Data([1])),
                (id: 2, value: baa.intermediate)
            ]
        }
        return [(id: 0, value: info.wireCertificate)]
    }

    public func mfiCertificateData() throws -> Data {
        try loadCertificateInfo().wireCertificate
    }

    public func baaCertificates() throws -> AccessoryBAACertificates {
        guard let baa = try loadCertificateInfo().baa else {
            throw RemoteMFiError.invalidData("Remote MFI service is not using BAA certificates")
        }
        return baa
    }

    public func sign(challenge: Data) throws -> Data {
        guard (Self.minimumChallengeBytes...Self.maximumChallengeBytes).contains(challenge.count) else {
            throw RemoteMFiError.invalidData("challenge must be \(Self.minimumChallengeBytes)..\(Self.maximumChallengeBytes) bytes")
        }
        let payload: [String: String] = [
            "challenge": challenge.base64EncodedString(),
            "requestId": UUID().uuidString.lowercased()
        ]
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let responseData = try performRequest(method: "POST", path: Self.signPath, body: body, retry: true)
        guard let json = try? JSONSerialization.jsonObject(with: responseData, options: []) as? [String: Any],
              let encoded = json["signature"] as? String else {
            throw RemoteMFiError.invalidData("Remote MFI response is missing 'signature'")
        }
        guard let signature = Data(base64Encoded: encoded) else {
            throw RemoteMFiError.invalidData("Remote signature is not valid base64")
        }
        guard !signature.isEmpty, signature.count <= Self.maximumResponseBytes else {
            throw RemoteMFiError.invalidData("Invalid remote signature length \(signature.count)")
        }
        return signature
    }

    public func resetSession() throws {
        clearCache()
        _ = try performRequest(method: "POST", path: Self.resetPath, body: Data("{}".utf8), retry: false)
    }

    private func loadCertificateInfo() throws -> CertificateInfo {
        lock.lock()
        if let cached = cachedCertificate {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let responseData = try performRequest(method: "GET", path: Self.certificatePath, body: nil, retry: true)
        let info = try Self.parseCertificateResponse(responseData)

        lock.lock()
        cachedCertificate = info
        lock.unlock()
        return info
    }

    private static func parseCertificateResponse(_ data: Data) throws -> CertificateInfo {
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw RemoteMFiError.invalidData("Certificate response is not a JSON object")
        }
        guard let majorNumber = json["protocolMajor"] as? NSNumber,
              let majorInt = Int(exactly: majorNumber.int64Value),
              (0...255).contains(majorInt) else {
            throw RemoteMFiError.invalidData("Invalid or missing remote MFI protocolMajor")
        }
        let typeText = (json["type"] as? String ?? "mfi").lowercased()
        let type: AccessoryCertificateType
        switch typeText {
        case "mfi": type = .mfi
        case "baa": type = .baa
        default: throw RemoteMFiError.invalidData("Unsupported remote MFI certificate type '\(typeText)'")
        }
        guard let encodedCert = json["certificate"] as? String else {
            throw RemoteMFiError.invalidData("Remote MFI response is missing 'certificate'")
        }
        guard let certificate = Data(base64Encoded: encodedCert) else {
            throw RemoteMFiError.invalidData("Remote certificate is not valid base64")
        }
        guard !certificate.isEmpty, certificate.count <= maximumResponseBytes else {
            throw RemoteMFiError.invalidData("Invalid remote certificate length \(certificate.count)")
        }
        guard let expectedHex = json["certificateSha256"] as? String else {
            throw RemoteMFiError.invalidData("Remote MFI response is missing 'certificateSha256'")
        }
        let expectedDigest = try decodeSHA256Hex(expectedHex)
        let actualDigest = Data(SHA256.hash(data: certificate))
        guard actualDigest == expectedDigest else {
            throw RemoteMFiError.invalidData("Remote certificate SHA-256 does not match certificateSha256")
        }
        let baa: AccessoryBAACertificates?
        if type == .baa {
            baa = try parseBAAPackage(certificate)
        } else {
            baa = nil
        }
        return CertificateInfo(type: type, protocolMajor: UInt8(majorInt), wireCertificate: certificate, baa: baa)
    }

    private static func parseBAAPackage(_ data: Data) throws -> AccessoryBAACertificates {
        guard data.count >= 8 else {
            throw RemoteMFiError.invalidData("BAA certificate package is too short")
        }
        let leafLength = Int(data.be32(0))
        let intermediateLength = Int(data.be32(4))
        guard leafLength > 0, intermediateLength > 0,
              8 + leafLength + intermediateLength == data.count else {
            throw RemoteMFiError.invalidData("BAA certificate package has invalid lengths")
        }
        let leaf = Data(data.subdata(in: 8..<(8 + leafLength)))
        let intermediate = Data(data.subdata(in: (8 + leafLength)..<data.count))
        return AccessoryBAACertificates(leaf: leaf, intermediate: intermediate)
    }

    private static func decodeSHA256Hex(_ hex: String) throws -> Data {
        let chars = Array(hex)
        guard chars.count == 64 else {
            throw RemoteMFiError.invalidData("certificateSha256 must contain 64 hexadecimal characters")
        }
        var output = Data(capacity: 32)
        for index in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(String(chars[index...(index + 1)]), radix: 16) else {
                throw RemoteMFiError.invalidData("certificateSha256 must contain 64 hexadecimal characters")
            }
            output.append(byte)
        }
        return output
    }

    private func performRequest(method: String, path: String, body: Data?, retry: Bool) throws -> Data {
        let attempts = retry ? maximumAttempts : 1
        var lastError: Error = RemoteMFiError.network("unknown error")
        for attempt in 0..<attempts {
            do {
                let (statusCode, responseData) = try executeOnce(method: method, path: path, body: body)
                if (200...299).contains(statusCode) {
                    return responseData
                }
                let detail = Self.extractDetail(from: responseData) ?? "HTTP \(statusCode)"
                let failure = RemoteMFiError.httpError(statusCode: statusCode, detail: detail)
                let retryable = statusCode == 408 || statusCode == 429 || (500...599).contains(statusCode)
                if attempt + 1 >= attempts || !retryable {
                    throw failure
                }
                lastError = failure
            } catch let error as RemoteMFiError {
                guard case .network = error else { throw error }
                lastError = error
                if attempt + 1 >= attempts { throw error }
            } catch {
                lastError = RemoteMFiError.network(error.localizedDescription)
                if attempt + 1 >= attempts { throw lastError }
            }
        }
        throw lastError
    }

    private func executeOnce(method: String, path: String, body: Data?) throws -> (Int, Data) {
        guard let url = URL(string: baseAddress + path) else {
            throw RemoteMFiError.invalidAddress("无效的远程 MFi 请求地址。")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(Self.jsonContentType, forHTTPHeaderField: "Accept")
        if let bearerToken {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue(Self.jsonContentType, forHTTPHeaderField: "Content-Type")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var capturedData: Data?
        var capturedResponse: URLResponse?
        var capturedError: Error?
        let task = session.dataTask(with: request) { data, response, error in
            capturedData = data
            capturedResponse = response
            capturedError = error
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 2) == .timedOut {
            task.cancel()
            throw RemoteMFiError.network("请求超时（\(Int(timeout)) 秒）")
        }
        if let capturedError {
            throw RemoteMFiError.network(capturedError.localizedDescription)
        }
        guard let http = capturedResponse as? HTTPURLResponse else {
            throw RemoteMFiError.network("未收到有效的 HTTP 响应")
        }
        let data = capturedData ?? Data()
        guard data.count <= Self.maximumHTTPBodyBytes else {
            throw RemoteMFiError.invalidData("Remote MFI response exceeds \(Self.maximumHTTPBodyBytes) bytes")
        }
        return (http.statusCode, data)
    }

    private static func extractDetail(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let detail = json["detail"] as? String else { return nil }
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
