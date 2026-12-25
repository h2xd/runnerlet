import CryptoKit
import Foundation
import RunnerWire
import Synchronization
import Testing

@testable import EngineFakes
@testable import RunnerEngine

/// The push service, so that no request leaves the process.
private final class StubService: URLProtocol {
    struct Service: Sendable {
        var status = 201
        var answer = ""
        var failure: URLError.Code?
        var requests: [URLRequest] = []
        var bodies: [Data] = []
    }

    static let services = Mutex<[String: Service]>([:])

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            stream.close()
        }
        let url = request.url!
        let service = Self.services.withLock { services in
            services[url.host()!, default: Service()].requests.append(request)
            services[url.host()!]!.bodies.append(body)
            return services[url.host()!]!
        }
        if let failure = service.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure, userInfo: [NSURLErrorFailingURLErrorKey: url]))
        } else {
            let response = HTTPURLResponse(url: url, statusCode: service.status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(service.answer.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

private struct Bench {
    let host = "\(UUID().uuidString.lowercased()).push.apple.com"
    let clock = FakeClock()
    let phone: FakePhone
    let push: WebPush

    init() {
        phone = FakePhone(host: host)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubService.self]
        push = WebPush(from: "Mac mini", clock: clock, configuration: configuration)
    }

    var service: StubService.Service { StubService.services.withLock { $0[host] ?? StubService.Service() } }

    func answer(_ status: Int, _ text: String = "") { change { ($0.status, $0.answer) = (status, text) } }
    func change(_ edit: (inout StubService.Service) -> Void) { StubService.services.withLock { edit(&$0[host, default: StubService.Service()]) } }

    func send(_ body: String = "It is “broken”.\nLook.", _ priority: PushMessage.Priority = .high) async throws {
        try await push.send(PushMessage(title: "Token refused", body: body, priority: priority), to: phone.pass)
    }

    /// What Safari reads in the last message.
    func last() throws -> (push: [String: Any], notification: [String: Any]) {
        let body = try #require(service.bodies.last)
        let words = try phone.open(body)
        let push = try #require(JSONSerialization.jsonObject(with: words) as? [String: Any])
        return (push, try #require(push["notification"] as? [String: Any]))
    }

    /// The two parts of the header that prove who sends.
    func ticket() throws -> (text: String, key: String) {
        let header = try #require(service.requests.last?.value(forHTTPHeaderField: "Authorization"))
        let match = try #require(header.wholeMatch(of: /vapid t=([^,]+), k=(.+)/))
        return (String(match.1), String(match.2))
    }
}

private func data(_ text: String) throws -> Data { try #require(Data(base64url: text)) }

private func json(_ text: String) throws -> [String: Any] {
    let object = try JSONSerialization.jsonObject(with: data(text))
    return try #require(object as? [String: Any])
}

struct WebPushTests {
    /// The example of RFC 8291, section 5.
    @Test func aMessageIsClosedAsTheStandardSays() throws {
        let pass = PhonePass(
            name: "", page: PhonePass.home, endpoint: PhonePass.home,
            p256dh: "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4", auth: "BTBZMqHH6r4Tts7J_aSIgg", key: "")
        let (secret, salt) = (try data("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw"), try data("DGv6ra1nlYgDCS1FRnbzlw"))
        let closed = try WebPush.closed(
            Data("When I grow up, I want to be a watermelon".utf8), for: pass, with: P256.KeyAgreement.PrivateKey(rawRepresentation: secret), salt: salt)
        #expect(closed.base64url == "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN")
    }

    @Test func onlyThePhoneCanReadTheMessage() async throws {
        let bench = Bench()
        try await bench.send()
        let request = try #require(bench.service.requests.first)
        #expect(request.url == bench.phone.pass.endpoint && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Encoding") == "aes128gcm")
        #expect(request.value(forHTTPHeaderField: "TTL") == "86400")
        #expect(request.value(forHTTPHeaderField: "Urgency") == "high")

        let (push, notification) = try bench.last()
        #expect(push["web_push"] as? Int == 8030)
        #expect(notification["title"] as? String == "Token refused")
        #expect(notification["body"] as? String == "It is “broken”.\nLook.")
        #expect(notification["silent"] as? Bool == false)
        // The page shows the message from the part that no server sees.
        let parts = try #require(notification["navigate"] as? String).split(separator: "#")
        #expect(parts.first == "https://runnerlet.example/")
        let letter = try json(String(parts[1]))
        #expect(letter["body"] as? String == "It is “broken”.\nLook." && letter["from"] as? String == "Mac mini")
        #expect(letter["at"] as? Int == Int(bench.clock.now.timeIntervalSince1970))

        try await bench.send("", .low)
        #expect(try bench.last().notification["silent"] as? Bool == true)
        #expect(bench.service.requests.last?.value(forHTTPHeaderField: "Urgency") == "low")
        // Each one has its own key and salt.
        #expect(Set(bench.service.bodies.map { $0.prefix(86) }).count == 2)
    }

    @Test func aLongMessageIsCutToWhatAppleTakes() async throws {
        let bench = Bench()
        for letter in ["x", "“", "\n", "🐇"] {
            try await bench.send(String(repeating: letter, count: 5000))
            #expect(try #require(bench.service.bodies.last).count <= 4096)
            let body = try bench.last().notification["body"] as? String
            #expect(try #require(body).count > 200)
        }
    }

    @Test func aTicketProvesWhoSendsAndIsUsedForHours() async throws {
        let bench = Bench()
        try await bench.send()
        let first = try bench.ticket()
        let parts = first.text.split(separator: ".").map(String.init)
        try #require(parts.count == 3)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: data(parts[2]))
        #expect(bench.phone.signer.publicKey.isValidSignature(signature, for: Data("\(parts[0]).\(parts[1])".utf8)))
        #expect(first.key == bench.phone.signer.publicKey.x963Representation.base64url)
        #expect(try json(parts[0]) as? [String: String] == ["alg": "ES256", "typ": "JWT"])
        let claims = try json(parts[1])
        #expect(claims["aud"] as? String == "https://\(bench.host)" && claims["sub"] as? String == "https://runnerlet.example/")
        #expect(claims["exp"] as? Int == Int(bench.clock.now.timeIntervalSince1970) + 12 * 3600)

        bench.clock.advance(by: .hours(5))
        try await bench.send()
        #expect(try bench.ticket() == first)
        bench.clock.advance(by: .hours(1))
        try await bench.send()
        #expect(try bench.ticket().text != first.text)
    }

    @Test func aFailureSaysWhyButNeverWhere() async throws {
        let bench = Bench()
        bench.answer(410, #"{"reason":"Unregistered"}"#)
        await #expect(throws: PushError.gone) { try await bench.send() }
        bench.answer(403, #"{"reason":"BadJwtToken"}"#)
        await #expect(throws: PushError.refused("Apple refused the message (403 BadJwtToken)")) { try await bench.send() }
        bench.answer(500, "<html>")
        await #expect(throws: PushError.refused("Apple refused the message (500)")) { try await bench.send() }
        bench.change { $0.failure = .notConnectedToInternet }
        await #expect(throws: PushError.unreachable("Apple’s push service cannot be reached")) { try await bench.send() }
    }

    @Test func base64ForAddresses() {
        #expect(Data([0xFB, 0xFF, 0xFE, 0x01]).base64url == "-__-AQ")
        #expect(Data(base64url: "-__-AQ") == Data([0xFB, 0xFF, 0xFE, 0x01]))
        #expect(Data(base64url: "") == Data() && Data(base64url: "ö") == nil)
    }
}
