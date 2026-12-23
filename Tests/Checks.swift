import AppKit
import Combine

// These checks need no personal account, active players, preferences, system
// volume, actual location, network weather request or AirDrop recipient.
@MainActor func runIslandChecks() {
    do {
        let timer = IslandTimer()
        timer.scrollMinutes(3)
        precondition(timer.customMinutes == 4)
        timer.scrollMinutes(-20)
        precondition(timer.customMinutes == 0)
        timer.scrollMinutes(400)
        precondition(timer.customMinutes == 180)
        timer.resetDuration()
        precondition(timer.customMinutes == 1 && timer.customSeconds == 0)
        timer.start(seconds: 95)
        let before = timer.current!.deadline!
        timer.scrollMinutes(1)
        precondition(abs(timer.current!.deadline!.timeIntervalSince(before) - 60) < 0.001)
        timer.toggle()
        timer.scrollMinutes(-1)
        precondition(!timer.running && timer.remaining == 95)
        timer.scrollMinutes(-20)
        precondition(timer.remaining == 1)
        timer.removeCurrent()

        var scroll = ControlScroll()
        func move(_ dy: CGFloat, _ phase: NSEvent.Phase, inside: Bool = true,
                  momentum: Bool = false, x: CGFloat = 0, precise: Bool = true) -> Int {
            scroll.change(inside: inside, phase: phase, momentum: momentum, precise: precise, x: x, y: dy)
        }
        precondition(move(4, .began) == 0 && move(4, .changed) == 1)
        precondition(move(-10, .changed) == -1 && move(12, .changed, x: 16) == 0)
        precondition(move(18, .changed, momentum: true) == 0)
        precondition(move(18, .began, inside: false) == 0 && move(17, .changed) == 0)
        precondition(move(1, [], precise: false) > 0)
        print("Passed timer adjustment, reset, wheel, trackpad and momentum checks.")

        let clock = PlaybackClock()
        let start = Date()
        var ticks = [Int]()
        let observer = clock.$remaining.removeDuplicates().sink { if $0 > 0 { ticks.append($0) } }
        clock.sync(remaining: 4.35, at: start, playing: true)
        for drift in [0.03, -0.02, 0.02, -0.08, 0.1, -0.13, 0.12, 0.0, -0.08, 0.01, 0, 0.09] {
            RunLoop.main.run(until: Date().addingTimeInterval(0.22))
            let sample = Date()
            clock.sync(remaining: 4.35 - sample.timeIntervalSince(start) + drift, at: sample, playing: true)
        }
        observer.cancel()
        precondition(ticks.prefix(4) == [5, 4, 3, 2], "Unexpected countdown \(ticks)")
        clock.sync(remaining: 80.4, at: Date(), playing: true, force: true)
        precondition(clock.remaining == 81)
        clock.sync(remaining: 16.25, at: Date(), playing: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        precondition(clock.remaining == 17)
        clock.stop()
        precondition(clock.remaining == 0)
        print("Passed one-second countdown \(ticks), jitter, seek, pause and stop.")

        let url = IslandWeather.forecastURL(39.74567, -104.9789).absoluteString
        precondition(url.contains("latitude=39.7&longitude=-105.0") && url.contains("temperature_unit=fahrenheit"))
        let sample = Data(#"{"temperature_2m":54.65,"weather_code":2,"is_day":0}"#.utf8)
        let weather = try JSONDecoder().decode(IslandWeather.Conditions.self, from: sample)
        precondition(weather.degrees == "55°F" && weather.symbol == "cloud.moon.fill")
        let files = IslandFiles()
        let first = URL(fileURLWithPath: "/tmp/Example page.txt")
        let second = URL(fileURLWithPath: "/tmp/Music 🎧.mp3")
        precondition(IslandFiles.fileURL(Data("https://example.org/no".utf8)) == nil)
        var received: [URL]?
        let providers = [first, second, first].map { NSItemProvider(object: $0 as NSURL) }
        precondition(files.receive(providers) { received = $0 })
        let limit = Date().addingTimeInterval(3)
        while received == nil && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        precondition(received == [first.standardizedFileURL, second.standardizedFileURL])
        precondition(!files.receive([]) { _ in fatalError() })
        print("Passed approximate weather coordinates, Fahrenheit, night icons and ordered file drops.")
        try checkChat()
    } catch { fatalError("Check failed: \(error)") }
}

@MainActor private func checkChat() throws {
    let attempt = try LoginAttempt(host: "urn:uuid:" + UUID().uuidString, client: nil, hint: nil)
    let callback = "http://127.0.0.1:8899/auth/callback"
    let login = attempt.authorizeURL(redirect: callback).absoluteString
    precondition(login.contains("code_challenge_method=S256") && !login.contains(attempt.verifier))
    precondition(login.contains("client_id=dynamic_agent_client") && login.contains("agent_name_hint=NotchIsland"))
    func get(_ fields: String) -> String {
        "GET /auth/callback?\(fields) HTTP/1.1\r\nHost: 127.0.0.1:8899\r\n\r\n"
    }
    let result = try attempt.parse(get("state=\(attempt.state)&code=sample&client_id=test"), port: 8899)
    precondition(result?.redirect == callback && result?.client == "test" && result?.code == "sample")
    let wrong = try attempt.parse(get("state=other&code=sample&client_id=test"), port: 8899)
    precondition(wrong == nil)
    let again = try LoginAttempt(host: attempt.host, client: "test", hint: nil)
    let wrongAccount = try? again.parse(get("state=\(again.state)&code=sample&client_id=other"), port: 8899)
    precondition(wrongAccount == nil)
    let returning = try again.parse(get("state=\(again.state)&code=abc"), port: 8899)
    precondition(returning?.client == "test")
    var stream = ChatAPI.Stream()
    for line in ["event: response.output_text.delta", #"data: {"type":"response.output_text.delta","delta":"A "}"#,
                 #"data: {"type":"response.output_text.delta","delta":"reply"}"#] {
        let finished = try stream.consume(line)
        precondition(!finished)
    }
    let completed = try stream.consume(#"data: {"type":"response.completed"}"#)
    precondition(completed && stream.text == "A reply")
    let failed = try? stream.consume(#"data: {"type":"response.failed"}"#)
    precondition(failed == nil)
    let history = (0...6).map { ChatExchange(question: String($0), answer: "answer") }
    let body = try ChatAPI.payload("new question", history: history, model: "sample")
    let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
    let input = json["input"] as! [[String: String]]
    precondition(input.count == 9 && input.first?["content"] == "3" && input.last?["content"] == "new question")
    precondition(json["stream"] as? Bool == true && json["store"] as? Bool == false)
    print("Passed ChatGPT sign-in parameters, callback validation, streaming, errors and context limits.")
    checkTransport()
    if CommandLine.arguments.contains("--loopback") { checkLoopback(attempt) }
}

// Exercise a real loopback socket with a test client. No browser, authorization
// server, actual grant or Keychain record is involved.
@MainActor private func checkLoopback(_ attempt: LoginAttempt) {
    var checked = false
    var responseReceived = false
    let operation = Task {
        let callback = try await LoginListener(attempt).authorize { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let redirect = query.first { $0.name == "redirect_uri" }!.value!
            precondition(redirect.hasPrefix("http://127.0.0.1:"))
            let local = URL(string: redirect + "?code=sample&state=\(attempt.state)&client_id=test")!
            Task {
                guard let (_, response) = try? await URLSession.shared.data(from: local) else { return }
                responseReceived = (response as? HTTPURLResponse)?.statusCode == 200
            }
            return true
        }
        checked = callback.code == "sample" && callback.client == "test"
    }
    let limit = Date().addingTimeInterval(5)
    while !(checked && responseReceived) && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    operation.cancel()
    precondition(checked && responseReceived, "Loopback check failed")
    print("Passed local sign-in callback on a dynamically assigned port.")
}

// Feed the networking code a model list and a fragmented HTTP event stream.
private final class SampleTransport: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "api.openai.com" && url.scheme == "https")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer example")
        let content: String
        let type: String
        if url.path == "/v1/models" {
            precondition(request.httpMethod == "GET")
            type = "application/json"
            content = #"{"models":[{"slug":"hidden","visibility":"hide"},{"slug":"example","visibility":"list","display_name":"Example"}]}"#
        } else {
            precondition(url.path == "/v1/responses" && request.httpMethod == "POST")
            type = "text/event-stream"
            content = """
            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"Hi "}

            data: {"type":"response.output_text.delta","delta":"there 🌊"}

            data: {"type":"response.completed"}

            """
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let bytes = Data(content.utf8)
        for offset in stride(from: 0, to: bytes.count, by: 11) {
            client?.urlProtocol(self, didLoad: bytes.subdata(in: offset..<min(offset + 11, bytes.count)))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor private func checkTransport() {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SampleTransport.self]
    let transport = URLSession(configuration: config)
    var passed = false
    let operation = Task {
        defer { transport.invalidateAndCancel() }
        var account = ChatSession(client: "test", subject: "example", access: "example",
                                  refresh: "", identity: "", expires: .distantFuture, scope: "openid")
        let missingGrant = try? ChatAPI.request("/models", account)
        precondition(missingGrant == nil)
        account.scope = LoginAttempt.scope
        let models = try await ChatAPI.models(account, transport: transport)
        precondition(models.count == 1 && models[0].label == "Example")
        var first = ""
        let answer = try await ChatAPI.reply("Hello", history: [], model: models[0].slug, session: account,
                                             transport: transport) { if first.isEmpty { first = $0 } }
        passed = first == "Hi " && answer == "Hi there 🌊"
    }
    let limit = Date().addingTimeInterval(4)
    while !passed && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    operation.cancel()
    precondition(passed, "Model listing or response stream check failed")
    print("Passed offline model selection and fragmented streaming reply over URLSession.")
}
