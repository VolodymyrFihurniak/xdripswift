import Foundation


extension Endpoint {
    
    /// get Endpoint to fetch latest Nightscout entries
    ///
    /// The function takes host and scheme in one string and returns nil if it does not start with a supported scheme.
    /// - parameters:
    ///     - hostAndScheme : hostname, eg http://www.mysite.com or https://www.mysite.com - must include the scheme
    ///     - count : maximum number of readings to get
    ///     - minimumTimeStamp : only return readings at or after this timestamp
    ///     - token: the Nightscout token used for authentication (optional)
    ///     - port: Nightscout server port number (optional)
    static func getEndpointForLatestNSEntries(hostAndScheme: String, count: Int, minimumTimeStamp: Date, token: String?) -> Endpoint? {
        
        // split hostAndScheme in host and scheme
        let (host, scheme) = EndPointScheme.getHostAndScheme(hostAndScheme: hostAndScheme)
        
        // a URL restored from an older or invalid backup can bypass the settings validation
        guard let scheme = scheme else {
            UserDefaults.standard.nightscoutUrl = nil
            return nil
        }
        
        // create queryItems
        // Nightscout API v1 supports find[date][$gte] for timestamp-bounded reads:
        // https://github.com/nightscout/cgm-remote-monitor/blob/master/docs/requirements/api-v1-compatibility-requirements.md#compat-002-query-parameters
        let minimumTimeStampInMilliseconds = Int64(minimumTimeStamp.timeIntervalSince1970 * 1000.0)
        var queryItems = [
            URLQueryItem(name: "count", value: count.description),
            URLQueryItem(name: "find[date][$gte]", value: minimumTimeStampInMilliseconds.description)
        ]
        
        // if token not nil, then add also the token
        if let token = token {
            queryItems.append(URLQueryItem(name: "token", value: token))
        }
        
        return Endpoint(
            host: host,
            scheme: scheme,
            path: "/api/v1/entries/sgv.json",
            queryItems: queryItems,
            port: UserDefaults.standard.nightscoutPort
        )
    }

    /// get Endpoint to fetch latest Nightscout glucose entries through API v3 (follower setting "Use Nightscout API v3")
    ///
    /// Same contract as `getEndpointForLatestNSEntries`, except that the credentials are not part of the query: API v3 takes them
    /// in the `Authorization` header (see `NightscoutFollowerV3.Authorization`).
    /// - parameters:
    ///     - hostAndScheme : hostname, eg http://www.mysite.com or https://www.mysite.com - must include the scheme
    ///     - count : maximum number of readings to get, limited to what a v3 server answers (`NightscoutFollowerV3.maximumLimit`), newest first
    ///     - minimumTimeStamp : only return readings at or after this timestamp
    static func getEndpointForLatestNSEntriesV3(hostAndScheme: String, count: Int, minimumTimeStamp: Date) -> Endpoint? {

        // split hostAndScheme in host and scheme
        let (host, scheme) = EndPointScheme.getHostAndScheme(hostAndScheme: hostAndScheme)

        // a URL restored from an older or invalid backup can bypass the settings validation
        guard let scheme = scheme else {
            UserDefaults.standard.nightscoutUrl = nil
            return nil
        }

        let minimumTimeStampInMilliseconds = Int64(minimumTimeStamp.timeIntervalSince1970 * 1000.0)

        return Endpoint(
            host: host,
            scheme: scheme,
            path: "/api/v3/entries",
            queryItems: NightscoutFollowerV3.entriesQueryItems(count: count, type: "sgv", gteMillis: minimumTimeStampInMilliseconds, ltMillis: nil),
            port: UserDefaults.standard.nightscoutPort
        )
    }

    /// scheme, host and port without path or query: the base that other API paths of the same server are appended to
    var baseURL: URL? {
        // not through `url`: URLComponents puts a trailing "?" behind an empty queryItems array
        var components = URLComponents()
        components.scheme = scheme.rawValue
        components.host = host
        if port != 0 {
            components.port = port
        }
        return components.url
    }
}

/// Nightscout API v3 reads for follower mode. Port of JugglucoNG `NightscoutFollowerV3`
/// (`drivers/nightscout/NightscoutFollowerV3.kt`) plus the fork's extension to the history import and the read-only
/// devicestatus/profile downloads. Reads only: uploads, edits and deletes of treatments stay on API v1, because
/// they depend on the v1 `_id` of a document and v3 does not return it.
///
/// What differs from v1, and what this type therefore covers:
/// - paths and query shape: `limit` instead of `count`, no `.json` suffix, `sort$desc=date` for newest first,
///   `<field>$<operator>=<value>` filters (`type$eq`, `date$gte`, `date$lt`, `created_at$gte`);
/// - the response is wrapped in `{"status": 200, "result": [...]}` instead of being the array itself;
/// - authentication: the access token (the Token field) is exchanged once for a bearer JWT at
///   `/api/v2/authorization/request/<token>` and sent as `Authorization: Bearer <jwt>` until it expires. The API secret
///   (`api-secret` header) is not accepted by API v3 servers, so without a token only an open server (read access for
///   everybody) or a server that still honours the header can answer;
/// - a refused read names the permission it wanted ("Missing permission api:entries:read"), which `serverMessage` surfaces.
///
/// JugglucoNG caches the bearer token keyed by the credentials it was minted from, so a follower pointed at another
/// server is never handed a JWT signed by the first one (`tokens`), and forgets a rejected token so a server restart
/// (which replaces the signing key) heals on the next poll instead of after the token's own expiry.
enum NightscoutFollowerV3 {

    // MARK: - when API v3 is used

    /// A default Nightscout answers at most this many documents per request (`API3_MAX_LIMIT`). A larger `limit` can be
    /// refused (400), so every count is cut to it here (JugglucoNG pages with 1000 for the same reason).
    static let maximumLimit = 1_000

    /// API v3 is used for follower reads only: in follower mode, with Nightscout as the data source, and the setting on.
    /// A master phone keeps v1, so a value left behind in the settings has no effect there.
    static func isEnabled(useApiV3: Bool, isMaster: Bool, followerDataSourceType: FollowerDataSourceType) -> Bool {
        return useApiV3 && !isMaster && followerDataSourceType == .nightscout
    }

    /// `isEnabled` for the current settings
    static var isActive: Bool {
        return isEnabled(
            useApiV3: UserDefaults.standard.nightscoutFollowerUseApiV3,
            isMaster: UserDefaults.standard.isMaster,
            followerDataSourceType: UserDefaults.standard.followerDataSourceType
        )
    }

    // MARK: - query shapes

    /// v3 pages with `limit`, newest first with `sort$desc=date`
    private static let sortNewest = URLQueryItem(name: "sort$desc", value: "date")

    private static func limited(_ count: Int) -> Int {
        return min(max(count, 1), maximumLimit)
    }

    /// JugglucoNG `entriesUrl`: `type$eq` filters (it was verified against a live instance that it does not get ignored),
    /// `date$gte` / `date$lt` bound the range in epoch milliseconds
    static func entriesQueryItems(count: Int, type: String, gteMillis: Int64?, ltMillis: Int64?) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "limit", value: limited(count).description),
            sortNewest,
            URLQueryItem(name: "type$eq", value: type)
        ]
        if let gteMillis = gteMillis {
            items.append(URLQueryItem(name: "date$gte", value: gteMillis.description))
        }
        if let ltMillis = ltMillis {
            items.append(URLQueryItem(name: "date$lt", value: ltMillis.description))
        }
        return items
    }

    /// `<field>$gte` and `<field>$lt`: a half-open range for the history import. `date` takes epoch milliseconds (as `entriesQueryItems`),
    /// `created_at` an ISO 8601 string (the same stored field the v1 import filters on for treatments and devicestatus).
    static func rangeQueryItems(field: String, gte: String, lt: String) -> [URLQueryItem] {
        return [URLQueryItem(name: "\(field)$gte", value: gte), URLQueryItem(name: "\(field)$lt", value: lt)]
    }

    /// JugglucoNG `treatmentsUrl`
    static func treatmentsQueryItems(count: Int) -> [URLQueryItem] {
        return [URLQueryItem(name: "limit", value: limited(count).description), sortNewest, URLQueryItem(name: "fields", value: "_all")]
    }

    /// JugglucoNG `deviceStatusUrl`
    static func deviceStatusQueryItems(count: Int) -> [URLQueryItem] {
        return [URLQueryItem(name: "limit", value: limited(count).description), sortNewest, URLQueryItem(name: "fields", value: "_all")]
    }

    /// The v3 form of a v1 read that `NightscoutSyncManager.nightscoutRequest` makes, or nil when the path has no v3 form
    /// here and stays on v1 (the treatment sync, which also writes and needs v1 ids). `count` of the v1 query becomes `limit`.
    static func translatedRead(v1Path: String, queryItems: [URLQueryItem]?) -> (path: String, queryItems: [URLQueryItem])? {
        switch v1Path {
        case "/api/v1/devicestatus":
            var count = 10
            if let value = queryItems?.first(where: { $0.name == "count" })?.value, let parsed = Int(value) {
                count = parsed
            }
            return ("/api/v3/devicestatus", deviceStatusQueryItems(count: count))
        case "/api/v1/profile":
            // few documents, no paging: the server's own default limit is enough
            return ("/api/v3/profile", [])
        default:
            return nil
        }
    }

    // MARK: - response

    /// JugglucoNG `arrayBody`: v1 answers with the document array itself, v3 wraps it in `{status, result}`. Every parser
    /// downstream expects the array, so the envelope comes off here. A body that is already an array passes through
    /// (a host that answers the v1 shape still works), and a wrapper without a `result` array becomes `[]`.
    static func unwrappedBody(_ data: Data) -> Data {
        let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
        var start = data.startIndex
        var end = data.endIndex
        while start < end, whitespace.contains(data[start]) { start = data.index(after: start) }
        while end > start, whitespace.contains(data[data.index(before: end)]) { end = data.index(before: end) }
        let trimmed = Data(data[start..<end])

        guard let first = trimmed.first, first == UInt8(ascii: "{") else { return trimmed }
        guard let object = try? JSONSerialization.jsonObject(with: trimmed, options: []) as? [String: Any],
              let result = object["result"] as? [Any],
              let array = try? JSONSerialization.data(withJSONObject: result, options: [])
        else {
            return Data("[]".utf8)
        }
        return array
    }

    /// JugglucoNG `serverMessage`: the server's own words when it has any (`message`, else `description`), otherwise the
    /// first 160 characters of the body
    static func serverMessage(from data: Data) -> String {
        let text = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("{") else { return String(text.prefix(160)) }
        if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: []) as? [String: Any] {
            for key in ["message", "description"] {
                if let value = (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                    return value
                }
            }
        }
        return String(text.prefix(160))
    }

    // MARK: - bearer token

    /// A bearer token, remembering which server and access token produced it
    struct BearerToken: Equatable {
        let baseURL: String
        let accessToken: String
        /// the whole header value, "Bearer <jwt>"
        let header: String
        let expiresAt: Date
    }

    /// Clock skew guard: the token stops being trusted slightly before the server stops accepting it
    static let expiryMargin: TimeInterval = 60

    /// Lifetime assumed when the answer carries no `exp`
    static let defaultLifetime: TimeInterval = 30 * 60

    /// `<base>/api/v2/authorization/request/<access token>`
    static func exchangeURL(baseURL: URL, accessToken: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = accessToken.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        var basePath = components.percentEncodedPath
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.percentEncodedPath = basePath + "/api/v2/authorization/request/" + encoded
        components.query = nil
        return components.url
    }

    /// Reads the answer of the exchange: `token` is the JWT, `exp` its expiry in seconds since the epoch (as in
    /// JugglucoNG, which reads it the same way for the uploader's own exchange). nil when there is no token.
    static func parseExchange(data: Data, baseURL: String, accessToken: String, now: Date) -> BearerToken? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let token = (object["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty
        else {
            return nil
        }
        var expirySeconds: Double = 0
        if let number = object["exp"] as? NSNumber {
            expirySeconds = number.doubleValue
        } else if let text = object["exp"] as? String, let parsed = Double(text.trimmingCharacters(in: .whitespaces)) {
            expirySeconds = parsed
        }
        let expiresAt = expirySeconds > 0
            ? Date(timeIntervalSince1970: expirySeconds - expiryMargin)
            : now.addingTimeInterval(defaultLifetime)
        return BearerToken(baseURL: baseURL, accessToken: accessToken, header: "Bearer " + token, expiresAt: expiresAt)
    }

    /// The bearer token cache, shared by the live follower, the history import and the devicestatus/profile reads.
    /// Keyed by the credentials it was minted from.
    final class TokenCache {

        private let lock = NSLock()
        private var cached: BearerToken?

        /// the cached token when it belongs to this server and access token and has not expired
        func token(baseURL: String, accessToken: String, now: Date) -> BearerToken? {
            lock.lock()
            defer { lock.unlock() }
            guard let hit = cached, hit.baseURL == baseURL, hit.accessToken == accessToken, now < hit.expiresAt else { return nil }
            return hit
        }

        func store(_ token: BearerToken) {
            lock.lock()
            cached = token
            lock.unlock()
        }

        func clear() {
            lock.lock()
            cached = nil
            lock.unlock()
        }

        /// Forgets `rejectedHeader` after the server answered it with 401, so the next call exchanges the access token again
        /// instead of resending a JWT the server no longer verifies. True when it was still the cached one; false when a newer
        /// token already replaced it, which is kept.
        @discardableResult
        func drop(rejectedHeader: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard cached?.header == rejectedHeader else { return false }
            cached = nil
            return true
        }
    }

    static let tokens = TokenCache()

    // MARK: - authorization of a request

    /// What a v3 read sends as credentials
    struct Authorization: Equatable {

        /// "Bearer <jwt>" when the access token was exchanged
        let bearer: String?

        /// the access token as `token` query item, when it could not be exchanged (API v3 also accepts it that way)
        let queryToken: String?

        /// sha1 of the API secret for the `api-secret` header, when there is no JWT
        let apiSecretHash: String?

        func apply(to request: URLRequest) -> URLRequest {
            var request = request

            if let bearer = bearer {
                request.setValue(bearer, forHTTPHeaderField: "Authorization")
                return request
            }

            if let apiSecretHash = apiSecretHash {
                request.setValue(apiSecretHash, forHTTPHeaderField: "api-secret")
            }

            if let queryToken = queryToken, let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var items = (components.queryItems ?? []).filter { $0.name.lowercased() != "token" }
                items.append(URLQueryItem(name: "token", value: queryToken))
                components.queryItems = items
                request.url = components.url ?? url
            }

            return request
        }
    }

    /// Credentials for one read. With an access token: its bearer JWT, from the cache or a fresh exchange; when the exchange
    /// fails the token goes in the query instead, together with the API secret if there is one, rather than sending nothing.
    /// Without an access token only the API secret (hashed by the caller) can be sent.
    static func authorization(
        baseURL: URL,
        accessToken: String?,
        apiSecretHash: String?,
        session: URLSession = .shared,
        now: Date = Date()
    ) async -> Authorization {

        guard let accessToken = accessToken?.trimmingCharacters(in: .whitespacesAndNewlines), !accessToken.isEmpty else {
            return Authorization(bearer: nil, queryToken: nil, apiSecretHash: apiSecretHash)
        }

        if let header = await bearerHeader(baseURL: baseURL, accessToken: accessToken, session: session, now: now) {
            return Authorization(bearer: header, queryToken: nil, apiSecretHash: nil)
        }

        return Authorization(bearer: nil, queryToken: accessToken, apiSecretHash: apiSecretHash)
    }

    /// Exchanges the access token for a bearer JWT and caches it until it expires. nil when the server gave none.
    static func bearerHeader(baseURL: URL, accessToken: String, session: URLSession = .shared, now: Date = Date()) async -> String? {

        let site = baseURL.absoluteString

        if let hit = tokens.token(baseURL: site, accessToken: accessToken, now: now) {
            return hit.header
        }

        guard let url = exchangeURL(baseURL: baseURL, accessToken: accessToken) else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode),
              let fetched = parseExchange(data: data, baseURL: site, accessToken: accessToken, now: now)
        else {
            return nil
        }

        tokens.store(fetched)
        return fetched.header
    }
}
