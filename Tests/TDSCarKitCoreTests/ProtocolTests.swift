import XCTest
import CryptoKit
import Security
@testable import TDSCarKitCore

final class ProtocolTests: XCTestCase {
    func testIAP2KnownHeaderAndFragmentedPackets() throws {
        let ack = IAP2Packet(control: 0x40, sequence: 1, acknowledgement: 2, session: 0)
        XCTAssertEqual(try ack.encoded(), Data([0xff, 0x5a, 0, 9, 0x40, 1, 2, 0, 0x5b]))
        let message = IAP2Message(id: 0xaa03, parameters: [.init(id: 0, value: Data([1, 2, 3]))])
        let packet = IAP2Packet(control: 0x40, sequence: 255, acknowledgement: 2, session: 10, payload: try message.encoded())
        let bytes = IAP2Packet.presence + (try ack.encoded()) + (try packet.encoded())
        var parser = IAP2Parser(); var events: [IAP2Event] = []
        for byte in bytes { events += try parser.append(Data([byte])) }
        XCTAssertEqual(events, [.presence, .packet(ack), .packet(packet)])
        XCTAssertEqual(try IAP2Message.parse(packet.payload), message)
    }
    func testIAP2RejectsCorruptionAndMalformedParameters() throws {
        var bytes = try IAP2Packet(control: 0x40, sequence: 0, acknowledgement: 0, session: 1, payload: Data([1])).encoded()
        bytes[9] ^= 1
        var parser = IAP2Parser(); XCTAssertThrowsError(try parser.append(bytes))
        XCTAssertThrowsError(try IAP2Parameter.parse(Data([0, 0, 0, 1])))
        XCTAssertThrowsError(try IAP2Message(id: 1, parameters: [.init(id: 0, value: Data(count: 65535))]).encoded())
    }
    func testRTSPFragmentationBinaryBodyAndPipelining() throws {
        let first = Data("POST /auth-setup RTSP/1.0\r\nCSeq: 1\r\nContent-Length: 4\r\n\r\n".utf8) + Data([0, 255, 13, 10])
        let second = Data("OPTIONS * RTSP/1.0\r\nCSeq: 2\r\n\r\n".utf8)
        var parser = RTSPParser(); var requests: [RTSPRequest] = []
        for byte in first + second { requests += try parser.append(Data([byte])) }
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].body, Data([0, 255, 13, 10]))
        XCTAssertEqual(requests[1].method, "OPTIONS")
        let response = String(decoding: RTSPResponse().encoded(for: requests[1]), as: UTF8.self)
        XCTAssertTrue(response.contains("CSeq: 2\r\n"))
    }
    func testRTSPRejectsAmbiguousOrOversizedLengths() {
        for headers in ["Content-Length: -1", "Content-Length: 99999999", "Content-Length: 0\r\nContent-Length: 1", "Transfer-Encoding: chunked"] {
            var parser = RTSPParser()
            XCTAssertThrowsError(try parser.append(Data("POST / RTSP/1.0\r\n\(headers)\r\n\r\n".utf8)))
        }
    }
    func testBLEFramePartialAndOversize() throws {
        let frame = BLEFrame(type: 3, payload: Data([0xe1, 0x41, 0x61, 0x01]))
        XCTAssertEqual(try frame.encoded().prefix(6), Data([0, 3, 0, 0, 0, 4]))
        var parser = BLEFrameParser(); var frames: [BLEFrame] = []
        for byte in try frame.encoded() { frames += try parser.append(Data([byte])) }
        XCTAssertEqual(frames, [frame])
        XCTAssertThrowsError(try parser.append(Data([0, 1, 0, 1, 0, 1])))
    }
    func testAnnexBConversion() throws {
        let units = try AnnexB.units(in: Data([0, 0, 0, 1, 0x67, 2, 0, 0, 1, 0x68, 3]))
        XCTAssertEqual(units, [Data([0x67, 2]), Data([0x68, 3])])
        XCTAssertEqual(try AnnexB.lengthPrefixed(units), Data([0, 0, 0, 2, 0x67, 2, 0, 0, 0, 2, 0x68, 3]))
        XCTAssertThrowsError(try AnnexB.units(in: Data([0, 0, 1])))
    }
    func testLocalIdentityMatchesCertificateAndSigns() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".local/Identity")
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("private.x963").path) else {
            throw XCTSkip("Local identity has not been imported")
        }
        let identity = try AccessoryIdentity(certificateChain: Data(contentsOf: folder.appendingPathComponent("certificate.p7b")),
            leafCertificate: Data(contentsOf: folder.appendingPathComponent("leaf.cer")),
            privateKeyX963: Data(contentsOf: folder.appendingPathComponent("private.x963")))
        XCTAssertEqual(try identity.sign(challenge: Data(repeating: 3, count: 32)).count, 64)
        XCTAssertThrowsError(try identity.sign(challenge: Data([1])))
    }
    func testOPACKIdentificationEncoding() throws {
        XCTAssertEqual(try OPACK.encode(.dictionary(["a": .bool(true)])), Data([0xe1, 0x41, 0x61, 0x01]))
        XCTAssertEqual(try OPACK.encode(.uint(7000)), Data([0x31, 0x58, 0x1b]))
        XCTAssertEqual(try OPACK.encode(.string(String(repeating: "a", count: 33))).prefix(2), Data([0x61, 33]))
    }
    func testAESCTRKnownNISTVector() throws {
        func hex(_ text: String) -> Data {
            let chars = Array(text); return Data(stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0...$0+1]), radix: 16)! })
        }
        let encrypted = try MFiSAP.aesCTR(key: hex("2b7e151628aed2a6abf7158809cf4f3c"),
            iv: hex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"), data: hex("6bc1bee22e409f96e93d7e117393172a"))
        XCTAssertEqual(encrypted, hex("874d6191b620e3261bef6864990db6ce"))
    }
    func testMFiSAPResponseCanBeVerifiedByController() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".local/Identity")
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("private.x963").path) else {
            throw XCTSkip("Local identity has not been imported")
        }
        let chain = try Data(contentsOf: folder.appendingPathComponent("certificate.p7b"))
        let leaf = try Data(contentsOf: folder.appendingPathComponent("leaf.cer"))
        let identity = try AccessoryIdentity(certificateChain: chain, leafCertificate: leaf,
            privateKeyX963: Data(contentsOf: folder.appendingPathComponent("private.x963")))
        let controller = Curve25519.KeyAgreement.PrivateKey()
        let response = try MFiSAP.respond(to: Data([1]) + controller.publicKey.rawRepresentation, identity: identity)
        let accessoryPublic = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: response.prefix(32))
        let shared = try controller.sharedSecretFromKeyAgreement(with: accessoryPublic)
        let secret = shared.withUnsafeBytes { Data($0) }
        XCTAssertEqual(Int(response.be32(32)), chain.count)
        XCTAssertEqual(Data(response.dropFirst(36).prefix(chain.count)), chain)
        XCTAssertEqual(response.be32(36 + chain.count), 64)
        let encryptedSignature = Data(response.dropFirst(40 + chain.count))
        let signature = try MFiSAP.aesCTR(key: Data(Insecure.SHA1.hash(data: Data("AES-KEY".utf8) + secret).prefix(16)),
            iv: Data(Insecure.SHA1.hash(data: Data("AES-IV".utf8) + secret).prefix(16)), data: encryptedSignature)
        let certificate = SecCertificateCreateWithData(nil, leaf as CFData)!
        let publicKey = SecCertificateCopyKey(certificate)!
        let digest = Data(SHA256.hash(data: accessoryPublic.rawRepresentation + controller.publicKey.rawRepresentation))
        XCTAssertTrue(SecKeyVerifySignature(publicKey, .ecdsaSignatureRFC4754, digest as CFData, signature as CFData, nil))
        XCTAssertThrowsError(try MFiSAP.respond(to: Data([2]) + controller.publicKey.rawRepresentation, identity: identity))
    }

    func testRemoteMFiValidationCertificateSignRetryAndReset() throws {
        XCTAssertThrowsError(try RemoteMFiIdentity.validatedServerURL(""))
        XCTAssertThrowsError(try RemoteMFiIdentity.validatedServerURL("ftp://127.0.0.1:8000"))
        XCTAssertThrowsError(try RemoteMFiIdentity.validatedServerURL("http://"))
        XCTAssertEqual(try RemoteMFiIdentity.validatedServerURL(" http://127.0.0.1:8000/// "), "http://127.0.0.1:8000")

        let cert = Data([0x30, 0x82, 0x01, 0x02, 0x03, 0x04])
        let certHash = SHA256.hash(data: cert).map { String(format: "%02x", $0) }.joined()
        let sig = Data(repeating: 0xAB, count: 64)
        let lock = NSLock()
        var certRequests = 0
        var signBodies: [[String: String]] = []
        var resetRequests = 0

        let config = MockRemoteMFiURLProtocol.configuration { request, body in
            lock.lock(); defer { lock.unlock() }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/mfi/certificate"):
                certRequests += 1
                let json = "{\"protocolMajor\":3,\"certificate\":\"\(cert.base64EncodedString())\",\"certificateSha256\":\"\(certHash)\"}"
                return (200, Data(json.utf8))
            case ("POST", "/mfi/sign"):
                let object = (try? JSONSerialization.jsonObject(with: body) as? [String: String]) ?? [:]
                signBodies.append(object)
                if signBodies.count == 1 {
                    return (500, Data("{\"detail\":\"temporary busy\"}".utf8))
                }
                let json = "{\"signature\":\"\(sig.base64EncodedString())\"}"
                return (200, Data(json.utf8))
            case ("POST", "/mfi/reset"):
                resetRequests += 1
                return (500, Data("{\"detail\":\"chip reset failed\"}".utf8))
            default:
                return (404, Data("{\"detail\":\"not found\"}".utf8))
            }
        }
        defer { MockRemoteMFiURLProtocol.clear() }

        let client = try RemoteMFiIdentity(serverAddress: "http://mock.remote.local:8080/", token: "secret-token", timeout: 5, maximumAttempts: 2, sessionConfiguration: config)
        let params = try client.iap2CertificateParameters()
        XCTAssertEqual(params.count, 1)
        XCTAssertEqual(params[0].id, 0)
        XCTAssertEqual(params[0].value, cert)
        XCTAssertEqual(try client.mfiCertificateData(), cert)
        XCTAssertEqual(client.certificateType, .mfi)
        XCTAssertEqual(client.protocolMajor, 3)
        XCTAssertEqual(certRequests, 1)

        let challenge = Data([1, 2, 3, 4])
        XCTAssertEqual(try client.sign(challenge: challenge), sig)
        XCTAssertEqual(signBodies.count, 2)
        XCTAssertEqual(signBodies[0]["requestId"], signBodies[1]["requestId"])
        XCTAssertEqual(signBodies[0]["challenge"], challenge.base64EncodedString())

        do {
            try client.resetSession()
            XCTFail("expected HTTP 500 on reset")
        } catch let error as RemoteMFiError {
            XCTAssertEqual(error, .httpError(statusCode: 500, detail: "chip reset failed"))
        }
        XCTAssertEqual(resetRequests, 1)
    }

    func testRemoteMFiRejectsBadDigestAndUnknownType() throws {
        let badDigestConfig = MockRemoteMFiURLProtocol.configuration { _, _ in
            let json = "{\"protocolMajor\":3,\"certificate\":\"AQID\",\"certificateSha256\":\"\(String(repeating: "00", count: 32))\"}"
            return (200, Data(json.utf8))
        }
        let badDigestClient = try RemoteMFiIdentity(serverAddress: "http://mock.remote.local", maximumAttempts: 1, sessionConfiguration: badDigestConfig)
        XCTAssertThrowsError(try badDigestClient.prepareCertificate())
        MockRemoteMFiURLProtocol.clear()

        let unknownTypeConfig = MockRemoteMFiURLProtocol.configuration { _, _ in
            let json = "{\"type\":\"unknown\",\"protocolMajor\":3,\"certificate\":\"AQID\",\"certificateSha256\":\"\(String(repeating: "00", count: 32))\"}"
            return (200, Data(json.utf8))
        }
        let unknownTypeClient = try RemoteMFiIdentity(serverAddress: "http://mock.remote.local", maximumAttempts: 1, sessionConfiguration: unknownTypeConfig)
        XCTAssertThrowsError(try unknownTypeClient.prepareCertificate())
        MockRemoteMFiURLProtocol.clear()
    }

    func testRemoteMFiBAAPackageAndMFiSAPFraming() throws {
        let leaf = Data((0..<40).map { UInt8(0x10 + $0) })
        let intermediate = Data((0..<60).map { UInt8(0x80 + $0) })
        var baaPackage = Data()
        baaPackage.putBE32(UInt32(leaf.count))
        baaPackage.putBE32(UInt32(intermediate.count))
        baaPackage.append(leaf)
        baaPackage.append(intermediate)
        let baaHash = SHA256.hash(data: baaPackage).map { String(format: "%02x", $0) }.joined()
        let fakeSignature = Data(repeating: 0x5C, count: 64)
        var signedChallenges: [Data] = []

        let config = MockRemoteMFiURLProtocol.configuration { request, body in
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/mfi/certificate"):
                let json = "{\"type\":\"baa\",\"protocolMajor\":3,\"certificate\":\"\(baaPackage.base64EncodedString())\",\"certificateSha256\":\"\(baaHash)\"}"
                return (200, Data(json.utf8))
            case ("POST", "/mfi/sign"):
                let object = (try? JSONSerialization.jsonObject(with: body) as? [String: String]) ?? [:]
                if let encoded = object["challenge"], let raw = Data(base64Encoded: encoded) {
                    signedChallenges.append(raw)
                }
                return (200, Data("{\"signature\":\"\(fakeSignature.base64EncodedString())\"}".utf8))
            default:
                return (404, Data())
            }
        }
        defer { MockRemoteMFiURLProtocol.clear() }

        let client = try RemoteMFiIdentity(serverAddress: "https://mock.remote.local", maximumAttempts: 1, sessionConfiguration: config)
        let iap2 = try client.iap2CertificateParameters()
        XCTAssertEqual(iap2.count, 3)
        XCTAssertEqual(iap2[0].id, 0); XCTAssertEqual(iap2[0].value, leaf)
        XCTAssertEqual(iap2[1].id, 1); XCTAssertEqual(iap2[1].value, Data([1]))
        XCTAssertEqual(iap2[2].id, 2); XCTAssertEqual(iap2[2].value, intermediate)
        XCTAssertEqual(client.certificateType, .baa)

        let controller = Curve25519.KeyAgreement.PrivateKey()
        let response = try MFiSAP.respond(to: Data([1]) + controller.publicKey.rawRepresentation, identity: client)
        let accessoryPublic = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: response.prefix(32))
        XCTAssertEqual(signedChallenges.count, 1)
        XCTAssertEqual(signedChallenges[0], accessoryPublic.rawRepresentation + controller.publicKey.rawRepresentation)

        let shared = try controller.sharedSecretFromKeyAgreement(with: accessoryPublic)
        let secret = shared.withUnsafeBytes { Data($0) }
        var offset = 32
        let respLeafLen = Int(response.be32(offset)); offset += 4
        XCTAssertEqual(Data(response.subdata(in: offset..<(offset + respLeafLen))), leaf); offset += respLeafLen
        let respSigLen = Int(response.be32(offset)); offset += 4
        let encSig = Data(response.subdata(in: offset..<(offset + respSigLen))); offset += respSigLen
        let decryptedSig = try MFiSAP.aesCTR(
            key: Data(Insecure.SHA1.hash(data: Data("AES-KEY".utf8) + secret).prefix(16)),
            iv: Data(Insecure.SHA1.hash(data: Data("AES-IV".utf8) + secret).prefix(16)),
            data: encSig)
        XCTAssertEqual(decryptedSig, fakeSignature)
        let baicLen = Int(response.be32(offset)); offset += 4
        let baic = Data(response.subdata(in: offset..<(offset + baicLen))); offset += baicLen
        XCTAssertEqual(offset, response.count)
        XCTAssertEqual(baic, try OPACK.encode(.dictionary(["baIC": .data(intermediate)])))
    }
}

private final class MockRemoteMFiURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: ((URLRequest, Data) -> (Int, Data))?

    static func configuration(handler: @escaping (URLRequest, Data) -> (Int, Data)) -> URLSessionConfiguration {
        lock.lock()
        self.handler = handler
        lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRemoteMFiURLProtocol.self]
        return config
    }

    static func clear() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(from: request)
        Self.lock.lock()
        let current = Self.handler
        Self.lock.unlock()
        guard let current, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, data) = current(request, body)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            output.append(buffer, count: count)
        }
        return output
    }
}
