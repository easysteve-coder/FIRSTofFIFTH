import Foundation

// MARK: - AssistantServer (v1.20.55, KI-Assistent über eigenen Server)
//
// Stephan: „alternativ soll auch codex oder qwen auf meinem linux Server nutzbar sein.“ Ein
// OpenAI-kompatibler Server (z. B. Ollama mit Qwen) über `…/v1/chat/completions`. Übernommen
// aus Planarium (`PatchEndpoint.openAICompatible`, `PatchProvider`): HTTPS überall, Klartext-HTTP
// nur auf diesem Mac; keine Weiterleitungen, keine Cookies, keine gespeicherten Zugangsdaten;
// ein Versuch mit fester Frist, Antwortgröße begrenzt. FoF schickt keinen Schlüssel (Ollama
// braucht keinen; ein Server im eigenen Netz wird über das Netz selbst geschützt).

struct AssistantEndpoint: Sendable, Hashable {
    /// Genaue Anfrageadresse (`…/v1/chat/completions`).
    let url: URL
    /// Rechnername in Kleinbuchstaben ohne Klammern, für die Anzeige.
    let host: String
    /// `127.0.0.1`, `::1` oder genau `localhost`: dieser Mac, braucht keine Einwilligung.
    let isLoopback: Bool
    /// Basisadresse für die Anzeige (Einwilligung): Schema, Rechner, Port, Pfad bis `/v1`.
    var displayBase: String {
        var t = url.absoluteString
        if t.hasSuffix("/chat/completions") { t.removeLast("/chat/completions".count) }
        return t
    }
    /// Modellliste des Servers (`…/v1/models`, v1.20.71).
    var modelsURL: URL? { URL(string: displayBase + "/models") }

    /// Basisadresse mit `/v1` (`https://server:8443/v1`). Kein Benutzer, Passwort, Query oder
    /// Fragment; Klartext nur auf diesem Mac.
    static func parse(_ base: String) throws -> AssistantEndpoint {
        let text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              var host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw AssistantError.invalidAddress
        }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        let loopback = ["127.0.0.1", "::1", "localhost"].contains(host)
        switch scheme {
        case "https": break
        case "http": guard loopback else { throw AssistantError.invalidAddress }
        default: throw AssistantError.invalidAddress
        }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        guard path.hasSuffix("/v1") else { throw AssistantError.invalidAddress }
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { throw AssistantError.invalidAddress }
        let hostInURL = host.contains(":") ? "[\(host)]" : host
        guard let url = URL(string: "\(scheme)://\(hostInURL):\(port)\(path)/chat/completions") else {
            throw AssistantError.invalidAddress
        }
        return AssistantEndpoint(url: url, host: host, isLoopback: loopback)
    }
}

struct AssistantServer: Sendable {
    /// Denkende Modelle (Qwen 3) verbrauchen einen Teil davon fürs Nachdenken (v1.20.82: 8192 → 32768).
    static let maximumOutputTokens = 32768
    static let maximumRequestBytes = 1024 * 1024
    static let maximumResponseBytes = 1024 * 1024

    let endpoint: AssistantEndpoint
    let model: String
    /// Rezeptform erzwingen (v1.20.86): `response_format` mit JSON-Schema. Der Server (Ollama,
    /// llama.cpp) lässt das Modell dann nur noch Text in dieser Form schreiben. Das Schema prüft
    /// Bau und Arten, nicht jede Regel — die strenge Prüfung von FoF bleibt.
    var forceRecipeShape = false
    /// Hartes Ende eines Versuchs, auch wenn noch Bytes tröpfeln. Lokale Modelle sind langsam.
    /// Ohne Zeitgrenze (v1.20.79); Tests setzen eine Frist.
    var deadline: TimeInterval = .infinity
    /// Was URLSession als „nie“ bekommt: eine Woche ohne ein einziges Byte.
    static let idleLimit: TimeInterval = 7 * 24 * 3600

    /// Sitzung jedes Sendens: flüchtig, ohne Cache, Cookies, Zugangsdaten; Weiterleitungen abgelehnt.
    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = idleLimit
        configuration.timeoutIntervalForResource = idleLimit
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration, delegate: Guard(), delegateQueue: nil)
    }

    private final class Guard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            // Zertifikatsprüfung bleibt die des Systems; sonst antworten keine gespeicherten Zugangsdaten.
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
                completionHandler(.performDefaultHandling, nil)
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }
    }

    /// Modelle des Servers (`GET …/v1/models`), zum Auswählen in den Einstellungen (v1.20.71).
    /// Kurze Frist, kleine Antwort, gleiche Sitzungsregeln wie das Senden.
    static func listModels(_ endpoint: AssistantEndpoint) async throws -> [String] {
        guard let url = endpoint.modelsURL else { throw AssistantError.invalidAddress }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        let data: Data
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw AssistantError.malformed }
            switch http.statusCode {
            case 200: break
            case 401, 403: throw AssistantError.unauthorized
            case 300...399: throw AssistantError.redirected
            case 400...499: throw AssistantError.rejected(http.statusCode)
            default: throw AssistantError.server(http.statusCode)
            }
            var d = Data()
            for try await byte in bytes {
                d.append(byte)
                if d.count > 256 * 1024 { bytes.task.cancel(); throw AssistantError.responseTooLarge }
            }
            data = d
        } catch let e as AssistantError { throw e }
        catch { throw AssistantError.transport }
        return try modelIDs(data)
    }

    static func modelIDs(_ data: Data) throws -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["data"] as? [[String: Any]] else { throw AssistantError.malformed }
        return Array(Set(list.compactMap { $0["id"] as? String }.filter(AssistantCLIAdapter.isValidModel))).sorted()
    }

    /// Die Anfrage, die gesendet würde.
    func request(_ messages: [AssistantMessage]) throws -> URLRequest {
        guard AssistantCLIAdapter.isValidModel(model) else { throw AssistantError.invalidModel }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": Self.maximumOutputTokens,
            "stream": true,
            "messages": [["role": "system", "content": AssistantCLIAdapter.systemText]]
                + messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        ]
        if forceRecipeShape {
            body["response_format"] = ["type": "json_schema",
                                       "json_schema": ["name": "firstoffifth_recipe", "schema": Self.recipeSchema]]
        }
        var request = URLRequest(url: endpoint.url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: deadline.isFinite ? deadline : Self.idleLimit)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpShouldHandleCookies = false
        let data = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        guard data.count <= Self.maximumRequestBytes else { throw AssistantError.requestTooLarge }
        request.httpBody = data
        return request
    }

    /// Bau eines Rezepts als JSON-Schema (nur Bau und Arten; Zusatzschlüssel erlaubt, damit nie
    /// ein gültiges Rezept unmöglich wird).
    static let recipeSchema: [String: Any] = {
        let int: [String: Any] = ["type": "integer"]
        let str: [String: Any] = ["type": "string"]
        let num: [String: Any] = ["type": "number"]
        let noteValue: [String: Any] = ["anyOf": [int, str]]
        let event: [String: Any] = ["type": "object", "required": ["step"],
                                    "properties": ["step": int, "notes": ["type": "array", "items": noteValue],
                                                   "velocity": int, "gate": str, "probability": num, "ratchet": int,
                                                   "nudge": num]]
        let hitsText: [String: Any] = ["type": "string", "pattern": "^[xXg.\\- |]+$"]
        let variation: [String: Any] = ["type": "object", "required": ["bar"],
                                        "properties": ["bar": int, "hits": hitsText, "on": ["type": "array", "items": int],
                                                       "accents": ["type": "array", "items": int],
                                                       "ghosts": ["type": "array", "items": int],
                                                       "events": ["type": "array", "items": event]]]
        let track: [String: Any] = [
            "type": "object", "required": ["type", "output"],
            "properties": [
                "name": str, "type": ["type": "string", "enum": ["notes", "drums", "groove", "cc"]], "output": str,
                "style": str, "tempo": num, "variant": int, "cymbal": str, "feel": str, "bars": int,
                "fill": ["type": "object", "properties": ["variant": int, "style": str]], "crash": ["type": "boolean"],
                "parts": ["type": "array", "items": str],
                "midiChannel": int, "steps": ["type": "integer", "minimum": 1, "maximum": 64], "stepLength": str,
                "direction": ["type": "string", "enum": ["forward", "reverse", "pingpong", "random"]],
                "hits": hitsText, "repeat": int, "variations": ["type": "array", "items": variation],
                "on": ["type": "array", "items": int], "accents": ["type": "array", "items": int],
                "ghosts": ["type": "array", "items": int],
                "note": noteValue, "velocity": int, "ghost": int, "gate": str,
                "offsetMs": num, "humanizeMs": num, "humanizeVelocity": int,
                "scale": ["type": "object", "properties": ["root": str, "mode": str]],
                "events": ["type": "array", "items": event],
                "controller": int, "parameter": str, "values": ["type": "array", "items": int],
            ]]
        let pattern: [String: Any] = ["type": "object", "required": ["tracks"],
                                      "properties": ["timeSignature": str, "grouping": str,
                                                     "tracks": ["type": "array", "minItems": 1, "maxItems": 32, "items": track]]]
        return ["type": "object", "required": ["version", "patterns"],
                "properties": ["version": ["type": "integer", "enum": [1]], "name": str, "tempo": num, "swing": num,
                               "patterns": ["type": "array", "minItems": 1, "maxItems": 16, "items": pattern],
                               "song": ["type": "array", "items": ["type": "object", "required": ["pattern", "bars"],
                                                                    "properties": ["pattern": int, "bars": int]]],
                               "instruments": ["type": "array", "items": ["type": "object"]],
                               "remove": ["type": "array", "items": str]]]
    }()

    /// Ein Versuch. Wirft nur `AssistantError`.
    func send(_ messages: [AssistantMessage], session: URLSession) async throws -> String {
        let request = try self.request(messages)
        let sink = AssistantLive.sink
        sink?.phase(.waiting)
        do {
            guard deadline.isFinite else { return try await exchange(request, session: session, sink: sink) }
            let limit = UInt64(max(0, deadline) * 1_000_000_000)
            return try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask { try await self.exchange(request, session: session, sink: sink) }
                group.addTask { try await Task.sleep(nanoseconds: limit); throw AssistantError.timedOut }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw AssistantError.transport }
                return first
            }
        } catch let error as AssistantError {
            if Task.isCancelled { throw AssistantError.cancelled }
            throw error
        } catch is CancellationError {
            throw AssistantError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw AssistantError.cancelled
        } catch {
            throw Task.isCancelled ? AssistantError.cancelled : AssistantError.transport
        }
    }

    /// Status und angekündigte Länge vor dem Körper, dann Bytes beim Empfang zählen und beim
    /// ersten Überschreiten abbrechen (Codex R12-04): nichts Größeres als die Grenze liegt je im
    /// Speicher, auch keine große Fehlerseite.
    private func exchange(_ request: URLRequest, session: URLSession, sink: AssistantLiveSink?) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { bytes.task.cancel(); throw AssistantError.malformed }
        if http.statusCode != 200 { bytes.task.cancel() }
        switch http.statusCode {
        case 200: break
        case 300...399: throw AssistantError.redirected
        case 401, 403: throw AssistantError.unauthorized
        case 429: throw AssistantError.rateLimited
        case 400...499: throw AssistantError.rejected(http.statusCode)
        case 500...599: throw AssistantError.server(http.statusCode)
        default: throw AssistantError.malformed
        }
        // Ereignisstrom (v1.20.79): Zeile für Zeile, mitlesbar. Antwortet der Server trotz
        // `stream: true` mit einem einzigen Körper, gilt der bisherige Weg.
        if (http.value(forHTTPHeaderField: "content-type") ?? "").lowercased().contains("text/event-stream") {
            var stream = AssistantServerStream()
            do {
                for try await line in bytes.lines {
                    try stream.consume(line, sink: sink)
                    if stream.done { break }
                }
            } catch let e as AssistantError { bytes.task.cancel(); throw e }
            bytes.task.cancel()
            return try stream.answer()
        }
        if http.expectedContentLength > Int64(Self.maximumResponseBytes) { bytes.task.cancel(); throw AssistantError.responseTooLarge }
        var data = Data()
        data.reserveCapacity(64 * 1024)
        for try await byte in bytes {
            data.append(byte)
            if data.count > Self.maximumResponseBytes { bytes.task.cancel(); throw AssistantError.responseTooLarge }
        }
        return try Self.answerText(data)
    }

    /// Der Antworttext, nur aus einer normal beendeten Antwort mit reinem Text.
    static func answerText(_ data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]], choices.count == 1,
              let message = choices[0]["message"] as? [String: Any] else { throw AssistantError.malformed }
        switch choices[0]["finish_reason"] as? String {
        case "stop": break
        case "length": throw AssistantError.truncated
        case "content_filter": throw AssistantError.refused
        default: throw AssistantError.unexpectedContent
        }
        // Nur reiner Text des Assistenten (R12-07): keine Werkzeug- oder Funktionsaufrufe, keine andere Rolle.
        guard message["role"] as? String == "assistant" else { throw AssistantError.unexpectedContent }
        if let calls = message["tool_calls"], !(calls is NSNull), (calls as? [Any])?.isEmpty != true { throw AssistantError.unexpectedContent }
        if let call = message["function_call"], !(call is NSNull) { throw AssistantError.unexpectedContent }
        guard let text = message["content"] as? String else { throw AssistantError.malformed }
        return try AssistantCLIAdapter.checkedAnswer(stripThinking(text))
    }

    /// Denkende Modelle (Qwen 3) schreiben ihr Nachdenken teils als `<think>…</think>` vor die
    /// Antwort. Nur ein solcher Block ganz am Anfang wird entfernt.
    static func stripThinking(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<think>"), let end = trimmed.range(of: "</think>") else { return text }
        return String(trimmed[end.upperBound...])
    }
}
