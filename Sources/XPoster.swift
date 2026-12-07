import Foundation
import CryptoKit

/// Posts a finished game's report to X. Keys are read at post time from an env file (never copied or stored by this app).
struct XCredentials { var consumerKey, consumerSecret, accessToken, accessTokenSecret: String }

enum XPoster {
    /// Where the four X_* keys live (a shell-style env file). Overridable with the defaults key "xEnvPath".
    static var envPath = UserDefaults.standard.string(forKey: "xEnvPath") ?? NSHomeDirectory() + "/lab/tradebots/.env"

    static func loadCredentials(path: String = envPath) -> XCredentials? {
        guard let txt = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var v: [String: String] = [:]
        for raw in txt.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)) }
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            let k = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            var val = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if let q = val.first, q == "\"" || q == "'", let end = val.dropFirst().firstIndex(of: q) { val = String(val[val.index(after: val.startIndex)..<end]) }
            else if let c = val.range(of: " #") { val = String(val[..<c.lowerBound]).trimmingCharacters(in: .whitespaces) }     // unquoted: a trailing " # comment" is not part of the value
            v[k] = val
        }
        guard let ck = v["X_CONSUMER_KEY"], let cs = v["X_CONSUMER_SECRET"], let at = v["X_ACCESS_TOKEN"], let ats = v["X_ACCESS_TOKEN_SECRET"],
              !ck.isEmpty, !cs.isEmpty, !at.isEmpty, !ats.isEmpty else { return nil }
        return XCredentials(consumerKey: ck, consumerSecret: cs, accessToken: at, accessTokenSecret: ats)
    }

    // MARK: OAuth 1.0a (HMAC-SHA1)

    static func pct(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func signature(method: String, baseURL: String, params: [(String, String)], cred: XCredentials) -> String {
        var enc: [(String, String)] = []
        for p in params { enc.append((pct(p.0), pct(p.1))) }
        enc.sort { (x: (String, String), y: (String, String)) -> Bool in x.0 != y.0 ? x.0 < y.0 : x.1 < y.1 }
        var pieces: [String] = []
        for e in enc { pieces.append(e.0 + "=" + e.1) }
        let ps = pieces.joined(separator: "&")
        let base = "\(method.uppercased())&\(pct(baseURL))&\(pct(ps))"
        let key = SymmetricKey(data: Data("\(pct(cred.consumerSecret))&\(pct(cred.accessTokenSecret))".utf8))
        return Data(HMAC<Insecure.SHA1>.authenticationCode(for: Data(base.utf8), using: key)).base64EncodedString()
    }

    /// The Authorization header. `signedParams` are any query/form parameters (JSON bodies are not signed).
    static func authHeader(method: String, baseURL: String, signedParams: [(String, String)] = [], cred: XCredentials,
                           nonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                           timestamp: String = String(Int(Date().timeIntervalSince1970))) -> String {
        let oauth: [(String, String)] = [("oauth_consumer_key", cred.consumerKey), ("oauth_nonce", nonce), ("oauth_signature_method", "HMAC-SHA1"),
                                         ("oauth_timestamp", timestamp), ("oauth_token", cred.accessToken), ("oauth_version", "1.0")]
        let sig = signature(method: method, baseURL: baseURL, params: oauth + signedParams, cred: cred)
        return "OAuth " + (oauth + [("oauth_signature", sig)]).map { "\(pct($0.0))=\"\(pct($0.1))\"" }.joined(separator: ", ")
    }

    // MARK: the post

    /// The text of the post: result, hero matchup, the survey answers, and the running win rate. Always ≤ 280 characters.
    static let repoURL = "https://github.com/Blackholesurfer/wild-coach"

    static func compose(info: GameInfo, saved: [String: String], stats: ResultStore.Stats) -> String {
        var head = "Hearthstone: \(saved["result"] ?? "Game over")"
        if !info.hero.isEmpty { head += " as \(info.hero)" + (info.opponent.isEmpty ? "" : " vs \(info.opponent)") }
        if info.turns > 0 { head += " (\(info.turns) turns)" }
        let survey = "I followed the app: \(saved["followed"] ?? "not rated") · App helped: \(saved["helped"] ?? "not rated")"
        var out = [head, survey]
        if stats.n > 0 { out.append("Win rate \(ResultStore.pct(stats.w, stats.n)) (\(stats.w)W \(stats.l)L \(stats.d)D)") }
        if stats.nF > 0 && stats.nN > 0 { out.append("Following it: \(ResultStore.pct(stats.wF, stats.nF)) wins vs \(ResultStore.pct(stats.wN, stats.nN)) when not") }
        let s = out.joined(separator: "\n")
        guard saved["result"] == "Win" else { return s.count <= 280 ? s : String(s.prefix(279)) + "…" }
        let room = 280 - 1 - 23                                    // X counts any link as 23 characters; the link must never be cut off
        return (s.count <= room ? s : String(s.prefix(room - 1)) + "…") + "\n" + repoURL
    }

    private static func request(_ method: String, _ url: String, json: [String: Any], cred: XCredentials) -> (Int, [String: Any]?, String) {
        var req = URLRequest(url: URL(string: url)!); req.httpMethod = method; req.timeoutInterval = 30
        req.setValue(authHeader(method: method, baseURL: url, cred: cred), forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: json)
        let sem = DispatchSemaphore(value: 0)
        var code = -1, obj: [String: Any]?, body = ""
        URLSession.shared.dataTask(with: req) { d, r, e in
            code = (r as? HTTPURLResponse)?.statusCode ?? -1
            if let d = d { obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]; body = String(decoding: d.prefix(300), as: UTF8.self) }
            else if let e = e { body = e.localizedDescription }
            sem.signal()
        }.resume()
        sem.wait()
        return (code, obj, body)
    }

    /// Posts `text` (with `image` attached if it uploads). Blocks: call from a background queue.
    /// Returns (post id, note) on success; `note` says if the image could not be attached. On failure returns an error message.
    static func post(text: String, image: Data?, cred: XCredentials) -> Result<(id: String, note: String), NSError> {
        var mediaID: String?, note = ""
        if let img = image {
            let (code, obj, body) = request("POST", "https://api.x.com/2/media/upload",
                                            json: ["media": img.base64EncodedString(), "media_category": "tweet_image", "media_type": "image/png"], cred: cred)
            if (200..<300).contains(code), let d = obj?["data"] as? [String: Any], let id = d["id"] as? String { mediaID = id }
            else { note = "The report image could not be attached (X said \(code): \(body.prefix(120))). Posted text only." }
        }
        var payload: [String: Any] = ["text": text]
        if let m = mediaID { payload["media"] = ["media_ids": [m]] }
        let (code, obj, body) = request("POST", "https://api.x.com/2/tweets", json: payload, cred: cred)
        if (200..<300).contains(code), let d = obj?["data"] as? [String: Any], let id = d["id"] as? String { return .success((id, note)) }
        return .failure(NSError(domain: "XPoster", code: code, userInfo: [NSLocalizedDescriptionKey: "X rejected the post (\(code)): \(body.prefix(200))"]))
    }
}
